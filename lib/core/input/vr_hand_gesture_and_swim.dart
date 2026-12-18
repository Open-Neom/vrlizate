import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

import 'vr_pinch_tap_and_type_detector.dart'
    show VrHandLandmarks21, VrPinchFinger;

/// High-level semantic hand posture / ademán classified from 21-point MediaPipe
/// landmarks on either the Visor or the paired Smartphone Joystick.
enum VrHandPosture {
  unknown(wireName: 'unknown', labelEs: 'Mano', emoji: '🖐️'),
  openPalm(wireName: 'open_palm', labelEs: 'Palma abierta', emoji: '✋'),
  fist(wireName: 'fist', labelEs: 'Puño', emoji: '✊'),
  pinch(wireName: 'pinch', labelEs: 'Pinch', emoji: '👌'),
  pointing(wireName: 'pointing', labelEs: 'Señalando', emoji: '☝️'),
  thumbsUp(wireName: 'thumbs_up', labelEs: 'Pulgar arriba', emoji: '👍'),
  peace(wireName: 'peace', labelEs: 'Paz / Dos', emoji: '✌️'),
  rockOn(wireName: 'rock_on', labelEs: 'Rock', emoji: '🤘');

  const VrHandPosture({
    required this.wireName,
    required this.labelEs,
    required this.emoji,
  });

  final String wireName;
  final String labelEs;
  final String emoji;

  static VrHandPosture tryParse(Object? raw) {
    if (raw is VrHandPosture) return raw;
    if (raw is! String) return VrHandPosture.unknown;
    final norm = raw.trim().toLowerCase();
    for (final v in values) {
      if (v.wireName == norm || v.name.toLowerCase() == norm) return v;
    }
    return VrHandPosture.unknown;
  }
}

/// Instantaneous posture / ademán and finger-extension analysis of a single
/// 21-point hand skeleton.
final class VrHandGestureSnapshot {
  const VrHandGestureSnapshot({
    required this.posture,
    required this.openness,
    required this.extendedFingerCount,
    required this.thumbExtended,
    required this.indexExtended,
    required this.middleExtended,
    required this.ringExtended,
    required this.pinkyExtended,
  });

  static const VrHandGestureSnapshot empty = VrHandGestureSnapshot(
    posture: VrHandPosture.unknown,
    openness: 0.0,
    extendedFingerCount: 0,
    thumbExtended: false,
    indexExtended: false,
    middleExtended: false,
    ringExtended: false,
    pinkyExtended: false,
  );

  final VrHandPosture posture;

  /// Normalized openness (`0.0` closed fist .. `1.0` fully spread open palm).
  final double openness;
  final int extendedFingerCount;
  final bool thumbExtended;
  final bool indexExtended;
  final bool middleExtended;
  final bool ringExtended;
  final bool pinkyExtended;

  /// Also used when thumb contact masks an extended index in the coarse pose.
  static bool fingerExtendedAt(
    List<vm.Vector3> points, int mcp, double palmScale,
  ) {
    final wrist = points[0];
    final tip2 = points[mcp + 3].distanceToSquared(wrist);
    return tip2 > points[mcp + 1].distanceToSquared(wrist) * (1.07 * 1.07) &&
        tip2 > points[mcp].distanceToSquared(wrist) * (1.24 * 1.24) &&
        tip2 >= palmScale * palmScale * (1.28 * 1.28);
  }

