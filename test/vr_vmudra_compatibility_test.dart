// Deprecated names are intentional in this source-compatibility fixture.
// ignore_for_file: deprecated_member_use, deprecated_member_use_from_same_package
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/core/input/vr_emudra_engine.dart' as previous;
import 'package:vrlizate/vrlizate.dart';

void main() {
  test('legacy imports and names resolve to the same public types', () {
    final previous.VrEMudraEngine engine = VrVMudraEngine();
    const previous.VrEMudraCameraObservation observation =
        VrVMudraCameraObservation(
          cameraRole: previous.VrEMudraCameraRole.joystickUpward,
          confidence: 1.0,
          timestampMicros: 0,
          candidateOverride: previous.VrCanonicalEMudra.gyanConfirm,
        );
    expect(
      engine.classifyObservation(observation).mudra,
      VrCanonicalVMudra.gyanConfirm,
    );
    expect(previous.VrEMudraFusionState.idle, same(VrVMudraFusionState.idle));
    expect(previous.VrCustomEMudraBinding, VrCustomVMudraBinding);
  });

  test('new and legacy players read the same gesture identifier', () {
    const legacyKey = 'emudra';
    VrInputEvent event(Map<String, dynamic> data) => VrInputEvent(
      source: VrInputSource.cameraHand,
      type: VrInputType.select,
      data: data,
    );
    final data = VrVMudraEngine.inputData('gyanConfirm', const {'count': 2});
    expect(data, {
      'vmudra': 'gyanConfirm',
      legacyKey: 'gyanConfirm',
      'count': 2,
    });
    expect(event({'vmudra': 'gyanConfirm'}).vMudraId, 'gyanConfirm');
    expect(event({legacyKey: 'custom_gesture'}).vMudraId, 'custom_gesture');
    expect(
      event({'vmudra': 'current', legacyKey: 'previous'}).vMudraId,
      'current',
    );
    expect(event({'vmudra': 10}).vMudraId, isNull);
  });
}
