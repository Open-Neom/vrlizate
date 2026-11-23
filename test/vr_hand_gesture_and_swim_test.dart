import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';

VrHandLandmarks21 _makeHand({
  ControllerHand hand = ControllerHand.right,
  bool thumbExt = true,
  bool indexExt = true,
  bool middleExt = true,
  bool ringExt = true,
  bool pinkyExt = true,
  bool indexPinched = false,
}) {
  // Wrist at (0, 0, 0), palm scale = 0.10 (middle MCP at y = 0.10).
  final pts = List<vm.Vector3>.generate(21, (_) => vm.Vector3.zero());
  pts[0] = vm.Vector3(0.0, 0.0, 0.0);

  // Thumb (1, 2, 3, 4)
  pts[1] = vm.Vector3(-0.04, 0.03, 0.0);
  pts[2] = vm.Vector3(-0.07, 0.06, 0.0);
  pts[3] = vm.Vector3(thumbExt ? -0.10 : -0.05, thumbExt ? 0.09 : 0.07, 0.0);
  pts[4] = vm.Vector3(thumbExt ? -0.13 : -0.03, thumbExt ? 0.12 : 0.08, 0.0);

  void setFinger(int mcp, int pip, int dip, int tip, double x, bool ext) {
    pts[mcp] = vm.Vector3(x, 0.10, 0.0);
    pts[pip] = vm.Vector3(x, ext ? 0.14 : 0.12, 0.0);
    pts[dip] = vm.Vector3(x, ext ? 0.17 : 0.09, 0.0);
    pts[tip] = vm.Vector3(x, ext ? 0.20 : 0.07, 0.0);
  }

  setFinger(5, 6, 7, 8, -0.035, indexExt);
  setFinger(9, 10, 11, 12, 0.0, middleExt);
  setFinger(13, 14, 15, 16, 0.035, ringExt);
  setFinger(17, 18, 19, 20, 0.068, pinkyExt);

  if (indexPinched) {
    pts[4] = vm.Vector3(-0.03, 0.15, 0.0);
    pts[8] = vm.Vector3(-0.032, 0.155, 0.0);
  }

  return VrHandLandmarks21(
    hand: hand,
    landmarks: pts,
    worldLandmarks: pts,
    confidence: 0.95,
    timestampMicros: 1000,
  );
}

void main() {
  group('NEON-037 · VrHandGestureSnapshot posture / ademán classifier', () {
    test('classifies openPalm, fist, pinch, pointing, thumbsUp, peace, rockOn', () {
      expect(_makeHand().classifyPosture().posture, VrHandPosture.openPalm);
      expect(
        _makeHand(
          thumbExt: false,
          indexExt: false,
          middleExt: false,
          ringExt: false,
          pinkyExt: false,
        ).classifyPosture().posture,
        VrHandPosture.fist,
      );
      expect(
        _makeHand(indexPinched: true).classifyPosture().posture,
        VrHandPosture.pinch,
      );
      expect(
        _makeHand(
          thumbExt: false,
          indexExt: true,
          middleExt: false,
          ringExt: false,
          pinkyExt: false,
        ).classifyPosture().posture,
        VrHandPosture.pointing,
      );
      expect(
        _makeHand(
          thumbExt: true,
          indexExt: false,
          middleExt: false,
          ringExt: false,
          pinkyExt: false,
        ).classifyPosture().posture,
        VrHandPosture.thumbsUp,
      );
      expect(
        _makeHand(
          thumbExt: false,
          indexExt: true,
          middleExt: true,
          ringExt: false,
          pinkyExt: false,
        ).classifyPosture().posture,
        VrHandPosture.peace,
      );
      expect(
        _makeHand(
          thumbExt: false,
          indexExt: true,
          middleExt: false,
          ringExt: false,
          pinkyExt: true,
        ).classifyPosture().posture,
        VrHandPosture.rockOn,
      );
    });
  });

  group('NEON-037 · VrHandSwimLocomotionDetector (Nado Espacial 3D)', () {
    test('full breaststroke cycle: gather -> reach deep -> spread & pull back -> glide', () {
      final detector = VrHandSwimLocomotionDetector();
      var t = 0.0;

      // 1. Gather both hands together near chest (span=0.14m, depth=0.38m).
      var res = detector.update(
        leftHeadRel: vm.Vector3(-0.07, -0.08, -0.38),
        rightHeadRel: vm.Vector3(0.07, -0.08, -0.38),
        timeSeconds: t += 0.05,
      );
      expect(res.phase, VrSwimPhase.gathered);
      expect(res.isMoving, isFalse);

      // 2. Push both hands forward deeper into 3D space (depth 0.38 -> 0.58m).
      for (var i = 1; i <= 4; i++) {
        final d = 0.38 + i * 0.05;
        res = detector.update(
          leftHeadRel: vm.Vector3(-0.08, -0.08, -d),
          rightHeadRel: vm.Vector3(0.08, -0.08, -d),
          timeSeconds: t += 0.05,
        );
      }
      expect(res.phase, VrSwimPhase.reaching);

      // 3. Spread both hands wide apart AND pull closer toward chest (breaststroke!).
      var peakForward = 0.0;
      for (var i = 1; i <= 6; i++) {
        final halfSpan = 0.08 + i * 0.045;
        final depth = 0.58 - i * 0.032;
        res = detector.update(
          leftHeadRel: vm.Vector3(-halfSpan, -0.08, -depth),
          rightHeadRel: vm.Vector3(halfSpan, -0.08, -depth),
          timeSeconds: t += 0.05,
        );
        if (res.forwardThrottle > peakForward) {
          peakForward = res.forwardThrottle;
        }
      }
      expect(res.phase, VrSwimPhase.pulling);
      expect(res.strokeCount, 1);
      expect(peakForward, greaterThan(0.65));
      expect(res.isMoving, isTrue);

      // 4. Hold hands still after stroke -> smoothly transitions to gliding & decays.
      for (var i = 0; i < 6; i++) {
        res = detector.update(
          leftHeadRel: vm.Vector3(-0.35, -0.08, -0.39),
          rightHeadRel: vm.Vector3(0.35, -0.08, -0.39),
          timeSeconds: t += 0.05,
        );
      }
      expect(res.phase, VrSwimPhase.gliding);
      expect(res.forwardThrottle, greaterThan(0.10));
      expect(res.forwardThrottle, lessThan(peakForward));
    });

    test('suppresses swimming when actively pinching or only one hand is tracked', () {
      final detector = VrHandSwimLocomotionDetector();
      final pinched = detector.update(
        leftHeadRel: vm.Vector3(-0.08, -0.08, -0.40),
        rightHeadRel: vm.Vector3(0.08, -0.08, -0.40),
        leftPinch: 0.90,
        timeSeconds: 0.1,
      );
      expect(pinched.phase, VrSwimPhase.idle);
      expect(pinched.isMoving, isFalse);

      final oneHand = detector.update(
        leftHeadRel: null,
        rightHeadRel: vm.Vector3(0.10, -0.08, -0.45),
        timeSeconds: 0.2,
      );
      expect(oneHand.phase, VrSwimPhase.idle);
      expect(oneHand.isMoving, isFalse);
    });
  });
}
