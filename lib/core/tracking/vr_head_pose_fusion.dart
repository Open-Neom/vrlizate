import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'vr_position_filter.dart';
import 'vr_yaw_aligner.dart';

/// Output pose produced by [VrHeadPoseFusion] at display refresh rate (`60–120 Hz`).
final class VrFusedHeadPose {
  const VrFusedHeadPose({
    required this.position,
    required this.orientation,
    required this.isSixDofActive,
    required this.reanchorCount,
  });

  final vm.Vector3 position;
  final vm.Quaternion orientation;
  final bool isSixDofActive;
  final int reanchorCount;
}

/// Decoupled high-rate IMU (`400 Hz`) + delayed SLAM 6DoF (`30 Hz` ARCore /
/// ARKit) head pose fusion engine with **zero-jump re-anchoring**.
///
/// Key guarantees (modeled on modern mobile XR best practices):
/// 1. **Eye rotation always runs at IMU rate (`400 Hz`)** for ultra-low motion-
///    to-photon latency; 30 Hz SLAM fixes only gently align horizontal heading
///    via [VrYawAligner] (`2 s` time constant).
/// 2. **6DoF position uses [VrPositionFilter]** with `500 ms` accelerometer
///    rewind/replay so delayed camera fixes (`45–100 ms` old) smoothly refine
///    current eye position without stutter.
/// 3. **No-Jump Re-anchoring:** if SLAM times out (`> 300 ms`), rejects 10
///    fixes in a row, turns its coordinate frame, or runs away faster than
///    `3.0 m/s`, the view holds cleanly and offsets ARCore's world to match
///    the user's current eye position — never teleporting or snapping the view.
class VrHeadPoseFusion {
  VrHeadPoseFusion({
    vm.Vector3? cameraToEyesOffset,
    this.trackingTimeoutNs = 300000000,
    this.rejectionsToReanchor = 10,
    this.maxPairErrorDegrees = 10.0,
    this.mismatchesToCoast = 3,
    this.maxRunawaySpeedMetersPerSec = 3.0,
    this.floorEaseMetersPerSecond = 0.5,
  }) : cameraToEyesOffset =
           cameraToEyesOffset?.clone() ?? vm.Vector3(0.0, 0.0, -0.06);

  final vm.Vector3 cameraToEyesOffset;
  final int trackingTimeoutNs;
  final int rejectionsToReanchor;
  final double maxPairErrorDegrees;
  final int mismatchesToCoast;
  final double maxRunawaySpeedMetersPerSec;
  final double floorEaseMetersPerSecond;

  final VrPositionFilter positionFilter = VrPositionFilter();
  final VrYawAligner yawAligner = VrYawAligner();

  final List<(int, vm.Quaternion)> _imuRotationHistory = <(int, vm.Quaternion)>[];
  vm.Quaternion _latestImuOrientation = vm.Quaternion.identity();
  int _latestImuTimeNs = 0;

  vm.Vector3 _worldOffset = vm.Vector3.zero();
  vm.Vector3 _lastStableEyePosition = vm.Vector3.zero();
  int? _lastSlamFixTimeNs;
  int _consecutiveRejections = 0;
  int _consecutiveRotationMismatches = 0;
  int _reanchorCount = 0;
  double? _targetFloorY;
  double _appliedFloorOffsetY = 0.0;
  bool _coasting = false;

  int get reanchorCount => _reanchorCount;
  bool get isCoasting => _coasting;
  double get appliedFloorOffsetY => _appliedFloorOffsetY;

  void reset({vm.Vector3? initialEyePosition}) {
    positionFilter.reset();
    yawAligner.reset();
    _imuRotationHistory.clear();
    _worldOffset = vm.Vector3.zero();
    _lastStableEyePosition = initialEyePosition?.clone() ?? vm.Vector3.zero();
    _lastSlamFixTimeNs = null;
    _consecutiveRejections = 0;
    _consecutiveRotationMismatches = 0;
    _reanchorCount = 0;
    _targetFloorY = null;
    _appliedFloorOffsetY = 0.0;
    _coasting = false;
  }

  /// Sets a newly detected real-world floor elevation (ARCore/ARKit horizontal
  /// plane Y) that smoothly eases into the virtual floor without jarring jumps.
  void setDetectedFloorY(double floorY) {
    if (floorY.isFinite) _targetFloorY = floorY;
  }

  /// Feeds a high-rate (`~200–400 Hz`) IMU orientation and optional world-space
  /// linear acceleration (`m/s²`, gravity removed).
  void addImuSample({
    required int timestampNs,
    required vm.Quaternion imuOrientation,
    vm.Vector3? worldLinearAcceleration,
  }) {
    final norm = imuOrientation.normalized();
    _latestImuOrientation = norm;
    _latestImuTimeNs = timestampNs;
    _imuRotationHistory.add((timestampNs, norm));
    if (_imuRotationHistory.length > 512) {
      final cutoff = timestampNs - 600000000;
      var drop = 0;
      while (drop < _imuRotationHistory.length - 8 &&
          _imuRotationHistory[drop].$1 < cutoff) {
        drop++;
      }
      if (drop > 0) _imuRotationHistory.removeRange(0, drop);
    }

    if (!_coasting && worldLinearAcceleration != null) {
      final alignedAccel = yawAligner.isInitialized
          ? yawAligner.correction.rotate(worldLinearAcceleration.clone())
          : worldLinearAcceleration;
      positionFilter.addAcceleration(timestampNs, alignedAccel);
    }
  }

