/// Normalized thermal tier mapped from Android `PowerManager.currentThermalStatus`
/// (`0..6`) and iOS `ProcessInfo.thermalState` (`0..3`).
enum VrThermalLevel { nominal, light, moderate, severe, critical }

/// Proactive runtime quality & sensing policy produced by [VrDeviceThermalGovernor]
/// to prevent OS hard-throttling (`120 Hz -> 30 Hz` sudden drops).
final class VrThermalPolicy {
  const VrThermalPolicy({
    required this.level,
    required this.recommendedRenderScale,
    required this.recommendedMaxFps,
    required this.recommendedVisionIntervalMs,
    required this.allowPlaneScanning,
    required this.allowLocalHandInference,
    required this.recommendThreeDofRelief,
    required this.statusLabel,
  });

  final VrThermalLevel level;
  final double recommendedRenderScale;
  final int recommendedMaxFps;
  final int recommendedVisionIntervalMs;
  final bool allowPlaneScanning;
  final bool allowLocalHandInference;
  final bool recommendThreeDofRelief;
  final String statusLabel;
}

/// Proactive multi-tier mobile VR Device Thermal Governor with anti-oscillation
/// cooldown hysteresis.
///
/// Steps down vision inference cadence, plane scanning, render scale (SGSR 1),
/// and recommends lightweight 3DoF mode during cinema/360° playback *before*
/// Android/iOS thermal daemons abruptly cut display refresh to 30 fps.
class VrDeviceThermalGovernor {
  VrDeviceThermalGovernor({
    this.enabled = true,
    this.cooldownHoldMs = 12000,
  });

  bool enabled;
  final int cooldownHoldMs;

  VrThermalLevel _effectiveLevel = VrThermalLevel.nominal;
  VrThermalLevel _rawLevel = VrThermalLevel.nominal;
  int _lastEscalationMs = 0;

  VrThermalLevel get effectiveLevel =>
      enabled ? _effectiveLevel : VrThermalLevel.nominal;
  VrThermalLevel get rawLevel => _rawLevel;

  VrThermalPolicy get activePolicy => policyForLevel(effectiveLevel);

  /// Maps Android `PowerManager.THERMAL_STATUS_*` (`0=NONE, 1=LIGHT, 2=MODERATE,
  /// 3=SEVERE, 4+=CRITICAL/EMERGENCY/SHUTDOWN`) into [VrThermalLevel].
  static VrThermalLevel fromAndroidThermalStatus(int? status) {
    if (status == null || status <= 0) return VrThermalLevel.nominal;
    if (status == 1) return VrThermalLevel.light;
    if (status == 2) return VrThermalLevel.moderate;
    if (status == 3) return VrThermalLevel.severe;
    return VrThermalLevel.critical;
  }

  /// Maps iOS `ProcessInfo.ThermalState` (`0=nominal, 1=fair, 2=serious, 3=critical`).
  static VrThermalLevel fromIosThermalState(int? state) {
    if (state == null || state <= 0) return VrThermalLevel.nominal;
    if (state == 1) return VrThermalLevel.light;
    if (state == 2) return VrThermalLevel.moderate;
    return VrThermalLevel.critical;
  }

  /// Updates thermal state with immediate upward escalation and [cooldownHoldMs]
  /// hysteresis before relaxing back down. Returns `true` when [effectiveLevel]
  /// changed.
  bool update({
    required VrThermalLevel measuredLevel,
    required int nowMs,
  }) {
    _rawLevel = measuredLevel;
    final previous = _effectiveLevel;
    if (measuredLevel.index >= _effectiveLevel.index) {
      _effectiveLevel = measuredLevel;
      if (measuredLevel.index > VrThermalLevel.nominal.index) {
        _lastEscalationMs = nowMs;
      }
    } else if (nowMs - _lastEscalationMs >= cooldownHoldMs) {
      _effectiveLevel = VrThermalLevel.values[_effectiveLevel.index - 1];
      _lastEscalationMs = nowMs;
    }
    return _effectiveLevel != previous;
  }

  static VrThermalPolicy policyForLevel(VrThermalLevel level) {
    return switch (level) {
      VrThermalLevel.nominal => const VrThermalPolicy(
        level: VrThermalLevel.nominal,
        recommendedRenderScale: 1.0,
        recommendedMaxFps: 120,
        recommendedVisionIntervalMs: 66,
        allowPlaneScanning: true,
        allowLocalHandInference: true,
        recommendThreeDofRelief: false,
        statusLabel: 'Óptimo · 100% · 6DoF + Manos',
      ),
      VrThermalLevel.light => const VrThermalPolicy(
        level: VrThermalLevel.light,
        recommendedRenderScale: 0.92,
        recommendedMaxFps: 90,
        recommendedVisionIntervalMs: 100,
        allowPlaneScanning: false,
        allowLocalHandInference: true,
        recommendThreeDofRelief: false,
        statusLabel: 'Tibio · SGSR 92% · 10 Hz visión',
      ),
      VrThermalLevel.moderate => const VrThermalPolicy(
        level: VrThermalLevel.moderate,
        recommendedRenderScale: 0.80,
        recommendedMaxFps: 60,
        recommendedVisionIntervalMs: 165,
        allowPlaneScanning: false,
        allowLocalHandInference: true,
        recommendThreeDofRelief: false,
        statusLabel: 'Moderado · 60 Hz estables · SGSR 80%',
      ),
      VrThermalLevel.severe => const VrThermalPolicy(
        level: VrThermalLevel.severe,
        recommendedRenderScale: 0.68,
        recommendedMaxFps: 60,
        recommendedVisionIntervalMs: 0,
        allowPlaneScanning: false,
        allowLocalHandInference: false,
        recommendThreeDofRelief: true,
        statusLabel: 'Caliente · Pausa ML · Alivio 3DoF',
      ),
      VrThermalLevel.critical => const VrThermalPolicy(
        level: VrThermalLevel.critical,
        recommendedRenderScale: 0.60,
        recommendedMaxFps: 60,
        recommendedVisionIntervalMs: 0,
        allowPlaneScanning: false,
        allowLocalHandInference: false,
        recommendThreeDofRelief: true,
        statusLabel: 'Crítico · Solo 3DoF ligero para enfriar',
      ),
    };
  }
}
