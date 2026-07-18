import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../services/calibration.dart';
import '../services/posture_mobile_processing_fixed.dart' as posture;
import 'emg_frequency_analysis.dart';

// ESP32 BLE UUIDs — harus cocok dengan define di firmware main.ino:
//   #define SERVICE_UUID      "12345678-1234-1234-1234-1234567890ab"
//   #define CHARACTERISTIC_TX "abcd1234-5678-1234-5678-abcdef123456"  (NOTIFY)
//   #define CHARACTERISTIC_RX "dcba4321-8765-4321-8765-fedcba654321"  (WRITE)
const String kEspServiceUuid = '12345678-1234-1234-1234-1234567890ab';
// TX = characteristic yang ESP32 kirim data (NOTIFY) → Flutter subscribeToCharacteristic
const String kEspTxUuid = 'abcd1234-5678-1234-5678-abcdef123456';
// RX = characteristic yang Flutter kirim perintah ke ESP32 (WRITE)
const String kEspRxUuid = 'dcba4321-8765-4321-8765-fedcba654321';



class Esp32Packet {
  final double pitch, roll, yaw;
  final double emgRaw;
  final double emgActivityPct;
  final bool isCalibration;
  final String? calType; // 'IMU' or 'EMG' for calibration packets

  Esp32Packet({
    required this.pitch,
    required this.roll,
    required this.yaw,
    required this.emgRaw,
    this.emgActivityPct = 0.0,
    this.isCalibration = false,
    this.calType,
  });

  static Esp32Packet? parse(String raw) {
    try {
      final line = raw.trim();

      // Calibration packets: CAL:IMU:p,r,y or CAL:EMG:raw or CAL:READY
      if (line.startsWith('CAL:')) {
        final calParts = line.split(':');

        // CAL:READY
        if (line == 'CAL:READY') {
          return Esp32Packet(
            pitch: 0.0,
            roll: 0.0,
            yaw: 0.0,
            emgRaw: 0.0,
            isCalibration: true,
            calType: 'READY',
          );
        }

        // CAL:IMU:...
        if (calParts.length >= 4) {
          final type = calParts[1]; // IMU or EMG
          final payload = calParts.sublist(2).join(':');

          if (type == 'IMU') {
            final imu = payload.split(',').map(double.parse).toList();
            if (imu.length >= 3) {
              return Esp32Packet(
                pitch: imu[0],
                roll: imu[1],
                yaw: imu[2],
                emgRaw: 0.0,
                isCalibration: true,
                calType: 'IMU',
              );
            }
          } else if (type == 'EMG') {
            final emgRaw = double.parse(payload);
            return Esp32Packet(
              pitch: 0.0,
              roll: 0.0,
              yaw: 0.0,
              emgRaw: emgRaw,
              isCalibration: true,
              calType: 'EMG',
            );
          }
        }
        return null;
      }

      // Normal data packets: IMU:pitch,roll,yaw|EMG:raw
      final parts = line.split('|');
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
        isCalibration: false,
      );
    } catch (_) {
      return null;
    }
  }
}

class PostureMonitor {
  final FlutterReactiveBle _ble = FlutterReactiveBle();

  String? _targetId;

  StreamSubscription<ConnectionStateUpdate>? _connectSub;
  StreamSubscription<List<int>>? _txNotifSub;

  QualifiedCharacteristic? _txChar;
  QualifiedCharacteristic? _rxChar;

  final StringBuffer _rxBuffer = StringBuffer();

  final StreamController<Map<String, dynamic>> _dataController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<DeviceConnectionState> _connectionStateController =
      StreamController<DeviceConnectionState>.broadcast();
  Stream<DeviceConnectionState> get connectionStateStream =>
      _connectionStateController.stream;
  DeviceConnectionState _lastConnectionState =
      DeviceConnectionState.disconnected;
  late final PostureMonitorProcessor _processor;

  CalibrationManager? _calibration;
  CalibrationAlert? _lastCalibrationAlert;

  DateTime? _lastCalSkipLog;

  // Flags to handle calibration/reconnect churn safely.
  bool _userRequestedCalibration = false;
  DateTime? _lastAutoRetryAt;
  int _autoRetryCount = 0;

  // Kalau kalibrasi tidak pernah menerima paket CAL:* (karena timeout stream / reconnect),
  // kita retry otomatis supaya UI tidak “mengunci” di waitingEsp32.
  Timer? _calNoPacketTimer;
  bool _calReceivedAnyPacketSinceStart = false;

  static const int _maxAutoRetry = 3;
  static const Duration _minRetryGap = Duration(seconds: 5);


  bool get isConnected => _txNotifSub != null;

  int _calibrationHardGuardUntilEpochMs = 0;

  // Hard-guard agar timeout/reconnect tidak memutus stream saat kalibrasi
  // sedang berlangsung tapi state/phase belum sempat sinkron (paket CAL bisa
  // partial/out-of-order).
  bool get isCalibrating {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final calibActive = _calibration?.isCalibrating ?? false;
    return calibActive || nowMs <= _calibrationHardGuardUntilEpochMs;
  }
  CalibrationResult? get lastCalibration => _calibration?.lastResult;
  CalibrationPhase get calibrationPhase => _calibration?.phase ?? CalibrationPhase.idle;
  int get calibrationPhaseRemainingMs => _calibration?.phaseRemainingMs ?? 0;
  int get calibrationPhaseTotalMs => _calibration?.phaseTotalMs ?? 0;
  String? get calibrationTitle => _lastCalibrationAlert?.title;
  String? get calibrationGuide => _lastCalibrationAlert?.message;

  Stream<Map<String, dynamic>> get dataStream => _dataController.stream;

  PostureMonitor() {
    _processor = PostureMonitorProcessor(onEmit: emitModule1Data);
    _processor.connectionStateStream.listen((state) {
      _connectionStateController.add(state);
    });

    _calibration = CalibrationManager(
      onSendToEsp32: _sendCommand,
      onAlert: (alert) {
        _lastCalibrationAlert = alert;
        debugPrint('[CAL] ${alert.title}: ${alert.message}');
      },
      onStateChange: (state) {
        debugPrint('[CAL] State: $state');
        _dataController.add({
          'is_heartbeat': true,
          'line': 'CAL:STATE:$state',
        });
        if (state == CalibrationState.success && _calibration?.lastResult != null) {
          _processor.updateCalibration(_calibration!.lastResult!);
        }

        // ── Auto-retry on failure ──────────────────────────────────────────
        // When calibration fails AND the failure was triggered by the user
        // (not a reconnect), automatically retry up to _maxAutoRetry times
        // after a 2-second pause. This lets users who didn't contract hard
        // enough get a second chance without manually tapping retry.
        //
        // Conditions that block auto-retry:
        //   1. Already retried _maxAutoRetry (3) times — stop and let user decide.
        //   2. Not _userRequestedCalibration — don't loop on background failures.
        //   3. _lastAutoRetryAt within _minRetryGap (5 s) — debounce.
        if (state == CalibrationState.failed && _userRequestedCalibration) {
          final now = DateTime.now();
          final gapOk = _lastAutoRetryAt == null ||
              now.difference(_lastAutoRetryAt!) >= _minRetryGap;

          if (_autoRetryCount < _maxAutoRetry && gapOk) {
            _autoRetryCount++;
            _lastAutoRetryAt = now;
            final attempt = _autoRetryCount;
            debugPrint(
              '[CAL AutoRetry] Attempt $attempt/$_maxAutoRetry — '
              'retrying in 2 s',
            );

            // Emit a hint so the UI can show "Auto-retrying in 2 s..."
            _dataController.add({
              'is_heartbeat': true,
              'line': 'CAL:AUTO_RETRY:$attempt',
            });

            Future.delayed(const Duration(seconds: 2), () {
              // Guard: only retry if we're still in a failed state
              // (user may have manually tapped retry already).
              final currentState = _calibration?.state;
              if (currentState == CalibrationState.failed ||
                  currentState == CalibrationState.idle) {
                _calibrationHardGuardUntilEpochMs = DateTime.now()
                    .add(const Duration(seconds: 25))
                    .millisecondsSinceEpoch;
                _calibration?.retryCalibration();
                _dataController.add({'is_heartbeat': true, 'line': 'CAL:RETRY'});
              }
            });
          } else if (_autoRetryCount >= _maxAutoRetry) {
            debugPrint(
              '[CAL AutoRetry] Max retries ($_maxAutoRetry) reached. '
              'User must retry manually.',
            );
            _dataController.add({
              'is_heartbeat': true,
              'line': 'CAL:MAX_RETRY_REACHED',
            });
          }
        }
      },
      onTick: () {
        _dataController.add({
          'is_heartbeat': true,
          'line': 'CAL:TICK:${_calibration?.phaseRemainingMs ?? 0}',
        });
      },
    );

    _init();
  }

  Future<void> _init() async {
    await _processor.initialize();
  }

  Future<bool> _checkPermissions() async {
    try {
      if (Platform.isAndroid) {
        final status = await <Permission>[
          Permission.bluetoothScan,
          Permission.bluetoothConnect,
          Permission.location,
        ].request();
        return status.values.every((s) => s.isGranted);
      }
      return true;
    } catch (e) {
      debugPrint('[PostureMonitor] Permission check error: $e');
      return false;
    }
  }

