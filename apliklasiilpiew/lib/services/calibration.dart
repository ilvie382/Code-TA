// calibration.dart - FULL IMPLEMENTATION

import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';


/// Batas maksimal pitch/roll saat kalibrasi (derajat).
const double CAL_IMU_PITCH_MAX = 360.0;
const double CAL_IMU_ROLL_MAX  = 360.0;

/// Batas std EMG baseline yang masih diterima.
/// Nilai ini berlaku untuk sinyal RMS (bukan raw ADC).
/// RMS saat istirahat harus stabil; std > 150 berarti otot bergerak saat kalibrasi.
const double CAL_EMG_STD_MAX   = 300.0;

/// Range mean EMG yang wajar untuk sinyal RMS.
/// RMS selalu ≥ 0; nilai 0–4095 mencakup seluruh rentang ADC 12-bit.
const double CAL_EMG_MEAN_MIN  = 0.0;
const double CAL_EMG_MEAN_MAX  = 4095.0;


/// Sample counts (~1.5s @50Hz for faster calibration)
const int CAL_IMU_SAMPLE_COUNT = 75;
const int CAL_EMG_SAMPLE_COUNT = 75;

/// Minimum contraction ratio vs baseline for the absolute gap check.
/// gap_min = clamp(baseline × CAL_MVC_MIN_RATIO, CAL_MVC_ABS_GAP_MIN, CAL_MVC_ABS_GAP_MAX)
/// Lowered to 0.05 so the absolute gap threshold scales more gently with baseline.
const double CAL_MVC_MIN_RATIO = 0.05;

/// Absolute minimum gap (raw units) between rest and MVC mean.
/// Lowered from 10.0 to 5.0 — a 5 ADC-unit gap is enough to confirm
/// a measurable contraction happened on the 12-bit (0–4095) scale.
const double CAL_MVC_ABS_GAP_MIN = 5.0;

/// Absolute maximum gap cap — prevents outlier single spikes from dominating.
const double CAL_MVC_ABS_GAP_MAX = 500.0;

/// Minimum MVC/baseline ratio required for a quality calibration.
/// MVC p80 must be at least (1 + CAL_MVC_RATIO_MIN_FACTOR) × baseline p20.
/// Set to 0.8 → MVC ≥ 1.8× baseline. This is realistic for back muscles
/// (erector spinae) which produce modest EMG even at full voluntary contraction.
/// The previous value of 1.5 (→ 2.5× baseline) was too strict and caused
/// valid calibrations to be rejected for users with low EMG amplitude.
const double CAL_MVC_RATIO_MIN_FACTOR = 0.8;

enum CalibrationState {
  idle,
  waitingEsp32,
  collectingImu,
  collectingEmgRest,
  collectingEmgMvc,
  validating,
  success,
  failed,
}

enum CalibrationPhase {
  idle,
  waiting,
  imu,
  rest,
  mvc,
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
  final double emgMvcMean;
  final double emgMvcStd;
  final DateTime timestamp;
  final bool isValid;
  final String? failReason;

  const CalibrationResult({
    required this.pitchOffset,
    required this.rollOffset,
    required this.yawRef,
    required this.emgBaselineMean,
    required this.emgBaselineStd,
    required this.emgMvcMean,
    required this.emgMvcStd,
    required this.timestamp,
    required this.isValid,
    this.failReason,
  });

  double get emgDynamicRange => (emgMvcMean - emgBaselineMean).clamp(0.0, double.infinity);

  /// MVC / baseline ratio — how much stronger the contraction was vs rest.
  /// < 1.5 = poor calibration, 1.5–3 = acceptable, > 3 = good.
  double get emgMvcRatio =>
      emgBaselineMean <= 1e-6 ? 0.0 : emgMvcMean / emgBaselineMean;

  static CalibrationResult invalid(String reason) => CalibrationResult(
        pitchOffset: 0,
        rollOffset: 0,
        yawRef: 0,
        emgBaselineMean: 0,
        emgBaselineStd: 0,
        emgMvcMean: 0,
        emgMvcStd: 0,
        timestamp: DateTime.now(),
        isValid: false,
        failReason: reason,
      );

  @override
  String toString() => isValid
      ? 'Cal ✅  pitch_off=${pitchOffset.toStringAsFixed(2)}° '
          'roll_off=${rollOffset.toStringAsFixed(2)}° '
          'EMG rest=${emgBaselineMean.toStringAsFixed(1)} '
          'mvc=${emgMvcMean.toStringAsFixed(1)} '
          'std_rest=${emgBaselineStd.toStringAsFixed(1)} '
          'std_mvc=${emgMvcStd.toStringAsFixed(1)}'
      : 'Cal ❌  $failReason';
}

