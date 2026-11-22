import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

/// Continuously estimates the horizontal heading (`yaw`) offset between a
/// high-rate gravity-aligned IMU frame (`400 Hz`) and a lower-rate 6DoF SLAM
/// frame (`30 Hz` ARCore / ARKit), rejecting temporary outliers and cleanly
/// restarting if the SLAM session relocalizes and rotates its world frame.
class VrYawAligner {
  VrYawAligner({
    this.timeConstantSeconds = 2.0,
    this.minHorizontalForward = 0.9,
    this.samplesToStart = 3,
    this.startToleranceRadians = 5.0 * math.pi / 180.0,
    this.outlierRadians = 15.0 * math.pi / 180.0,
    this.outliersToRestart = 15,
  });

  final double timeConstantSeconds;
  final double minHorizontalForward;
  final int samplesToStart;
  final double startToleranceRadians;
  final double outlierRadians;
  final int outliersToRestart;

  bool _initialized = false;
  double _yawRadians = 0.0;
  int _lastTimeNs = 0;
  int _candidates = 0;
  double _candidateYaw = 0.0;
  int _consecutiveOutliers = 0;
  int _samples = 0;
  int _rejected = 0;
  int _outliers = 0;

  bool get isInitialized => _initialized;
  double get yawRadians => _yawRadians;
  int get samples => _samples;
  int get rejected => _rejected;
  int get outliers => _outliers;

  /// Quaternion rotation around `+Y` mapping tracked IMU space into the SLAM
  /// reference space.
  vm.Quaternion get correction =>
      vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), _yawRadians);

  void reset() {
    _initialized = false;
    _yawRadians = 0.0;
    _lastTimeNs = 0;
    _candidates = 0;
    _candidateYaw = 0.0;
    _consecutiveOutliers = 0;
  }

  /// Updates the heading estimate from simultaneous orientations measured in
  /// [imuOrientation] (high-rate IMU space) and [referenceOrientation] (ARCore
  /// / ARKit session space). Returns `true` if the sample was accepted.
  bool addPair({
    required int timestampNs,
    required vm.Quaternion imuOrientation,
    required vm.Quaternion referenceOrientation,
  }) {
    // Check that both spaces agree on gravity/up (`+Y`) within ~25 degrees.
    // Note: in `vector_math`, `Quaternion.rotate` mutates in-place using active
    // RH `q * v * q*`, whereas `rotated` uses the inverse.
    final imuDown = imuOrientation.inverted().rotate(vm.Vector3(0, -1, 0));
    final refDown = referenceOrientation.inverted().rotate(
      vm.Vector3(0, -1, 0),
    );
    if (imuDown.dot(refDown) < minHorizontalForward) {
      _rejected++;
      return false;
    }

    // Extract heading difference from forward (-Z) projected onto horizontal XZ.
    final imuFwd = imuOrientation.rotate(vm.Vector3(0, 0, -1));
    final refFwd = referenceOrientation.rotate(vm.Vector3(0, 0, -1));
    final imuHoriz = math.sqrt(imuFwd.x * imuFwd.x + imuFwd.z * imuFwd.z);
    final refHoriz = math.sqrt(refFwd.x * refFwd.x + refFwd.z * refFwd.z);
    if (imuHoriz < 0.25 || refHoriz < 0.25) {
      _rejected++;
      return false;
    }

    // `vector_math`'s `Quaternion.rotate(0,0,-1)` yields (+sin(yaw), 0, -cos(yaw))
    // for `Quaternion.axisAngle((0,1,0), +yaw)`.
    final imuYaw = math.atan2(imuFwd.x, -imuFwd.z);
    final refYaw = math.atan2(refFwd.x, -refFwd.z);
    final deltaYaw = _wrapAngle(refYaw - imuYaw);

    if (!_initialized) {
      if (_candidates == 0 ||
          _wrapAngle(deltaYaw - _candidateYaw).abs() <= startToleranceRadians) {
        _candidates++;
        _candidateYaw = _candidates == 1
            ? deltaYaw
            : _wrapAngle(
                _candidateYaw +
                    _wrapAngle(deltaYaw - _candidateYaw) / _candidates,
              );
        if (_candidates >= samplesToStart) {
          _initialized = true;
          _yawRadians = _candidateYaw;
          _lastTimeNs = timestampNs;
          _consecutiveOutliers = 0;
        }
      } else {
        _candidates = 1;
        _candidateYaw = deltaYaw;
      }
      _samples++;
      return true;
    }

    final error = _wrapAngle(deltaYaw - _yawRadians);
    if (error.abs() > outlierRadians) {
      _outliers++;
      _consecutiveOutliers++;
      if (_consecutiveOutliers >= outliersToRestart) {
        reset();
        _candidates = 1;
        _candidateYaw = deltaYaw;
      }
      return false;
    }

    _consecutiveOutliers = 0;
    final dt = _lastTimeNs == 0
        ? 0.033
        : ((timestampNs - _lastTimeNs) / 1e9).clamp(0.0, 1.0);
    _lastTimeNs = timestampNs;
    final alpha = 1.0 - math.exp(-dt / math.max(0.05, timeConstantSeconds));
    _yawRadians = _wrapAngle(_yawRadians + error * alpha);
    _samples++;
    return true;
  }

  static double _wrapAngle(double radians) {
    var a = radians % (2.0 * math.pi);
    if (a > math.pi) a -= 2.0 * math.pi;
    if (a < -math.pi) a += 2.0 * math.pi;
    return a;
  }
}