  Future<bool> connect({String? mac}) async {
    if (!await _checkPermissions()) {
      debugPrint('[PostureMonitor] Missing Bluetooth/Location permissions');
      return false;
    }

    final target = mac ?? _targetId;
    if (target == null || target.isEmpty) {
      debugPrint('[PostureMonitor] No target BLE id provided');
      return false;
    }

    _targetId = target;
    final notifCompleter = Completer<bool>();

    try {
      await _cleanup(full: true);
      _rxBuffer.clear();
      // Preserve the last calibration result across reconnects.
      // resetToIdle() clears lastResult, forcing re-calibration every reconnect.
      _calibration?.resetStateToIdleOnly();
      await Future.delayed(const Duration(milliseconds: 800));

      final connectStream = _ble.connectToDevice(
        id: target,
        connectionTimeout: const Duration(seconds: 12),
      );

      _connectSub = connectStream.listen(
        (update) async {
          final state = update.connectionState;
          _lastConnectionState = state;
          _connectionStateController.add(state);

          if (state == DeviceConnectionState.disconnected) {
            // During calibration: do a partial cleanup only (don't tear down
            // the notification subscription reference) so the CalibrationManager
            // state is preserved and the UI can show the correct retry prompt.
            final wasCalibrating = _calibration?.isCalibrating ?? false;
            await _cleanup(full: !wasCalibrating);
            if (!notifCompleter.isCompleted) notifCompleter.complete(false);
          }

          if (state != DeviceConnectionState.connected) return;

          try {
            try {
              await _ble.requestMtu(deviceId: target, mtu: 247);
            } catch (e) {
              debugPrint('[PostureMonitor] MTU request failed: $e');
            }

            final discoveredServices = await _ble.discoverServices(target);
            final serviceUuid = Uuid.parse(kEspServiceUuid);
            final rxUuid = Uuid.parse(kEspRxUuid);
            final txUuid = Uuid.parse(kEspTxUuid);

            DiscoveredService? targetService;
            for (final service in discoveredServices) {
              if (service.serviceId == serviceUuid) {
                targetService = service;
                break;
              }
            }

            if (targetService == null) {
              debugPrint('[PostureMonitor] Service $kEspServiceUuid not found; using fallback discovery');
            }

            QualifiedCharacteristic? resolvedRxChar;
            QualifiedCharacteristic? resolvedTxChar;

            if (targetService != null) {
              for (final characteristic in targetService.characteristics) {
                if (characteristic.characteristicId == rxUuid) {
                  resolvedRxChar = QualifiedCharacteristic(
                    deviceId: target,
                    characteristicId: characteristic.characteristicId,
                    serviceId: targetService.serviceId,
                  );
                }
                if (characteristic.characteristicId == txUuid) {
                  resolvedTxChar = QualifiedCharacteristic(
                    deviceId: target,
                    characteristicId: characteristic.characteristicId,
                    serviceId: targetService.serviceId,
                  );
                }
              }
            }

            if (resolvedRxChar == null) {
              resolvedRxChar = QualifiedCharacteristic(
                deviceId: target,
                characteristicId: rxUuid,
                serviceId: serviceUuid,
              );
            }
            if (resolvedTxChar == null) {
              resolvedTxChar = QualifiedCharacteristic(
                deviceId: target,
                characteristicId: txUuid,
                serviceId: serviceUuid,
              );
            }

            _rxChar = resolvedRxChar;
            _txChar = resolvedTxChar;

            await _txNotifSub?.cancel();
            _txNotifSub = _ble
                .subscribeToCharacteristic(_txChar!)
                .listen(_onNotificationData, onError: (e) {
              debugPrint('[PostureMonitor] notif error: $e');
              if (!(_calibration?.isCalibrating ?? false)) {
                _cleanup(full: false);
              }
            });

            if (!notifCompleter.isCompleted) notifCompleter.complete(true);
          } catch (e) {
            if (!notifCompleter.isCompleted) notifCompleter.complete(false);
            debugPrint('[PostureMonitor] connected but setup failed: $e');
          }
        },
        onError: (e) {
          _lastConnectionState = DeviceConnectionState.disconnected;
          _connectionStateController.add(DeviceConnectionState.disconnected);
          _cleanup(full: false);
          if (!notifCompleter.isCompleted) notifCompleter.complete(false);
        },
      );

      return notifCompleter.future.timeout(
        // Use a fixed generous timeout for all connections.
        // The calibration-state check here was unreliable because calibration
        // is started AFTER the connection is already established, so
        // _calibration.isCalibrating is always false at connect time.
        const Duration(seconds: 30),

        onTimeout: () {
          if (!notifCompleter.isCompleted) {
            _cleanup(full: true);
            return false;
          }
          return true;
        },
      );
    } catch (e) {
      _lastConnectionState = DeviceConnectionState.disconnected;
      _connectionStateController.add(DeviceConnectionState.disconnected);
      debugPrint('[PostureMonitor] connect failed: $e');
      return false;
    }
  }

  Future<void> _cleanup({bool full = false}) async {
    try {
      await _txNotifSub?.cancel();
    } catch (_) {}
    _txNotifSub = null;

    if (full) {
      try {
        await _connectSub?.cancel();
      } catch (_) {}
      _connectSub = null;
      _rxChar = null;
      _txChar = null;
    }
  }

  void _sendCommand(String cmd) {
    final target = _targetId;
    final rx = _rxChar;
    if (target == null || rx == null) return;

    final msg = '$cmd\n';
    final bytes = utf8.encode(msg);

    final char = QualifiedCharacteristic(
      deviceId: target,
      serviceId: Uuid.parse(kEspServiceUuid),
      characteristicId: Uuid.parse(kEspRxUuid),
    );

    _ble
        .writeCharacteristicWithoutResponse(char, value: bytes)
        .catchError((e) => debugPrint('[PostureMonitor] write error for "$cmd": $e'));
  }

  void _onNotificationData(List<int> data) {
    final chunk = utf8.decode(data, allowMalformed: true);
    _rxBuffer.write(chunk);

    while (true) {
      final buf = _rxBuffer.toString();
      final newlineIndex = buf.indexOf('\n');
      if (newlineIndex == -1) break;

      final line = buf.substring(0, newlineIndex).trim();
      final rest = buf.substring(newlineIndex + 1);
      _rxBuffer.clear();
      _rxBuffer.write(rest);

      if (line.isEmpty) continue;
      _handleLine(line);
    }
  }

  void _handleLine(String line) {
    final normalized = line.trim();

    // DEBUG: lihat apakah paket IMU benar-benar masuk
    if (normalized.isNotEmpty) {
      // limit jumlah log biar tidak spam
      if (normalized.startsWith('IMU:') ||
          normalized.contains('IMU:') ||
          normalized.startsWith('CAL:')) {
        debugPrint('[RX] line=$normalized');
      }
    }

    // Always process calibration packets, even if calibration state is "failed".
    // This prevents calibration from getting stuck when firmware sends CAL:* late
    // during reconnect / partial packet windows.
    if (normalized.contains('CAL:')) {
      debugPrint('[RX CAL-LIKE] $normalized');
      debugPrint(
        '[RX CAL-LIKE] prefixCheck: READY=${normalized.startsWith('CAL:READY')} IMU=${normalized.startsWith('CAL:IMU:')} EMG=${normalized.startsWith('CAL:EMG:')} OK=${normalized.startsWith('CAL:OK')}\nrawLine="$line"',
      );

      // Extend the hard guard every time a CAL packet arrives. This keeps
      // isCalibrating == true (and prevents stream timeout / watchdog offline)
      // even when the CalibrationManager state is 'failed' — the firmware is
      // still actively sending data and may trigger a re-validate at any moment.
      _calibrationHardGuardUntilEpochMs =
          DateTime.now().add(const Duration(seconds: 15)).millisecondsSinceEpoch;

      final accepted = _calibration?.processCalPacket(normalized) ?? false;
      debugPrint('[CAL Manager] accepted "$normalized" = $accepted');

      // Emit a heartbeat to keep the dataStream alive during calibration so
      // the 60s timeout in Esp32Service.module1Stream doesn't fire and trigger
      // a spurious reconnect mid-calibration.
      _dataController.add({'is_heartbeat': true, 'line': normalized});
      return;
    }

    if (line.startsWith('STATUS:')) {
      debugPrint('[ESP32] Status: $line');
      return;
    }

    final calState = _calibration?.state;

    // In 'failed' state, calibration is still in progress (the firmware may
    // still be sending CAL:* packets to complete MVC phase). CAL packets are
    // already handled above this block. For non-CAL data arriving while in
    // 'failed' state, just skip them silently — don't auto-retry (that resets
    // buffers mid-collection) and don't process them as posture data.
    if (calState == CalibrationState.failed) {
      return;
    }

    if (calState != CalibrationState.success) {
      final now = DateTime.now();
      _lastCalSkipLog ??= DateTime.fromMillisecondsSinceEpoch(0);

      if (now.difference(_lastCalSkipLog!).inMilliseconds >= 5000) {
        _lastCalSkipLog = now;
        debugPrint(
          '[RX] Data flowing with calibration state: $calState (isCalibrating=${_calibration?.isCalibrating})',
        );
      }
    }

    _processor.processRawLine(line);
  }

  void emitModule1Data(Map<String, dynamic> data) {
    _dataController.add(data);
  }

  void startCalibration() {
    _userRequestedCalibration = true;
    _autoRetryCount = 0;
    _lastAutoRetryAt = null;

    // 4s REST + 3s MVC + validating + buffer; dibuat sengaja longgar.
    _calibrationHardGuardUntilEpochMs =
        DateTime.now().add(const Duration(seconds: 20)).millisecondsSinceEpoch;

    _calibration?.startCalibration();
    _dataController.add({'is_heartbeat': true, 'line': 'CAL:START'});
  }

