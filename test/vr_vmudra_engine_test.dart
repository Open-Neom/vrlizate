import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart';
import 'package:vrlizate/vrlizate.dart';

void main() {
  group('VrOpticalZoomCurve (0.6x Eyefish <-> 100x Space Zoom)', () {
    test('maps normalized 0..1 logarithmically across 0.6x..100x S25 Ultra range', () {
      const minZ = 0.6;
      const maxZ = 100.0;

      expect(
        VrOpticalZoomCurve.normalizedToZoomRatio(0.0, minZoom: minZ, maxZoom: maxZ),
        closeTo(0.6, 1e-6),
      );
      expect(
        VrOpticalZoomCurve.normalizedToZoomRatio(1.0, minZoom: minZ, maxZoom: maxZ),
        closeTo(100.0, 1e-5),
      );

      // Midpoint t=0.5 in log space is sqrt(0.6 * 100) ≈ 7.746x (smooth optical transition!)
      final midZoom = VrOpticalZoomCurve.normalizedToZoomRatio(
        0.5,
        minZoom: minZ,
        maxZoom: maxZ,
      );
      expect(midZoom, closeTo(7.745966, 1e-3));

      // Round-trip inverse accuracy
      for (final z in <double>[0.6, 1.0, 3.0, 10.0, 30.0, 100.0]) {
        final norm = VrOpticalZoomCurve.zoomRatioToNormalized(
          z,
          minZoom: minZ,
          maxZoom: maxZ,
        );
        final restored = VrOpticalZoomCurve.normalizedToZoomRatio(
          norm,
          minZoom: minZ,
          maxZoom: maxZ,
        );
        expect(restored, closeTo(z, 1e-4));
      }
    });
  });

  group('VrVMudraEngine — Cyberneom vMudras & Tri-Camera Multi-View Fusion', () {
    test('pinches use the contacted digit and preserve competing gestures', () {
      const arched = VrDigitCurlState.arched;
      const folded = VrDigitCurlState.folded;
      const extended = VrDigitCurlState.extended;
      final engine = VrVMudraEngine();
      VrHandMudraSignature pose(
        VrThumbContactChannel contact, {
        ControllerHand hand = ControllerHand.right,
        VrDigitCurlState index = folded,
        VrDigitCurlState middle = folded,
        VrDigitCurlState ring = folded,
        VrDigitCurlState little = folded,
        VrPalmOrientationZone zone = VrPalmOrientationZone.forward,
        double roll = 0,
      }) => VrHandMudraSignature(
        hand: hand,
        thumb: arched,
        index: index,
        middle: middle,
        ring: ring,
        little: little,
        thumbContact: contact,
        palmZone: zone,
        wristRollRadians: roll,
      );
      VrCanonicalVMudra classify(
        VrHandMudraSignature right, {
        VrHandMudraSignature? left,
      }) => engine
          .classifyObservation(
            VrVMudraCameraObservation(
              rightHand: right,
              leftHand: left,
              cameraRole: VrVMudraCameraRole.joystickUpward,
              confidence: .9,
              bimanualSpanMeters: left == null ? null : .3,
            ),
          )
          .mudra;

      const idx = VrThumbContactChannel.indexTip;
      const mid = VrThumbContactChannel.middleTip;
      for (final zone in VrPalmOrientationZone.values) {
        for (var free = 0; free < 8; free++) {
          final free1 = free & 1 != 0 ? extended : folded;
          final free2 = free & 2 != 0 ? extended : folded;
          final free3 = free & 4 != 0 ? extended : folded;
          expect(
            classify(
              pose(
                idx,
                index: arched,
                middle: free1,
                ring: free2,
                little: free3,
                zone: zone,
              ),
            ),
            VrCanonicalVMudra.gyanConfirm,
          );
          expect(
            classify(
              pose(
                mid,
                index: free1,
                middle: arched,
                ring: free2,
                little: free3,
                zone: zone,
              ),
            ),
            VrCanonicalVMudra.akashInvoke,
          );
        }
      }
      expect(classify(pose(idx, index: extended)), VrCanonicalVMudra.none);
      expect(classify(pose(mid, middle: extended)), VrCanonicalVMudra.none);
      expect(
        classify(pose(VrThumbContactChannel.none, index: arched)),
        VrCanonicalVMudra.none,
      );
      expect(
        classify(pose(idx, index: arched, roll: .5)),
        VrCanonicalVMudra.gyanConfirm,
      );
      final leftPinch = pose(idx, hand: ControllerHand.left, index: arched);
      expect(
        classify(pose(idx, index: arched), left: leftPinch),
        VrCanonicalVMudra.pranaTelescopeZoom,
      );
      for (final contact in [idx, mid]) {
        expect(classify(pose(contact)), VrCanonicalVMudra.telarWeaveGrab);
        expect(
          classify(pose(contact), left: leftPinch),
          VrCanonicalVMudra.telarWeaveGrab,
        );
        expect(
          classify(
            pose(contact),
            left: pose(contact, hand: ControllerHand.left),
          ),
          VrCanonicalVMudra.telarWeaveGrab,
        );
      }
    });

    test('the dial needs a twist during the same pinch on the same camera', () {
      final engine = VrVMudraEngine(activationConfirmFrames: 1);
      const visor = VrVMudraCameraRole.visorUltraWide;
      const joystick = VrVMudraCameraRole.joystickUpward;
      VrVMudraCameraObservation sample(
        double roll, {
        VrVMudraCameraRole camera = visor,
        ControllerHand hand = ControllerHand.right,
        bool pinch = true,
        int time = 0,
      }) {
        final pose = VrHandMudraSignature.fromCoarsePose(
          hand: hand,
          isPinching: pinch,
          wristRollRadians: roll,
        );
        return VrVMudraCameraObservation(
          cameraRole: camera,
          confidence: .95,
          leftHand: hand == ControllerHand.left ? pose : null,
          rightHand: hand == ControllerHand.right ? pose : null,
          timestampMicros: time,
        );
      }

      VrVMudraFusionState fuse(VrVMudraCameraObservation obs) =>
          engine.fuseObservations([obs]);
      const pinch = VrCanonicalVMudra.gyanConfirm;
      const dial = VrCanonicalVMudra.suryaTuningDial;

      expect(engine.classifyObservation(sample(3)).mudra, pinch);
      expect(
        engine.classifyObservation(sample(3), pinchRollDeltaRadians: -.6).mudra,
        dial,
      );
      expect(fuse(sample(3.05)).activeMudra, pinch);
      expect(
        fuse(sample(-3.10)).activeMudra,
        pinch,
      ); // Wrapped, only ~0.13 rad.
      final turned = fuse(sample(-2.60));
      expect(turned.activeMudra, dial);
      expect(turned.dialValue, inExclusiveRange(.3, .5));
      expect(
        fuse(sample(3.05)).activeMudra,
        dial,
      ); // Back to neutral while held.
      expect(
        fuse(sample(1.4, pinch: false)).activeMudra,
        VrCanonicalVMudra.none,
      );
      expect(fuse(sample(1.4)).activeMudra, pinch);
      expect(fuse(sample(-1.4, hand: ControllerHand.left)).activeMudra, pinch);
      expect(fuse(sample(2.7, camera: joystick)).activeMudra, pinch);
      final twoAngles = engine.fuseObservations([
        sample(.1),
        sample(2.7, camera: joystick),
      ]);
      expect(twoAngles.activeMudra, pinch);

      engine.fuseObservations([]);
      expect(fuse(sample(.9, time: 1000000)).activeMudra, pinch);
      expect(
        fuse(sample(-.9, time: 2000000)).activeMudra,
        pinch,
      ); // New acquisition.
      final negative = fuse(sample(-1.5, time: 2040000));
      expect(negative.activeMudra, dial);
      expect(negative.dialValue, lessThan(0));
      engine.reset();
      expect(fuse(sample(1.5)).activeMudra, pinch);
    });

    test('Tri-Camera consensus boosts confidence above single occluded camera', () {
      final engine = VrVMudraEngine(activationConfirmFrames: 1);
      final gyanRight = VrHandMudraSignature.fromCoarsePose(
        hand: ControllerHand.right,
        isPinching: true,
        depthMeters: 0.48,
      );

      // Single Joystick camera at moderate confidence (0.58 * 0.84 = 0.487)
      final singleState = engine.fuseObservations([
        VrVMudraCameraObservation(
          cameraRole: VrVMudraCameraRole.joystickUpward,
          confidence: 0.58,
          rightHand: gyanRight,
        ),
      ]);
      expect(singleState.activeMudra, VrCanonicalVMudra.gyanConfirm);
      expect(singleState.isMultiCameraVerified, isFalse);

      // Tri-Camera agreement (Visor Ultra-Wide + Joystick Upward + PC Estación Faro)
      final triState = engine.fuseObservations([
        VrVMudraCameraObservation(
          cameraRole: VrVMudraCameraRole.visorUltraWide,
          confidence: 0.62,
          rightHand: gyanRight,
        ),
        VrVMudraCameraObservation(
          cameraRole: VrVMudraCameraRole.joystickUpward,
          confidence: 0.58,
          rightHand: gyanRight,
        ),
        VrVMudraCameraObservation(
          cameraRole: VrVMudraCameraRole.desktopFaro,
          confidence: 0.68,
          rightHand: gyanRight,
        ),
      ]);

      expect(triState.activeMudra, VrCanonicalVMudra.gyanConfirm);
      expect(triState.isTriCameraVerified, isTrue);
      expect(triState.fusedConfidence, greaterThan(singleState.fusedConfidence + 0.35));
      expect(triState.fusedConfidence, greaterThan(0.90));
      final event = triState.toInputEvent()!;
      expect(event.type, VrInputType.select);
      expect(event.vMudraId, VrCanonicalVMudra.gyanConfirm.name);
      expect(event.data?['vmudra'], event.vMudraId);
    });

    test('Prana Telescope vMudra sweeps S25 zoom smoothly from 0.6x to 100x', () {
      final engine = VrVMudraEngine(
        activationConfirmFrames: 1,
        zoomSmoothingAlpha: 1.0,
      );
      final leftPinch = VrHandMudraSignature.fromCoarsePose(
        hand: ControllerHand.left,
        isPinching: true,
      );
      final rightPinch = VrHandMudraSignature.fromCoarsePose(
        hand: ControllerHand.right,
        isPinching: true,
      );

      // Narrow span (0.08 m) -> 0.6x Ultra-Wide / Eyefish
      final narrow = engine.fuseObservations(
        [
          VrVMudraCameraObservation(
            cameraRole: VrVMudraCameraRole.desktopFaro,
            confidence: 0.85,
            leftHand: leftPinch,
            rightHand: rightPinch,
            bimanualSpanMeters: 0.08,
          ),
        ],
        minZoomRatio: 0.6,
        maxZoomRatio: 100.0,
      );
      expect(narrow.activeMudra, VrCanonicalVMudra.pranaTelescopeZoom);
      expect(narrow.targetZoomRatio, closeTo(0.6, 1e-3));

      // Wide bimanual span (0.52 m) -> 100x Space Zoom
      final wide = engine.fuseObservations(
        [
          VrVMudraCameraObservation(
            cameraRole: VrVMudraCameraRole.desktopFaro,
            confidence: 0.85,
            leftHand: leftPinch,
            rightHand: rightPinch,
            bimanualSpanMeters: 0.52,
          ),
        ],
        minZoomRatio: 0.6,
        maxZoomRatio: 100.0,
      );
      expect(wide.activeMudra, VrCanonicalVMudra.pranaTelescopeZoom);
      expect(wide.targetZoomRatio, closeTo(100.0, 1e-2));
    });

    test('supports custom combinatorial Cyberneom vMudra registration', () {
      final engine = VrVMudraEngine(activationConfirmFrames: 1);
      engine.registerCustomMudra(
        const VrCustomVMudraBinding(
          id: 'kryptos_triad',
          displayName: 'Sintonía del Verbo',
          rightPatternCode: 'R:E-A-E-F-E@idx',
          commandAction: 'invoke_saia_portal',
        ),
      );

      const customRight = VrHandMudraSignature(
        hand: ControllerHand.right,
        thumb: VrDigitCurlState.extended,
        index: VrDigitCurlState.arched,
        middle: VrDigitCurlState.extended,
        ring: VrDigitCurlState.folded,
        little: VrDigitCurlState.extended,
        thumbContact: VrThumbContactChannel.indexTip,
      );

      final res = engine.fuseObservations([
        const VrVMudraCameraObservation(
          cameraRole: VrVMudraCameraRole.visorUltraWide,
          confidence: 0.80,
          rightHand: customRight,
        ),
      ]);
      expect(res.activeMudra, VrCanonicalVMudra.custom);
      expect(res.customMudraId, 'kryptos_triad');
    });

    test('extracts Akash mudra from 26-joint OpenXR HandState', () {
      final hand = HandState(
        hand: ControllerHand.right,
        tracked: true,
        joints: {
          HandJoint.wrist: Vector3(0, -0.06, -0.45),
          HandJoint.palm: Vector3(0, 0, -0.45),
          HandJoint.indexProximal: Vector3(-0.02, 0.03, -0.45),
          HandJoint.littleProximal: Vector3(0.02, 0.03, -0.45),
          // Thumb + Middle touching (Akash Mudra)
          HandJoint.thumbTip: Vector3(0.0, 0.055, -0.46),
          HandJoint.middleTip: Vector3(0.005, 0.058, -0.46),
          // Index, Ring, Little extended
          HandJoint.indexTip: Vector3(-0.02, 0.088, -0.45),
          HandJoint.ringTip: Vector3(0.015, 0.085, -0.45),
          HandJoint.littleTip: Vector3(0.03, 0.075, -0.45),
        },
      );
      final sig = VrHandMudraSignature.fromHandState(hand);
      expect(sig.thumbContact, VrThumbContactChannel.middleTip);
      expect(sig.isAkashLike, isTrue);
    });
  });

  group('Low-Latency 1-Euro Filter, Hand ROI & Lazy-Wakeup Schedule', () {
    test('VrOneEuroFilter suppresses micro-tremor at rest and tracks fast sweeps', () {
      final filter = VrOneEuroFilter(minCutoffHz: 0.90, beta: 5.2);
      filter.filter(0.50, dtSeconds: 1 / 60);
      // Tiny hand tremor (+0.003) is heavily damped
      final steady = filter.filter(0.503, dtSeconds: 1 / 60);
      expect((steady - 0.50).abs(), lessThan(0.0008));

      // Fast intentional sweep (0.50 -> 0.95) opens bandwidth + lookahead immediately
      final fast = filter.filter(
        0.95,
        dtSeconds: 1 / 60,
        lookaheadSeconds: 0.018,
      );
      expect(fast, greaterThan(0.82));
    });

    test('VrHandRoiBounds cuts >57% visor pixels and ~75% desktop pixels', () {
      expect(
        VrHandRoiBounds.visorFrontalHeadsetRoi.savedPixelFraction,
        greaterThan(0.57),
      );
      expect(
        VrHandRoiBounds.visorFrontalHeadsetRoi.containsUv(0.50, 0.62),
        isTrue,
      );
      // Ceiling / top 15% of Ultra-Wide lens is ignored
      expect(
        VrHandRoiBounds.visorFrontalHeadsetRoi.containsUv(0.50, 0.12),
        isFalse,
      );

      final desktopRoi = VrHandRoiBounds.desktopTorsoAnchored();
      expect(desktopRoi.savedPixelFraction, closeTo(0.748, 0.01));
    });

    test('VrTriCameraSensingSchedule hibernates mobile CV on PC lock and sheds >1.8x zoom', () {
      // 1. PC sees hands clearly (0.90) & user faces desk -> both mobile CV streams 0 Hz!
      final pcPrimary = VrTriCameraSensingSchedule.compute(
        beaconConnected: true,
        desktopHandConfidence: 0.90,
        headYawFromDesktopRadians: 0.10,
        visorZoomRatio: 0.6,
        visorCameraActive: true,
      );
      expect(pcPrimary.runDesktopVision, isTrue);
      expect(pcPrimary.runJoystickPalmarAssist, isFalse);
      expect(pcPrimary.runVisorCvStream, isFalse);
      expect(pcPrimary.visorAnalysisIntervalMs, 0);

      // 2. User turns >75 deg away from PC (1.55 rad) -> wakes local Visor ROI at 66 ms
      final turnedAway = VrTriCameraSensingSchedule.compute(
        beaconConnected: true,
        desktopHandConfidence: 0.90,
        headYawFromDesktopRadians: 1.55,
        visorZoomRatio: 0.6,
        visorCameraActive: true,
      );
      expect(turnedAway.runVisorCvStream, isTrue);
      expect(turnedAway.visorAnalysisIntervalMs, 66);

      // 3. S25 Ultra zoomed to 30x Space Zoom -> Visor CV stream strictly shed to 0 Hz!
      final zoomed30x = VrTriCameraSensingSchedule.compute(
        beaconConnected: false,
        desktopHandConfidence: 0.0,
        headYawFromDesktopRadians: 0.0,
        visorZoomRatio: 30.0,
        visorCameraActive: true,
      );
      expect(zoomed30x.runVisorCvStream, isFalse);
      expect(zoomed30x.runJoystickPalmarAssist, isTrue);
    });
  });
}
