import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart';
import 'package:vrlizate/vrlizate.dart';

void main() {
  group('VrTwoBoneIkSolver', () {
    test('solves exact bone lengths without NaNs across degenerate and stretched poses', () {
      final shoulder = Vector3(0.22, 1.4, 0.0);
      final pole = Vector3(0.75, -0.65, -0.2).normalized();
      for (final target in [
        Vector3(0.3, 1.38, -0.44),
        Vector3(0.22, 1.4, 0.0),
        Vector3(0.22, 1.4, -10.0),
        Vector3(-0.4, 1.8, 0.5),
      ]) {
        final result = VrTwoBoneIkSolver.solve(
          shoulder: shoulder,
          target: target,
          upperLength: 0.28,
          lowerLength: 0.27,
          poleDirection: pole,
        );
        expect(result.elbow.storage.every((v) => v.isFinite), isTrue);
        expect(result.wrist.storage.every((v) => v.isFinite), isTrue);
        expect((result.elbow - result.shoulder).length, closeTo(0.28, 1e-4));
        expect((result.wrist - result.elbow).length, closeTo(0.27, 1e-4));
      }
    });

    test('alignYToAxis rotates +Y onto arbitrary unit vectors via scene Matrix4', () {
      for (final axis in [
        Vector3(0, 1, 0),
        Vector3(0, -1, 0),
        Vector3(1, 0, 0),
        Vector3(-0.6, 0.4, -0.7).normalized(),
      ]) {
        final q = VrTwoBoneIkSolver.alignYToAxis(axis);
        final rotated = Matrix4.compose(
          Vector3.zero(),
          q,
          Vector3.all(1),
        ).transformed3(Vector3(0, 1, 0));
        expect((rotated - axis).length, lessThan(1e-4));
      }
    });
  });

  group('VrWaterNormalSynth', () {
    test('produces normalized tangent-space wave normals and caustic albedo', () {
      final normals = VrWaterNormalSynth.generateNormalBytes(
        size: 32,
        phase: math.pi * 0.5,
      );
      expect(normals.length, 32 * 32 * 4);
      for (var i = 0; i < normals.length; i += 4) {
        final nx = normals[i] / 255.0 * 2.0 - 1.0;
        final ny = normals[i + 1] / 255.0 * 2.0 - 1.0;
        final nz = normals[i + 2] / 255.0 * 2.0 - 1.0;
        expect(nz, greaterThan(0.3));
        expect(math.sqrt(nx * nx + ny * ny + nz * nz), closeTo(1.0, 0.04));
        expect(normals[i + 3], 255);
      }

      final albedo = VrWaterNormalSynth.generateCausticAlbedoBytes(size: 16);
      expect(albedo.length, 16 * 16 * 4);
      for (var i = 3; i < albedo.length; i += 4) {
        expect(albedo[i], 255);
      }
    });
  });
}