  void retryCalibration() {
    _userRequestedCalibration = true;
    _autoRetryCount = 0;
    _lastAutoRetryAt = null;

    // Extend hard guard — retry needs fresh 20s window from NOW.
    _calibrationHardGuardUntilEpochMs =
        DateTime.now().add(const Duration(seconds: 25)).millisecondsSinceEpoch;

    _calibration?.retryCalibration();
    _dataController.add({'is_heartbeat': true, 'line': 'CAL:RETRY'});
  }

  /// Reset a failed calibration back to idle WITHOUT discarding the last
  /// valid result.  The UI "Gunakan Sebelumnya" button calls this so the
  /// user can skip re-calibration and continue with the previous offsets.
  void skipCalibration() {
    _calibrationHardGuardUntilEpochMs = 0; // clear hard guard
    _calibration?.resetStateToIdleOnly();
    _dataController.add({'is_heartbeat': true, 'line': 'CAL:SKIP'});
  }

  void vibrate() => _sendCommand('VIBRATE_ON');

  void triggerCustomVibration(int onMs, int offMs, int repeats) {
    _sendCommand('VIB:$onMs,$offMs,$repeats');
  }

  /// Number of auto-retries attempted so far for the current calibration run.
  int get autoRetryCount => _autoRetryCount;

  /// True once _maxAutoRetry is exhausted — user must tap retry manually.
  bool get maxRetryReached =>
      _autoRetryCount >= _maxAutoRetry &&
      _calibration?.state == CalibrationState.failed;

  Future<void> disconnect() async {
    await _cleanup(full: true);
    _lastConnectionState = DeviceConnectionState.disconnected;
    _connectionStateController.add(DeviceConnectionState.disconnected);
  }

  void dispose() {
    _calibration?.dispose();
    _dataController.close();
    _connectionStateController.close();
    _processor.dispose();
    _txNotifSub?.cancel();
    _connectSub?.cancel();
  }
}

class PostureMonitorProcessor {
  final void Function(Map<String, dynamic>)? onEmit;

  final posture.ImuCnnProcessor _imuProcessor = posture.ImuCnnProcessor();

  final List<String> _labelBuffer = [];
  final List<double> _activationBuffer = [];
  final int _bufferSize = 50;

  final List<bool> _activationActiveWindow = [];
  static const int _activationWindowSize = 60;
  static const int _fatiguedConsecutiveActiveCount = 35;

  final List<double> _emgWindow = [];
  static const int _emgWindowSize = 100;

  final List<double> _emgFreqWindow = [];
  static const int _emgFreqWindowSize = 256;

  static const double _packetRateHz = 20.0;
  final EmgFrequencyAnalyzer _freqAnalyzer = const EmgFrequencyAnalyzer();

  DateTime? _sessionStart;
  Duration _sessionDuration = Duration.zero;

  double _fatigueDebt = 0.0;

  // ── Fatigue accumulation — monotonic display value ──────────────────────
  // _fatigueDebt is the raw integrator (0–1).
  // _fatigueDisplay is the value shown in the UI (0–100%).
  // _fatigueDisplay only rises (driven by debt) and decays very slowly so
  // the displayed number represents cumulative session fatigue, not the
  // instantaneous contraction state.
  double _fatigueDisplay = 0.0;

  // Peak debt reached so far this session — display never falls below
  // (peakDebt × _fatigueDisplayFloor), giving true accumulation semantics.
  double _fatiguePeakDebt = 0.0;
  // Display floor: during rest the display stays at ≥ 90% of session peak.
  // Raises from 80% → 90% so the number truly "holds" after effort.
  static const double _fatigueDisplayFloor = 0.90;

  String _prevMuscleStatusLog = '';
  String _prevPostureStatusLog = '';

  // Last combined status key — used to detect status_changed per packet.
  // Format: "${postureStatus}_${muscleStatus}"
  String _lastStatusKey = '';


  // Adaptive fatigue threshold berdasarkan durasi sesi.
  // Tujuan: sebagian orang cepat lelah (<=15 menit), sebagian lambat.
  // Kita turunkan/munculkan alert secara bertahap sesuai durasi.
  double _getAdaptiveFatigueThresholdSec() {
    final mins = _sessionDuration.inSeconds / 60.0;
    // Thresholds calibrated to new accumRate timescale.
    // At typical office use (~40% effort): debt ≈ 0.25 after ~15 min.
    if (mins <= 15.0) return 0.25;
    if (mins <= 30.0) return 0.35;
    return 0.50;
  }

  static const double _contractionZThresh = 1.2;

  // ── Fatigue accumulation rates (calibrated to real time) ─────────────────
  // At 20 Hz each packet = 0.05 seconds.
  //
  // Target: 20 min of moderate (~50%) sustained effort → debt ≈ 0.65
  //   accumRate per packet at 50% effort (load = 0.5^1.4 ≈ 0.38):
  //   debt_per_sec = accumRate × 20 × load
  //   0.65 / (20 × 60) = 0.000541/sec → per packet = 0.000027
  //   → use accumRate = 0.00006 (some headroom for higher effort)
  //
  // Target: full debt (1.0) takes ≥ 60 min rest to drain to 0:
  //   decayRate × 20 × 60 × 60 = 1.0
  //   decayRate = 1.0 / 72000 ≈ 0.0000139 per packet
  //   → use 0.000015 (slightly faster, ~55 min full drain)
  static const double _accumRate = 0.00006;
  static const double _decayRate = 0.000015;
  static const double _zFatiguedThreshold = 2.5;


  final StreamController<DeviceConnectionState> _connectionStateController =
      StreamController<DeviceConnectionState>.broadcast();
  Stream<DeviceConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  DeviceConnectionState _lastConnectionState =
      DeviceConnectionState.disconnected;
  DeviceConnectionState get lastConnectionState => _lastConnectionState;

  // EMG gating: jangan langsung menilai aktivitas/fatigue terlalu cepat
  // setelah kalibrasi / awal sesi.
  static const int _emgWarmupSamples = 60; // ~3s @20Hz (was 180=9s, too long)
  int _emgWarmupCounter = 0;
  double _activationSmoothed = 0.0;
  String _fatigueState = 'fresh';

  // Baseline RMS dari kalibrasi (root-mean-square sinyal istirahat).
  // Dipakai untuk menghitung RMS ratio saat aktif kontraksi.
  double _rmsBaseline = 0.0;
  // Std dari sinyal rest — dipakai sebagai satuan "effort" di ratio calc.
  double _rmsBaselineStd = 0.0;

  // Safeguard: baseline terlalu kecil bisa bikin z-score/ratio melonjak.
  static const double _minBaselineStd = 50.0;
  static const double _minRmsBaseline = 10.0; // ADC units floor
  static const double _rmsRatioEmaAlpha = 0.12; // stronger smoothing
  double _rmsRatioEma = 0.0;

  // ── Dimitrov Fatigue Index state ────────────────────────────────────────
  // index = 1.0 at rest/fresh; rises as RMS rises and MNF drops.
  double _dimitrovIndex = 1.0;
  // EMA alpha for Dimitrov index (lower = more smoothing — FFT is noisy)
  static const double _dimitrovIndexAlpha = 0.10;
  // index at which fatigue = 100%.
  // Raised from 3.0 → 5.0: requires RMS 5× baseline + MNF drop 50%
  // before the display hits 100%, preventing premature saturation.
  static const double _dimitrovMaxIndex = 5.0;

  // Frequency-domain baseline: MNF/MDF di awal sesi (kondisi otot segar).
  // Fatigue ditandai dengan penurunan MNF/MDF seiring waktu.
  double? _mnfBaseline;
  double? _mdfBaseline;
  bool _mnfBaselineCaptured = false;
  // Minimal sample MNF sebelum kita lock baseline frekuensi.
  static const int _mnfBaselineSamples = 15;  // 15 packets frekuensi valid
  int _mnfBaselineCount = 0;

  // Model fatigue harus fleksibel untuk perbedaan individu:
  // - some people fatigue lebih cepat (<=15 menit)
  // - others fatigue lebih lambat (>30 menit)
  // Jadi kita gunakan waktu berbasis drift/akumulasi.
  // 
  // Konversi window ke rough time tidak digunakan secara presisi,
  // tapi debt rate dibuat lebih adaptive dengan faktor waktu sesi.





  // ── MAD Despike buffer ───────────────────────────────────────────────────
  // Keeps the last 20 RAW (pre-filter) samples so the MAD filter has history
  // even before emgWindow is full. Separate from emgWindow so despiked and
  // raw values don't mix.
  static const int _madWindowSize = 20;
  final List<double> _madRawBuf = [];

  // ── Adaptive Baseline (opsi 6) ────────────────────────────────────────
  // Rolling buffer 30 detik untuk re-anchor baseline saat elektroda drift.  // MVC reference TIDAK di-adapt (tetap dari kalibrasi) agar fatigue debt
  // tetap bermakna secara absolut.
  static const int _adaptiveWindowSize = 600; // 30s × 20Hz
  final List<double> _adaptiveBuffer = [];
  DateTime? _lastBaselineUpdateAt;
  static const Duration _baselineUpdateInterval = Duration(seconds: 30);

  // Batas drift yang diizinkan (40% dari baseline kalibrasi asli).
  // Lebih dari ini → kemungkinan elektroda lepas, JANGAN update baseline.
  static const double _maxBaselineDriftRatio = 0.40;

