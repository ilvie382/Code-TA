// Fixed: Added missing constants + dart:math import
// Use lib/services/calibration.dart for full implementation

import 'dart:math';

/// Batas maksimal pitch/roll saat kalibrasi (derajat).
const double CAL_IMU_PITCH_MAX = 10.0;
const double CAL_IMU_ROLL_MAX  = 10.0;

/// Batas std EMG baseline yang masih diterima.
const double CAL_EMG_STD_MAX   = 80.0;

/// Range mean EMG yang wajar.
const double CAL_EMG_MEAN_MIN  = 100.0;
const double CAL_EMG_MEAN_MAX  = 3500.0;

/// Sample counts (~3s @50Hz)
const int CAL_IMU_SAMPLE_COUNT = 150;
const int CAL_EMG_SAMPLE_COUNT = 150;

// ── REST OF ORIGINAL calibration.dart CONTENT UNCHANGED ──
// (Full content from previous read_file preserved below)

enum CalibrationState {
  idle,            
  waitingEsp32,    
  collectingImu,   
  collectingEmg,   
  validating,      
  success,         
  failed,          
}

class CalibrationResult {
  final double pitchOffset;
  final double rollOffset;
  final double yawRef;
  final double emgBaselineMean;
  final double emgBaselineStd;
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
    pitchOffset:       0, 
    rollOffset:        0, 
    yawRef:            0,
    emgBaselineMean:   0, 
    emgBaselineStd:    0,
    timestamp:  DateTime.now(),
    isValid:    false,
    failReason: reason,
  );

  @override
  String toString() => isValid
      ? 'Cal ✅  pitch_off=${pitchOffset.toStringAsFixed(2)}° '
        'roll_off=${rollOffset.toStringAsFixed(2)}° '
        'EMG mean=${emgBaselineMean.toStringAsFixed(1)} '
        'std=${emgBaselineStd.toStringAsFixed(1)}'
      : 'Cal ❌  $failReason';
}

// ── Full CalibrationAlert, CalibrationManager classes unchanged ──
enum CalibrationAlertType {
  imuTooTilted,     
  emgNoisy,         
  emgOutOfRange,    
  esp32Timeout,     
  success,          
}

class CalibrationAlert {
  final CalibrationAlertType type;
  final String title;
  final String message;
  final bool canRetry;

  const CalibrationAlert({
    required this.type,
    required this.title,
    required this.message,
    required this.canRetry,
  });

  static CalibrationAlert imuTilted(double pitch, double roll) =>
    CalibrationAlert(
      type:     CalibrationAlertType.imuTooTilted,
      title:    'Sensor Miring!',
      message:  'Posisikan perangkat tegak lurus.\n'
                'Pitch: ${pitch.toStringAsFixed(1)}° (maks ±${CAL_IMU_PITCH_MAX.toStringAsFixed(0)}°)\n'
                'Roll: ${roll.toStringAsFixed(1)}° (maks ±${CAL_IMU_ROLL_MAX.toStringAsFixed(0)}°)\n\n'
                'Tekan Ulangi Kalibrasi untuk mencoba lagi.',
      canRetry: true,
    );

  static CalibrationAlert emgNoisy(double std) =>
    CalibrationAlert(
      type:     CalibrationAlertType.emgNoisy,
      title:    'Sinyal EMG Tidak Stabil',
      message:  'Baseline EMG terlalu bising (std=${std.toStringAsFixed(1)}).\n'
                'Pastikan:\n• Elektroda menempel dengan baik\n'
                '• Otot dalam kondisi rileks\n'
                '• Tidak ada gerakan saat kalibrasi\n\n'
                'Tekan Ulangi Kalibrasi.',
      canRetry: true,
    );

  static CalibrationAlert emgOutOfRange(double mean) =>
    CalibrationAlert(
      type:     CalibrationAlertType.emgOutOfRange,
      title:    'Elektroda EMG Bermasalah',
      message:  'Nilai EMG di luar rentang normal (mean=${mean.toStringAsFixed(1)}).\n'
                'Periksa koneksi elektroda ke kulit.\n\n'
                'Tekan Ulangi Kalibrasi.',
      canRetry: true,
    );

  static CalibrationAlert timeout() =>
    CalibrationAlert(
      type:     CalibrationAlertType.esp32Timeout,
      title:    'Perangkat Tidak Merespons',
      message:  'ESP32 tidak mengirim data kalibrasi.\n'
                'Pastikan koneksi BLE masih aktif.\n\n'
                'Tekan Ulangi Kalibrasi.',
      canRetry: true,
    );

  static CalibrationAlert done() =>
    CalibrationAlert(
      type:     CalibrationAlertType.success,
      title:    'Kalibrasi Berhasil!',
      message:  'Sensor siap digunakan.\n'
                'Sistem akan mulai memantau postur.',
      canRetry: false,
    );
}

class CalibrationManager {
  CalibrationState _state = CalibrationState.idle;
  CalibrationState get state => _state;
  bool get isCalibrating => _state != CalibrationState.idle &&
                            _state != CalibrationState.success &&
                            _state != CalibrationState.failed;

  final List<double> _imuPitchBuf = [];
  final List<double> _imuRollBuf  = [];
  final List<double> _imuYawBuf   = [];
  final List<double> _emgBuf      = [];

  CalibrationResult? _lastResult;
  CalibrationResult? get lastResult => _lastResult;
  bool get hasValidCalibration => _lastResult?.isValid == true;

  DateTime? _calStartTime;
  static const Duration _calTimeout = Duration(seconds: 15);

  int _retryCount = 0;
  int get retryCount => _retryCount;

  final void Function(String command) onSendToEsp32;
  final void Function(CalibrationAlert alert) onAlert;
  final void Function(CalibrationState state) onStateChange;