  /// Scale-invariant classification directly from MediaPipe 21-point landmarks.
  factory VrHandGestureSnapshot.fromLandmarks21(VrHandLandmarks21 hand) {
    final pts = hand.worldLandmarks ?? hand.landmarks;
    final scale = hand.palmScale;
    final wrist = pts[0];

    final indexExt = fingerExtendedAt(pts, 5, scale);
    final middleExt = fingerExtendedAt(pts, 9, scale);
    final ringExt = fingerExtendedAt(pts, 13, scale);
    final pinkyExt = fingerExtendedAt(pts, 17, scale);

    final thumbToPinky = (pts[4] - pts[17]).length / scale;
    final thumbToIndexMcp = (pts[4] - pts[5]).length / scale;
    final thumbToWrist = (pts[4] - wrist).length / scale;
    final thumbIpToWrist = (pts[3] - wrist).length / scale;
    final thumbExt =
        thumbToWrist > thumbIpToWrist * 1.05 &&
        thumbToPinky >= 1.12 &&
        thumbToIndexMcp >= 0.48;

    final extCount =
        (thumbExt ? 1 : 0) +
        (indexExt ? 1 : 0) +
        (middleExt ? 1 : 0) +
        (ringExt ? 1 : 0) +
        (pinkyExt ? 1 : 0);

    // Continuous openness metric across all 5 fingertips relative to palmScale.
    final tipAvgRatio =
        (((pts[4] - wrist).length +
                (pts[8] - wrist).length +
                (pts[12] - wrist).length +
                (pts[16] - wrist).length +
                (pts[20] - wrist).length) /
            (5.0 * scale));
    final openness = ((tipAvgRatio - 0.95) / 0.90).clamp(0.0, 1.0);

    final indexPinch = hand.pinchStrengthFor(VrPinchFinger.indexFinger);
    final VrHandPosture posture;
    if (!indexExt &&
        !middleExt &&
        !ringExt &&
        !pinkyExt &&
        !thumbExt &&
        openness <= 0.36) {
      posture = VrHandPosture.fist;
    } else if (indexPinch >= 0.68) {
      posture = VrHandPosture.pinch;
    } else if (indexExt && middleExt && ringExt && pinkyExt) {
      posture = VrHandPosture.openPalm;
    } else if (thumbExt && !indexExt && !middleExt && !ringExt && !pinkyExt) {
      posture = VrHandPosture.thumbsUp;
    } else if (indexExt && !middleExt && !ringExt && !pinkyExt) {
      posture = VrHandPosture.pointing;
    } else if (indexExt && middleExt && !ringExt && !pinkyExt) {
      posture = VrHandPosture.peace;
    } else if (indexExt && !middleExt && !ringExt && pinkyExt) {
      posture = VrHandPosture.rockOn;
    } else if (openness >= 0.68) {
      posture = VrHandPosture.openPalm;
    } else if (openness <= 0.24) {
      posture = VrHandPosture.fist;
    } else {
      posture = VrHandPosture.unknown;
    }

    return VrHandGestureSnapshot(
      posture: posture,
      openness: openness,
      extendedFingerCount: extCount,
      thumbExtended: thumbExt,
      indexExtended: indexExt,
      middleExtended: middleExt,
      ringExtended: ringExt,
      pinkyExtended: pinkyExt,
    );
  }
}

/// Convenience extension classifying posture & openness directly on
/// [VrHandLandmarks21].
extension VrHandLandmarks21GestureExt on VrHandLandmarks21 {
  VrHandGestureSnapshot classifyPosture() =>
      VrHandGestureSnapshot.fromLandmarks21(this);
}

/// Lifecycle phase of the two-hand depth breaststroke ("Nado Espacial 3D")
/// locomotion gesture.
enum VrSwimPhase {
  idle,
  gathered,
  reaching,
  pulling,
  gliding,
}

/// Immutable per-frame output from [VrHandSwimLocomotionDetector].
final class VrSwimLocomotionUpdate {
  const VrSwimLocomotionUpdate({
    required this.phase,
    required this.forwardThrottle,
    required this.steerX,
    required this.strokeCount,
    required this.strokeProgress,
    required this.handSpanMeters,
    required this.averageDepthMeters,
  });

  static const VrSwimLocomotionUpdate idle = VrSwimLocomotionUpdate(
    phase: VrSwimPhase.idle,
    forwardThrottle: 0.0,
    steerX: 0.0,
    strokeCount: 0,
    strokeProgress: 0.0,
    handSpanMeters: 0.0,
    averageDepthMeters: 0.0,
  );

  final VrSwimPhase phase;

  /// Smooth forward locomotion speed (`0.0` stopped .. `1.2` strong stroke).
  final double forwardThrottle;

  /// Subtle lateral steer (`-0.45..0.45`) when one arm pulls wider than the other.
  final double steerX;

