import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';

void main() {
  const visor = VrVMudraCameraRole.visorUltraWide;
  const joystick = VrVMudraCameraRole.joystickUpward;
  const faro = VrVMudraCameraRole.desktopFaro;
  const grasp = VrCanonicalVMudra.telarWeaveGrab;
  const idle = VrCanonicalVMudra.none;
  VrVMudraCameraObservation sample(
    VrVMudraCameraRole camera,
    int stamp, {
    VrCanonicalVMudra? candidate = grasp,
    double confidence = .94,
  }) => VrVMudraCameraObservation(
    cameraRole: camera,
    timestampMicros: stamp,
    candidateOverride: candidate,
    confidence: confidence,
  );

  test(
    'a neutral peer, replay or reordered packet cannot confirm the visor',
    () {
      final engine = VrVMudraEngine();
      final first = sample(visor, 1000000);
      expect(engine.fuseObservations([first, first]).activeMudra, idle);
      expect(engine.awaitingConfirmation, isTrue);
      for (final camera in [joystick, faro]) {
        expect(
          engine.fuseObservations([
            first,
            sample(camera, 1020000, candidate: null),
          ]).activeMudra,
          idle,
        );
      }
      expect(
        engine.fuseObservations([sample(visor, 999999)]).activeMudra,
        idle,
      );
      expect(
        engine.fuseObservations([sample(visor, 1040000)]).activeMudra,
        grasp,
      );
      expect(engine.awaitingConfirmation, isFalse);
      expect(engine.fuseObservations([]).activeMudra, idle);
      expect(
        engine.fuseObservations([sample(visor, 1040000)]).activeMudra,
        idle,
      );
      expect(
        engine.fuseObservations([sample(visor, 1080000)]).activeMudra,
        idle,
      );
    },
  );

  test('only independent cameras fast-confirm a gesture', () {
    for (final camera in [joystick, faro]) {
      final engine = VrVMudraEngine();
      final weak = sample(visor, 1000000, confidence: .4);
      expect(engine.fuseObservations([weak, weak]).activeMudra, idle);
      expect(engine.awaitingConfirmation, isFalse);
      expect(
        engine.fuseObservations([weak, sample(camera, 1040000)]).activeMudra,
        grasp,
      );
      expect(engine.awaitingConfirmation, isFalse);
    }
  });

  test(
    'an expired camera cannot supply consensus or complete a pending vote',
    () {
      final engine = VrVMudraEngine();
      final first = sample(visor, 1000000);
      expect(engine.fuseObservations([first]).activeMudra, idle);
      final next = engine.fuseObservations([first, sample(faro, 1250000)]);
      expect(next.activeMudra, idle);
      expect(next.contributingCameras, {faro});
      expect(
        engine.fuseObservations([sample(faro, 1290000)]).activeMudra,
        grasp,
      );
    },
  );

  test('a clocked capture at zero is distinct from a legacy frame', () {
    final engine = VrVMudraEngine();
    final first = sample(visor, 0);
    expect(engine.fuseObservations([first], nowMicros: 0).activeMudra, idle);
    expect(
      engine.fuseObservations([first], nowMicros: 40000).activeMudra,
      idle,
    );
    expect(
      engine.fuseObservations([
        sample(visor, 50000),
      ], nowMicros: 50000).activeMudra,
      grasp,
    );
    expect(
      engine.fuseObservations([first], nowMicros: 250000).contributingCameras,
      isEmpty,
    );
    engine.reset();
    expect(engine.fuseObservations([first], nowMicros: 0).activeMudra, idle);
    expect(
      engine.fuseObservations([
        sample(visor, 40000),
      ], nowMicros: 40000).activeMudra,
      grasp,
    );
    engine.reset();
    expect(engine.fuseObservations([first]).activeMudra, idle);
    expect(engine.fuseObservations([first]).activeMudra, grasp);
  });

  test('a replayed, withdrawn vote cannot lend another camera consensus', () {
    for (final disappeared in [true, false]) {
      final engine = VrVMudraEngine();
      final first = sample(visor, 1000000);
      expect(engine.fuseObservations([first]).activeMudra, idle);
      engine.fuseObservations([
        if (!disappeared) sample(visor, 1020000, candidate: null),
      ]);
      expect(
        engine.fuseObservations([first, sample(faro, 1040000)]).activeMudra,
        idle,
      );
      expect(
        engine.fuseObservations([sample(faro, 1080000)]).activeMudra,
        grasp,
      );
    }
  });
}