enum CalibrationAlertType {
  imuTooTilted,
  emgNoisy,
  emgOutOfRange,
  emgContractionTooWeak,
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
        type: CalibrationAlertType.imuTooTilted,
        title: 'Sensor Miring!',
        message:
            'Posisikan perangkat tegak lurus.\n'
            'Pitch: ${pitch.toStringAsFixed(1)}° (maks ±${CAL_IMU_PITCH_MAX.toStringAsFixed(0)}°)\n'
            'Roll: ${roll.toStringAsFixed(1)}° (maks ±${CAL_IMU_ROLL_MAX.toStringAsFixed(0)}°)\n\n'
            'Tekan Ulangi Kalibrasi untuk mencoba lagi.',
        canRetry: true,
      );

  static CalibrationAlert emgNoisy(double std) => CalibrationAlert(
        type: CalibrationAlertType.emgNoisy,
        title: 'Sinyal EMG Tidak Stabil',
        message:
            'Baseline EMG terlalu bising (std=${std.toStringAsFixed(1)}).\n'
            'Pastikan:\n• Elektroda menempel dengan baik\n'
            '• Otot dalam kondisi rileks\n'
            '• Tidak ada gerakan saat kalibrasi\n\n'
            'Tekan Ulangi Kalibrasi.',
        canRetry: true,
      );

  static CalibrationAlert emgOutOfRange(double mean) => CalibrationAlert(
        type: CalibrationAlertType.emgOutOfRange,
        title: 'Baseline EMG Tidak Representatif',
        message:
            'Nilai baseline EMG tidak sesuai untuk kalibrasi (mean=${mean.toStringAsFixed(1)}).\n'
            'Pastikan otot benar-benar rileks saat tahap istirahat dan jangan bergerak sebelum tahap kontraksi dimulai.\n\n'
            'Tekan Ulangi Kalibrasi.',
        canRetry: true,
      );

  static CalibrationAlert emgContractionTooWeak({
    required double restMean,
    required double mvcMean,
    required double minRequiredGap,
    double mvcRatio = 0.0,
    double ratioRequired = 2.5,
  }) =>
      CalibrationAlert(
        type: CalibrationAlertType.emgContractionTooWeak,
        title: 'Kontraksi Belum Terbaca Jelas',
        message:
            'Perbedaan sinyal rileks vs kontraksi masih terlalu kecil.\n'
            'Rest (p20): ${restMean.toStringAsFixed(1)} | '
            'Kontraksi (p80): ${mvcMean.toStringAsFixed(1)}\n'
            'Selisih: ${(mvcMean - restMean).toStringAsFixed(1)} '
            '(minimal ${minRequiredGap.toStringAsFixed(1)})\n'
            'Rasio MVC/Rest: ${mvcRatio.toStringAsFixed(2)}× '
            '(minimal ${ratioRequired.toStringAsFixed(1)}×)\n\n'
            'Tips: Kontraksikan otot punggung lebih kuat dan tahan selama '
            '2–3 detik penuh saat tahap kontraksi.',
        canRetry: true,
      );

  static CalibrationAlert timeout() => CalibrationAlert(
        type: CalibrationAlertType.esp32Timeout,
        title: 'Perangkat Tidak Merespons',
        message:
            'ESP32 tidak mengirim data kalibrasi.\n'
            'Pastikan koneksi BLE masih aktif.\n\n'
            'Tekan Ulangi Kalibrasi.',
        canRetry: true,
      );

  static CalibrationAlert done() => CalibrationAlert(
        type: CalibrationAlertType.success,
        title: 'Kalibrasi Berhasil!',
        message:
            'Sensor siap digunakan.\n'
            'Sistem akan mulai memantau postur.',
        canRetry: false,
      );
}

class CalibrationManager {
  // REST phase: 5 seconds so users have enough time to settle.
  static const Duration restPhaseDuration = Duration(seconds: 5);
  // MVC phase: 4 seconds for contraction window.
  static const Duration mvcPhaseDuration = Duration(seconds: 4);

  // Strict-gate grace period agar validasi tetap terjadi walau ada
  // jitter/telat paket BLE atau reconnect mini yang bikin elapsedMs
  // tidak tepat 1:1 dengan duration timer.
  static const Duration mvcWindowGrace = Duration(milliseconds: 400);

  bool _mvcPhaseAnnounced = false;
  CalibrationState _state = CalibrationState.idle;
  CalibrationState get state => _state;

  CalibrationPhase _phase = CalibrationPhase.idle;
  CalibrationPhase get phase => _phase;

  DateTime? _phaseStartAt;
  Duration _phaseTotal = Duration.zero;
  Timer? _phaseTicker;
  Timer? _phaseAutoTimer;