  // SQI (Signal Quality Index) ─────────────────────────────────────────────
  // noise_ratio = windowStd / windowMean. Elektroda baik: < 1.5.
  // Elektroda lepas/geser: > 2.5 (sinyal didominasi noise).
  static const double _sqiGoodThreshold = 1.5;
  static const double _sqiBadThreshold  = 2.5;
  bool   _sqiGood = true;
  double _sqiValue = 0.0;
  // Berapa sample berturut-turut SQI jelek sebelum kita freeze output.
  static const int _sqiBadCountThreshold = 20; // ~1 detik @20Hz
  int _sqiBadCount = 0;

  // ── Fatigue Consistency Guards ────────────────────────────────────────────

  // [2] Per-packet delta hard cap — prevents a single bad window from
  //     pushing debt up sharply. Max ~3× normal accumRate at full load.
  static const double _maxDeltaPerPacket = 0.0002;

  // [3] Suspicious spike detector — debt that rises too fast in 5 s is
  //     flagged; peak tracking is frozen until confirmed over 10 s.
  // Debt history ring buffer: one slot per second (@20Hz, we sample every 100 packets)
  static const int    _debtHistorySlots = 6;       // 6 slots × ~5 packets/slot = 5 s
  static const int    _debtSampleEvery  = 20;      // sample debt every 20 packets (1 s)
  static const double _suspiciousThreshold = 0.08; // debt rise > 0.08 in 5 s = suspicious
  static const int    _confirmWindowPackets = 200; // 10 s × 20 Hz for confirmation
  final List<double>  _debtHistory    = [];
  int    _debtSampleCounter           = 0;
  bool   _suspiciousSpike             = false;
  int    _suspiciousConfirmCount      = 0;
  double _suspiciousPeakCandidate     = 0.0;

  // [4] Calibration quality weight — reduces rmsRise contribution when
  //     calibration MVC/baseline ratio was weak.
  //     Computed once in updateCalibration, used every packet.
  //     Range [0.3, 1.0]: 1.0 = great calibration, 0.3 = very weak.
  double _calQualityWeight = 1.0;

  // Referensi baseline asli dari kalibrasi (tidak pernah berubah).
  double _calBaselineMean = 0.0;
  double _calMvcMean = 0.0;

  // ── Adaptive MVC Ceiling ──────────────────────────────────────────────
  // Detects sustained real contractions that exceed the calibrated MVC.
  // When confirmed, raises _calMvcMean (ceiling ONLY goes up, never down).
  //
  // Overshoot: rollingRms > _calMvcMean × 0.95 for consecutive samples.
  // Sustained: overshootCount must reach _mvcSustainedThreshold (~5 sec).
  // Candidate: p90 of the last 200 samples during overshoot.
  //
  // This avoids spike artifacts (1–2 samples) being mistaken for real MVC.
  static const double _mvcOvershootFactor   = 0.95; // 95% of calibrated MVC
  static const int    _mvcSustainedSamples  = 40;   // samples in a row > threshold (~2s)
  static const int    _mvcSustainedThreshold = 100; // accum count before update (~5s)
  static const int    _mvcCandidateWindow   = 200;  // p90 window for new MVC candidate

  int _mvcOvershootCount    = 0; // running count of sustained overshoot packets
  int _mvcConsecutiveHigh   = 0; // consecutive packets above overshoot threshold
  final List<double> _mvcOvershootBuf = []; // samples collected during overshoot

  CalibrationResult? _calResult;

  PostureMonitorProcessor({this.onEmit});

  void updateCalibration(CalibrationResult result) {
    _calResult = result;
    debugPrint('[Processor] Calibration updated: $result');
    _imuProcessor.updateCalibration(result);
    _imuProcessor.reset();

    // emgBaselineMean = p20 rest (stable floor of the resting signal)
    // emgMvcMean      = p80 mvc  (peak of contraction)
    // emgBaselineStd  = std of rest window (spread/noise level)
    //
    // For activation ratio we use emgBaselineStd as the "unit of effort":
    //   ratio = (currentRaw - baselineMean) / baselineStd
    // This is equivalent to a signed z-score. We keep _rmsBaseline as
    // the denominator for the ratio so small signals above rest are detected.
    if (result.isValid) {
      final mean = result.emgBaselineMean;
      final std  = result.emgBaselineStd.abs();
      _rmsBaseline    = mean < _minRmsBaseline ? _minRmsBaseline : mean;
      _rmsBaselineStd = std < 10.0 ? 10.0 : std;
    // Store immutable cal references — never changed by adaptive logic
      _calBaselineMean = _rmsBaseline;
      _calMvcMean      = result.emgMvcMean;
      // [4] Calibration quality weight:
      //   weight = clamp((mvc/baseline - 1) / 2.0, 0.3, 1.0)
      //   mvc/baseline=2.5 (minimum valid) → (1.5/2.0)=0.75
      //   mvc/baseline=5.0 (excellent)     → (4.0/2.0)=1.0 (capped)
      //   mvc/baseline=1.5 (barely valid)  → (0.5/2.0)=0.25 → clamped to 0.3
      final mvcRatio = _calMvcMean > 1e-6 ? (_calMvcMean / _calBaselineMean) : 1.0;
      _calQualityWeight = ((mvcRatio - 1.0) / 2.0).clamp(0.3, 1.0);
      debugPrint('[EMG] rmsBaseline(mean)=$_rmsBaseline rmsBaselineStd=$_rmsBaselineStd mvc=$_calMvcMean calQuality=${_calQualityWeight.toStringAsFixed(2)}');
    } else {
      _rmsBaseline    = _minRmsBaseline;
      _rmsBaselineStd = _minRmsBaseline;
      _calBaselineMean = _minRmsBaseline;
      _calMvcMean      = _minRmsBaseline * 2;
    }

    _mnfBaseline = null;
    _mdfBaseline = null;
    _mnfBaselineCaptured = false;
    _mnfBaselineCount = 0;

    // Reset adaptive baseline state
    _adaptiveBuffer.clear();
    _lastBaselineUpdateAt = null;
    _sqiGood = true;
    _sqiValue = 0.0;
    _sqiBadCount = 0;

    _emgWarmupCounter = 0;
    _fatigueDebt = 0.0;
    _fatigueDisplay = 0.0;
    _fatiguePeakDebt = 0.0;
    _rmsRatioEma = 0.0;
    _dimitrovIndex = 1.0;
    _activationSmoothed = 0.0;
    _madRawBuf.clear();
    _mvcOvershootCount = 0;
    _mvcConsecutiveHigh = 0;
    _mvcOvershootBuf.clear();
    _debtHistory.clear();
    _debtSampleCounter = 0;
    _suspiciousSpike = false;
    _suspiciousConfirmCount = 0;
    _suspiciousPeakCandidate = 0.0;
    _prevMuscleStatusLog = '';
    _prevPostureStatusLog = '';
  }


  Future<void> initialize() async {
    await _imuProcessor.loadModel();
  }

  double _computeEmgZ(double emgRaw) {
    // Z-score relatif terhadap baseline kalibrasi.
    // Dipakai untuk backward compat dan logika status lama.
    const double eps = 1e-6;

    if (_calResult != null && _calResult!.isValid) {
      final baseMean = _calResult!.emgBaselineMean;
      final baseStdRaw = _calResult!.emgBaselineStd.abs();
      // Floor std di _minBaselineStd (50), bukan 2000!
      final baseStd = baseStdRaw < _minBaselineStd ? _minBaselineStd : baseStdRaw;
      return baseStd > eps
          ? ((emgRaw - baseMean) / baseStd).clamp(-10.0, 10.0)
          : 0.0;
    }

    // Fallback: z dari window berjalan jika belum kalibrasi
    double wSum = 0.0;
    for (final v in _emgWindow) wSum += v;
    final wMean = _emgWindow.isNotEmpty ? wSum / _emgWindow.length : emgRaw;
    double vSum = 0.0;
    for (final v in _emgWindow) vSum += (v - wMean) * (v - wMean);
    final wStd = _emgWindow.length > 1
        ? sqrt(vSum / _emgWindow.length)
        : _minBaselineStd;
    return ((emgRaw - wMean) / (wStd < eps ? _minBaselineStd : wStd))
        .clamp(-10.0, 10.0);
  }

  /// Activation ratio: how much the current raw EMG exceeds the calibrated rest baseline.
  ///
  /// ratio = 1.0 → at rest (window mean == calibration p20 baseline)
  /// ratio = 1.5 → 50% above baseline (light contraction)
  /// ratio ≥ 2.0 → strong contraction
  double _computeRmsRatio(List<double> window) {
    if (window.isEmpty) return 1.0;

    // Current signal level = rolling mean of raw window.
    // Same domain as p20 baseline stored in _rmsBaseline.
    double windowMean = 0.0;
    for (final v in window) windowMean += v;
    windowMean /= window.length;

    // Include std contribution so AC fluctuations above DC floor are counted.
    double varSum = 0.0;
    for (final v in window) {
      final d = v - windowMean;
      varSum += d * d;
    }
    final windowStd = sqrt(varSum / window.length);
    // Signal level = mean + 0.25*std — reduced from 0.5 to avoid over-inflation
    // when signal is noisy at rest. Mean alone already captures the DC offset;
    // a small std term preserves AC sensitivity without spiking the ratio.
    final signalLevel = windowMean + (windowStd * 0.25);

    final baseline = _rmsBaseline < _minRmsBaseline ? _minRmsBaseline : _rmsBaseline;
    var rawRatio = (signalLevel / baseline).clamp(0.0, 10.0);

    // Early-session guard: clip ratio until warmup done
    if (_emgWarmupCounter < _emgWarmupSamples) {
      rawRatio = rawRatio.clamp(0.0, 1.5);
    }

    // EMA smoothing
    _rmsRatioEma = (_rmsRatioEmaAlpha * rawRatio) + ((1.0 - _rmsRatioEmaAlpha) * _rmsRatioEma);
    return _rmsRatioEma.clamp(0.0, 10.0);
  }

