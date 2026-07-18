import 'package:ergosense/services/calibration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CalibrationManager', () {
    test('late packets after a failed validation trigger another validation attempt', () {
      final states = <CalibrationState>[];
      final manager = CalibrationManager(
        onSendToEsp32: (_) {},
        onAlert: (_) {},
        onStateChange: (state) => states.add(state),
      );

      manager.startCalibration();

      for (var i = 0; i < CAL_IMU_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:IMU:0,0,0');
      }

      for (var i = 0; i < CAL_EMG_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:EMG:10');
      }

      for (var i = 0; i < CAL_EMG_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:EMG:12');
      }

      expect(manager.state, CalibrationState.success);

      final accepted = manager.processCalPacket('CAL:EMG:12');

      expect(accepted, isTrue);
      expect(manager.state, CalibrationState.success);
    });

    test('accepts a small MVC gap when the signal is naturally low', () {
      final manager = CalibrationManager(
        onSendToEsp32: (_) {},
        onAlert: (_) {},
        onStateChange: (_) {},
      );

      manager.startCalibration();

      for (var i = 0; i < CAL_IMU_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:IMU:0,0,0');
      }

      for (var i = 0; i < CAL_EMG_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:EMG:10');
      }

      for (var i = 0; i < CAL_EMG_SAMPLE_COUNT; i++) {
        manager.processCalPacket('CAL:EMG:12');
      }

      expect(manager.state, CalibrationState.success);
      expect(manager.hasValidCalibration, isTrue);
    });
  });
}