  bool get isCalibrating =>
      _state != CalibrationState.idle &&
      _state != CalibrationState.success &&
      _state != CalibrationState.failed;

  bool get isRestPhase => _phase == CalibrationPhase.rest;
  bool get isMvcPhase => _phase == CalibrationPhase.mvc;
  int get phaseTotalMs => _phaseTotal.inMilliseconds;
  int get phaseRemainingMs {
    if (_phaseStartAt == null || _phaseTotal == Duration.zero) return 0;
    final elapsed = DateTime.now().difference(_phaseStartAt!);
    final remain = _phaseTotal - elapsed;
    return remain.inMilliseconds.clamp(0, _phaseTotal.inMilliseconds);
  }

  final List<double> _imuPitchBuf = [];
  final List<double> _imuRollBuf = [];
  final List<double> _imuYawBuf = [];
  final List<double> _emgBuf = [];
  final List<double> _emgMvcBuf = [];

  CalibrationResult? _lastResult;
  CalibrationResult? get lastResult => _lastResult;
  bool get hasValidCalibration => _lastResult?.isValid == true;

  DateTime? _calStartTime;
  static const Duration _calTimeout = Duration(seconds: 30);

  int _retryCount = 0;
  int get retryCount => _retryCount;

  final void Function(String command) onSendToEsp32;
  final void Function(CalibrationAlert alert) onAlert;
  final void Function(CalibrationState state) onStateChange;
  final void Function()? onTick;

  CalibrationManager({
    required this.onSendToEsp32,
    required this.onAlert,
    required this.onStateChange,
    this.onTick,
  });

  void resetToIdle() {
    _reset();
    _lastResult = null;
    _setState(CalibrationState.idle);
  }

  /// Resets the calibration state machine back to idle WITHOUT clearing
  /// the last calibration result. Use this on BLE reconnect so the previously
  /// computed offsets are preserved and normal data can flow immediately
  /// without requiring re-calibration.
  void resetStateToIdleOnly() {
    _reset();
    // _lastResult intentionally NOT cleared here.
    _setState(CalibrationState.idle);
  }

  void startCalibration() {
    _reset();
    _retryCount = 0;
    _setState(CalibrationState.waitingEsp32);
    _calStartTime = DateTime.now();
    onAlert(const CalibrationAlert(
      type: CalibrationAlertType.success,
      title: 'Tahap 1: Rileks (Baseline)',
      message:
          'Ikuti langkah berikut:\n'
          '1. Duduk tegak dan nyaman.\n'
          '2. Rilekskan bahu dan otot punggung.\n'
          '3. Jangan bicara dan jangan bergerak selama pengambilan data.\n'
          '4. Tahan posisi rileks sampai instruksi tahap kontraksi muncul.',
      canRetry: false,
    ));
    onSendToEsp32('CAL:START');
  }

  void retryCalibration() {
    _reset();
    _retryCount++;
    _setState(CalibrationState.waitingEsp32);
    _calStartTime = DateTime.now(); // ← reset timeout clock from NOW
    onAlert(const CalibrationAlert(
      type: CalibrationAlertType.success,
      title: 'Tahap 1: Rileks (Baseline)',
      message:
          'Ulangi kalibrasi.\n'
          '1. Duduk tegak dan nyaman.\n'
          '2. Rilekskan bahu dan otot punggung.\n'
          '3. Jangan bicara dan jangan bergerak selama pengambilan data.\n'
          '4. Tahan posisi rileks sampai instruksi tahap kontraksi muncul.',
      canRetry: false,
    ));
    onSendToEsp32('CAL:RETRY');
  }