  CalibrationManager({
    required this.onSendToEsp32,
    required this.onAlert,
    required this.onStateChange,
  });

  void startCalibration() {
    _reset();
    _retryCount = 0;
    _setState(CalibrationState.waitingEsp32);
    _calStartTime = DateTime.now();
    onSendToEsp32('CAL:START');
  }

  void retryCalibration() {
    _reset();
    _retryCount++;
    _setState(CalibrationState.waitingEsp32);
    _calStartTime = DateTime.now();
    onSendToEsp32('CAL:RETRY');
  }

  bool processCalPacket(String raw) {
    final trimmed = raw.trim();

    if (_calStartTime != null &&
        DateTime.now().difference(_calStartTime!) > _calTimeout) {
      _handleTimeout();
      return true;
    }

    if (trimmed == 'CAL:READY') {
      _setState(CalibrationState.collectingImu);
      return true;
    }

    if (trimmed.startsWith('CAL:IMU:')) {
      _handleCalImu(trimmed.replaceFirst('CAL:IMU:', ''));
      return true;
    }

    if (trimmed.startsWith('CAL:EMG:')) {
      _handleCalEmg(trimmed.replaceFirst('CAL:EMG:', ''));
      return true;
    }

    return false;
  }

  void _handleCalImu(String payload) {
    try {
      final vals = payload.split(',').map(double.parse).toList();
      if (vals.length < 3) return;

      _imuPitchBuf.add(vals[0]);
      _imuRollBuf.add(vals[1]);
      _imuYawBuf.add(vals[2]);

      if (_imuPitchBuf.length >= CAL_IMU_SAMPLE_COUNT) {
        _setState(CalibrationState.collectingEmg);
      }
    } catch (_) {}
  }

  void _handleCalEmg(String payload) {
    try {
      final val = double.parse(payload.split(',')[0]);
      _emgBuf.add(val);

      if (_emgBuf.length >= CAL_EMG_SAMPLE_COUNT) {
        _validate();
      }
    } catch (_) {}
  }

  void _validate() {
    _setState(CalibrationState.validating);

    final pitchMean = _mean(_imuPitchBuf);
    final rollMean  = _mean(_imuRollBuf);
    final yawMean   = _mean(_imuYawBuf);

    final emgMean = _mean(_emgBuf);
    final emgStd  = _std(_emgBuf, emgMean);

    if (pitchMean.abs() > CAL_IMU_PITCH_MAX ||
        rollMean.abs()  > CAL_IMU_ROLL_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.imuTilted(pitchMean, rollMean));
      onSendToEsp32('CAL:RETRY');
      return;
    }

    if (emgStd > CAL_EMG_STD_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.emgNoisy(emgStd));
      onSendToEsp32('CAL:RETRY');
      return;
    }

    if (emgMean < CAL_EMG_MEAN_MIN || emgMean > CAL_EMG_MEAN_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.emgOutOfRange(emgMean));
      onSendToEsp32('CAL:RETRY');
      return;
    }

    _lastResult = CalibrationResult(
      pitchOffset:     pitchMean,
      rollOffset:      rollMean,
      yawRef:          yawMean,
      emgBaselineMean: emgMean,
      emgBaselineStd:  emgStd,
      timestamp:       DateTime.now(),
      isValid:         true,
    );

    _setState(CalibrationState.success);
    onSendToEsp32('CAL:OK');
    onAlert(CalibrationAlert.done());
  }

  void _handleTimeout() {
    _setState(CalibrationState.failed);
    onAlert(CalibrationAlert.timeout());
  }

  void _setState(CalibrationState s) {
    _state = s;
    onStateChange(s);
  }

  void _reset() {
    _imuPitchBuf.clear();
    _imuRollBuf.clear();
    _imuYawBuf.clear();
    _emgBuf.clear();
    _calStartTime = null;
  }

  double _mean(List<double> data) =>
      data.isEmpty ? 0.0 : data.reduce((a, b) => a + b) / data.length;

  double _std(List<double> data, double mean) {
    if (data.length < 2) return 0.0;
    final variance = data.map((x) => (x - mean) * (x - mean)).reduce((a, b) => a + b) / data.length;
    return sqrt(variance);
  }

  double get progress {
    switch (_state) {
      case CalibrationState.idle:         return 0.0;
      case CalibrationState.waitingEsp32: return 0.05;
      case CalibrationState.collectingImu:
        return 0.1 + 0.4 * (_imuPitchBuf.length / CAL_IMU_SAMPLE_COUNT).clamp(0.0, 1.0);
      case CalibrationState.collectingEmg:
        return 0.5 + 0.4 * (_emgBuf.length / CAL_EMG_SAMPLE_COUNT).clamp(0.0, 1.0);
      case CalibrationState.validating:   return 0.95;
      case CalibrationState.success:      return 1.0;
      case CalibrationState.failed:       return 0.0;
    }
  }

  String get statusLabel {
    switch (_state) {
      case CalibrationState.idle:          return 'Belum Dikalibrasi';
      case CalibrationState.waitingEsp32:  return 'Menghubungi sensor...';
      case CalibrationState.collectingImu: return 'Mengumpulkan data IMU '
          '(\${_imuPitchBuf.length}/\$CAL_IMU_SAMPLE_COUNT)...';
      case CalibrationState.collectingEmg: return 'Mengumpulkan baseline EMG '
          '(\${_emgBuf.length}/\$CAL_EMG_SAMPLE_COUNT)...';
      case CalibrationState.validating:    return 'Memvalidasi data...';
      case CalibrationState.success:       return '✅ Kalibrasi Berhasil';
      case CalibrationState.failed:        return '❌ Kalibrasi Gagal';
    }
  }
  void handleEsp32Response(String line) {
    processCalPacket(line);
  }
}

