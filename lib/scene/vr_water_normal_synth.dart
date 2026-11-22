import 'dart:math' as math;
import 'dart:typed_data';

/// Render-neutral deterministic generator for seamless, periodic crossing-wave
/// tangent-space normal maps and subtle caustic albedo maps.
///
/// Designed for zero-allocation GPU frame-cycling (`6`–`8` pre-baked frames of
/// `64×64` RGBA8 = ~96 KiB VRAM total) across both retained scenes and `.vrlw`
/// portable worlds.
abstract final class VrWaterNormalSynth {
  /// Default number of seamlessly looping wave phase frames.
  static const int defaultFrameCount = 6;

  /// Default square pixel dimension for each water ripple normal tile.
  static const int defaultNormalSize = 64;

  /// Generates a tileable [size]×[size] RGBA8 tangent-space normal map at
  /// angular [phase] (`0 .. 2π`) from 4 crossing periodic Gerstner-like waves.
  ///
  /// Every pixel normal is normalized with `+Z` pointing upward (`B > 128`) and
  /// `A = 255`, ready for both OpenGL/Vulkan (`NormalGL`) and `flutter_scene`.
  static Uint8List generateNormalBytes({
    int size = defaultNormalSize,
    required double phase,
    double steepness = 0.55,
  }) {
    final dim = size.clamp(8, 256);
    final slope = steepness.clamp(0.1, 1.5);
    final bytes = Uint8List(dim * dim * 4);
    for (var y = 0; y < dim; y++) {
      final v = (y / dim) * math.pi * 2.0;
      for (var x = 0; x < dim; x++) {
        final u = (x / dim) * math.pi * 2.0;
        final dhdu =
            0.28 * math.cos(2.0 * u + v + phase) +
            0.20 * math.cos(u - 3.0 * v - phase) +
            0.16 * math.cos(3.0 * u + 2.0 * v + phase * 2.0) -
            0.14 * math.cos(-2.0 * u + 2.0 * v + phase);
        final dhdv =
            0.14 * math.cos(2.0 * u + v + phase) -
            0.60 * math.cos(u - 3.0 * v - phase) +
            0.11 * math.cos(3.0 * u + 2.0 * v + phase * 2.0) +
            0.14 * math.cos(-2.0 * u + 2.0 * v + phase);
        var nx = -dhdu * slope;
        var ny = -dhdv * slope;
        var nz = 1.0;
        final invLen = 1.0 / math.sqrt(nx * nx + ny * ny + nz * nz);
        nx *= invLen;
        ny *= invLen;
        nz *= invLen;
        final idx = (y * dim + x) * 4;
        bytes[idx] = ((nx * 0.5 + 0.5) * 255.0).round().clamp(0, 255);
        bytes[idx + 1] = ((ny * 0.5 + 0.5) * 255.0).round().clamp(0, 255);
        bytes[idx + 2] = ((nz * 0.5 + 0.5) * 255.0).round().clamp(0, 255);
        bytes[idx + 3] = 255;
      }
    }
    return bytes;
  }

  /// Generates a tileable [size]×[size] RGBA8 water caustic modulation map
  /// suitable as a subtle `baseColor` multiplier tinted by biome water color.
  static Uint8List generateCausticAlbedoBytes({int size = 32}) {
    final dim = size.clamp(8, 128);
    final bytes = Uint8List(dim * dim * 4);
    for (var y = 0; y < dim; y++) {
      final v = (y / dim) * math.pi * 2.0;
      for (var x = 0; x < dim; x++) {
        final u = (x / dim) * math.pi * 2.0;
        final caustic =
            0.5 + 0.25 * math.sin(u * 2.0 + v) + 0.25 * math.cos(u - v * 3.0);
        final idx = (y * dim + x) * 4;
        bytes[idx] = (175 + caustic * 45).round().clamp(0, 255);
        bytes[idx + 1] = (205 + caustic * 38).round().clamp(0, 255);
        bytes[idx + 2] = (225 + caustic * 28).round().clamp(0, 255);
        bytes[idx + 3] = 255;
      }
    }
    return bytes;
  }
}
