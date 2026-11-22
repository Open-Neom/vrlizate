import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

/// Solution produced by [VrTwoBoneIkSolver] for a 2-segment limb chain
/// (`root -> joint -> effector`, e.g. `shoulder -> elbow -> wrist` or
/// `hip -> knee -> ankle`).
class VrTwoBoneIkResult {
  const VrTwoBoneIkResult({
    required this.shoulder,
    required this.elbow,
    required this.wrist,
    required this.upperRotation,
    required this.lowerRotation,
  });

  final Vector3 shoulder;
  final Vector3 elbow;
  final Vector3 wrist;
  final Quaternion upperRotation;
  final Quaternion lowerRotation;
}

/// Analytical, zero-iteration 2-bone Inverse Kinematics solver (law of cosines
/// + pole-vector plane) for first-person VR arms, handheld tools/weapons, and
/// articulated character limbs.
///
/// Guarantees finite, non-NaN joint positions and exact segment lengths across
/// arbitrary effector targets, safely clamping reach inside
/// `[|L1 - L2| + eps, L1 + L2 - eps]`.
abstract final class VrTwoBoneIkSolver {
  /// Solves a 2-bone chain from [shoulder] to [target] with bone lengths
  /// [upperLength] (`L1`) and [lowerLength] (`L2`), bending the middle joint
  /// (`elbow`) toward [poleDirection].
  static VrTwoBoneIkResult solve({
    required Vector3 shoulder,
    required Vector3 target,
    required double upperLength,
    required double lowerLength,
    required Vector3 poleDirection,
  }) {
    final l1 = math.max(0.05, upperLength);
    final l2 = math.max(0.05, lowerLength);
    final minReach = (l1 - l2).abs() + 0.015;
    final maxReach = l1 + l2 - 0.008;

    final toTarget = target - shoulder;
    var rawDist = toTarget.length;
    final Vector3 dir;
    if (!rawDist.isFinite || rawDist < 1e-5) {
      dir = Vector3(0, -1, 0);
      rawDist = minReach;
    } else {
      dir = toTarget / rawDist;
    }

    final d = rawDist.clamp(minReach, maxReach);
    final clampedWrist = shoulder + (dir * d);

    // Orthonormal bend direction in the pole plane perpendicular to dir.
    var bend = poleDirection - (dir * poleDirection.dot(dir));
    if (bend.length2 < 1e-6 || !bend.length2.isFinite) {
      final ref = dir.y.abs() < 0.9 ? Vector3(0, -1, 0) : Vector3(1, 0, 0);
      bend = ref - (dir * ref.dot(dir));
    }
    bend.normalize();

    // Law of cosines: projection of elbow along target axis + perpendicular lift.
    final along = ((l1 * l1 + d * d - l2 * l2) / (2.0 * d)).clamp(-l1, l1);
    final perpSq = math.max(0.0, l1 * l1 - along * along);
    final perp = math.sqrt(perpSq);

    final elbow = shoulder + (dir * along) + (bend * perp);
    final upperAxis = (elbow - shoulder).normalized();
    final lowerAxis = (clampedWrist - elbow).normalized();

    return VrTwoBoneIkResult(
      shoulder: shoulder.clone(),
      elbow: elbow,
      wrist: clampedWrist,
      upperRotation: alignYToAxis(upperAxis),
      lowerRotation: alignYToAxis(lowerAxis),
    );
  }

  /// Returns a unit quaternion rotating local `+Y` `(0, 1, 0)` onto unit [axis].
  static Quaternion alignYToAxis(Vector3 axis) {
    final target = axis.length2 > 1e-8 ? axis.normalized() : Vector3(0, 1, 0);
    final dot = target.y.clamp(-1.0, 1.0);
    if (dot > 0.99995) return Quaternion.identity();
    if (dot < -0.99995) return Quaternion.axisAngle(Vector3(1, 0, 0), math.pi);
    final cross = Vector3(target.z, 0.0, -target.x);
    if (cross.length2 < 1e-10) {
      return Quaternion.axisAngle(Vector3(1, 0, 0), math.acos(dot));
    }
    cross.normalize();
    return Quaternion.axisAngle(cross, math.acos(dot));
  }
}
