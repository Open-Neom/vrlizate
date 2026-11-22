import 'package:vector_math/vector_math.dart' as vm;

/// A timestamped pointing ray or normalized viewport aim coordinate stored in
/// [VrAimHistory] for pre-pinch aim rewind.
final class VrAimRaySample {
  const VrAimRaySample({
    required this.timeSeconds,
    required this.origin,
    required this.direction,
    this.normalizedX = 0.0,
    this.normalizedY = 0.0,
  });

  final double timeSeconds;
  final vm.Vector3 origin;
  final vm.Vector3 direction;
  final double normalizedX;
  final double normalizedY;
}

/// Sliding history of recent pointing rays so a thumb+index pinch clicks where
/// the user was aiming **just before** closing their fingers.
///
/// Empirically, pinching fingers together pulls the hand ray off-target by a
/// median `5.6°` on mobile cameras; rewinding `~100 ms` restores crisp small-
/// target selection in both virtual worlds and passthrough menus.
class VrAimHistory {
  VrAimHistory({this.keepSeconds = 0.25});

  final double keepSeconds;
  final List<VrAimRaySample> _samples = <VrAimRaySample>[];

  int get count => _samples.length;

  void add(VrAimRaySample sample) {
    _samples.add(sample);
    while (_samples.isNotEmpty &&
        sample.timeSeconds - _samples.first.timeSeconds > keepSeconds) {
      _samples.removeAt(0);
    }
  }

  void clear() => _samples.clear();

  /// Returns the newest sample recorded at or before [targetTimeSeconds], or
  /// the oldest retained sample if all samples are newer (`null` when empty).
  VrAimRaySample? sampleAt(double targetTimeSeconds) {
    if (_samples.isEmpty) return null;
    for (var i = _samples.length - 1; i >= 0; i--) {
      if (_samples[i].timeSeconds <= targetTimeSeconds) {
        return _samples[i];
      }
    }
    return _samples.first;
  }
}

/// Hysteresis Schmitt-trigger pinch detector preventing rapid on/off chatter
/// near the thumb-index contact threshold.
class VrHysteresisPinchDetector {
  VrHysteresisPinchDetector({
    this.closeDistanceMeters = 0.025,
    this.openDistanceMeters = 0.045,
    this.closeStrength = 0.78,
    this.openStrength = 0.48,
  });

  final double closeDistanceMeters;
  final double openDistanceMeters;
  final double closeStrength;
  final double openStrength;

  bool _isPinched = false;
  bool get isPinched => _isPinched;

  /// Updates state from metric thumb-index fingertip distance (meters).
  bool updateDistanceMeters(double tipDistanceMeters) {
    if (!tipDistanceMeters.isFinite || tipDistanceMeters < 0) return _isPinched;
    if (_isPinched
        ? tipDistanceMeters > openDistanceMeters
        : tipDistanceMeters < closeDistanceMeters) {
      _isPinched = !_isPinched;
    }
    return _isPinched;
  }

  /// Updates state from normalized pinch strength (`0.0` open .. `1.0` closed).
  bool updateStrength(double pinchStrength) {
    if (!pinchStrength.isFinite) return _isPinched;
    if (_isPinched
        ? pinchStrength < openStrength
        : pinchStrength >= closeStrength) {
      _isPinched = !_isPinched;
    }
    return _isPinched;
  }

  void reset() => _isPinched = false;
}
