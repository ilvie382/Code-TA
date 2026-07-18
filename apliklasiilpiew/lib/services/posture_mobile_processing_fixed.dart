// Rule-based posture processor without CNN/TFLite.
// This file intentionally avoids any model loading or inference path.

import 'dart:math';
import 'calibration.dart';

const int IMU_WINDOW = 50;
const int IMU_FEATURES = 6;

const int NUM_CLASSES = 4;
const int EMG_STAT_WINDOW = 200;
const int INITIAL_REFERENCE_SAMPLE_COUNT = 60;
const double COMPLEMENTARY_FILTER_ALPHA = 0.15;   // heavy smoothing — was 0.60
const double REFERENCE_TOLERANCE_DEG = 8.0;        // wider deadzone — was 5.0
const double HYSTERESIS_MARGIN_DEG = 3.0;          // wider hysteresis — was 2.0
const double MAX_DEVIATION_FOR_SCORE = 30.0;
const double POSTURE_ALERT_SHORT_SEC = 10.0;
const double POSTURE_ALERT_MONITOR_SEC = 30.0;
const double POSTURE_ALERT_LEVEL1_SEC = 30.0;
const double POSTURE_ALERT_LEVEL2_SEC = 60.0;
const double POSTURE_ALERT_LEVEL3_SEC = 120.0;

// Minimum consecutive samples before a class change is accepted.
// At 20Hz this means the posture must hold for at least 1.5s before
// the decision flips — prevents jitter from single-sample spikes.
const int DECISION_CONFIRMATION_SAMPLES = 30; // 1.5s @20Hz

const List<String> POSTURE_LABELS = [
  'normal',
  'miring ringan',
  'miring sedang',
  'miring berat',
];

const Set<int> BAD_POSTURE_CLASSES = {1, 2, 3};
const double CNN_CONFIDENCE_THRESHOLD = 0.6;

const double WEIGHT_IMU = 0.7;
const double WEIGHT_EMG = 0.3;

class Esp32Packet {
  final double pitch;
  final double roll;
  final double yaw;
  final double emgRaw;
  final double emgActivityPct;

  Esp32Packet({
    required this.pitch,
    required this.roll,
    required this.yaw,
    required this.emgRaw,
    this.emgActivityPct = 0.0,
  });

  static Esp32Packet? parse(String raw) {
    try {
      final parts = raw.trim().split('|');
      if (parts.length < 2) return null;

      final imuStr = parts[0].replaceFirst('IMU:', '');
      final emgStr = parts[1].replaceFirst('EMG:', '').trim();

      final imu = imuStr.split(',').map(double.parse).toList();
      if (imu.length < 3) return null;

      final emgParts = emgStr.split(',').map(double.parse).toList();
      
      return Esp32Packet(
        pitch: imu[0],
        roll: imu[1],
        yaw: imu[2],
        emgRaw: emgParts[0],
        emgActivityPct: emgParts.length > 1 ? emgParts[1] : 0.0,
      );
    } catch (e) {
      print('[PARSE FAIL] raw="$raw" err=$e');
      return null;
    }
  }

  @override
  String toString() => 'Esp32Packet(pitch=$pitch, roll=$roll, yaw=$yaw, emgRaw=$emgRaw)';
}

class ComplementaryFilter {
  final double alpha;
  double _pitch = 0.0;
  double _roll = 0.0;

  ComplementaryFilter({this.alpha = COMPLEMENTARY_FILTER_ALPHA});

  void update(double rawPitch, double rawRoll) {
    _pitch = (_pitch * (1.0 - alpha)) + (rawPitch * alpha);
    _roll = (_roll * (1.0 - alpha)) + (rawRoll * alpha);
  }

  double get pitch => _pitch;
  double get roll => _roll;

  void reset() {
    _pitch = 0.0;
    _roll = 0.0;
  }
}

class ImuCnnProcessor {
  bool _isLoaded = false;
  final List<List<double>> _buffer = [];
  final List<double> _mean = [0.00, 0.00, 180.00, 5.00, 5.00, 3.00];
  final List<double> _std = [20.00, 15.00, 90.00, 10.00, 15.00, 10.00];