  /// Feeds a delayed 6DoF SLAM camera pose (`ARCore` / `ARKit`) stamped with
  /// the camera frame capture time [captureTimestampNs].
  void addSlamPose({
    required int captureTimestampNs,
    required vm.Vector3 cameraPosition,
    required vm.Quaternion cameraOrientation,
  }) {
    if (!cameraPosition.x.isFinite ||
        !cameraPosition.y.isFinite ||
        !cameraPosition.z.isFinite) {
      return;
    }
    final camRot = cameraOrientation.normalized();
    final eyePosInSession =
        cameraPosition + camRot.rotate(cameraToEyesOffset.clone());

    // Align high-rate IMU heading against the SLAM rotation captured at the
    // exact same camera timestamp.
    final imuAtCapture = _sampleImuRotationAt(captureTimestampNs);
    if (imuAtCapture != null) {
      yawAligner.addPair(
        timestampNs: captureTimestampNs,
        imuOrientation: imuAtCapture,
        referenceOrientation: camRot,
      );
      final correctedImu = yawAligner.correction * imuAtCapture;
      final pairErrDeg = _angularDistanceDegrees(correctedImu, camRot);
      if (pairErrDeg > maxPairErrorDegrees) {
        _consecutiveRotationMismatches++;
        if (_consecutiveRotationMismatches >= mismatchesToCoast) {
          _coasting = true;
        }
      } else {
        _consecutiveRotationMismatches = 0;
        _coasting = false;
      }
    }

    // Re-anchor cleanly if SLAM was silent longer than trackingTimeoutNs.
    if (_lastSlamFixTimeNs != null &&
        captureTimestampNs - _lastSlamFixTimeNs! > trackingTimeoutNs) {
      _reanchorToSessionEye(eyePosInSession, captureTimestampNs);
      _lastSlamFixTimeNs = captureTimestampNs;
      return;
    }

    if (!positionFilter.isInitialized) {
      _worldOffset = _lastStableEyePosition - eyePosInSession;
      positionFilter.reanchor(_lastStableEyePosition, captureTimestampNs);
      _lastSlamFixTimeNs = captureTimestampNs;
      _consecutiveRejections = 0;
      return;
    }

    final worldMeasuredEye = eyePosInSession + _worldOffset;
    final accepted = positionFilter.addFix(
      captureTimestampNs,
      worldMeasuredEye,
    );
    if (!accepted) {
      _consecutiveRejections++;
      if (_consecutiveRejections >= rejectionsToReanchor) {
        _reanchorToSessionEye(eyePosInSession, captureTimestampNs);
      }
    } else {
      _consecutiveRejections = 0;
      if (positionFilter.speedMetersPerSecond > maxRunawaySpeedMetersPerSec) {
        _reanchorToSessionEye(eyePosInSession, captureTimestampNs);
      }
    }
    _lastSlamFixTimeNs = captureTimestampNs;
  }

  /// Evaluates the fused 6DoF pose for the display timestamp [targetTimestampNs].
  VrFusedHeadPose sample(int targetTimestampNs, {double dtSeconds = 0.016}) {
    final orientation =
        (yawAligner.isInitialized
                ? yawAligner.correction * _latestImuOrientation
                : _latestImuOrientation)
            .normalized();

    final sixDofFresh =
        positionFilter.isInitialized &&
        _lastSlamFixTimeNs != null &&
        (targetTimestampNs - _lastSlamFixTimeNs!).abs() <= trackingTimeoutNs &&
        !_coasting;

    if (sixDofFresh) {
      final predicted = positionFilter.predict(targetTimestampNs);
      if (positionFilter.speedMetersPerSecond <= maxRunawaySpeedMetersPerSec &&
          predicted.x.isFinite &&
          predicted.y.isFinite &&
          predicted.z.isFinite) {
        _lastStableEyePosition = predicted;
      }
    }

    // Ease real floor alignment smoothly without jarring vertical pops.
    if (_targetFloorY != null && dtSeconds > 0 && dtSeconds.isFinite) {
      final diff = -_targetFloorY! - _appliedFloorOffsetY;
      final maxStep = floorEaseMetersPerSecond * dtSeconds.clamp(0.0, 0.1);
      if (diff.abs() <= maxStep) {
        _appliedFloorOffsetY = -_targetFloorY!;
      } else {
        _appliedFloorOffsetY += diff.sign * maxStep;
      }
    }

    final finalPos = _lastStableEyePosition.clone()
      ..y += _appliedFloorOffsetY;

    return VrFusedHeadPose(
      position: finalPos,
      orientation: orientation,
      isSixDofActive: sixDofFresh,
      reanchorCount: _reanchorCount,
    );
  }

  void _reanchorToSessionEye(vm.Vector3 sessionEyePos, int timestampNs) {
    _worldOffset = _lastStableEyePosition - sessionEyePos;
    positionFilter.reanchor(_lastStableEyePosition, timestampNs);
    _consecutiveRejections = 0;
    _coasting = false;
    _reanchorCount++;
  }

  vm.Quaternion? _sampleImuRotationAt(int timestampNs) {
    if (_imuRotationHistory.isEmpty) {
      return _latestImuTimeNs == 0 ? null : _latestImuOrientation;
    }
    var bestIdx = _imuRotationHistory.length - 1;
    var bestDist = (_imuRotationHistory[bestIdx].$1 - timestampNs).abs();
    for (var i = _imuRotationHistory.length - 2; i >= 0; i--) {
      final dist = (_imuRotationHistory[i].$1 - timestampNs).abs();
      if (dist <= bestDist) {
        bestDist = dist;
        bestIdx = i;
      } else {
        break;
      }
    }
    return _imuRotationHistory[bestIdx].$2;
  }

  static double _angularDistanceDegrees(vm.Quaternion a, vm.Quaternion b) {
    final dot = (a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w)
        .abs()
        .clamp(0.0, 1.0);
    return 2.0 * math.acos(dot) * 180.0 / math.pi;
  }
}
