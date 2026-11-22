import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;

class _PositionEntry {
  _PositionEntry({
    required this.timeNs,
    required this.acceleration,
    required this.position,
    required this.velocity,
    required this.bias,
    required this.p00,
    required this.p01,
    required this.p02,
    required this.p11,
    required this.p12,
    required this.p22,
  });

  final int timeNs;
  final vm.Vector3 acceleration;
  vm.Vector3 position;
  vm.Vector3 velocity;
  vm.Vector3 bias;
  // Symmetric 3x3 covariance matrix over (position, velocity, bias).
  double p00, p01, p02, p11, p12, p22;
}

/// 3-axis Kalman position filter with **rewind & replay** for fusing high-rate
/// IMU linear acceleration (`~200–400 Hz`) with delayed 6DoF visual-inertial
/// SLAM fixes (`~30 Hz`, `45–100 ms` late, e.g. ARCore / ARKit).
///
/// When a delayed camera fix arrives with its capture timestamp, the filter
/// rewinds to the saved state nearest that capture time, applies a gated Kalman
/// measurement update (rejecting ARCore slides/teleports), and replays every
/// buffered IMU acceleration sample forward to the present.
class VrPositionFilter {
  VrPositionFilter({
    this.accelerationNoise = 0.35,
    this.biasDrift = 0.04,
    this.positionNoise = 0.015,
    this.minGateMeters = 0.08,
    this.gateSigmas = 5.0,
    this.maxBiasMetersPerSec2 = 0.5,
    this.historyNs = 500000000,
    this.maxExtrapolationSeconds = 0.10,
  });

  final double accelerationNoise;
  final double biasDrift;
  final double positionNoise;
  final double minGateMeters;
  final double gateSigmas;
  final double maxBiasMetersPerSec2;
  final int historyNs;
  final double maxExtrapolationSeconds;

  final List<_PositionEntry> _history = <_PositionEntry>[];
  final List<(int, vm.Vector3)> _pending = <(int, vm.Vector3)>[];
  int _lastFixNs = 0;
  int _acceptedFixes = 0;
  int _rejectedFixes = 0;

  bool get isInitialized => _history.isNotEmpty;
  int get lastFixNs => _lastFixNs;
  int get acceptedFixes => _acceptedFixes;
  int get rejectedFixes => _rejectedFixes;

  vm.Vector3 get latestPosition =>
      _history.isEmpty ? vm.Vector3.zero() : _history.last.position.clone();

  vm.Vector3 get latestVelocity =>
      _history.isEmpty ? vm.Vector3.zero() : _history.last.velocity.clone();

  vm.Vector3 get latestBias =>
      _history.isEmpty ? vm.Vector3.zero() : _history.last.bias.clone();

  double get speedMetersPerSecond =>
      _history.isEmpty ? 0.0 : _history.last.velocity.length;

  void reset() {
    _history.clear();
    _pending.clear();
    _lastFixNs = 0;
  }

  /// Restarts the filter cleanly at [position] with zero velocity, optionally
  /// retaining a small trusted accelerometer bias (`|bias| < trustedBias`).
  void reanchor(
    vm.Vector3 position,
    int timestampNs, {
    double trustedBiasLimit = 0.3,
  }) {
    final prevBias = _history.isEmpty ? vm.Vector3.zero() : _history.last.bias;
    final keepBias = prevBias.length < trustedBiasLimit
        ? prevBias.clone()
        : vm.Vector3.zero();
    _history
      ..clear()
      ..add(
        _PositionEntry(
          timeNs: timestampNs,
          acceleration: vm.Vector3.zero(),
          position: position.clone(),
          velocity: vm.Vector3.zero(),
          bias: keepBias,
          p00: positionNoise * positionNoise,
          p01: 0,
          p02: 0,
          p11: 0.25,
          p12: 0,
          p22: 0.09,
        ),
      );
    _pending.clear();
    _lastFixNs = timestampNs;
  }

  /// Buffers a world-space linear acceleration sample (gravity removed) in
  /// `m/s²` stamped with hardware monotonic [timestampNs].
  void addAcceleration(int timestampNs, vm.Vector3 worldLinearAcceleration) {
    if (!worldLinearAcceleration.x.isFinite ||
        !worldLinearAcceleration.y.isFinite ||
        !worldLinearAcceleration.z.isFinite) {
      return;
    }
    if (_history.isEmpty) {
      if (_pending.isEmpty || timestampNs > _pending.last.$1) {
        _pending.add((timestampNs, worldLinearAcceleration.clone()));
        while (_pending.length > 256) {
          _pending.removeAt(0);
        }
      }
      return;
    }
    final prev = _history.last;
    if (timestampNs <= prev.timeNs) return;
    final next = _propagate(prev, timestampNs, worldLinearAcceleration);
    _history.add(next);
    _pruneHistory();
  }