  /// Map ratio to activation 0–100%.
  /// ratio=1.0 (at rest) → 0%, ratio=2.0 (2x baseline) → ~100%
  double _mapRmsToActivationLevel(double rmsRatio) {
    // How much above baseline: 0 at rest, positive when contracting.
    final over = (rmsRatio - 1.0).clamp(0.0, 9.0);

    // Normalise to [0,1]: headroom = 1.0 means doubling signal = 100%.
    // Use MVC dynamic range if available to scale properly.
    // Floor raised to 0.5 so a weak calibration (small MVC-baseline gap)
    // doesn't cause the meter to hit 100% too easily.
    double headroom = 1.0;
    if (_calResult != null && _calResult!.isValid && _rmsBaseline > 1e-6) {
      // mvcMean/baseline - 1.0 = how much MVC is above baseline (ratio - 1)
      final mvcRatio = (_calResult!.emgMvcMean / _rmsBaseline) - 1.0;
      headroom = mvcRatio > 0.5 ? mvcRatio : 1.0;
    }

    final effort = (over / headroom).clamp(0.0, 1.0);

    // Non-linear: sensitive at low effort, doesn't flatline at high effort
    final shaped = 1.0 - exp(-2.8 * effort);
    final instant = (shaped * 100.0).clamp(0.0, 100.0);

    // Fast attack (0.25), moderate release (0.12)
    final attack = 0.25;
    final release = 0.12;
    final alpha = instant >= _activationSmoothed ? attack : release;
    _activationSmoothed = (alpha * instant) + ((1.0 - alpha) * _activationSmoothed);

    return _activationSmoothed.clamp(0.0, 100.0);
  }

  double _computeRollingRms(List<double> window) {
    if (window.isEmpty) return 0.0;
    double sumSq = 0.0;
    for (final v in window) sumSq += v * v;
    return sqrt(sumSq / window.length);
  }

  /// MAD Despike — clips implausible ADC spikes before they enter emgWindow.
  ///
  /// Algorithm:
  ///   1. Add the raw sample to the small history buffer (_madRawBuf, 20 pts).
  ///   2. Compute the median of the history.
  ///   3. Compute MAD = median(|x_i − median|).
  ///   4. If |raw − median| > 6 × MAD → clip to median.
  ///      Multiplier 6 is very lenient: only hardware spikes (>>6σ) are
  ///      clipped; normal strong voluntary contractions are never touched.
  ///   5. Return the (possibly clipped) value.
  ///
  /// Falls back to raw if buffer has < 5 samples (warmup).
  double _madDespike(double raw) {
    // Update raw history BEFORE deciding — we want to include the current
    // sample in the buffer for future calls.
    _madRawBuf.add(raw);
    if (_madRawBuf.length > _madWindowSize) _madRawBuf.removeAt(0);

    // Need at least 5 samples for a meaningful MAD estimate.
    if (_madRawBuf.length < 5) return raw;

    final sorted = List<double>.from(_madRawBuf)..sort();
    final mid = sorted.length ~/ 2;
    final med = sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2.0;

    // MAD = median of absolute deviations from median.
    final deviations = sorted.map((v) => (v - med).abs()).toList()..sort();
    final madMid = deviations.length ~/ 2;
    final mad = deviations.length.isOdd
        ? deviations[madMid]
        : (deviations[madMid - 1] + deviations[madMid]) / 2.0;

    // Threshold: 6 × MAD.  If MAD is near 0 (perfectly flat signal) skip.
    if (mad < 1.0) return raw;

    final threshold = 6.0 * mad;
    if ((raw - med).abs() > threshold) {
      debugPrint(
        '[MADDespike] Spike clipped: raw=${raw.toStringAsFixed(0)} '
        'med=${med.toStringAsFixed(0)} mad=${mad.toStringAsFixed(1)} '
        'threshold=${threshold.toStringAsFixed(1)}',
      );
      return med; // replace spike with median
    }
    return raw;
  }

  // ── SQI: update signal quality index ──────────────────────────────────
  // Hitung noise_ratio = windowStd / windowMean dari window terbaru.
  // Nilai rendah = sinyal bersih; nilai tinggi = elektroda lepas/noise.
  void _updateSqi(List<double> window) {
    if (window.length < 10) return;

    double mean = 0.0;
    for (final v in window) mean += v;
    mean /= window.length;

    if (mean < 1.0) {
      // Mean sangat kecil = sensor mungkin tidak terpasang
      _sqiValue = 9.9;
      _sqiBadCount++;
    } else {
      double varSum = 0.0;
      for (final v in window) {
        final d = v - mean;
        varSum += d * d;
      }
      final std = sqrt(varSum / window.length);
      _sqiValue = std / mean;

      if (_sqiValue > _sqiBadThreshold) {
        _sqiBadCount = (_sqiBadCount + 1).clamp(0, _sqiBadCountThreshold + 5);
      } else if (_sqiValue < _sqiGoodThreshold) {
        _sqiBadCount = (_sqiBadCount - 2).clamp(0, _sqiBadCountThreshold + 5);
      }
    }

    _sqiGood = _sqiBadCount < _sqiBadCountThreshold;
  }

  // ── Adaptive Baseline: re-anchor rest baseline setiap 30 detik ─────────
  // Ambil p10 dari adaptive buffer sebagai kandidat baseline baru.
  // Hanya update jika:
  //   1. SQI bagus (elektroda menempel)
  //   2. Kandidat tidak jauh (>40%) dari baseline kalibrasi asli
  //   3. Kandidat LEBIH RENDAH dari MVC (masuk akal sebagai rest)
  //
  // MVC reference (_calMvcMean) TIDAK diubah — fatigue tetap mengacu
  // pada kontraksi maksimal saat kalibrasi agar skala kelelahan valid.
  void _tryAdaptBaseline(double emgRaw) {
    _adaptiveBuffer.add(emgRaw);
    if (_adaptiveBuffer.length > _adaptiveWindowSize) {
      _adaptiveBuffer.removeAt(0);
    }

    final now = DateTime.now();
    final lastUpdate = _lastBaselineUpdateAt;
    final shouldUpdate = _emgWarmupCounter >= _emgWarmupSamples &&
        _adaptiveBuffer.length >= _adaptiveWindowSize &&
        _sqiGood &&
        (lastUpdate == null ||
            now.difference(lastUpdate) >= _baselineUpdateInterval);

    if (!shouldUpdate) return;

    // p10 dari adaptive buffer = nilai terendah yang stabil (kondisi rileks)
    final sorted = List<double>.from(_adaptiveBuffer)..sort();
    final p10idx = ((0.10 * (sorted.length - 1))).floor();
    final candidate = sorted[p10idx];

    // Guard 1: tidak lebih dari 40% jauh dari baseline kalibrasi asli
    if (_calBaselineMean > 0) {
      final drift = (candidate - _calBaselineMean).abs() / _calBaselineMean;
      if (drift > _maxBaselineDriftRatio) {
        debugPrint('[AdaptBaseline] Candidate=$candidate drift=${(drift*100).toStringAsFixed(1)}% > 40% — skip');
        _lastBaselineUpdateAt = now; // reset timer, coba lagi 30 detik kemudian
        return;
      }
    }

    // Guard 2: candidate harus < 70% MVC (masuk akal sebagai rest level)
    if (_calMvcMean > 0 && candidate >= _calMvcMean * 0.70) {
      debugPrint('[AdaptBaseline] Candidate=$candidate >= 70% MVC=${_calMvcMean} — skip');
      _lastBaselineUpdateAt = now;
      return;
    }

    final oldBaseline = _rmsBaseline;
    _rmsBaseline = candidate < _minRmsBaseline ? _minRmsBaseline : candidate;
    _lastBaselineUpdateAt = now;

    debugPrint(
      '[AdaptBaseline] Baseline updated: $oldBaseline → $_rmsBaseline '
      '(cal=$_calBaselineMean drift=${((_rmsBaseline - _calBaselineMean).abs() / (_calBaselineMean > 0 ? _calBaselineMean : 1) * 100).toStringAsFixed(1)}%)',
    );
  }