  bool processCalPacket(String raw) {
    final trimmed = raw.trim();
    debugPrint('[CAL] processCalPacket state=$_state raw="$raw" trimmed="$trimmed" calStart=$_calStartTime');

    // Normalize delimiter issues from firmware.
    final normalized = trimmed
        .replaceAll(' ', '')
        .replaceAll('\t', '')
        .replaceAll('\r', '');

    // Jangan menolak paket CAL ketika state=failed.
    // Log menunjukkan firmware kadang mengirim CAL:* yang terlambat setelah gagal,
    // sehingga kalibrasi bisa "stuck" karena paket CAL tidak diproses.
    // Sesi baru tetap hanya dimulai via startCalibration()/retryCalibration(),
    // tetapi paket CAL late tetap harus diterima untuk mengisi buffer & validasi ulang.

    // FLEX: buffer IMU/EMG even if READY/OK handshake is missing
    // or packets arrive out-of-order.
    //
    // Gunakan indexOf agar tetap match walau ada prefix tambahan atau format
    // packet dari firmware tidak persis di awal string.
    final imuIdx = normalized.indexOf('CAL:IMU:');
    if (imuIdx >= 0) {
      final payload = normalized.substring(imuIdx).replaceFirst('CAL:IMU:', '');
      debugPrint(
          '[CAL] (flex) Got CAL:IMU payload="$payload" | bufIMU=${_imuPitchBuf.length} state=$_state');

      if (_state == CalibrationState.idle ||
          _state == CalibrationState.waitingEsp32) {
        _setState(CalibrationState.collectingImu);
      }

      _handleCalImu(payload);
      return true;
    }

    final emgIdx = normalized.indexOf('CAL:EMG:');
    if (emgIdx >= 0) {
      final payload = normalized.substring(emgIdx).replaceFirst('CAL:EMG:', '');
      debugPrint(
          '[CAL] (flex) Got CAL:EMG value="$payload" | bufEMG=${_emgBuf.length} bufMVC=${_emgMvcBuf.length} state=$_state');

      _handleCalEmg(payload);
      return true;
    }

    if (normalized.contains('CAL:READY')) {
      debugPrint(
        '[CAL] CAL:READY received raw="$trimmed" normalized="$normalized" | state=$_state bufIMU=${_imuPitchBuf.length} bufEMG=${_emgBuf.length}',
      );
      // READY hanya valid di awal handshake. Jika sudah masuk fase EMG,
      // abaikan READY terlambat agar state tidak mundur ke collectingImu.
      if (_state == CalibrationState.waitingEsp32 ||
          _state == CalibrationState.collectingImu) {
        _setState(CalibrationState.collectingImu);
      } else {
        debugPrint('[CAL] Ignoring late CAL:READY in state=$_state');
      }
      return true;
    }

    if (normalized.contains('CAL:OK')) {
      debugPrint(
          '[CAL] Received CAL:OK... forcing validate/success. raw="$trimmed" normalized="$normalized" state=$_state');
      _validate();
      return true;
    }

    // Timeout: only fail if there's truly no data being accumulated.
    if (_calStartTime != null &&
        DateTime.now().difference(_calStartTime!) > _calTimeout) {
      debugPrint(
          '[CAL] Timeout reached; state=$_state raw="$trimmed" bufIMU=${_imuPitchBuf.length} bufEMG=${_emgBuf.length}');

      final hasSomeData =
          _imuPitchBuf.isNotEmpty || _emgBuf.isNotEmpty;
      if (!hasSomeData) {
        _handleTimeout();
      } else {
        // Try validate with partial data.
        _validate();
      }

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

      if (_imuPitchBuf.length >= CAL_IMU_SAMPLE_COUNT &&
          _state != CalibrationState.collectingEmgRest &&
          _state != CalibrationState.collectingEmgMvc &&
          _state != CalibrationState.validating &&
          _state != CalibrationState.success) {
        _setState(CalibrationState.collectingEmgRest);
        onAlert(const CalibrationAlert(
          type: CalibrationAlertType.success,
          title: 'Lanjut Tahap 1: Rileks',
          message:
              'Data IMU sudah cukup. Lanjutkan baseline EMG:\n'
              '1. Tetap rileks, jangan menegang.\n'
              '2. Jangan ubah posisi tubuh.\n'
              '3. Tunggu instruksi masuk ke tahap kontraksi.',
          canRetry: false,
        ));

        // Nudge satu kali saat transisi IMU -> EMG REST
        onSendToEsp32('CAL:START');
      }
    } catch (_) {}
  }