  final ComplementaryFilter _filter = ComplementaryFilter();

  CalibrationResult? _calResult;
  double _pitchOffset = 0.0;
  double _rollOffset = 0.0;
  double _yawRef = 0.0;
  double _referencePitchOffset = 0.0;
  double _referenceRollOffset = 0.0;
  double _lastPitch = 0.0;
  double _lastRoll = 0.0;
  double _lastDeviationMagnitude = 0.0;
  int _lastClassIndex = 0;
  String _lastSide = 'none';
  final List<double> _deviationHistory = [];
  DateTime? _deviationStartTime;
  DateTime? _insideToleranceStartTime;
  double _sustainedDeviationDurationSec = 0.0;
  int _alertLevel = 0;
  String _alertMessage = 'normal movement';

  int _prevClassIndexLog = 0;
  int _prevAlertLevelLog = 0;

  // Confirmation counters — a class change only takes effect after
  // DECISION_CONFIRMATION_SAMPLES consecutive samples agree with the
  // candidate class. Prevents single-sample jitter from flipping decisions.
  int _pendingClassIndex = 0;
  int _pendingConfirmCount = 0;
  String _pendingSide = 'none';

  bool _isCollectingInitialReference = true;
  bool _hasInitialReference = false;
  final List<double> _initialPitchSamples = [];
  final List<double> _initialRollSamples = [];

  void updateCalibration(CalibrationResult result) {
    if (!result.isValid) return;
    _calResult = result;
    _pitchOffset = result.pitchOffset;
    _rollOffset = result.rollOffset;
    _yawRef = result.yawRef;
  }

  int get bufferLength => _buffer.length;
  bool get hasEnoughData => _buffer.length >= IMU_WINDOW;
  double get lastFilteredPitch => _lastPitch;
  double get lastFilteredRoll => _lastRoll;
  bool get isCollectingInitialReference => _isCollectingInitialReference;
  bool get hasInitialReference => _hasInitialReference;

  Future<void> loadModel() async {
    _isLoaded = true;
    _isCollectingInitialReference = true;
    _hasInitialReference = false;
    _initialPitchSamples.clear();
    _initialRollSamples.clear();
    _filter.reset();
    _calResult = null;
    print('[IMU CAL] duduklah dalam posisi benar selama beberapa detik untuk kalibrasi awal');
  }