  /// Total breaststroke cycles completed in this session.
  final int strokeCount;

  /// Visual progress (`0..1`) through the current stroke phase for in-view HUD.
  final double strokeProgress;

  /// Instantaneous horizontal separation between both hands (meters).
  final double handSpanMeters;

  /// Instantaneous mean forward depth of both hands from the eyes (meters).
  final double averageDepthMeters;

  bool get isMoving => forwardThrottle > 0.02;
  bool get isActive => phase != VrSwimPhase.idle || isMoving;

  String get statusLabelEs => switch (phase) {
    VrSwimPhase.idle => '',
    VrSwimPhase.gathered => '🤲 Manos juntas · Empuja al frente',
    VrSwimPhase.reaching => '➡️ En profundidad · Abre y jala para nadar',
    VrSwimPhase.pulling => '🌊 ¡Brazada! Avanzando…',
    VrSwimPhase.gliding => '🌊 Deslizando…',
  };

  @override
  bool operator ==(Object other) =>
      other is VrSwimLocomotionUpdate &&
      other.phase == phase &&
      (other.forwardThrottle - forwardThrottle).abs() < 0.015 &&
      (other.steerX - steerX).abs() < 0.015 &&
      other.strokeCount == strokeCount &&
      (other.strokeProgress - strokeProgress).abs() < 0.03;

  @override
  int get hashCode => Object.hash(
    phase,
    (forwardThrottle * 50).round(),
    (steerX * 50).round(),
    strokeCount,
    (strokeProgress * 20).round(),
  );
}

/// Detects natural **two-hand depth breaststroke ("swimming") locomotion**:
///
/// 1. **Gather (`gathered`):** Bring both hands together near the chest.
/// 2. **Reach (`reaching`):** Push both hands forward deeper into 3D depth.
/// 3. **Pull (`pulling`):** Spread both hands wide apart and sweep them back
///    toward the body like swimming in water -> propels forward smoothly!
/// 4. **Glide (`gliding`):** Smooth aquatic momentum glide between strokes so
///    continuous swimming covers long distances effortlessly without a joystick.
class VrHandSwimLocomotionDetector {
  VrHandSwimLocomotionDetector({
    this.gatherMaxSpanMeters = 0.34,
    this.gatherMaxDepthMeters = 0.58,
    this.directReachMinDepthMeters = 0.48,
    this.reachMinDepthDeltaMeters = 0.055,
    this.pullMinSpreadDeltaMeters = 0.075,
    this.pullMinRetractDeltaMeters = 0.045,
    this.glideDecayPerSecond = 1.60,
    this.maxStalePhaseSeconds = 1.45,
  });

  final double gatherMaxSpanMeters;
  final double gatherMaxDepthMeters;
  final double directReachMinDepthMeters;
  final double reachMinDepthDeltaMeters;
  final double pullMinSpreadDeltaMeters;
  final double pullMinRetractDeltaMeters;
  final double glideDecayPerSecond;
  final double maxStalePhaseSeconds;

  VrSwimPhase _phase = VrSwimPhase.idle;
  double _lastTime = -1.0;
  double _phaseEnteredAt = 0.0;
  double _gatherDepth = 0.0;
  double _peakReachDepth = 0.0;
  double _reachSpan = 0.0;
  double _prevSpan = 0.0;
  double _prevDepth = 0.0;
  bool _hasPrev = false;
  double _pullQuietSeconds = 0.0;

  double _forwardThrottle = 0.0;
  double _steerX = 0.0;
  int _strokeCount = 0;

  VrSwimPhase get phase => _phase;
  int get strokeCount => _strokeCount;

  void reset() {
    _phase = VrSwimPhase.idle;
    _lastTime = -1.0;
    _phaseEnteredAt = 0.0;
    _gatherDepth = 0.0;
    _peakReachDepth = 0.0;
    _reachSpan = 0.0;
    _prevSpan = 0.0;
    _prevDepth = 0.0;
    _hasPrev = false;
    _pullQuietSeconds = 0.0;
    _forwardThrottle = 0.0;
    _steerX = 0.0;
  }