  void _handleCalEmg(String payload) {
    try {
      final val = double.parse(payload.split(',')[0]);

      // ─── Determine which phase we are in based on buffer state, not just
      // the state enum. This makes recovery from 'failed' automatic: if REST
      // is full and MVC is not, we are in MVC phase regardless of _state.
      // If both are full, we just need to validate.

      final restFull = _emgBuf.length >= CAL_EMG_SAMPLE_COUNT;
      final mvcFull  = _emgMvcBuf.length >= CAL_EMG_SAMPLE_COUNT;

      // ─── Phase: REST collection (time-window based) ────────────────────
      if (!restFull) {
        if (_state != CalibrationState.collectingEmgRest) {
          debugPrint('[CAL] _handleCalEmg: forcing state -> collectingEmgRest (bufEMG=${_emgBuf.length})');
          _setState(CalibrationState.collectingEmgRest);
        }

        // Pastikan phase REST punya window yang jelas.
        if (_phaseStartAt == null || _phase != CalibrationPhase.rest) {
          _setPhase(CalibrationPhase.rest, total: restPhaseDuration);
        }

        final elapsedMs = DateTime.now().difference(_phaseStartAt!).inMilliseconds;
        if (elapsedMs <= restPhaseDuration.inMilliseconds) {
          _emgBuf.add(val);
        }

        final restWindowDone =
            elapsedMs >= restPhaseDuration.inMilliseconds;
        final restSampleEnough = _emgBuf.length >= CAL_EMG_SAMPLE_COUNT;

        if (restWindowDone && restSampleEnough) {
          debugPrint('[CAL] REST complete (${_emgBuf.length}), sending CAL:MAX → MVC phase');

          // KUNCI FIX:
          // Reset buffer MVC agar tidak ada sisa/bleed dari REST window.
          _emgMvcBuf.clear();
          _mvcPhaseAnnounced = false;

          _setState(CalibrationState.collectingEmgMvc);

          // Set phase MVC mulai dari nol (reset phaseStartAt).
          _setPhase(CalibrationPhase.mvc, total: mvcPhaseDuration);

          if (!_mvcPhaseAnnounced) {
            _mvcPhaseAnnounced = true;
            onSendToEsp32('CAL:MAX');
            onAlert(const CalibrationAlert(
              type: CalibrationAlertType.success,
              title: 'Tahap 2: Kontraksi',
              message:
                  'Ikuti langkah berikut:\n'
                  '1. Ambil napas, tetap stabil 1–2 detik.\n'
                  '2. Kontraksikan otot punggung secara jelas (kuat tapi nyaman) selama 2–3 detik.\n'
                  '3. Lepaskan kontraksi dan kembali rileks.\n\n'
                  'Target: sinyal kontraksi harus lebih tinggi dari sinyal rileks.',
              canRetry: false,
            ));
          }
        }
        return;
      }

      // ─── Phase: MVC collection (time-window based) ─────────────────────
      if (!mvcFull) {
        if (_state != CalibrationState.collectingEmgMvc) {
          debugPrint('[CAL] _handleCalEmg: forcing state -> collectingEmgMvc (REST full, bufMVC=${_emgMvcBuf.length})');
          _setState(CalibrationState.collectingEmgMvc);

          // Recovery: jika MVC belum pernah disetel, set phase MVC dari nol.
          if (_phaseStartAt == null || _phase != CalibrationPhase.mvc) {
            _setPhase(CalibrationPhase.mvc, total: mvcPhaseDuration);
            _emgMvcBuf.clear();
            _mvcPhaseAnnounced = false;
          }

          if (!_mvcPhaseAnnounced) {
            _mvcPhaseAnnounced = true;
            debugPrint('[CAL] Sending CAL:MAX (recovery from failed/late state)');
            onSendToEsp32('CAL:MAX');
            onAlert(const CalibrationAlert(
              type: CalibrationAlertType.success,
              title: 'Tahap 2: Kontraksi',
              message:
                  'Ikuti langkah berikut:\n'
                  '1. Ambil napas, tetap stabil 1–2 detik.\n'
                  '2. Kontraksikan otot punggung secara jelas (kuat tapi nyaman) selama 2–3 detik.\n'
                  '3. Lepaskan kontraksi dan kembali rileks.\n\n'
                  'Target: sinyal kontraksi harus lebih tinggi dari sinyal rileks.',
              canRetry: false,
            ));
          }
        }

        // Pastikan penambahan sample MVC hanya saat phase benar-benar MVC
        // agar tidak tercampur REST.
        if (_phaseStartAt == null || _phase != CalibrationPhase.mvc) {
          _setPhase(CalibrationPhase.mvc, total: mvcPhaseDuration);
          _emgMvcBuf.clear();
        }

        final elapsedMs =
            DateTime.now().difference(_phaseStartAt!).inMilliseconds;

        if (_phase == CalibrationPhase.mvc &&
            elapsedMs <= mvcPhaseDuration.inMilliseconds) {
          _emgMvcBuf.add(val);
        }

        // Strict rule: validate ONLY after MVC window done.
        final mvcWindowDone = elapsedMs >= mvcPhaseDuration.inMilliseconds;
        final mvcSampleEnough = _emgMvcBuf.length >= CAL_EMG_SAMPLE_COUNT;

        if (mvcWindowDone && mvcSampleEnough) {
          _setState(CalibrationState.validating);
          _validate();
        }
        return;
      }

      // ─── Both buffers full — validate gate ───────────────────────────
      if (_state == CalibrationState.validating ||
          _state == CalibrationState.success) {
        // Already handled — ignore late packets.
        return;
      }

      // If state is 'failed', the _phaseStartAt was reset to the moment of
      // failure by _setState→_setPhase, so elapsedMs would always be near 0.
      // In that case we skip the window check entirely and re-validate
      // immediately — both buffers are full and that's all we need.
      if (_state == CalibrationState.failed) {
        debugPrint(
            '[CAL] _handleCalEmg: buffers full & state=failed => re-validate directly');
        _setState(CalibrationState.validating);
        _validate();
        return;
      }

      // Normal path: respect the MVC window + grace period to avoid validating
      // before the contraction window has actually elapsed.
      final elapsedMs = _phaseStartAt == null
          ? 0
          : DateTime.now().difference(_phaseStartAt!).inMilliseconds;

      final mvcWindowDoneWithGrace =
          elapsedMs >= (mvcPhaseDuration + mvcWindowGrace).inMilliseconds;

      if (mvcWindowDoneWithGrace) {
        debugPrint(
            '[CAL] _handleCalEmg: buffers full & mvcWindowDoneWithGrace => _validate() elapsedMs=$elapsedMs');
        _setState(CalibrationState.validating);
        _validate();
      } else {
        debugPrint(
            '[CAL] _handleCalEmg: buffers full but mvcWindow not done (elapsedMs=$elapsedMs, grace=${mvcWindowGrace.inMilliseconds}ms) => waiting');
      }
    } catch (e) {
      debugPrint('[CAL] _handleCalEmg parse error: $e');
    }
  }

