import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';

/// Builds a synthetic 21-point MediaPipe hand with palm length `0.10` and
/// configurable distance from thumb tip (`4`) to each fingertip (`8/12/16/20`).
List<vm.Vector3> _makeHand21({
  double palmScale = 0.10,
  double indexRatio = 0.90,
  double middleRatio = 0.95,
  double ringRatio = 1.0,
  double pinkyRatio = 1.1,
  double offsetX = 0.50,
  double offsetY = 0.45,
}) {
  final pts = List<vm.Vector3>.generate(
    21,
    (_) => vm.Vector3(offsetX, offsetY, 0.0),
  );
  pts[0] = vm.Vector3(offsetX, offsetY + palmScale, 0.0); // wrist
  pts[9] = vm.Vector3(offsetX, offsetY, 0.0); // middle MCP (dist == palmScale)
  pts[4] = vm.Vector3(offsetX - 0.02, offsetY - 0.03, 0.0); // thumb tip
  pts[8] = pts[4] + vm.Vector3(indexRatio * palmScale, 0, 0);
  pts[12] = pts[4] + vm.Vector3(0, -middleRatio * palmScale, 0);
  pts[16] = pts[4] + vm.Vector3(-ringRatio * palmScale, 0, 0);
  pts[20] = pts[4] + vm.Vector3(0, pinkyRatio * palmScale, 0);
  return pts;
}