  // ── Adaptive MVC Ceiling ─────────────────────────────────────────────────
  // Raises _calMvcMean when the user consistently produces a signal above the
  // calibrated MVC.  This prevents activation from being stuck at 100% when
  // the actual contraction strength exceeds what was recorded at calibration.
  //
  // Rules:
  //   1. rollingRms must be > _calMvcMean × 0.95 for ≥ _mvcSustainedSamples
  //      consecutive packets (filters out momentary ADC spikes).
  //   2. When the consecutive streak is maintained, _mvcOvershootCount
  //      accumulates. Only after ≥ _mvcSustainedThreshold total overshoot
  //      packets (spread over ~5 s) do we compute a candidate.
  //   3. Candidate = p90 of _mvcOvershootBuf — robust against isolated peaks.
  //   4. New ceiling = max(current MVC, candidate) — NEVER decreases.
  void _tryAdaptMvcCeiling(double rollingRms) {
    if (_calMvcMean <= 0 || !_sqiGood || _emgWarmupCounter < _emgWarmupSamples) {
      return;
    }

    final threshold = _calMvcMean * _mvcOvershootFactor;

    if (rollingRms > threshold) {
      _mvcConsecutiveHigh++;
      _mvcOvershootBuf.add(rollingRms);
      if (_mvcOvershootBuf.length > _mvcCandidateWindow) {
        _mvcOvershootBuf.removeAt(0);
      }
    } else {
      // Reset consecutive streak but keep overshoot count — we only reset
      // the accumulated count if a long rest gap interrupts overshoot.
      if (_mvcConsecutiveHigh < _mvcSustainedSamples ~/ 2) {
        // The streak was very short — likely noise, penalise the count.
        _mvcOvershootCount = (_mvcOvershootCount - 10).clamp(0, _mvcSustainedThreshold);
      }
      _mvcConsecutiveHigh = 0;
    }

    // Only accumulate toward the threshold when the streak is sustained.
    if (_mvcConsecutiveHigh >= _mvcSustainedSamples) {
      _mvcOvershootCount++;
    }

    if (_mvcOvershootCount >= _mvcSustainedThreshold &&
        _mvcOvershootBuf.length >= 20) {
      // Compute p90 of recent overshoot samples as candidate new MVC.
      final sorted = List<double>.from(_mvcOvershootBuf)..sort();
      final p90idx = ((0.90 * (sorted.length - 1)).floor())
          .clamp(0, sorted.length - 1);
      final candidate = sorted[p90idx];

      if (candidate > _calMvcMean) {
        final oldMvc = _calMvcMean;
        _calMvcMean = candidate;

        // [5] Proportional rescale of fatigue tracking when ceiling is raised.
        // The old MVC was the denominator for activation; a higher ceiling means
        // the old debt/display values were computed on a too-small scale and are
        // therefore inflated. Rescale them proportionally so the numbers stay
        // meaningful relative to the new, correct MVC reference.
        //
        //   rescaleFactor = oldMvc / newMvc   (< 1.0 — debt goes down slightly)
        //
        // We rescale both _fatigueDebt and _fatigueDisplay but NOT fatiguePeakDebt —
        // the peak is rescaled separately to stay consistent with display floor.
        // We do NOT reset to 0 (that would be too jarring for the user).
        final rescaleFactor = (oldMvc / _calMvcMean).clamp(0.5, 1.0);
        _fatigueDebt    = (_fatigueDebt    * rescaleFactor).clamp(0.0, 1.0);
        _fatigueDisplay = (_fatigueDisplay * rescaleFactor).clamp(0.0, 100.0);
        _fatiguePeakDebt = (_fatiguePeakDebt * rescaleFactor).clamp(0.0, 1.0);
        // Also update calibration quality weight with new MVC ratio
        if (_calBaselineMean > 1e-6) {
          final newMvcRatio = _calMvcMean / _calBaselineMean;
          _calQualityWeight = ((newMvcRatio - 1.0) / 2.0).clamp(0.3, 1.0);
        }
        debugPrint(
          '[AdaptMVC] Ceiling raised: ${oldMvc.toStringAsFixed(1)} '
          '→ ${_calMvcMean.toStringAsFixed(1)} | '
          'rescaleFactor=${rescaleFactor.toStringAsFixed(3)} '
          'debt: ${(_fatigueDebt / rescaleFactor).toStringAsFixed(3)}'
          '→${_fatigueDebt.toStringAsFixed(3)} '
          'calQuality→${_calQualityWeight.toStringAsFixed(2)}',
        );
      }

      // Reset accumulators after an update attempt.
      _mvcOvershootCount = 0;
      _mvcConsecutiveHigh = 0;
      _mvcOvershootBuf.clear();
    }
  }


