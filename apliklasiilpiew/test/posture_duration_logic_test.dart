import 'package:flutter_test/flutter_test.dart';
import 'package:ergosense/services/posture_mobile_processing_fixed.dart';

void main() {
  test('maps non-zero pitch and roll into a visible deviation magnitude', () {
    final processor = ImuCnnProcessor();
    processor.loadModel();

    for (var i = 0; i < 60; i++) {
      processor.addSample(
        Esp32Packet(pitch: 0.0, roll: 0.0, yaw: 0.0, emgRaw: 0.0),
      );
    }

    processor.addSample(
      Esp32Packet(pitch: 12.0, roll: 8.0, yaw: 0.0, emgRaw: 0.0),
    );

    final result = processor.infer();

    expect(result, isNotNull);
    expect(result!.deviationMagnitude, greaterThan(0.0));
    expect(result.label, isNot('normal'));
  });

  group('posture duration alert logic', () {
    test('treats brief deviation as normal movement', () {
      final state = ImuCnnProcessor.evaluateAlertState(
        isOutsideTolerance: true,
        sustainedDurationSec: 7,
      );

      expect(state.level, 0);
      expect(state.shouldWarn, isFalse);
      expect(state.message, 'normal movement');
    });

    test('records sustained deviation before warning', () {
      final state = ImuCnnProcessor.evaluateAlertState(
        isOutsideTolerance: true,
        sustainedDurationSec: 20,
      );

      expect(state.level, 0);
      expect(state.shouldWarn, isFalse);
      expect(state.message, 'monitoring posture');
    });

    test('raises first warning after 30 seconds', () {
      final state = ImuCnnProcessor.evaluateAlertState(
        isOutsideTolerance: true,
        sustainedDurationSec: 35,
      );

      expect(state.level, 1);
      expect(state.shouldWarn, isTrue);
      expect(state.message, 'warning level 1');
    });

    test('raises second and third warnings for longer duration', () {
      final first = ImuCnnProcessor.evaluateAlertState(
        isOutsideTolerance: true,
        sustainedDurationSec: 65,
      );
      final second = ImuCnnProcessor.evaluateAlertState(
        isOutsideTolerance: true,
        sustainedDurationSec: 125,
      );

      expect(first.level, 2);
      expect(first.shouldWarn, isTrue);
      expect(first.message, 'warning level 2');

      expect(second.level, 3);
      expect(second.shouldWarn, isTrue);
      expect(second.message, 'warning level 3');
    });

    test('stays normal near the threshold until the angle rises clearly beyond it', () {
      final state = ImuCnnProcessor.evaluateHysteresisState(
        currentClassIndex: 0,
        effectiveAngleDeg: 6.0,
        deviationMagnitude: 6.0,
      );

      expect(state.classIndex, 0);
      expect(state.label, 'normal');
    });

    test('switches to a tilted state only after the angle moves beyond the upper hysteresis limit', () {
      final state = ImuCnnProcessor.evaluateHysteresisState(
        currentClassIndex: 0,
        effectiveAngleDeg: 7.5,
        deviationMagnitude: 7.5,
      );

      expect(state.classIndex, 1);
      expect(state.label, 'miring ringan');
    });

    test('returns to normal only after the angle falls well inside the safe range', () {
      final state = ImuCnnProcessor.evaluateHysteresisState(
        currentClassIndex: 1,
        effectiveAngleDeg: 3.5,
        deviationMagnitude: 3.5,
      );

      expect(state.classIndex, 0);
      expect(state.label, 'normal');
    });
  });
}