  void addSample(Esp32Packet packet) {
    // Firmware remapEulerToGravityUpY already applies the correct frame.
    // Use packet values directly — no additional remap here.
    final double rawPitch = packet.pitch;
    final double rawRoll  = packet.roll;

    // Heavy complementary filter (alpha=0.15) to suppress per-sample jitter.
    // Madgwick on ESP32 does orientation fusion, but BLE values still jitter.
    _filter.update(rawPitch, rawRoll);

    final double filteredPitch = _filter.pitch;
    final double filteredRoll  = _filter.roll;

    // Always use filtered values — the old bypass-if-abs>=0.5 effectively
    // disabled the filter for any non-trivial movement.
    final double effectivePitch = filteredPitch;
    final double effectiveRoll  = filteredRoll;

    if (_isCollectingInitialReference) {
      if (_calResult != null && _calResult!.isValid) {
        _isCollectingInitialReference = false;
        _hasInitialReference = true;
        _referencePitchOffset = 0.0;
        _referenceRollOffset = 0.0;
      } else {
        _initialPitchSamples.add(effectivePitch);
        _initialRollSamples.add(effectiveRoll);

        if (_initialPitchSamples.length >= INITIAL_REFERENCE_SAMPLE_COUNT) {
          final pitchRef = _initialPitchSamples.reduce((a, b) => a + b) / _initialPitchSamples.length;
          final rollRef = _initialRollSamples.reduce((a, b) => a + b) / _initialRollSamples.length;
          _referencePitchOffset = pitchRef;
          _referenceRollOffset = rollRef;
          _hasInitialReference = true;
          _isCollectingInitialReference = false;
          print('[IMU CAL] referensi awal siap: pitchRef=${pitchRef.toStringAsFixed(2)} rollRef=${rollRef.toStringAsFixed(2)}');
        }
      }
    }

    double pitch = effectivePitch;
    double roll  = effectiveRoll;
    double yaw   = packet.yaw;

    if (_calResult != null && _calResult!.isValid) {
      yaw = packet.yaw - _yawRef;
      // ESP32 applies pitch/roll offsets internally; no subtraction here.
    } else if (_hasInitialReference) {
      pitch = effectivePitch - _referencePitchOffset;
      roll  = effectiveRoll  - _referenceRollOffset;
    }

    _lastPitch = pitch;
    _lastRoll  = roll;
    _lastDeviationMagnitude = sqrt(pitch * pitch + roll * roll);

    // ── Raw candidate class ──────────────────────────────────────────────
    // enterThreshold: how far must we deviate to START detecting tilt
    // exitThreshold:  how close must we return to CLEAR tilt detection
    final double enterThreshold = REFERENCE_TOLERANCE_DEG + HYSTERESIS_MARGIN_DEG; // 11°
    final double exitThreshold  = REFERENCE_TOLERANCE_DEG - HYSTERESIS_MARGIN_DEG; // 5°

    int rawClass;
    if (_lastClassIndex == 0) {
      if (_lastDeviationMagnitude >= enterThreshold) {
        if (_lastDeviationMagnitude < 14.0)      rawClass = 1;
        else if (_lastDeviationMagnitude < 22.0) rawClass = 2;
        else                                     rawClass = 3;
      } else {
        rawClass = 0;
      }
    } else {
      if (_lastDeviationMagnitude < exitThreshold) {
        rawClass = 0;
      } else {
        if (_lastDeviationMagnitude < 14.0)      rawClass = 1;
        else if (_lastDeviationMagnitude < 22.0) rawClass = 2;
        else                                     rawClass = 3;
      }
    }

    // ── Direction: combine pitch (depan/belakang) + roll (kiri/kanan) ───────
    // pitch > 0 = condong depan, pitch < 0 = condong belakang
    // roll  > 0 = miring kiri,   roll  < 0 = miring kanan
    // Pick the dominant axis to name the direction clearly.
    String rawSide;
    final absPitch = pitch.abs();
    final absRoll  = roll.abs();
    if (absPitch > absRoll) {
      // Predominantly pitch deviation (forward/backward).
      // Sign convention (after firmware remapEulerToGravityUpY):
      //   pitch < 0 → body leans forward  (condong depan)
      //   pitch > 0 → body leans backward (condong belakang)
      // Previously had pitch>0→'depan' which was terbalik; flipped here.
      rawSide = pitch < 0 ? 'depan' : 'belakang';
    } else {
      // Predominantly roll deviation (left/right)
      rawSide = roll > 0 ? 'kiri' : 'kanan';
    }
    // Keep hysteresis: only switch direction after threshold
    if (_lastSide != 'none') {
      final prevPitch = (_lastSide == 'depan' || _lastSide == 'belakang');
      final prevRoll  = (_lastSide == 'kiri'  || _lastSide == 'kanan');
      if (prevPitch && absPitch < 2.0) rawSide = _lastSide;
      if (prevRoll  && absRoll  < 2.0) rawSide = _lastSide;
    }

    // ── Confirmation gate ────────────────────────────────────────────────
    // A class change is accepted only after DECISION_CONFIRMATION_SAMPLES
    // consecutive samples agree. At 20 Hz this is ~1.5 s of stable posture
    // before the decision flips, eliminating momentary noise spikes.
    if (rawClass == _pendingClassIndex) {
      _pendingConfirmCount++;
      // Update side continuously once we have a few samples confirming direction
      if (_pendingConfirmCount > 5) _pendingSide = rawSide;
    } else {
      _pendingClassIndex   = rawClass;
      _pendingConfirmCount = 1;
      _pendingSide         = rawSide;
    }

    int classIndex = _lastClassIndex;
    String side    = _lastSide == 'none' ? rawSide : _lastSide;

    if (_pendingConfirmCount >= DECISION_CONFIRMATION_SAMPLES) {
      classIndex = _pendingClassIndex;
      side       = _pendingSide;
    }

    _lastClassIndex = classIndex;
    _lastSide = classIndex == 0 ? 'none' : side;

    final bool isOutside = classIndex > 0;

    // Slouch Timer with 2-second recovery grace period
    if (isOutside) {
      _insideToleranceStartTime = null;
      if (_deviationStartTime == null) {
        _deviationStartTime = DateTime.now();
      }
      _sustainedDeviationDurationSec = DateTime.now().difference(_deviationStartTime!).inMilliseconds / 1000.0;
    } else {
      if (_deviationStartTime != null) {
        _insideToleranceStartTime ??= DateTime.now();
        final insideDurationSec = DateTime.now().difference(_insideToleranceStartTime!).inSeconds;
        if (insideDurationSec >= 2) {
          _deviationStartTime = null;
          _insideToleranceStartTime = null;
          _sustainedDeviationDurationSec = 0.0;
        }
      } else {
        _insideToleranceStartTime = null;
        _sustainedDeviationDurationSec = 0.0;
      }
    }

    final alertState = ImuCnnProcessor.evaluateAlertState(
      isOutsideTolerance: isOutside,
      sustainedDurationSec: _sustainedDeviationDurationSec,
    );
    _alertLevel = alertState.level;
    _alertMessage = alertState.message;

    // Log key state changes only to reduce noise
    if (classIndex != _prevClassIndexLog || _alertLevel != _prevAlertLevelLog) {
      print('[IMU STATE CHANGE] class=$_prevClassIndexLog->$classIndex side=$side dev=${_lastDeviationMagnitude.toStringAsFixed(2)} alert=$_prevAlertLevelLog->$_alertLevel');
      _prevClassIndexLog = classIndex;
      _prevAlertLevelLog = _alertLevel;
    }

    _deviationHistory.add(_lastDeviationMagnitude);
    if (_deviationHistory.length > IMU_WINDOW) {
      _deviationHistory.removeAt(0);
    }

    final magnitude = _lastDeviationMagnitude;
    final leanAngle = pitch.abs();
    final rollAbs = roll.abs();
    final raw = [pitch, roll, yaw, magnitude, leanAngle, rollAbs];
    _buffer.add(_zNorm(raw));
    if (_buffer.length > IMU_WINDOW) _buffer.removeAt(0);
  }