  void processRawLine(String raw) {
    // Record exact moment this packet enters processing — used to compute
    // end-to-end latency from raw data arrival to feedback emission.
    final int packetReceivedAt = DateTime.now().millisecondsSinceEpoch;

    final packet = Esp32Packet.parse(raw);
    if (packet == null) {
      debugPrint('[PARSE FAIL processor] raw="$raw"');
      return;
    }
    if (packet.isCalibration) {
      debugPrint('[CAL packet ignored in processor] calType=${packet.calType}');
      return;
    }


    final double emgRaw = packet.emgRaw;

    // ── MAD Despiking ─────────────────────────────────────────────────────
    // Median Absolute Deviation filter on the last 20 samples.
    // Rejects ADC spikes caused by cable movement / EMI without discarding
    // the timestamp (we clip to median instead of dropping the sample so
    // window lengths stay consistent).
    //
    //   median  = median(last 20 raw samples)
    //   mad     = median(|sample_i - median|, last 20)
    //   if |emgRaw - median| > 6 × mad  → clip to median
    //
    // Uses a multiplier of 6 (very lenient) so only true hardware spikes
    // (>6σ-equivalent) are removed; normal strong contractions are preserved.
    final double emgFiltered = _madDespike(emgRaw);

    // Maintain sliding windows using the despiked value.
    _emgWindow.add(emgFiltered);
    if (_emgWindow.length > _emgWindowSize) _emgWindow.removeAt(0);

    _emgFreqWindow.add(emgFiltered);
    if (_emgFreqWindow.length > _emgFreqWindowSize) _emgFreqWindow.removeAt(0);

    // ── SQI + Adaptive Baseline + Adaptive MVC Ceiling ────────────────────
    _updateSqi(_emgWindow);
    _tryAdaptBaseline(emgFiltered);

    // Rolling RMS needed for MVC ceiling check — compute early.
    final double rollingRmsEarly = _computeRollingRms(_emgWindow);
    _tryAdaptMvcCeiling(rollingRmsEarly);

    // ── Z-score (normalised) ───────────────────────────────────────────────
    final emgZ = _computeEmgZ(emgFiltered);

    // ── RMS ratio (primary activation metric) ─────────────────────────────
    // Gunakan window pendek (50 sample = 2.5s @20Hz) agar responsif.
    final rmsRatio = _computeRmsRatio(_emgWindow);
    final double activationLevel = _mapRmsToActivationLevel(rmsRatio);

    // ── Frequency domain (MNF/MDF) ────────────────────────────────────────
    double? mnf;
    double? mdf;
    if (_emgFreqWindow.length >= 32) {
      final freq = _freqAnalyzer.compute(
        samples: _emgFreqWindow,
        fs: _packetRateHz,
      );
      mnf = freq?.mnf;
      mdf = freq?.mdf;
    }

    // Capture MNF/MDF baseline di awal sesi (kondisi otot segar).
    // Hanya lock setelah _mnfBaselineSamples valid samples terkumpul.
    if (!_mnfBaselineCaptured && mnf != null && mnf > 0) {
      _mnfBaselineCount++;
      _mnfBaseline = ((_mnfBaseline ?? mnf) * (_mnfBaselineCount - 1) + mnf) /
          _mnfBaselineCount;
      if (mdf != null && mdf > 0) {
        _mdfBaseline = ((_mdfBaseline ?? mdf) * (_mnfBaselineCount - 1) + mdf) /
            _mnfBaselineCount;
      }
      if (_mnfBaselineCount >= _mnfBaselineSamples) {
        _mnfBaselineCaptured = true;
        debugPrint('[EMG] MNF baseline locked: mnf=${_mnfBaseline?.toStringAsFixed(2)} mdf=${_mdfBaseline?.toStringAsFixed(2)}');
      }
    }

    // MNF drop (for reference/debug, also used in fatigue state logging)
    final double mnfDrop = (_mnfBaselineCaptured && mnf != null && _mnfBaseline != null && _mnfBaseline! > 0)
        ? ((_mnfBaseline! - mnf) / _mnfBaseline!).clamp(0.0, 1.0)
        : 0.0;

    // ── Dimitrov Fatigue Index (Dimitrov et al. 2006) ─────────────────────
    // Berdasarkan jurnal: kelelahan ditandai oleh RMS naik DAN MNF turun.
    // Index = (RMS_current / RMS_baseline) / (MNF_current / MNF_baseline)
    //       = rms_rise / mnf_ratio
    //
    // Interpretasi:
    //   index = 1.0 → kondisi segar (RMS dan MNF proporsional terhadap baseline)
    //   index > 1.0 → RMS naik lebih dari MNF turun → mulai lelah
    //   index >> 1.0 → sangat lelah
    //
    // Normalisasi ke 0–100%:
    //   dimitrov_fatigue_pct = clamp((index - 1.0) / (maxIndex - 1.0) × 100, 0, 100)
    //   maxIndex = 3.0 (RMS 3x dan MNF turun 33% = 100% lelah — nilai praktis)
    //
    // Gating: hanya hitung saat MNF baseline sudah terkunci DAN sinyal valid.
    // Saat rileks atau SQI jelek → pakai nilai terakhir yang valid (tidak update).
    // ── Gating: warm-up ───────────────────────────────────────────────────
    if (_emgWarmupCounter < _emgWarmupSamples) {
      _emgWarmupCounter++;
      _activationActiveWindow.clear();
      _fatigueDebt = 0.0;
      _fatigueDisplay = 0.0;
      _fatiguePeakDebt = 0.0;
      _dimitrovIndex = 1.0;
    }

    // ── SQI freeze: jika sinyal jelek, jangan update activation/fatigue ──────
    if (!_sqiGood) {
      _activationSmoothed = (_activationSmoothed * 0.92).clamp(0.0, 100.0);
      // During bad signal: treat as rest (no accumulation, normal slow decay)
      _fatigueDebt = (_fatigueDebt - _decayRate).clamp(0.0, 1.0);
    }

    // ── Aktif kontraksi — hanya saat SQI baik ─────────────────────────────
    final bool isActiveNow = _sqiGood &&
        _emgWarmupCounter >= _emgWarmupSamples && activationLevel >= 25.0;
    _activationActiveWindow.add(isActiveNow);
    if (_activationActiveWindow.length > _activationWindowSize) {
      _activationActiveWindow.removeAt(0);
    }
    final int activeCount = _activationActiveWindow.where((e) => e).length;

    // ── Dimitrov Fatigue Index (Dimitrov et al. 2006) ─────────────────────
    // Kelelahan = RMS naik + MNF turun secara bersamaan.
    // index = (RMS_current / RMS_baseline) / (MNF_current / MNF_baseline)
    //
    //   index ≈ 1.0 → otot segar (RMS dan MNF stabil)
    //   index > 1.0 → mulai lelah (RMS naik, MNF turun)
    //   index ≥ 3.0 → sangat lelah (100%)
    //
    // Update hanya saat:
    //   - MNF baseline sudah terkunci (≥15 sample valid di awal sesi)
    //   - Otot aktif berkontraksi (isActiveNow = true)
    //   - SQI baik (elektroda menempel)
    //
    // Saat rileks atau SQI jelek: _dimitrovIndex tidak diupdate (hold last).
    if (isActiveNow && _mnfBaselineCaptured && _sqiGood &&
        _mnfBaseline != null && _mnfBaseline! > 0) {
      final rmsBaseline = _rmsBaseline < _minRmsBaseline ? _minRmsBaseline : _rmsBaseline;
      final currentRms = _computeRollingRms(_emgWindow);
      final rmsRise = (currentRms / rmsBaseline).clamp(0.5, 10.0);

      // [4] Calibration quality weight: redam rmsRise jika kalibrasi lemah.
      // rmsRiseEffective = 1.0 + (rmsRise - 1.0) × qualityWeight
      // → kalibrasi buruk (weight=0.3): kenaikan RMS dikurangi 70%
      // → kalibrasi baik  (weight=1.0): rmsRise tidak berubah
      final rmsRiseEffective = 1.0 + (rmsRise - 1.0) * _calQualityWeight;

      final mnfCurrent = mnf ?? _mnfBaseline!;
      final mnfRatio = (mnfCurrent / _mnfBaseline!).clamp(0.1, 2.0);

      final rawIndex = (rmsRiseEffective / mnfRatio).clamp(0.0, 10.0);
      _dimitrovIndex = (_dimitrovIndexAlpha * rawIndex) +
          ((1.0 - _dimitrovIndexAlpha) * _dimitrovIndex);
    }

    // Normalisasi Dimitrov index ke 0–100%
    // index=1.0 → 0% (segar), index=_dimitrovMaxIndex → 100% (sangat lelah)
    final double dimitrovFatiguePct =
        ((_dimitrovIndex - 1.0) / (_dimitrovMaxIndex - 1.0) * 100.0)
            .clamp(0.0, 100.0);

    // ── Fatigue debt accumulator (with consistency guards) ────────────────
    //
    // [1] MNF drop gate: fatigue fisiologis sejati disertai penurunan MNF.
    //     mnfDropConfirmed = mnfDrop >= 0.03 (3% penurunan dari baseline segar)
    //     Jika belum confirmed: akumulasi hanya 25% dari rate normal.
    //     Jika belum ada mnfBaseline: gunakan rate penuh (fallback).
    //
    // [2] Per-packet delta cap: clamp kenaikan debt ke maxDeltaPerPacket
    //     untuk mencegah satu window RMS buruk mendorong debt terlalu besar.
    //
    // [3] Suspicious spike detector: debt naik > 0.08 dalam 5 detik = mencurigakan.
    //     Saat mencurigakan: freeze peak tracking, tunggu 10 s konfirmasi.
    final double fatigueDriver = _mnfBaselineCaptured
        ? (dimitrovFatiguePct / 100.0).clamp(0.0, 1.0)
        : (activationLevel / 100.0).clamp(0.0, 1.0);

    final sustained = activeCount >= _fatiguedConsecutiveActiveCount;

    // [1] MNF gate factor
    final bool mnfDropConfirmed = _mnfBaselineCaptured && mnfDrop >= 0.03;
    final double mnfGateFactor  = (_mnfBaselineCaptured && !mnfDropConfirmed) ? 0.25 : 1.0;

    if (_sqiGood && isActiveNow && fatigueDriver > 0.10) {
      final load = pow(fatigueDriver, 1.2).toDouble();
      final sustainedBonus = sustained ? 1.15 : 1.0;
      // [1] Apply MNF gate + [2] hard cap per packet
      final rawDelta  = _accumRate * load * sustainedBonus * mnfGateFactor;
      final delta     = rawDelta.clamp(0.0, _maxDeltaPerPacket);
      _fatigueDebt = (_fatigueDebt + delta).clamp(0.0, 1.0);
    } else {
      final mins = _sessionDuration.inSeconds / 60.0;
      final recoveryFactor = mins > 30 ? 0.50 : (mins > 15 ? 0.70 : 1.0);
      _fatigueDebt = (_fatigueDebt - (_decayRate * recoveryFactor))
          .clamp(0.0, 1.0);
    }

    // [3] Suspicious spike detector ─────────────────────────────────────────
    // Sample debt once per second (~20 packets) into a 6-slot ring buffer (5 s).
    _debtSampleCounter++;
    if (_debtSampleCounter >= _debtSampleEvery) {
      _debtSampleCounter = 0;
      _debtHistory.add(_fatigueDebt);
      if (_debtHistory.length > _debtHistorySlots) _debtHistory.removeAt(0);
    }

    // Check if debt rose suspiciously fast over the last 5 s
    if (_debtHistory.length == _debtHistorySlots) {
      final debtDelta = _fatigueDebt - _debtHistory.first;
      if (!_suspiciousSpike && debtDelta > _suspiciousThreshold) {
        _suspiciousSpike = true;
        _suspiciousConfirmCount = 0;
        _suspiciousPeakCandidate = _fatigueDebt;
        debugPrint('[FatigueGuard] Suspicious spike detected: delta=${debtDelta.toStringAsFixed(3)} in 5s');
      }
    }

    if (_suspiciousSpike) {
      _suspiciousConfirmCount++;
      // Update candidate peak continuously while suspicious
      if (_fatigueDebt > _suspiciousPeakCandidate) {
        _suspiciousPeakCandidate = _fatigueDebt;
      }
      if (_suspiciousConfirmCount >= _confirmWindowPackets) {
        // After 10 s: if debt is still elevated AND mnfDrop confirmed → legitimate
        if (_fatigueDebt >= _suspiciousPeakCandidate * 0.80 && mnfDropConfirmed) {
          debugPrint('[FatigueGuard] Spike confirmed as real fatigue after 10s. Updating peak.');
          _fatiguePeakDebt = _fatiguePeakDebt > _suspiciousPeakCandidate
              ? _fatiguePeakDebt
              : _suspiciousPeakCandidate;
        } else {
          debugPrint('[FatigueGuard] Spike rejected (debt dropped or no MNF drop). Peak NOT updated.');
        }
        _suspiciousSpike = false;
        _suspiciousConfirmCount = 0;
      }
      // While suspicious: do NOT update fatiguePeakDebt
    } else {
      // Normal: update peak immediately
      if (_fatigueDebt > _fatiguePeakDebt) _fatiguePeakDebt = _fatigueDebt;
    }

    // ── Fatigue display value (strictly accumulating, one-way ratchet) ─────
    // This is what the UI shows. Design rules:
    //   1. NEVER tracks raw debt per-packet — that causes the oscillation.
    //   2. Rises only via a slow EMA toward the debt value, so short bursts
    //      of effort cause a gradual visible rise, not instant jumps.
    //   3. Falls ONLY via an ultra-slow passive drain (much slower than debt).
    //   4. Hard floor = 90% of session peak — can never drop below this.
    //
    // EMA alpha for rise: 0.003 per packet @20Hz
    //   → display takes ~17 s to reach 63% of a step change in debt.
    //   This smooths out the per-packet oscillation completely.
    //
    // Passive drain: decayRate × 0.05 × 100 per packet
    //   → full display drains in ~18 hours (effectively never in a session).
    final double debtPct  = _fatigueDebt * 100.0;
    final double floorPct = (_fatiguePeakDebt * _fatigueDisplayFloor * 100.0)
        .clamp(0.0, 100.0);

    if (debtPct > _fatigueDisplay) {
      // Rising: slow EMA toward current debt — never instant
      const double riseAlpha = 0.003;
      _fatigueDisplay = _fatigueDisplay + riseAlpha * (debtPct - _fatigueDisplay);
    } else {
      // Falling: ultra-slow passive drain only, clamped to floor
      final slowDecay = _decayRate * 0.05 * 100.0;
      _fatigueDisplay = (_fatigueDisplay - slowDecay).clamp(floorPct, 100.0);
    }
    // Enforce floor after any update
    if (_fatigueDisplay < floorPct) _fatigueDisplay = floorPct;
    _fatigueDisplay = _fatigueDisplay.clamp(0.0, 100.0);

    // Fatigue state with hysteresis.
    // Thresholds are fractions of the 0–1 debt integrator.
    // With the new accumRate, reaching 0.40 takes ~20 min of moderate effort.
    const upWarn     = 0.25, downWarn     = 0.18;
    const upFatigued = 0.50, downFatigued = 0.40;

    switch (_fatigueState) {
      case 'fatigued':
        if (_fatigueDebt < downFatigued) {
          _fatigueState = _fatigueDebt >= upWarn ? 'warning' : 'fresh';
        }
        break;
      case 'warning':
        if (_fatigueDebt >= upFatigued) {
          _fatigueState = 'fatigued';
        } else if (_fatigueDebt < downWarn) {
          _fatigueState = 'fresh';
        }
        break;
      default:
        if (_fatigueDebt >= upFatigued) {
          _fatigueState = 'fatigued';
        } else if (_fatigueDebt >= upWarn) {
          _fatigueState = 'warning';
        } else {
          _fatigueState = 'fresh';
        }
        break;
    }

    _imuProcessor.addSample(
      posture.Esp32Packet(
        pitch: packet.pitch,
        roll: packet.roll,
        yaw: packet.yaw,
        emgRaw: emgRaw,
      ),
    );

    final imuDecision = _imuProcessor.infer();
    final postureConfidence = imuDecision?.confidence ?? 0.0;
    final classIndex = imuDecision?.classIndex ?? 0;
    final postureScore = imuDecision?.qualityScore ?? 0.0;
    final postureScoreCategory = imuDecision?.qualityCategory ?? 'Poor';
    final deviationMagnitude = imuDecision?.deviationMagnitude ?? 0.0;
    final alertLevel = imuDecision?.alertLevel ?? 0;
    final alertMessage = imuDecision?.alertMessage ?? 'normal movement';
    final sustainedDurationSec = imuDecision?.sustainedDurationSec ?? 0.0;
    final isOutsideTolerance = imuDecision?.isOutsideTolerance ?? false;
    final filteredPitch = _imuProcessor.lastFilteredPitch;
    final filteredRoll = _imuProcessor.lastFilteredRoll;

    // Angle kiri/kanan & depan/belakang: jangan pakai max(abs(pitch),abs(roll))
    // karena bisa membuat angle terlihat “mengunci 90°” saat salah sumbu/konvensi.
    // Gunakan magnitude planar yang konsisten dengan deviationMagnitude di processor.
    final angleValue = sqrt(filteredPitch * filteredPitch + filteredRoll * filteredRoll)
        .clamp(0.0, 90.0);


    if (imuDecision != null) {
      _labelBuffer.add(imuDecision.label);
      if (_labelBuffer.length > 10) _labelBuffer.removeAt(0);
    }
    final direction = _getMode(_labelBuffer);

    final now = DateTime.now();
    _sessionStart ??= now;
    _sessionDuration = now.difference(_sessionStart!);

    _activationBuffer.add(activationLevel);
    if (_activationBuffer.length > _bufferSize) {
      _activationBuffer.removeAt(0);
    }
    final smoothedActivation =
        _activationBuffer.reduce((a, b) => a + b) / _activationBuffer.length;

    final postureStatus =
        _calculatePostureStatus(direction, postureConfidence);
    final muscleStatus = _calculateMuscleStatus(
      emgZ,
      smoothedActivation,
      activeCount: activeCount,
    );

    // Debug EMG only on state change to reduce noise
    if (muscleStatus != _prevMuscleStatusLog || postureStatus != _prevPostureStatusLog) {
      if (_calResult != null && _calResult!.isValid) {
        final baseMean = _calResult!.emgBaselineMean;
        final rmsPct = (rmsRatio * 100.0).clamp(0.0, 1000.0);
        debugPrint(
          '[STATE CHANGE LOG] posture=$_prevPostureStatusLog->$postureStatus '
          'direction=$direction | muscle=$_prevMuscleStatusLog->$muscleStatus '
          'emgRaw=${emgRaw.toStringAsFixed(1)} baseMean=${baseMean.toStringAsFixed(1)} '
          'rmsRatio=${rmsRatio.toStringAsFixed(2)} rmsPct=${rmsPct.toStringAsFixed(1)}% '
          'emgZ=${emgZ.toStringAsFixed(2)} fatigueDebt=${_fatigueDebt.toStringAsFixed(3)}',
        );
      } else {
        debugPrint(
          '[STATE CHANGE LOG] posture=$_prevPostureStatusLog->$postureStatus '
          'direction=$direction | muscle=$_prevMuscleStatusLog->$muscleStatus '
          'emgRaw=${emgRaw.toStringAsFixed(1)} rmsRatio=${rmsRatio.toStringAsFixed(2)} '
          'emgZ=${emgZ.toStringAsFixed(2)} fatigueDebt=${_fatigueDebt.toStringAsFixed(3)}',
        );
      }
      _prevMuscleStatusLog = muscleStatus;
      _prevPostureStatusLog = postureStatus;
    }


    final double rollingRms = _computeRollingRms(_emgWindow);

    onEmit?.call({
      'ts': DateTime.now().toIso8601String(),
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'posture': {

        'pitch': filteredPitch,
        'roll': filteredRoll,
        'yaw': packet.yaw,
        'status': postureStatus,
        'direction': direction,
        'angle': angleValue,
        'confidence': postureConfidence,
        'classIndex': classIndex,
        'qualityScore': postureScore,
        'qualityCategory': postureScoreCategory,
        'score': postureScore,
        'scoreCategory': postureScoreCategory,
        'deviationMagnitude': deviationMagnitude,
        'alertLevel': alertLevel,
        'alertMessage': alertMessage,
        'sustainedDurationSec': sustainedDurationSec,
        'isOutsideTolerance': isOutsideTolerance,
      },
      'muscle': {
        'raw': emgRaw,              // original ADC value (pre-despike)
        'raw_filtered': emgFiltered, // MAD-despiked value actually used
        'rms_ratio': rmsRatio,
        'baseline_mean': _rmsBaseline,          // adaptive (may differ from cal)
        'baseline_mean_cal': _calBaselineMean,  // original cal value
        'baseline_std': _calResult?.emgBaselineStd,
        'rms_voltage': rollingRms,
        'instantActivation': activationLevel,
        'activation_level': smoothedActivation,
        // fatiguePercent = accumulated session fatigue (0-100%).
        // Always uses _fatigueDisplay — a monotonically-accumulating value
        // that rises with effort and drains very slowly, giving true
        // session-level fatigue memory rather than a snapshot of the
        // instantaneous Dimitrov index.
        'fatiguePercent': _fatigueDisplay,
        'fatigue_dimitrov_pct': dimitrovFatiguePct,
        'fatigue_debt_pct': (_fatigueDebt * 100.0).clamp(0.0, 100.0),
        'fatigue_display_pct': _fatigueDisplay,
        'dimitrov_index': _dimitrovIndex,
        'mnf_drop': mnfDrop,
        'fatigueState': _fatigueState,
        'status': muscleStatus,
        'zScore': emgZ,
        'rms': rollingRms,
        'mvc_pct': smoothedActivation,
        'mean': null,
        'std': null,
        'motionArtifact': null,
        'skor': (smoothedActivation ~/ 10).toInt(),
        'uprightDurationSec': _sessionDuration.inSeconds,
        'fatigueDebt': _fatigueDebt,
        'mnf': mnf,
        'mdf': mdf,
        // Signal Quality Index — UI shows warning when false
        'sqi_good': _sqiGood,
        'sqi_value': _sqiValue,
      },
      // ── Pipeline timing (audit) ────────────────────────────────────────
      'packet_received_at'   : packetReceivedAt,
      'feedback_given_at'    : DateTime.now().millisecondsSinceEpoch,
      'processing_latency_ms': DateTime.now().millisecondsSinceEpoch - packetReceivedAt,
      'status_changed': () {
        final key = '${postureStatus}_$muscleStatus';
        final changed = key != _lastStatusKey ? 1 : 0;
        _lastStatusKey = key;
        return changed;
      }(),
    });
  }