  /// Applies a delayed 6DoF camera position fix stamped at its capture time
  /// [captureTimestampNs]. Returns `true` if accepted or `false` if rejected
  /// by the outlier innovation gate.
  bool addFix(int captureTimestampNs, vm.Vector3 measuredPosition) {
    if (!measuredPosition.x.isFinite ||
        !measuredPosition.y.isFinite ||
        !measuredPosition.z.isFinite) {
      return false;
    }
    if (_history.isEmpty) {
      reanchor(measuredPosition, captureTimestampNs);
      for (final (tNs, acc) in _pending) {
        if (tNs > captureTimestampNs) {
          _history.add(_propagate(_history.last, tNs, acc));
        }
      }
      _pending.clear();
      _acceptedFixes++;
      return true;
    }

    if (captureTimestampNs < _history.first.timeNs) {
      return false;
    }

    // Find insertion index where history[idx].timeNs <= captureTimestampNs.
    var idx = _history.length - 1;
    while (idx > 0 && _history[idx].timeNs > captureTimestampNs) {
      idx--;
    }

    final anchor = _history[idx];
    final stateAtFix = captureTimestampNs == anchor.timeNs
        ? anchor
        : _propagate(anchor, captureTimestampNs, anchor.acceleration);

    final innovation = measuredPosition - stateAtFix.position;
    final r = positionNoise * positionNoise;
    final s = stateAtFix.p00 + r;
    final gate = math.max(minGateMeters, gateSigmas * math.sqrt(math.max(s, 1e-9)));

    if (innovation.length > gate) {
      _rejectedFixes++;
      return false;
    }

    // Kalman gain K = P * H^T * S^-1, with H = [1, 0, 0].
    final invS = 1.0 / s;
    final k0 = stateAtFix.p00 * invS;
    final k1 = stateAtFix.p01 * invS;
    final k2 = stateAtFix.p02 * invS;

    stateAtFix.position.addScaled(innovation, k0);
    stateAtFix.velocity.addScaled(innovation, k1);
    stateAtFix.bias.addScaled(innovation, k2);
    _clampBias(stateAtFix.bias);

    final oldP00 = stateAtFix.p00;
    final oldP01 = stateAtFix.p01;
    final oldP02 = stateAtFix.p02;
    stateAtFix.p00 = math.max(1e-9, oldP00 - k0 * oldP00);
    stateAtFix.p01 = oldP01 - k0 * oldP01;
    stateAtFix.p02 = oldP02 - k0 * oldP02;
    stateAtFix.p11 = math.max(1e-9, stateAtFix.p11 - k1 * oldP01);
    stateAtFix.p12 = stateAtFix.p12 - k1 * oldP02;
    stateAtFix.p22 = math.max(1e-9, stateAtFix.p22 - k2 * oldP02);

    var replayStart = idx + 1;
    if (captureTimestampNs != anchor.timeNs) {
      _history.insert(idx + 1, stateAtFix);
      replayStart = idx + 2;
    }

    // Replay all buffered accelerations after the rewound fix time.
    for (var i = replayStart; i < _history.length; i++) {
      final prev = _history[i - 1];
      final cur = _history[i];
      _history[i] = _propagate(prev, cur.timeNs, cur.acceleration);
    }

    _lastFixNs = captureTimestampNs;
    _acceptedFixes++;
    _pruneHistory();
    return true;
  }

  /// Predicts position at [targetTimestampNs] (e.g. display vsync), clamping
  /// extrapolation to [maxExtrapolationSeconds] so lost tracking never flies
  /// off to infinity.
  vm.Vector3 predict(int targetTimestampNs) {
    if (_history.isEmpty) return vm.Vector3.zero();
    final last = _history.last;
    final dt = ((targetTimestampNs - last.timeNs) / 1e9).clamp(
      0.0,
      maxExtrapolationSeconds,
    );
    if (dt <= 0.0) return last.position.clone();
    final a = last.acceleration - last.bias;
    return last.position +
        last.velocity * dt +
        a * (0.5 * dt * dt);
  }

  _PositionEntry _propagate(
    _PositionEntry prev,
    int nextTimeNs,
    vm.Vector3 nextAcceleration,
  ) {
    final dt = ((nextTimeNs - prev.timeNs) / 1e9).clamp(0.0, 0.25);
    final a = prev.acceleration - prev.bias;
    final halfDt2 = 0.5 * dt * dt;
    final pos = prev.position + prev.velocity * dt + a * halfDt2;
    final vel = prev.velocity + a * dt;
    final bias = prev.bias.clone();

    // State transition F = [[1, dt, -0.5*dt^2], [0, 1, -dt], [0, 0, 1]]
    final f01 = dt;
    final f02 = -halfDt2;
    final f12 = -dt;

    // FP = F * P
    final fp00 = prev.p00 + f01 * prev.p01 + f02 * prev.p02;
    final fp01 = prev.p01 + f01 * prev.p11 + f02 * prev.p12;
    final fp02 = prev.p02 + f01 * prev.p12 + f02 * prev.p22;

    final fp11 = prev.p11 + f12 * prev.p12;
    final fp12 = prev.p12 + f12 * prev.p22;

    final fp22 = prev.p22;

    final accVar = accelerationNoise * accelerationNoise;
    final biasVarDt = biasDrift * biasDrift * dt;
    final q00 = accVar * 0.25 * dt * dt * dt * dt;
    final q01 = accVar * 0.5 * dt * dt * dt;
    final q11 = accVar * dt * dt;

    final p00 = fp00 + fp01 * f01 + fp02 * f02 + q00;
    final p01 = fp01 + fp02 * f12 + q01;
    final p02 = fp02;
    final p11 = fp11 + fp12 * f12 + q11;
    final p12 = fp12;
    final p22 = fp22 + biasVarDt;

    return _PositionEntry(
      timeNs: nextTimeNs,
      acceleration: nextAcceleration.clone(),
      position: pos,
      velocity: vel,
      bias: bias,
      p00: p00,
      p01: p01,
      p02: p02,
      p11: p11,
      p12: p12,
      p22: p22,
    );
  }

  void _clampBias(vm.Vector3 bias) {
    final mag = bias.length;
    if (mag > maxBiasMetersPerSec2 && mag > 1e-6) {
      bias.scale(maxBiasMetersPerSec2 / mag);
    }
  }

  void _pruneHistory() {
    if (_history.length < 384) return;
    final cutoff = _history.last.timeNs - historyNs;
    var removeCount = 0;
    while (removeCount < _history.length - 4 &&
        _history[removeCount].timeNs < cutoff) {
      removeCount++;
    }
    if (removeCount > 0) {
      _history.removeRange(0, removeCount);
    }
  }
}