  List<double> _zNorm(List<double> raw) => List.generate(
        IMU_FEATURES,
        (i) => (raw[i] - _mean[i]) / (_std[i] == 0 ? 1.0 : _std[i]),
      );

  ImuResult? infer() {
    if (!_isLoaded || !hasEnoughData || !_hasInitialReference) {
      return null;
    }

    final isOutside = _lastClassIndex > 0;
    final qualityScore = _calculateQualityScore(_lastDeviationMagnitude);
    final qualityCategory = _calculateQualityCategory(_lastDeviationMagnitude);

    int classIndex = _lastClassIndex;
    // Build direction label: depan/belakang/kiri/kanan + severity
    String dirLabel;
    if (_lastSide == 'none' || _lastSide.isEmpty) {
      dirLabel = classIndex == 0 ? 'tegak' : 'miring';
    } else {
      final severity = classIndex == 1 ? 'ringan' : classIndex == 2 ? 'sedang' : 'berat';
      dirLabel = 'condong $_lastSide $severity';
    }
    String label = classIndex == 0 ? 'upright' : dirLabel;

    double confidence;
    if (classIndex == 0) {
      confidence = 0.85;
    } else if (classIndex == 1) {
      confidence = 0.80;
    } else if (classIndex == 2) {
      confidence = 0.84;
    } else {
      confidence = 0.90;
    }

    final double p0 = classIndex == 0 ? confidence : 0.0;
    final double p1 = classIndex == 1 ? confidence : 0.0;
    final double p2 = classIndex == 2 ? confidence : 0.0;
    final double p3 = classIndex == 3 ? confidence : 0.0;

    return ImuResult(
      classIndex: classIndex,
      label: label,
      confidence: confidence,
      probabilities: [p0, p1, p2, p3],
      qualityScore: qualityScore,
      qualityCategory: qualityCategory,
      deviationMagnitude: _lastDeviationMagnitude,
      alertLevel: _alertLevel,
      alertMessage: _alertMessage,
      sustainedDurationSec: _sustainedDeviationDurationSec,
      isOutsideTolerance: isOutside,
    );
  }