  /// Evaluates the next frame of two-hand head-relative 3D positions (`+X` right,
  /// `+Y` up, `-Z` forward in meters).
  VrSwimLocomotionUpdate update({
    required vm.Vector3? leftHeadRel,
    required vm.Vector3? rightHeadRel,
    required double timeSeconds,
    double leftPinch = 0.0,
    double rightPinch = 0.0,
    bool suppressed = false,
  }) {
    if (!timeSeconds.isFinite) return VrSwimLocomotionUpdate.idle;
    final dt = _lastTime < 0.0
        ? (1.0 / 60.0)
        : (timeSeconds - _lastTime).clamp(0.0, 0.20);
    _lastTime = timeSeconds;

    final handsUnavailable =
        suppressed ||
        leftHeadRel == null ||
        rightHeadRel == null ||
        leftPinch >= 0.72 ||
        rightPinch >= 0.72;

    if (handsUnavailable) {
      _hasPrev = false;
      _pullQuietSeconds = 0.0;
      _forwardThrottle *= math.exp(-2.6 * dt);
      _steerX *= math.exp(-3.5 * dt);
      if (_forwardThrottle < 0.02) {
        _forwardThrottle = 0.0;
        _steerX = 0.0;
        _phase = VrSwimPhase.idle;
      } else {
        _phase = VrSwimPhase.gliding;
      }
      return VrSwimLocomotionUpdate(
        phase: _phase,
        forwardThrottle: _forwardThrottle,
        steerX: _steerX,
        strokeCount: _strokeCount,
        strokeProgress: (_forwardThrottle / 1.0).clamp(0.0, 1.0),
        handSpanMeters: 0.0,
        averageDepthMeters: 0.0,
      );
    }

    final leftDepth = (-leftHeadRel.z).clamp(0.18, 1.50);
    final rightDepth = (-rightHeadRel.z).clamp(0.18, 1.50);
    final avgDepth = (leftDepth + rightDepth) * 0.5;
    final span = (rightHeadRel.x - leftHeadRel.x).abs();
    final midX = (leftHeadRel.x + rightHeadRel.x) * 0.5;

    // Reject sudden single-frame tracking teleports (> 0.55 m jump).
    if (_hasPrev &&
        ((span - _prevSpan).abs() > 0.55 ||
            (avgDepth - _prevDepth).abs() > 0.55)) {
      _prevSpan = span;
      _prevDepth = avgDepth;
      return _buildUpdate(span, avgDepth);
    }

    final dSpan = _hasPrev ? (span - _prevSpan) : 0.0;
    final dDepth = _hasPrev ? (avgDepth - _prevDepth) : 0.0;
    _prevSpan = span;
    _prevDepth = avgDepth;
    _hasPrev = true;

    // Decay gliding momentum continuously when not actively pulling water.
    if (_phase != VrSwimPhase.pulling) {
      _forwardThrottle *= math.exp(-glideDecayPerSecond * dt);
      _steerX *= math.exp(-3.0 * dt);
      if (_forwardThrottle < 0.02) {
        _forwardThrottle = 0.0;
        _steerX = 0.0;
      }
    }

    final phaseAge = timeSeconds - _phaseEnteredAt;

    switch (_phase) {
      case VrSwimPhase.idle:
      case VrSwimPhase.gliding:
        if (span <= gatherMaxSpanMeters && avgDepth <= gatherMaxDepthMeters) {
          _phase = VrSwimPhase.gathered;
          _phaseEnteredAt = timeSeconds;
          _gatherDepth = avgDepth;
          _peakReachDepth = avgDepth;
          _reachSpan = span;
        } else if (span <= gatherMaxSpanMeters &&
            avgDepth >= directReachMinDepthMeters) {
          // Forgiving fast-start if user already brings hands together deep in front.
          _phase = VrSwimPhase.reaching;
          _phaseEnteredAt = timeSeconds;
          _gatherDepth = math.max(0.26, avgDepth - reachMinDepthDeltaMeters);
          _peakReachDepth = avgDepth;
          _reachSpan = span;
        } else if (_forwardThrottle <= 0.02) {
          _phase = VrSwimPhase.idle;
        }
      case VrSwimPhase.gathered:
        if (span > gatherMaxSpanMeters + 0.14 ||
            phaseAge > maxStalePhaseSeconds) {
          _phase = _forwardThrottle > 0.02
              ? VrSwimPhase.gliding
              : VrSwimPhase.idle;
          break;
        }
        if (avgDepth < _gatherDepth) {
          _gatherDepth = avgDepth;
        }
        if (avgDepth >= _gatherDepth + reachMinDepthDeltaMeters) {
          _phase = VrSwimPhase.reaching;
          _phaseEnteredAt = timeSeconds;
          _peakReachDepth = avgDepth;
          _reachSpan = span;
        }
      case VrSwimPhase.reaching:
        if (phaseAge > maxStalePhaseSeconds) {
          _phase = _forwardThrottle > 0.02
              ? VrSwimPhase.gliding
              : VrSwimPhase.idle;
          break;
        }
        if (avgDepth > _peakReachDepth && span <= _reachSpan + 0.08) {
          _peakReachDepth = avgDepth;
          _reachSpan = math.min(_reachSpan, span);
        }
        final spreadDelta = span - _reachSpan;
        final retractDelta = _peakReachDepth - avgDepth;
        if (spreadDelta >= pullMinSpreadDeltaMeters &&
            retractDelta >= pullMinRetractDeltaMeters) {
          _phase = VrSwimPhase.pulling;
          _phaseEnteredAt = timeSeconds;
          _pullQuietSeconds = 0.0;
          _strokeCount++;
          final initialBoost =
              (spreadDelta * 1.9 + retractDelta * 2.4).clamp(0.42, 1.05);
          _forwardThrottle = math.max(_forwardThrottle, initialBoost);
          _steerX = (midX * 0.65).clamp(-0.42, 0.42);
        }
      case VrSwimPhase.pulling:
        final activeSpread = math.max(0.0, dSpan);
        final activeRetract = math.max(0.0, -dDepth);
        final strokeDelta = activeSpread + activeRetract;
        if (strokeDelta >= 0.004) {
          _pullQuietSeconds = 0.0;
          final thrust = (activeSpread * 3.2 + activeRetract * 3.8);
          _forwardThrottle = (_forwardThrottle + thrust).clamp(0.38, 1.20);
          _steerX = (_steerX * 0.72 + (midX * 0.65) * 0.28).clamp(-0.45, 0.45);
        } else {
          _pullQuietSeconds += dt;
          _forwardThrottle *= math.exp(-0.9 * dt);
        }
        // Finish pull stroke when hands stop sweeping or start gathering again.
        if (_pullQuietSeconds >= 0.16 ||
            phaseAge >= 1.10 ||
            (span <= gatherMaxSpanMeters && dSpan < -0.004)) {
          _phase = _forwardThrottle > 0.02
              ? VrSwimPhase.gliding
              : VrSwimPhase.idle;
          _phaseEnteredAt = timeSeconds;
        }
    }

    return _buildUpdate(span, avgDepth);
  }

  VrSwimLocomotionUpdate _buildUpdate(double span, double avgDepth) {
    final progress = switch (_phase) {
      VrSwimPhase.idle => 0.0,
      VrSwimPhase.gathered => 0.28,
      VrSwimPhase.reaching =>
        (0.35 +
                ((avgDepth - _gatherDepth) /
                        math.max(0.08, reachMinDepthDeltaMeters * 2.0))
                    .clamp(0.0, 0.30))
            .clamp(0.35, 0.65),
      VrSwimPhase.pulling =>
        (0.68 + ((span - _reachSpan) / 0.36).clamp(0.0, 0.32)).clamp(0.68, 1.0),
      VrSwimPhase.gliding => (_forwardThrottle / 1.0).clamp(0.0, 1.0),
    };
    return VrSwimLocomotionUpdate(
      phase: _phase,
      forwardThrottle: _forwardThrottle,
      steerX: _steerX,
      strokeCount: _strokeCount,
      strokeProgress: progress,
      handSpanMeters: span,
      averageDepthMeters: avgDepth,
    );
  }
}