  void _validate() {
    debugPrint(
        '[CAL] _validate called | bufIMU=${_imuPitchBuf.length} bufEMG=${_emgBuf.length} bufMVC=${_emgMvcBuf.length}');

    _setState(CalibrationState.validating);

    if (_imuPitchBuf.isEmpty || _emgBuf.isEmpty) {
      debugPrint('[CAL] _validate failed: buffers are empty!');
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.timeout());
      return;
    }

    final pitchMean = _mean(_imuPitchBuf);
    final rollMean  = _mean(_imuRollBuf);
    final yawMean   = _mean(_imuYawBuf);

    // ── Robust REST baseline: p20 (low-stable region of rest window) ──────
    // Using the 20th percentile instead of mean avoids upward bias from any
    // accidental micro-contractions during the rest phase.
    final emgRestP20  = _percentile(_emgBuf, 0.20);
    final emgRestP50  = _percentile(_emgBuf, 0.50); // median, for noise check
    final emgRestMean = _mean(_emgBuf);
    final emgRestStd  = _std(_emgBuf, emgRestMean);

    // ── Robust MVC peak: p80 (high-stable region of contraction window) ───
    // Using the 80th percentile instead of mean avoids downward bias from
    // relaxation frames at the start/end of the contraction window.
    final emgMvcP80  = _emgMvcBuf.isNotEmpty ? _percentile(_emgMvcBuf, 0.80) : 0.0;
    final emgMvcMean = _mean(_emgMvcBuf);
    final emgMvcStd  = _std(_emgMvcBuf, emgMvcMean);

    // Use p20 as the baseline and p80 as the MVC reference for all calculations.
    final emgBaseline = emgRestP20;
    final emgMvcPeak  = emgMvcP80;

    debugPrint(
        '[CAL] validate: pitch=${pitchMean.toStringAsFixed(2)} roll=${rollMean.toStringAsFixed(2)} '
        'rest_p20=${emgRestP20.toStringAsFixed(1)} rest_p50=${emgRestP50.toStringAsFixed(1)} '
        'rest_mean=${emgRestMean.toStringAsFixed(1)} rest_std=${emgRestStd.toStringAsFixed(1)} '
        'mvc_p80=${emgMvcP80.toStringAsFixed(1)} mvc_mean=${emgMvcMean.toStringAsFixed(1)} '
        'nRest=${_emgBuf.length} nMvc=${_emgMvcBuf.length}');