  String _getMode(List<String> list) {
    if (list.isEmpty) return 'upright';
    final map = <String, int>{};
    for (final item in list) {
      map[item] = (map[item] ?? 0) + 1;
    }
    return map.entries.reduce((a, b) => a.value > b.value ? a : b).key;
  }

  String _calculatePostureStatus(
      String direction, double confidence) {
    final dirLower = direction.toLowerCase();
    if (dirLower == 'normal' ||
        dirLower == 'baik' ||
        dirLower == 'upright' ||
        dirLower == 'ideal') {
      return 'ideal';
    }
    if (confidence > 0.6) return 'bad';
    return 'warning';
  }

  String _calculateMuscleStatus(
    double emgZ,
    double activationLevel, {
    required int activeCount,
  }) {
    final absz = emgZ.abs();
    final debt = _fatigueDebt;

    // Warm-up gating: selama masih pemanasan, jangan label fatigue/warning
    // karena baseline baru terbentuk.
    if (_emgWarmupCounter < _emgWarmupSamples) {
      return 'ideal';
    }

    final bool sustained = activeCount >= _fatiguedConsecutiveActiveCount;
    final bool zStrong = absz >= _zFatiguedThreshold;

    final double adaptiveDebtThreshold = _getAdaptiveFatigueThresholdSec();

    if (_fatigueState == 'fatigued' ||
        (zStrong && sustained) ||
        (debt >= adaptiveDebtThreshold && sustained)) {
      return 'fatigued';
    }

    if (_fatigueState == 'warning' ||
        ((absz >= _contractionZThresh || debt >= 0.25) && activationLevel >= 30.0)) {
      return 'warning';
    }

    return 'ideal';

  }

  void dispose() {
    _connectionStateController.close();
  }
}