  double _calculateQualityScore(double deviationMagnitude) {
    final clampedDeviation = deviationMagnitude.clamp(0.0, MAX_DEVIATION_FOR_SCORE);
    return ((1.0 - (clampedDeviation / MAX_DEVIATION_FOR_SCORE)) * 100.0).clamp(0.0, 100.0);
  }

  String _calculateQualityCategory(double deviationMagnitude) {
    if (deviationMagnitude <= REFERENCE_TOLERANCE_DEG) {
      return 'Excellent';
    }
    if (deviationMagnitude <= 10.0) {
      return 'Good';
    }
    if (deviationMagnitude <= 15.0) {
      return 'Fair';
    }
    return 'Poor';
  }

  static PostureHysteresisState evaluateHysteresisState({
    required int currentClassIndex,
    required double effectiveAngleDeg,
    required double deviationMagnitude,
  }) {
    final double safeUpperBound = REFERENCE_TOLERANCE_DEG + HYSTERESIS_MARGIN_DEG;
    final double recoveryLowerBound = REFERENCE_TOLERANCE_DEG - (HYSTERESIS_MARGIN_DEG / 2.0);

    final bool isCurrentlyTilted = currentClassIndex > 0;

    if (isCurrentlyTilted) {
      if (effectiveAngleDeg <= recoveryLowerBound) {
        return const PostureHysteresisState(
          classIndex: 0,
          label: 'normal',
        );
      }

      if (effectiveAngleDeg < 12.0) {
        return const PostureHysteresisState(
          classIndex: 1,
          label: 'miring ringan',
        );
      }
      if (effectiveAngleDeg < 20.0) {
        return const PostureHysteresisState(
          classIndex: 2,
          label: 'miring sedang',
        );
      }
      return const PostureHysteresisState(
        classIndex: 3,
        label: 'miring berat',
      );
    }

    if (effectiveAngleDeg >= safeUpperBound) {
      if (effectiveAngleDeg < 12.0) {
        return const PostureHysteresisState(
          classIndex: 1,
          label: 'miring ringan',
        );
      }
      if (effectiveAngleDeg < 20.0) {
        return const PostureHysteresisState(
          classIndex: 2,
          label: 'miring sedang',
        );
      }
      return const PostureHysteresisState(
        classIndex: 3,
        label: 'miring berat',
      );
    }

    return const PostureHysteresisState(
      classIndex: 0,
      label: 'normal',
    );
  }