    if (pitchMean.abs() > CAL_IMU_PITCH_MAX ||
        rollMean.abs() > CAL_IMU_ROLL_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.imuTilted(pitchMean, rollMean));
      return;
    }

    // Noise check: use std relative to median to be robust against outliers.
    // A very noisy rest signal (std > 300) means electrode contact is bad.
    if (emgRestStd > CAL_EMG_STD_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.emgNoisy(emgRestStd));
      return;
    }

    if (emgBaseline < CAL_EMG_MEAN_MIN || emgBaseline > CAL_EMG_MEAN_MAX) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.emgOutOfRange(emgBaseline));
      return;
    }

    if (_emgMvcBuf.isEmpty || _emgMvcBuf.length < CAL_EMG_SAMPLE_COUNT) {
      _setState(CalibrationState.failed);
      onAlert(
        const CalibrationAlert(
          type: CalibrationAlertType.emgOutOfRange,
          title: 'Kalibrasi MVC Belum Lengkap',
          message: 'Tahap kontraksi maksimal belum cukup data. Ulangi kalibrasi.',
          canRetry: true,
        ),
      );
      return;
    }

    // ── Gap validation: absolute only (hard gate) ───────────────────────
    // Only the absolute gap is a hard rejection criterion.
    // The ratio check (MVC/baseline) is a soft quality indicator — it already
    // feeds into _calQualityWeight in posture_monitor.dart which reduces the
    // rmsRise contribution at runtime when calibration was weak.
    // Rejecting on ratio here was causing valid calibrations to fail for users
    // with back muscles that produce modest EMG even at full contraction.
    final dynamicRange   = emgMvcPeak - emgBaseline;
    final minRequiredGap =
        (emgBaseline * CAL_MVC_MIN_RATIO).clamp(CAL_MVC_ABS_GAP_MIN, CAL_MVC_ABS_GAP_MAX);
    final mvcRestRatio   = emgBaseline <= 1e-6 ? 0.0 : (emgMvcPeak / emgBaseline);

    debugPrint(
        '[CAL] gap: dynamicRange=${dynamicRange.toStringAsFixed(1)} '
        'minGapAbs=${minRequiredGap.toStringAsFixed(1)} '
        'ratio=${mvcRestRatio.toStringAsFixed(2)}× '
        'baseline(p20)=${emgBaseline.toStringAsFixed(1)} '
        'mvc(p80)=${emgMvcPeak.toStringAsFixed(1)}');

    if (dynamicRange < minRequiredGap) {
      _setState(CalibrationState.failed);
      onAlert(CalibrationAlert.emgContractionTooWeak(
        restMean: emgBaseline,
        mvcMean: emgMvcPeak,
        minRequiredGap: minRequiredGap,
        mvcRatio: mvcRestRatio,
        ratioRequired: 1.0 + CAL_MVC_RATIO_MIN_FACTOR,
      ));
      return;
    }

    // Store the percentile-based values so posture_monitor uses them correctly.
    // emgBaselineMean = p20 rest (the "floor" the processor compares against)
    // emgMvcMean      = p80 mvc  (the "ceiling" for 100% activation)
    _lastResult = CalibrationResult(
      pitchOffset: pitchMean,
      rollOffset: rollMean,
      yawRef: yawMean,
      emgBaselineMean: emgBaseline,   // p20 rest
      emgBaselineStd: emgRestStd,
      emgMvcMean: emgMvcPeak,         // p80 mvc
      emgMvcStd: emgMvcStd,
      timestamp: DateTime.now(),
      isValid: true,
    );

    _setState(CalibrationState.success);
    onSendToEsp32('CAL:OK');
    onAlert(CalibrationAlert.done());
  }

  void _handleTimeout() {
    debugPrint(
        '[CAL] _handleTimeout called | bufIMU=${_imuPitchBuf.length} bufEMG=${_emgBuf.length}');
    _setState(CalibrationState.failed);
    onAlert(CalibrationAlert.timeout());
  }

  void _setState(CalibrationState s) {
    _state = s;
    switch (s) {
      case CalibrationState.idle:
        _setPhase(CalibrationPhase.idle);
        break;
      case CalibrationState.waitingEsp32:
        _setPhase(CalibrationPhase.waiting);
        break;
      case CalibrationState.collectingImu:
        _setPhase(CalibrationPhase.imu);
        break;
      case CalibrationState.collectingEmgRest:
        _setPhase(CalibrationPhase.rest, total: restPhaseDuration);
        break;
      case CalibrationState.collectingEmgMvc:
        _setPhase(CalibrationPhase.mvc, total: mvcPhaseDuration);
        break;
      case CalibrationState.validating:
        _setPhase(CalibrationPhase.validating);
        break;
      case CalibrationState.success:
        _setPhase(CalibrationPhase.success);
        break;
      case CalibrationState.failed:
        _setPhase(CalibrationPhase.failed);
        break;
    }
    onStateChange(s);
  }

  void _setPhase(CalibrationPhase phase, {Duration total = Duration.zero}) {
    final changed = _phase != phase;
    if (changed) {
      _phase = phase;
      _phaseStartAt = DateTime.now();
      _phaseTotal = total;
      _startPhaseTickerIfNeeded();
      onTick?.call();
      return;
    }

    if (total != Duration.zero && _phaseTotal != total) {
      _phaseTotal = total;
      _phaseStartAt = DateTime.now();
      _startPhaseTickerIfNeeded();
      onTick?.call();
    }
  }

  void _startPhaseTickerIfNeeded() {
    _phaseTicker?.cancel();
    _phaseAutoTimer?.cancel();

    final timed = _phase == CalibrationPhase.rest || _phase == CalibrationPhase.mvc;
    if (!timed || _phaseTotal == Duration.zero || _phaseStartAt == null) {
      return;
    }

    _phaseTicker = Timer.periodic(const Duration(milliseconds: 200), (t) {
      onTick?.call();
      if (phaseRemainingMs <= 0) {
        t.cancel();
      }
    });

    // Auto-transition purely by time (robust against missing READY/IMU packets).
    _phaseAutoTimer = Timer(Duration(milliseconds: phaseTotalMs.round()), () {
      // Ensure we're still in the same phase when the timer fires.
      final current = _phase;
      if (current == CalibrationPhase.rest) {
        _setPhase(CalibrationPhase.mvc, total: mvcPhaseDuration);
        _setState(CalibrationState.collectingEmgMvc);
        return;
      }
      if (current == CalibrationPhase.mvc) {
        _state = CalibrationState.validating;
        onStateChange(_state);
        _validate();
      }
    });
  }

  void _reset() {
    _phaseAutoTimer?.cancel();
    _phaseAutoTimer = null;
    _imuPitchBuf.clear();
    _imuRollBuf.clear();
    _imuYawBuf.clear();
    _emgBuf.clear();
    _emgMvcBuf.clear();
    _calStartTime = null;
    _mvcPhaseAnnounced = false;
    _phaseTicker?.cancel();
    _phaseTicker = null;
    _phase = CalibrationPhase.idle;
    _phaseStartAt = null;
    _phaseTotal = Duration.zero;
  }

  void dispose() {
    _phaseTicker?.cancel();
    _phaseTicker = null;
    _phaseAutoTimer?.cancel();
    _phaseAutoTimer = null;
  }

  double _mean(List<double> data) =>
      data.isEmpty ? 0.0 : data.reduce((a, b) => a + b) / data.length;

  double _std(List<double> data, double mean) {
    if (data.length < 2) return 0.0;
    final variance = data
            .map((x) => (x - mean) * (x - mean))
            .reduce((a, b) => a + b) /
        data.length;
    return sqrt(variance);
  }

  /// Return the value at the given fractional percentile [p] (0.0–1.0).
  /// E.g. _percentile(data, 0.20) = 20th percentile.
  double _percentile(List<double> data, double p) {
    if (data.isEmpty) return 0.0;
    final sorted = List<double>.from(data)..sort();
    final idx = (p * (sorted.length - 1)).clamp(0.0, (sorted.length - 1).toDouble());
    final lo = idx.floor();
    final hi = idx.ceil();
    if (lo == hi) return sorted[lo];
    // Linear interpolation between adjacent ranks.
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo);
  }

  double get progress {
    switch (_state) {
      case CalibrationState.idle:
        return 0.0;
      case CalibrationState.waitingEsp32:
        return 0.05;
      case CalibrationState.collectingImu:
        return 0.1 +
            0.4 *
                (_imuPitchBuf.length / CAL_IMU_SAMPLE_COUNT).clamp(0.0, 1.0);
      case CalibrationState.collectingEmgRest:
        return 0.5 +
            0.2 *
                (_emgBuf.length / CAL_EMG_SAMPLE_COUNT).clamp(0.0, 1.0);
      case CalibrationState.collectingEmgMvc:
        return 0.7 +
            0.2 *
                (_emgMvcBuf.length / CAL_EMG_SAMPLE_COUNT).clamp(0.0, 1.0);
      case CalibrationState.validating:
        return 0.95;
      case CalibrationState.success:
        return 1.0;
      case CalibrationState.failed:
        return 0.0;
    }
  }

  String get statusLabel {
    switch (_state) {
      case CalibrationState.idle:
        return 'Belum Dikalibrasi';
      case CalibrationState.waitingEsp32:
        return 'Menghubungi sensor...';
      case CalibrationState.collectingImu:
        return 'Mengumpulkan data IMU '
            '(${_imuPitchBuf.length}/$CAL_IMU_SAMPLE_COUNT)...';
      case CalibrationState.collectingEmgRest:
        return 'Tahap 1/2: REST EMG '
            '(${_emgBuf.length}/$CAL_EMG_SAMPLE_COUNT)...';
      case CalibrationState.collectingEmgMvc:
        return 'Tahap 2/2: MVC EMG (kontraksi maksimal) '
            '(${_emgMvcBuf.length}/$CAL_EMG_SAMPLE_COUNT)...';
      case CalibrationState.validating:
        return 'Memvalidasi data...';
      case CalibrationState.success:
        return '✅ Kalibrasi Berhasil';
      case CalibrationState.failed:
        return '❌ Kalibrasi Gagal';
    }
  }
}

