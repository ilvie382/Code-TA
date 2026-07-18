import 'dart:math';
import 'package:flutter/foundation.dart';


const double calImuPitchMax = 10.0;
const double calImuRollMax = 10.0;
const double calEmgStdMax = 80.0;
const double calEmgMeanMin = 100.0;
const double calEmgMeanMax = 3500.0;

enum CalibrationState { idle, waitingEsp32, collectingImu, collectingEmg, validating, success, failed }

class CalibrationManager {
  final void Function(String) onSendToEsp32;
  final void Function(CalibrationAlert) onAlert;
  final void Function(CalibrationState) onStateChange;

  CalibrationState _state = CalibrationState.idle;
  CalibrationResult? _lastResult;

  CalibrationManager({
    required this.onSendToEsp32,
    required this.onAlert,
    required this.onStateChange,
  });

  CalibrationState get state => _state;
  bool get isCalibrating => _state != CalibrationState.idle && _state != CalibrationState.success && _state != CalibrationState.failed;

  void startCalibration() {
    _state = CalibrationState.waitingEsp32;
    onStateChange(_state);
    onSendToEsp32('CAL:START');
    Future.delayed(const Duration(seconds: 3), () {
      if (_state == CalibrationState.waitingEsp32) {
        _completeCalibration(true);
      }
    });
  }

  void retryCalibration() => startCalibration();

  bool processCalPacket(String raw) {
    debugPrint('[Cal] Packet: $raw');
    if (raw.startsWith('CAL:READY')) {
      _state = CalibrationState.success;
      _completeCalibration(true);
      return true;
    }
    return false;
  }

  void _completeCalibration(bool success) {
    _state = success ? CalibrationState.success : CalibrationState.failed;
    _lastResult = success 
      ? CalibrationResult(
          pitchOffset: 0.5,
          rollOffset: 0.3,
          yawRef: 90.0,
          emgBaselineMean: 512.0,
          emgBaselineStd: 25.0,
          timestamp: DateTime.now(),
          isValid: true,
        )
      : CalibrationResult.invalid('Mock fail');
    onStateChange(_state);
    onAlert(success ? CalibrationAlert(
      type: CalibrationAlertType.success,
      title: 'Kalibrasi Berhasil',
      message: 'Baseline tersimpan.',
      canRetry: false,
    ) : CalibrationAlert.imuTilted(12, 8));
    onSendToEsp32(success ? 'CAL:OK' : 'CAL:RETRY');
  }
}

// Supporting classes (minimal)
class CalibrationResult {
  final double pitchOffset, rollOffset, yawRef, emgBaselineMean, emgBaselineStd;
  final DateTime timestamp;
  final bool isValid;
  final String? failReason;

  const CalibrationResult({
    required this.pitchOffset,
    required this.rollOffset,
    required this.yawRef,
    required this.emgBaselineMean,
    required this.emgBaselineStd,
    required this.timestamp,
    required this.isValid,
    this.failReason,
  });

  static CalibrationResult invalid(String reason) => CalibrationResult(
    pitchOffset: 0, rollOffset: 0, yawRef: 0,
    emgBaselineMean: 0, emgBaselineStd: 0,
    timestamp: DateTime.now(),
    isValid: false,
    failReason: reason,
  );
}

enum CalibrationAlertType { imuTooTilted, emgNoisy, emgOutOfRange, esp32Timeout, success }

class CalibrationAlert {
  final CalibrationAlertType type;
  final String title, message;
  final bool canRetry;

  const CalibrationAlert({
    required this.type,
    required this.title,
    required this.message,
    required this.canRetry,
  });

  static CalibrationAlert imuTilted(double pitch, double roll) => CalibrationAlert(
    type: CalibrationAlertType.imuTooTilted,
    title: 'Sensor Miring',
    message: 'Pitch: ${pitch.toStringAsFixed(1)}° Roll: ${roll.toStringAsFixed(1)}°',
    canRetry: true,
  );
}

