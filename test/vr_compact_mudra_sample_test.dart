import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';

void main() {
  test('VrCompactMudraSample round-trips cleanly in under 64 ASCII bytes', () {
    const sample = VrCompactMudraSample(
      hand: ControllerHand.left,
      cameraRole: VrEMudraCameraRole.joystickUpward,
      confidence: 0.92,
      thumbCurl: 0.45,
      indexCurl: 0.14,
      middleCurl: 0.18,
      ringCurl: 0.86,
      pinkyCurl: 0.90,
      thumbContact: VrThumbContactChannel.indexTip,
      palmZone: VrPalmOrientationZone.downwardEarth,
      palmX: 0.42,
      palmY: 0.58,
      palmDepthMeters: 0.47,
      aimSteerX: 0.71,
      aimForwardY: 0.70,
      indexMiddlePhaseY: 0.24,
      indexMiddlePhaseZ: -0.15,
    );

    final wire = sample.toWireString();
    expect(wire.length, lessThan(64));

    final parsed = VrCompactMudraSample.tryParseWire(wire);
    expect(parsed, isNotNull);
    expect(parsed!.hand, ControllerHand.left);
    expect(parsed.cameraRole, VrEMudraCameraRole.joystickUpward);
    expect(parsed.confidence, closeTo(0.92, 0.011));
    expect(parsed.indexCurl, closeTo(0.14, 0.011));
    expect(parsed.ringCurl, closeTo(0.86, 0.011));
    expect(parsed.thumbContact, VrThumbContactChannel.indexTip);
    expect(parsed.palmZone, VrPalmOrientationZone.downwardEarth);
    expect(parsed.aimSteerX, closeTo(0.71, 0.011));
    expect(parsed.indexMiddlePhaseY, closeTo(0.24, 0.011));
    expect(parsed.indexMiddlePhaseZ, closeTo(-0.15, 0.011));
    expect(parsed.hasDetailedDigits, isTrue);
  });
}