void main() {
  group('VrHandLandmarks21', () {
    test('normalizes thumb-to-finger pinch ratios invariant to palm scale', () {
      final near = VrHandLandmarks21(
        hand: ControllerHand.right,
        landmarks: _makeHand21(palmScale: 0.22, indexRatio: 0.24),
      );
      final far = VrHandLandmarks21(
        hand: ControllerHand.right,
        landmarks: _makeHand21(palmScale: 0.07, indexRatio: 0.24),
      );

      expect(
        near.normalizedPinchRatio(VrPinchFinger.indexFinger),
        closeTo(0.24, 1e-4),
      );
      expect(
        far.normalizedPinchRatio(VrPinchFinger.indexFinger),
        closeTo(0.24, 1e-4),
      );
      expect(
        near.pinchStrengthFor(VrPinchFinger.indexFinger),
        greaterThan(0.90),
      );
      expect(
        far.pinchStrengthFor(VrPinchFinger.indexFinger),
        greaterThan(0.90),
      );
      expect(near.dominantPinchFinger, VrPinchFinger.indexFinger);
      expect(near.toMudraSignature().thumbContact, VrThumbContactChannel.indexTip);
    });

    test('float32 hand packets preserve all coordinates and finger contacts', () {
      final image = Float32List.fromList([
        for (final p in _makeHand21()) ...[p.x, p.y, p.z],
      ]);
      final world = Float32List.fromList([
        for (final p in _makeHand21(ringRatio: .2)) ...[p.x, p.y, p.z],
      ]);
      List<Map<String, double>> legacy(Float32List xyz) => [
        for (var i = 0; i < xyz.length; i += 3)
          {'x': xyz[i], 'y': xyz[i + 1], 'z': xyz[i + 2]},
      ];
      VrHandLandmarks21? read(Object xyz, Object? metric) =>
          VrHandLandmarks21.fromNativeMap({
            'score': .91,
            'handedness': 'left',
            'landmarks': xyz,
            'worldLandmarks': metric,
            'arCorePalmDepthMeters': .42,
          }, timestampMicros: 1234);
      final before = read(legacy(image), legacy(world))!;
      final after = read(image, world)!;
      expect(after.hand, before.hand);
      expect(after.confidence, before.confidence);
      expect(after.landmarks, orderedEquals(before.landmarks));
      expect(after.worldLandmarks, orderedEquals(before.worldLandmarks!));
      expect(after.measuredPalmDepthMeters, .42);
      expect(after.timestampMicros, 1234);
      expect(after.allPinchStrengths, before.allPinchStrengths);
      expect(after.dominantPinchFinger, VrPinchFinger.ringFinger);
      expect(read(Float32List(62), world), isNull);
      final invalid = Float32List.fromList(image)..[61] = double.nan;
      expect(read(invalid, world), isNull);
      expect(read(image, invalid)!.worldLandmarks, isNull);
      expect(read(image, null)!.landmarks, orderedEquals(before.landmarks));
    });

    test('parses native MediaPipe plugin hand map cleanly', () {
      final pts = _makeHand21(ringRatio: 0.20);
      final parsed = VrHandLandmarks21.fromNativeMap({
        'handedness': 'left',
        'score': 0.94,
        'landmarks': [
          for (final p in pts) {'x': p.x, 'y': p.y, 'z': p.z},
        ],
      }, timestampMicros: 123456);

      expect(parsed, isNotNull);
      expect(parsed!.hand, ControllerHand.left);
      expect(parsed.confidence, closeTo(0.94, 1e-6));
      expect(parsed.dominantPinchFinger, VrPinchFinger.ringFinger);
      expect(
        parsed.pinchStrengthFor(VrPinchFinger.ringFinger),
        closeTo(1.0, 1e-6),
      );
    });
  });

  group('VrPinchTapAndTypeDetector', () {
    test('an approximate optical index click scales with either palm', () {
      for (final side in ControllerHand.values) {
        for (final size in [.07, .12, .22]) {
          final detector = VrPinchTapAndTypeDetector();
          var time = 0.0;
          List<VrPinchEvent> sample(double openFraction, {bool optical = true}) {
            final hand = VrHandLandmarks21(
              hand: side,
              landmarks: _makeHand21(
                palmScale: size,
                indexRatio: VrHandLandmarks21.openPinchRatio * openFraction,
              ),
            );
            time += .02;
            return detector.updateFromStrengths(
              hand: side,
              fingerStrengths: hand.allPinchStrengths,
              indexClick: optical,
              timeSeconds: time,
              aimX: 0,
              aimY: 0,
            );
          }

          sample(.80);
          sample(.76);
          expect(detector.activeFingerFor(side), isNull);
          sample(.7499); // The fingertips are still visibly apart.
          expect(detector.activeFingerFor(side), VrPinchFinger.indexFinger);
          for (final gap in [.755, .748, .765, .775]) {
            expect(sample(gap), isEmpty);
          }
          final click = sample(.80);
          expect(click.single.kind, VrPinchGestureKind.tap);
          expect(click.single.hand, side);
          expect(sample(.90), isEmpty);

          sample(.7499, optical: false);
          expect(detector.activeFingerFor(side), isNull);
        }
      }
    });

    test('classifies quick Pinch Tap with 100 ms pre-pinch aim rewind & Double Tap', () {
      final detector = VrPinchTapAndTypeDetector();

      // Open hand aiming steadily at (0.20, 0.10) before pinch pulls ray off.
      detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.1},
        timeSeconds: 1.00,
        aimX: 0.20,
        aimY: 0.10,
      );
      detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.2},
        timeSeconds: 1.08,
        aimX: 0.21,
        aimY: 0.10,
      );

      // Pinch closes at t=1.10 with involuntary finger-closure drift to (0.31, 0.02).
      final downEvents = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.92},
        timeSeconds: 1.10,
        aimX: 0.31,
        aimY: 0.02,
      );
      expect(downEvents, isEmpty); // Waiting to distinguish tap vs drag.

      // Quick release at t=1.18 -> emits Tap anchored at pre-pinch aim (~0.20, 0.10)!
      final tapEvents = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.15},
        timeSeconds: 1.18,
        aimX: 0.30,
        aimY: 0.03,
      );
      expect(tapEvents.length, 1);
      expect(tapEvents.first.kind, VrPinchGestureKind.tap);
      expect(tapEvents.first.finger, VrPinchFinger.indexFinger);
      expect(tapEvents.first.aimX, closeTo(0.20, 0.02));
      expect(tapEvents.first.aimY, closeTo(0.10, 0.02));

      // Second quick tap within 380 ms -> Double Tap!
      detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.90},
        timeSeconds: 1.30,
        aimX: 0.20,
        aimY: 0.10,
      );
      final doubleTap = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.10},
        timeSeconds: 1.36,
        aimX: 0.20,
        aimY: 0.10,
      );
      expect(doubleTap.length, 1);
      expect(doubleTap.first.kind, VrPinchGestureKind.doubleTap);
    });

    test('transitions sustained / moving pinch into DragStart -> DragUpdate -> DragEnd', () {
      final detector = VrPinchTapAndTypeDetector();

      detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.1},
        timeSeconds: 2.00,
        aimX: 0.0,
        aimY: 0.0,
      );
      // Close pinch
      detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.88},
        timeSeconds: 2.05,
        aimX: 0.0,
        aimY: 0.0,
      );
      // Move beyond dragMinDisplacement -> dragStart + dragUpdate
      final start = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.86},
        timeSeconds: 2.12,
        aimX: 0.12,
        aimY: 0.04,
      );
      expect(start.map((e) => e.kind), [
        VrPinchGestureKind.dragStart,
        VrPinchGestureKind.dragUpdate,
      ]);
      expect(detector.isDragging(ControllerHand.right), isTrue);

      // Hysteresis: strength=0.52 stays above openStrength(0.45) -> keeps dragging!
      final mid = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.52},
        timeSeconds: 2.20,
        aimX: 0.22,
        aimY: -0.05,
      );
      expect(mid.map((e) => e.kind), [VrPinchGestureKind.dragUpdate]);

      // Release below openStrength -> dragEnd!
      final end = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: const {VrPinchFinger.indexFinger: 0.10},
        timeSeconds: 2.28,
        aimX: 0.24,
        aimY: -0.06,
      );
      expect(end.map((e) => e.kind), [VrPinchGestureKind.dragEnd]);
      expect(detector.isDragging(ControllerHand.right), isFalse);
    });

    test('distinguishes 4 fingers independently (middle, ring, pinky)', () {
      final detector = VrPinchTapAndTypeDetector();
      final ringHand = VrHandLandmarks21(
        hand: ControllerHand.right,
        landmarks: _makeHand21(ringRatio: 0.20),
      );
      final openHand = VrHandLandmarks21(
        hand: ControllerHand.right,
        landmarks: _makeHand21(),
      );

      detector.updateFromLandmarks21(openHand, timeSeconds: 0.0);
      detector.updateFromLandmarks21(ringHand, timeSeconds: 0.05);
      final evs = detector.updateFromLandmarks21(openHand, timeSeconds: 0.14);
      expect(evs.length, 1);
      expect(evs.first.finger, VrPinchFinger.ringFinger);
      expect(evs.first.kind, VrPinchGestureKind.tap);
    });
  });

  group('VrPinchTypeWordDecoder', () {
    test('decodes Spanish bimanual 8-finger PinchType taps into ranked words', () {
      final decoder = VrPinchTypeWordDecoder(
        words: const ['hola', 'casa', 'mundo', 'españa', 'música', 'caminar'],
        bimanual: true,
      );

      // 'hola': h(R1) - o(R3) - l(R3) - a(L4)
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.indexFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.ringFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.ringFinger);
      final cands = decoder.pushFingerTap(
        ControllerHand.left,
        VrPinchFinger.pinkyFinger,
      );
      expect(cands, contains('hola'));
      expect(decoder.commit(), 'hola');
      expect(decoder.hasInput, isFalse);

      // 'música' (accent normalized): m(R1) u(R1) s(L3) i(R2) c(L2) a(L4)
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.indexFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.indexFinger);
      decoder.pushFingerTap(ControllerHand.left, VrPinchFinger.ringFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.middleFinger);
      decoder.pushFingerTap(ControllerHand.left, VrPinchFinger.middleFinger);
      decoder.pushFingerTap(ControllerHand.left, VrPinchFinger.pinkyFinger);
      expect(decoder.topCandidate, 'música');
    });

    test('supports single-hand 4-finger PinchType mode & backspace', () {
      final decoder = VrPinchTypeWordDecoder(
        words: const ['hola', 'sol', 'luz', 'paz'],
        bimanual: false,
      );

      // 'paz': p(4) - a(2) - z(2)
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.pinkyFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.middleFinger);
      decoder.pushFingerTap(ControllerHand.right, VrPinchFinger.middleFinger);
      expect(decoder.topCandidate, 'paz');

      expect(decoder.backspace(), isTrue);
      expect(decoder.activeCodes.length, 2);
      expect(decoder.candidates(), contains('paz')); // prefix completion!
    });

    test(
      'NEON-036: distinguishes Single Pinch Hold (Menu) vs Double Pinch Hold (Back) and cancels hold on drag',
      () {
        final detector = VrPinchTapAndTypeDetector();

        // 1. Single Pinch on Hold (stationary) -> holdProgress (isDoublePinchHold=false) -> holdCommit!
        detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.90},
          timeSeconds: 1.00,
          aimX: 0.0,
          aimY: 0.0,
        );
        final midHold = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.90},
          timeSeconds: 1.45,
          aimX: 0.02,
          aimY: -0.01,
        );
        final prog = midHold.where(
          (e) => e.kind == VrPinchGestureKind.holdProgress,
        );
        expect(prog, hasLength(1));
        expect(prog.first.isDoublePinchHold, isFalse);
        expect(prog.first.holdProgress, greaterThan(0.3));
        expect(prog.first.holdProgress, lessThan(1.0));

        final commit = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.90},
          timeSeconds: 1.78,
          aimX: 0.02,
          aimY: -0.01,
        );
        final committed = commit.where(
          (e) => e.kind == VrPinchGestureKind.holdCommit,
        );
        expect(committed, hasLength(1));
        expect(committed.first.isDoublePinchHold, isFalse);
        expect(committed.first.holdProgress, 1.0);

        // Release after holdCommit emits no trailing tap.
        final afterRelease = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.10},
          timeSeconds: 1.85,
          aimX: 0.02,
          aimY: -0.01,
        );
        expect(afterRelease.any((e) => e.isTapLike), isFalse);

        // 2. Double Pinch on Hold (quick tap, then immediately pinch & hold) -> isDoublePinchHold=true!
        detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.90},
          timeSeconds: 3.00,
          aimX: 0.0,
          aimY: 0.0,
        );
        final firstTap = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.10},
          timeSeconds: 3.08,
          aimX: 0.0,
          aimY: 0.0,
        );
        expect(firstTap.single.kind, VrPinchGestureKind.tap);

        // Second pinch within doubleTapWindowSeconds, held stationary -> Back Hold!
        detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.92},
          timeSeconds: 3.22,
          aimX: 0.0,
          aimY: 0.0,
        );
        final backProgress = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.92},
          timeSeconds: 3.65,
          aimX: 0.01,
          aimY: 0.01,
        );
        expect(
          backProgress.any(
            (e) =>
                e.kind == VrPinchGestureKind.holdProgress &&
                e.isDoublePinchHold,
          ),
          isTrue,
        );
        final backCommit = detector.updateFromStrengths(
          hand: ControllerHand.right,
          fingerStrengths: const {VrPinchFinger.indexFinger: 0.92},
          timeSeconds: 4.00,
          aimX: 0.01,
          aimY: 0.01,
        );
        expect(
          backCommit.any(
            (e) =>
                e.kind == VrPinchGestureKind.holdCommit && e.isDoublePinchHold,
          ),
          isTrue,
        );
      },
    );
  });
}