  static PostureAlertState evaluateAlertState({
    required bool isOutsideTolerance,
    required double sustainedDurationSec,
  }) {
    if (!isOutsideTolerance) {
      return const PostureAlertState(
        level: 0,
        shouldWarn: false,
        message: 'normal movement',
        sustainedDurationSec: 0.0,
        isOutsideTolerance: false,
      );
    }

    if (sustainedDurationSec < POSTURE_ALERT_SHORT_SEC) {
      return PostureAlertState(
        level: 0,
        shouldWarn: false,
        message: 'normal movement',
        sustainedDurationSec: sustainedDurationSec,
        isOutsideTolerance: true,
      );
    }

    if (sustainedDurationSec < POSTURE_ALERT_LEVEL1_SEC) {
      return PostureAlertState(
        level: 0,
        shouldWarn: false,
        message: 'monitoring posture',
        sustainedDurationSec: sustainedDurationSec,
        isOutsideTolerance: true,
      );
    }

    if (sustainedDurationSec < POSTURE_ALERT_LEVEL2_SEC) {
      return PostureAlertState(
        level: 1,
        shouldWarn: true,
        message: 'warning level 1',
        sustainedDurationSec: sustainedDurationSec,
        isOutsideTolerance: true,
      );
    }

    if (sustainedDurationSec < POSTURE_ALERT_LEVEL3_SEC) {
      return PostureAlertState(
        level: 2,
        shouldWarn: true,
        message: 'warning level 2',
        sustainedDurationSec: sustainedDurationSec,
        isOutsideTolerance: true,
      );
    }

    return PostureAlertState(
      level: 3,
      shouldWarn: true,
      message: 'warning level 3',
      sustainedDurationSec: sustainedDurationSec,
      isOutsideTolerance: true,
    );
  }

  /// Reset internal window & timing state.
  ///
  /// Penting: jangan reset pitch/roll offset hasil kalibrasi,
  /// karena itu akan membuat classifier mengabaikan preference kalibrasi.
  void reset() {
    _buffer.clear();
    _lastPitch = 0.0;
    _lastRoll = 0.0;
    _lastDeviationMagnitude = 0.0;
    _lastClassIndex = 0;
    _lastSide = 'none';
    _deviationHistory.clear();
    _deviationStartTime = null;
    _insideToleranceStartTime = null;
    _sustainedDeviationDurationSec = 0.0;
    _alertLevel = 0;
    _alertMessage = 'normal movement';
    _filter.reset();
    _pendingClassIndex   = 0;
    _pendingConfirmCount = 0;
    _pendingSide         = 'none';

    _prevClassIndexLog = 0;
    _prevAlertLevelLog = 0;

    if (_calResult == null || !_calResult!.isValid) {
      _initialPitchSamples.clear();
      _initialRollSamples.clear();
      _isCollectingInitialReference = true;
      _hasInitialReference = false;
      _referencePitchOffset = 0.0;
      _referenceRollOffset = 0.0;
    } else {
      _isCollectingInitialReference = false;
      _hasInitialReference = true;
      _referencePitchOffset = 0.0;
      _referenceRollOffset = 0.0;
    }
  }
}

class PostureHysteresisState {
  final int classIndex;
  final String label;

  const PostureHysteresisState({
    required this.classIndex,
    required this.label,
  });
}

class PostureAlertState {
  final int level;
  final bool shouldWarn;
  final String message;
  final double sustainedDurationSec;
  final bool isOutsideTolerance;

  const PostureAlertState({
    required this.level,
    required this.shouldWarn,
    required this.message,
    required this.sustainedDurationSec,
    required this.isOutsideTolerance,
  });
}

class ImuResult {
  final int classIndex;
  final String label;
  final double confidence;
  final List<double> probabilities;
  final double qualityScore;
  final String qualityCategory;
  final double deviationMagnitude;
  final int alertLevel;
  final String alertMessage;
  final double sustainedDurationSec;
  final bool isOutsideTolerance;

  ImuResult({
    required this.classIndex,
    required this.label,
    required this.confidence,
    required this.probabilities,
    required this.qualityScore,
    required this.qualityCategory,
    required this.deviationMagnitude,
    required this.alertLevel,
    required this.alertMessage,
    required this.sustainedDurationSec,
    required this.isOutsideTolerance,
  });

  bool get isConfident => confidence >= CNN_CONFIDENCE_THRESHOLD;
  bool get isBadPosture => BAD_POSTURE_CLASSES.contains(classIndex);
}

enum EMGStatus { normal }
class EMGResult { final double zScore; EMGResult({required this.zScore}); bool get isMuscleStressed => zScore > 2.0; }
class FusionResult { final RiskLevel riskLevel; FusionResult({required this.riskLevel}); }
enum RiskLevel { low, medium, high }

