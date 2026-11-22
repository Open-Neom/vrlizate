import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';

void main() {
  group('VrPositionFilter (Kalman rewind & replay)', () {
    test('rewinds late 6DoF SLAM fix and replays buffered accelerations cleanly', () {
      final filter = VrPositionFilter();
      // Initial SLAM fix at t = 0 ms, origin.
      expect(filter.addFix(0, vm.Vector3.zero()), isTrue);

      // Feed 200 Hz constant +1.0 m/s² acceleration along +X for 100 ms.
      for (var ms = 5; ms <= 100; ms += 5) {
        filter.addAcceleration(ms * 1000000, vm.Vector3(1.0, 0, 0));
      }
      // At t = 100 ms, kinematic x = 0.5 * 1 * 0.1^2 = 0.005 m.
      final beforeFix = filter.latestPosition;
      expect(beforeFix.x, closeTo(0.005, 0.002));

      // Late ARCore fix arrives for t = 40 ms measuring true x = 0.025 m.
      expect(filter.addFix(40 * 1000000, vm.Vector3(0.025, 0, 0)), isTrue);
      expect(filter.acceptedFixes, 2);
      expect(filter.latestPosition.x, greaterThan(0.015));
    });

    test('rejects sudden ARCore teleport jump beyond innovation gate', () {
      final filter = VrPositionFilter();
      expect(filter.addFix(0, vm.Vector3.zero()), isTrue);
      filter.addAcceleration(10 * 1000000, vm.Vector3.zero());
      // Sudden 1.5 m jump while stationary -> rejected.
      expect(filter.addFix(10 * 1000000, vm.Vector3(1.5, 0, 0)), isFalse);
      expect(filter.rejectedFixes, 1);
      expect(filter.latestPosition.length, lessThan(0.05));
    });
  });

  group('VrYawAligner', () {
    test('locks heading offset between 400 Hz IMU and ARCore space and rejects spikes', () {
      final aligner = VrYawAligner(timeConstantSeconds: 1.0);
      const offsetRad = 0.45;
      final imuRot = vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), 0.2);
      final refRot = vm.Quaternion.axisAngle(
        vm.Vector3(0, 1, 0),
        0.2 + offsetRad,
      );

      for (var i = 0; i < 4; i++) {
        expect(
          aligner.addPair(
            timestampNs: (i + 1) * 33000000,
            imuOrientation: imuRot,
            referenceOrientation: refRot,
          ),
          isTrue,
        );
      }
      expect(aligner.isInitialized, isTrue);
      expect(aligner.yawRadians, closeTo(offsetRad, 0.02));

      // Single 90-degree relocalization outlier is ignored.
      final badRef = vm.Quaternion.axisAngle(
        vm.Vector3(0, 1, 0),
        0.2 + offsetRad + math.pi / 2,
      );
      expect(
        aligner.addPair(
          timestampNs: 200 * 1000000,
          imuOrientation: imuRot,
          referenceOrientation: badRef,
        ),
        isFalse,
      );
      expect(aligner.yawRadians, closeTo(offsetRad, 0.02));
    });
  });

  group('VrHeadPoseFusion (decoupled 400 Hz rotation + no-jump 6DoF)', () {
    test('re-anchors cleanly without jumping when ARCore relocalizes or times out', () {
      final fusion = VrHeadPoseFusion(cameraToEyesOffset: vm.Vector3.zero());
      final id = vm.Quaternion.identity();
      fusion.addImuSample(
        timestampNs: 0,
        imuOrientation: id,
        worldLinearAcceleration: vm.Vector3.zero(),
      );
      fusion.addSlamPose(
        captureTimestampNs: 0,
        cameraPosition: vm.Vector3(0, 1.6, 0),
        cameraOrientation: id,
      );
      final initial = fusion.sample(16 * 1000000);
      expect(initial.isSixDofActive, isTrue);

      // Simulate tracking dropout > 300 ms followed by ARCore jumping +4 m on X.
      fusion.addImuSample(
        timestampNs: 500 * 1000000,
        imuOrientation: id,
        worldLinearAcceleration: vm.Vector3.zero(),
      );
      fusion.addSlamPose(
        captureTimestampNs: 500 * 1000000,
        cameraPosition: vm.Vector3(4.0, 1.6, 0),
        cameraOrientation: id,
      );
      final afterReanchor = fusion.sample(516 * 1000000);
      expect(afterReanchor.reanchorCount, 1);
      // Eye position must stay smoothly anchored near original origin (no teleport).
      expect((afterReanchor.position - initial.position).length, lessThan(0.05));
    });

    test('smoothly eases newly detected real floor height without vertical snap', () {
      final fusion = VrHeadPoseFusion(cameraToEyesOffset: vm.Vector3.zero());
      fusion.setDetectedFloorY(-0.50);
      final step1 = fusion.sample(16 * 1000000, dtSeconds: 0.1);
      // Max step is 0.5 m/s * 0.1 s = 0.05 m (not an instant +0.50 m jump).
      expect(step1.position.y, closeTo(0.05, 0.005));
    });
  });

  group('VrAimHistory & VrHysteresisPinchDetector', () {
    test('rewinds aim ray 100 ms before pinch closure to cancel 5.6 deg finger pull', () {
      final history = VrAimHistory(keepSeconds: 0.25);
      history.add(
        VrAimRaySample(
          timeSeconds: 1.00,
          origin: vm.Vector3.zero(),
          direction: vm.Vector3(0, 0, -1),
          normalizedX: 0.10,
          normalizedY: 0.20,
        ),
      );
      history.add(
        VrAimRaySample(
          timeSeconds: 1.10,
          origin: vm.Vector3.zero(),
          direction: vm.Vector3(0.15, -0.10, -1).normalized(),
          normalizedX: 0.24,
          normalizedY: 0.08,
        ),
      );
      final rewound = history.sampleAt(1.10 - 0.10);
      expect(rewound, isNotNull);
      expect(rewound!.normalizedX, closeTo(0.10, 1e-6));
      expect(rewound.normalizedY, closeTo(0.20, 1e-6));
    });

    test('hysteresis prevents pinch flicker between close (2.5 cm) and open (4.5 cm)', () {
      final detector = VrHysteresisPinchDetector();
      expect(detector.updateDistanceMeters(0.030), isFalse);
      expect(detector.updateDistanceMeters(0.020), isTrue);
      // Still pinched inside hysteresis band [0.025, 0.045].
      expect(detector.updateDistanceMeters(0.038), isTrue);
      // Releases above 0.045 m.
      expect(detector.updateDistanceMeters(0.050), isFalse);
    });
  });

  group('VrDeviceThermalGovernor', () {
    test('escalates immediately and relaxes gradually with cooldown hysteresis', () {
      final gov = VrDeviceThermalGovernor(cooldownHoldMs: 10000);
      expect(gov.activePolicy.recommendedMaxFps, 120);
      expect(gov.activePolicy.allowPlaneScanning, isTrue);

      // Android THERMAL_STATUS_MODERATE (2) escalates immediately.
      expect(
        gov.update(
          measuredLevel: VrDeviceThermalGovernor.fromAndroidThermalStatus(2),
          nowMs: 1000,
        ),
        isTrue,
      );
      expect(gov.effectiveLevel, VrThermalLevel.moderate);
      expect(gov.activePolicy.recommendedMaxFps, 60);
      expect(gov.activePolicy.recommendedRenderScale, closeTo(0.80, 1e-6));
      expect(gov.activePolicy.allowPlaneScanning, isFalse);

      // Brief cool reading 2s later does not immediately oscillate back.
      expect(
        gov.update(measuredLevel: VrThermalLevel.nominal, nowMs: 3000),
        isFalse,
      );
      expect(gov.effectiveLevel, VrThermalLevel.moderate);

      // After cooldown expires, steps down smoothly one tier at a time.
      expect(
        gov.update(measuredLevel: VrThermalLevel.nominal, nowMs: 12000),
        isTrue,
      );
      expect(gov.effectiveLevel, VrThermalLevel.light);

      // Severe recommends 3DoF relief & pauses local ML before OS throttles to 30 fps.
      gov.update(
        measuredLevel: VrDeviceThermalGovernor.fromAndroidThermalStatus(3),
        nowMs: 15000,
      );
      expect(gov.activePolicy.allowLocalHandInference, isFalse);
      expect(gov.activePolicy.recommendThreeDofRelief, isTrue);
    });
  });
}
