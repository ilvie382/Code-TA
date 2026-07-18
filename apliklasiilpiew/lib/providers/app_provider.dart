import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/data_models.dart';
import '../services/esp32_service.dart';
import '../services/calibration.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import '../services/history_service.dart';


import '../theme.dart';


// ═══════════════════════════════════════════════════════
//  APP STATE PROVIDER
// ═══════════════════════════════════════════════════════

class ChartDataPoint {
  final DateTime timestamp;
  final double value1;
  final double? value2;
  final String status;
  ChartDataPoint({
    required this.timestamp,
    required this.value1,
    this.value2,
    required this.status,
  });
}

class AppProvider extends ChangeNotifier {

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();
  final Esp32Service _svc = Esp32Service();
  final HistoryService _historyService = HistoryService();
  Esp32Service get svc => _svc;
  HistoryService get historyExportService => _historyService;

  // ── Auth ──────────────────────────────────────────────
  // FIX: Ganti 'User' (Firebase) dengan 'LocalUser' yang ada di data_models.dart
  LocalUser? _user;
  LocalUser? get user => _user;
  String get uid => _user?.uid ?? '';
  String get userName => _user?.name ?? 'Pengguna';

  // ── Device ───────────────────────────────────────────
  String _selectedDeviceMac = '';
  String get selectedDeviceMac => _selectedDeviceMac;

  final String _deviceId = 'device_001'; // TODO: load from user profile
  String get deviceId => _deviceId;

  int _lastActiveEpoch = 0;
  bool _isDeviceOnline = false;
  Timer? _watchdogTimer;

  int get lastActiveEpoch => _lastActiveEpoch;
  bool get isDeviceOnline => _isDeviceOnline;

  // ── Module 1 ─────────────────────────────────────────
  Module1Data _module1 = Module1Data.empty();
  Module1Data get module1 => _module1;
  StreamSubscription? _mod1Sub;

  // Notification tracking - debounce 5min per module
  DateTime? _lastPostureNotif;
  DateTime? _lastMuscleNotif;
  DateTime? _lastFhpNotif;
  DateTime? _lastPressureNotif;

  // Vibration tracking - more aggressive debounce for 'bad' status
  DateTime? _lastPostureVib;
  DateTime? _lastMuscleVib;
  DateTime? _lastFhpVib;
  DateTime? _lastPressureVib;

  // Sustained-state confirmation counters.
  // A 'bad'/'fatigued' alert only fires after the status has been
  // confirmed for _kSustainedThreshold consecutive stream packets (~20 Hz).
  // This prevents brief movement spikes from triggering vibration spam.
  static const int _kSustainedThreshold = 10; // ~0.5s @20Hz
  int _postureConsecutiveBad = 0;
  int _muscleConsecutiveBad  = 0;

  // ── FHP ──────────────────────────────────────────────
  FHPData _fhp = FHPData.empty();
  FHPData get fhp => _fhp;
  StreamSubscription? _fhpSub;

  // ── Pressure ─────────────────────────────────────────
  PressureData _pressure = PressureData.empty();
  PressureData get pressure => _pressure;
  StreamSubscription? _pressureSub;
  StreamSubscription? _connSub;

  // ── Firebase FHP (Module 2) ────────────────────────────
  // Stream terpisah dari Firebase Realtime DB untuk menjaga HomeScreen
  // tetap sinkron dengan Module2Screen yang membaca dari Firebase.
  StreamSubscription? _firebaseFhpSub;
  StreamSubscription? _sistemKontrolSub; // watch is_active field
  Timer? _fhpInactivityTimer;            // offline jika tak ada data 2 menit
  static const int _fhpInactivitySec = 120;

  // ── Firebase Monitor (Module 3) ───────────────────────
  // Stream dari path Monitor/ agar HomeScreen card modul 3 realtime.
  StreamSubscription? _firebaseMonitorSub;

  DateTime _lastSaveModule1 = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSaveModule2 = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSaveModule3 = DateTime.fromMillisecondsSinceEpoch(0);
  // History is enabled — data saved to SQLite and accessible from the
  // Riwayat screen and CSV/PDF export.
  final bool _historyDisabled = false;

  // ── Notifications ─────────────────────────────────────
  List<AppNotification> _notifications = [];
  List<AppNotification> get notifications => _notifications;
  int get unreadCount => _notifications.where((n) => !n.read).length;
  StreamSubscription? _notifSub;

  // ── History ───────────────────────────────────────────
  HistorySummary _historySummary = HistorySummary.empty();
  HistorySummary get historySummary => _historySummary;
  List<Map<String, dynamic>> _historyEntries = [];
  List<Map<String, dynamic>> get historyEntries => _historyEntries;
  String _historyPeriod = 'day';
  String get historyPeriod => _historyPeriod;
  bool _historyLoading = false;
  bool get historyLoading => _historyLoading;

  // Live summary for home (computed from realtime)
  double get liveMuscleLoad => _isDeviceOnline
      ? (_module1.muscle.fatigueLevel / 100.0).clamp(0.0, 1.0)
      : 0.0;
  double get liveFhpRisk => _isDeviceOnline
      ? (_fhp.durationFhpMin / 120.0).clamp(0.0, 1.0)
      : 0.0;
  double get livePressureImbalance => _isDeviceOnline
      ? ((_pressure.leftPct - _pressure.rightPct).abs() / 100.0)
          .clamp(0.0, 1.0)
      : 0.0;

  // Buffers for realtime charts (max 60 points ~5min)
  final List<dynamic> _module1Buffer = [];
  List<dynamic> get module1ChartData => List.unmodifiable(_module1Buffer);
  final List<dynamic> _fhpBuffer = [];
  List<dynamic> get fhpChartData => List.unmodifiable(_fhpBuffer);
  final List<dynamic> _pressureBuffer = [];
  List<dynamic> get pressureChartData => List.unmodifiable(_pressureBuffer);

  CalibrationPhase get calibrationPhase => _svc.calibrationPhase;
  int get calibrationPhaseRemainingMs => _svc.calibrationPhaseRemainingMs;
  int get calibrationPhaseTotalMs => _svc.calibrationPhaseTotalMs;
  String? get calibrationTitle => _svc.calibrationTitle;
  String? get calibrationGuide => _svc.calibrationGuide;
  int  get autoRetryCount  => _svc.autoRetryCount;
  bool get maxRetryReached => _svc.maxRetryReached;

  String get module1WorstStatus {
    final postureStatus = _module1.posture.effectiveStatus;
    final muscleStatus = _module1.muscle.status;

    if (postureStatus == 'bad' || muscleStatus == 'fatigued') return 'bad';
    if (postureStatus == 'warning' || muscleStatus == 'warning') return 'warning';
    return 'ideal';
  }

  // ── Profile ───────────────────────────────────────────
  String _desc = '';
  String? _photoUrl;
  Uint8List? _photoBytes;
  String get desc => _desc;
  String? get photoUrl => _photoUrl;
  Uint8List? get photoBytes => _photoBytes;

  Future<void> loadProfile() async {
    if (uid.isEmpty) return;
    final p = await _svc.getUserProfile(uid);
    if (p != null) {
      _desc = p['desc'] ?? '';
      _photoUrl = p['photoUrl'];
      if (_photoUrl != null && _photoUrl!.startsWith('local://')) {
        _photoBytes = await _svc.getLocalPhoto(uid);
      }
      notifyListeners();
    }
  }

  Future<void> updateProfile({XFile? photo, String? newDesc}) async {
    if (photo != null) {
      // FIX: Ganti 'uploadProfilePhoto' dengan 'saveProfilePhoto' sesuai esp32_service.dart
      _photoUrl = await _svc.saveProfilePhoto(uid, photo);
      _photoBytes = await photo.readAsBytes();
    }
    if (newDesc != null) {
      _desc = newDesc;
      await _svc.setUserProfile(uid, desc: _desc);
    }
    notifyListeners();
  }

  Future<void> init({String? uid, String? name, String? email}) async {
    final userId = uid ?? 'demo_user';
    _user = LocalUser(
      uid: userId,
      name: name ?? (uid == null ? 'Demo User' : 'ErgoSense User'),
      email: email ?? (uid == null ? 'demo@ergosense.app' : ''),
    );
    debugPrint('[DEBUG AppProvider] init() local user: $userId');

    final prefs = await SharedPreferences.getInstance();
    // Use a uid-scoped key so different user accounts on the same device
    // each remember their own last-used BLE MAC independently.
    final macKey = uid != null ? 'selected_mac_$uid' : 'selected_mac';
    _selectedDeviceMac = prefs.getString(macKey) ?? prefs.getString('selected_mac') ?? '';

    try {
      await loadProfile();
    } catch (e) {
      debugPrint('[DEBUG AppProvider] Profile load failed (permission?): $e');
    }

    if (!_historyDisabled) {
      await loadHistory();
      await _refreshNotifications();
    }

    _startStreams();
    _startWatchdog();
    notifyListeners();
  }

  /// Sign out the current user, cancel all streams, reset per-user in-memory
  /// state and notification debounce timers, then sign out of Firebase Auth.
  /// The caller should navigate to '/auth_entry' or '/login' after awaiting this.
  Future<void> logout() async {
    // Cancel all active subscriptions
    _mod1Sub?.cancel();
    _connSub?.cancel();
    _fhpSub?.cancel();
    _pressureSub?.cancel();
    _notifSub?.cancel();
    _firebaseFhpSub?.cancel();
    _sistemKontrolSub?.cancel();
    _firebaseMonitorSub?.cancel();
    _watchdogTimer?.cancel();
    _fhpInactivityTimer?.cancel();

    // Disconnect BLE
    await _svc.disconnect();

    // Reset all per-user in-memory data
    _user = null;
    _module1 = Module1Data.empty();
    _fhp = FHPData.empty();
    _pressure = PressureData.empty();
    _notifications = [];
    _historySummary = HistorySummary.empty();
    _historyEntries = [];
    _module1Buffer.clear();
    _fhpBuffer.clear();
    _pressureBuffer.clear();
    _selectedDeviceMac = '';
    _isDeviceOnline = false;
    _lastActiveEpoch = 0;
    _desc = '';
    _photoUrl = null;
    _photoBytes = null;

    // Reset all notification debounce timestamps so the next user starts clean
    _lastPostureNotif = null;
    _lastMuscleNotif = null;
    _lastFhpNotif = null;
    _lastPressureNotif = null;
    _lastPostureVib = null;
    _lastMuscleVib = null;
    _lastFhpVib = null;
    _lastPressureVib = null;
    _postureConsecutiveBad = 0;
    _muscleConsecutiveBad  = 0;
    _dialogInFlight = false;
    _lastDialogShownAt = null;

    await FirebaseAuth.instance.signOut();

    notifyListeners();
    debugPrint('[AppProvider] logout() complete — user signed out');
  }

  Future<void> setDeviceMac(String mac) async {
    _selectedDeviceMac = mac;
    final prefs = await SharedPreferences.getInstance();
    final macKey = uid.isNotEmpty ? 'selected_mac_$uid' : 'selected_mac';
    await prefs.setString(macKey, mac);
    _startStreams(); // Restart streams with new MAC
    notifyListeners();
  }

  void _startStreams() {
    _connSub?.cancel();
    _connSub = _svc.connectionStateStream.listen((state) {
      debugPrint('[BLE State] $state');
      if (state == DeviceConnectionState.connected) {
        _isDeviceOnline = true;
        _lastActiveEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      } else if (state == DeviceConnectionState.disconnected) {
        // Do NOT wipe module data immediately if calibration is in progress.
        // The BLE stack may send a transient disconnect during calibration,
        // and wiping data would cause a UI flash and break the calibration flow.
        final isCalibratingNow = _svc.isCalibrating;
        if (!isCalibratingNow) {
          _isDeviceOnline = false;
          _module1 = Module1Data.empty();
          _fhp = FHPData.empty();
          _pressure = PressureData.empty();
        } else {
          debugPrint('[BLE State] Disconnected during calibration — suppressing data wipe');
        }
      }
      notifyListeners();
    });

    _mod1Sub?.cancel();
    _mod1Sub =
        _svc.module1Stream(deviceId: _deviceId, mac: _selectedDeviceMac).listen((data) {
      // Skip calibration heartbeat packets — they keep the stream alive during
      // calibration but carry no real posture/muscle data.
      if (data.isHeartbeat) {
        // Heartbeat: refresh watchdog but don't overwrite module1 display data.
        // We still call notifyListeners so the calibration phase countdown
        // and state chip in the UI stay updated while data is flowing.
        _lastActiveEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        notifyListeners();
        return;
      }

      _module1 = data;
      debugPrint('[MODULE1 STREAM] lastActive=${data.lastActiveEpoch} posture=${data.posture.status} dir=${data.posture.direction} angle=${data.posture.angle.toStringAsFixed(2)} conf=${data.posture.confidence ?? 'n/a'} muscleStatus=${data.muscle.status} activity=${data.muscle.activityLevel.toStringAsFixed(0)}');


      // Always refresh watchdog when any module1 payload arrives.
      // Some firmware/stream situations may temporarily send lastActiveEpoch=0,
      // which would incorrectly trigger "offline" while BLE is still connected.
      _lastActiveEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      _isDeviceOnline = true;

      // If firmware provides a valid lastActiveEpoch, prefer it.
      if (data.lastActiveEpoch > 0) {
        _lastActiveEpoch = data.lastActiveEpoch;
      }

      // Save module1 history (throttled) - disabled when history is turned off
      if (!_historyDisabled &&
          DateTime.now().difference(_lastSaveModule1).inSeconds >= 2 &&
          data.posture.status != 'offline') {
        _lastSaveModule1 = DateTime.now();
        _historyService.saveModule1Data(uid, data).catchError((error) {
          debugPrint('[HistoryService] Save module1 failed: $error');
        });
      }

      _module1Buffer.add(ChartDataPoint(
        timestamp: DateTime.now(),
        value1: data.muscle.mvcPct,
        value2: data.posture.angle,
        status: data.posture.status,
      ));
      if (_module1Buffer.length > 60) _module1Buffer.removeAt(0);

      _checkModule1Status(data);
      notifyListeners();
    });

    _fhpSub?.cancel();
    _fhpSub = _svc.fhpStream(uid).listen((data) {
      _fhp = data;

      // Save module2 history (throttled) - disabled when history is turned off
      if (!_historyDisabled &&
          DateTime.now().difference(_lastSaveModule2).inSeconds >= 10 &&
          data.status != 'offline') {
        _lastSaveModule2 = DateTime.now();
        _historyService.saveModule2Data(uid, data).catchError((error) {
          debugPrint('[HistoryService] Save module2 failed: $error');
        });
      }

      _fhpBuffer.add(ChartDataPoint(
        timestamp: DateTime.now(),
        value1: data.cvaAngle,
        status: data.status,
      ));
      if (_fhpBuffer.length > 60) _fhpBuffer.removeAt(0);
      _checkFhpStatus(data);
      notifyListeners();
    });

    _pressureSub?.cancel();
    _pressureSub = _svc.pressureStream(_deviceId).listen((data) {
      _pressure = data;

      // Save module3 history (throttled) - disabled when history is turned off
      if (!_historyDisabled &&
          DateTime.now().difference(_lastSaveModule3).inSeconds >= 10 &&
          data.status != 'offline') {
        _lastSaveModule3 = DateTime.now();
        _historyService.saveModule3Data(uid, data).catchError((error) {
          debugPrint('[HistoryService] Save module3 failed: $error');
        });
      }

      _pressureBuffer.add(ChartDataPoint(
        timestamp: DateTime.now(),
        value1: data.leftPct,
        value2: data.rightPct,
        status: data.status,
      ));
      if (_pressureBuffer.length > 60) _pressureBuffer.removeAt(0);
      _checkPressureStatus(data);
      notifyListeners();
    });

    // Poll SQLite for notifications (disabled with history)
    if (!_historyDisabled) {
      _refreshNotifications();
    }

    // Firebase FHP stream (Module 2 — real-time sync dengan HomeScreen)
    _startFirebaseFhpStream();
    _startSistemKontrolStream(); // deteksi is_active false → offline mod 2

    // Firebase Monitor stream (Module 3 — real-time sync dengan HomeScreen)
    _startFirebaseMonitorStream();
  }

  /// Listen ke Firebase path yang sama dengan Module2Screen
  /// agar kartu status modul 2 di HomeScreen ikut terupdate.
  void _startFirebaseFhpStream() {
    _firebaseFhpSub?.cancel();
    _firebaseFhpSub = FirebaseDatabase.instance
        .ref('monitoring_postur')
        .orderByChild('timestamp')
        .limitToLast(1)
        .onValue
        .listen((DatabaseEvent event) {
      final data = event.snapshot.value;
      if (data == null || data is! Map) {
        // Node kosong → offline
        _fhpInactivityTimer?.cancel();
        _fhp = FHPData(
          cvaAngle: _fhp.cvaAngle,
          durationFhpMin: _fhp.durationFhpMin,
          status: 'offline',
          sensorActive: false,
        );
        notifyListeners();
        return;
      }

      try {
        final latest = data.values.first as Map;
        final String rawStatus = (latest['status'] ?? 'offline').toString().toLowerCase();
        final double cva = (latest['sudut_cva'] ?? 0.0).toDouble();

        // Mapping status Firebase → format yang dipakai HomeScreen
        // Firebase: 'bungkuk' / 'tegak' / 'offline'
        // HomeScreen: 'bad' / 'ideal' / 'offline'
        String mappedStatus;
        if (rawStatus == 'bungkuk') {
          mappedStatus = 'bad';
        } else if (rawStatus == 'tegak' || rawStatus == 'normal') {
          mappedStatus = 'ideal';
        } else {
          mappedStatus = rawStatus; // biarkan apa adanya
        }

        _fhp = FHPData(
          cvaAngle: cva,
          durationFhpMin: _fhp.durationFhpMin, // durasi tetap dari BLE
          status: mappedStatus,
          sensorActive: true,
        );

        // Simpan ke SQLite history (throttled 10 detik) - disabled
        if (!_historyDisabled &&
            mappedStatus != 'offline' &&
            DateTime.now().difference(_lastSaveModule2).inSeconds >= 10) {
          _lastSaveModule2 = DateTime.now();
          _historyService.saveModule2Data(uid, _fhp).catchError((e) {
            debugPrint('[HistoryService] Save module2 (Firebase) failed: $e');
          });
        }

        // Update chart buffer
        _fhpBuffer.add(ChartDataPoint(
          timestamp: DateTime.now(),
          value1: cva,
          status: mappedStatus,
        ));
        if (_fhpBuffer.length > 60) _fhpBuffer.removeAt(0);

        // Reset inactivity timer — ada data baru masuk
        _resetFhpInactivityTimer();

        _checkFhpStatus(_fhp);
        notifyListeners();
      } catch (e) {
        debugPrint('[AppProvider] Firebase FHP parse error: $e');
      }
    }, onError: (e) {
      debugPrint('[AppProvider] Firebase FHP stream error: $e');
    });
  }

  /// Reset inactivity timer FHP. Jika tidak ada data baru selama
  /// [_fhpInactivitySec] detik, HomeScreen card modul 2 tampil offline.
  void _resetFhpInactivityTimer() {
    _fhpInactivityTimer?.cancel();
    _fhpInactivityTimer = Timer(const Duration(seconds: _fhpInactivitySec), () {
      _fhp = FHPData(
        cvaAngle: _fhp.cvaAngle,
        durationFhpMin: _fhp.durationFhpMin,
        status: 'offline',
        sensorActive: false,
      );
      notifyListeners();
      debugPrint('[AppProvider] FHP inactivity timeout → status offline');
    });
  }

  /// Listen ke sistem_kontrol/status untuk deteksi is_active.
  /// Jika is_active == false, HomeScreen card modul 2 langsung offline.
  void _startSistemKontrolStream() {
    _sistemKontrolSub?.cancel();
    _sistemKontrolSub = FirebaseDatabase.instance
        .ref('sistem_kontrol/status')
        .onValue
        .listen((DatabaseEvent event) {
      final raw = event.snapshot.value;
      if (raw == null || raw is! Map) return;
      final bool isActive = raw['is_active'] == true;
      if (!isActive) {
        // Sistem dimatikan → offline segera
        _fhpInactivityTimer?.cancel();
        _fhp = FHPData(
          cvaAngle: _fhp.cvaAngle,
          durationFhpMin: _fhp.durationFhpMin,
          status: 'offline',
          sensorActive: false,
        );
        notifyListeners();
        debugPrint('[AppProvider] sistem_kontrol is_active=false → FHP offline');
      }
    }, onError: (e) {
      debugPrint('[AppProvider] sistem_kontrol stream error: $e');
    });
  }

  /// Listen ke Firebase path Monitor/ agar HomeScreen card modul 3
  /// menampilkan data realtime (Status, Kiri, Kanan, Durasi, Keseimbangan).
  void _startFirebaseMonitorStream() {
    _firebaseMonitorSub?.cancel();
    _firebaseMonitorSub = FirebaseDatabase.instance
        .ref('Monitor')
        .onValue
        .listen((DatabaseEvent event) {
      final raw = event.snapshot.value;
      if (raw == null || raw is! Map) {
        _pressure = PressureData(
          leftPct: 0,
          rightPct: 0,
          status: 'offline',
          durationMinutes: _pressure.durationMinutes,
        );
        notifyListeners();
        return;
      }

      try {
        final data = Map<String, dynamic>.from(raw);

        // Baca Kiri, Kanan, Keseimbangan, Status, Status_Modul
        // Durasi & Total_Duduk DIABAIKAN — dihitung lokal di Module3Screen
        final double kiri  = (data['Kiri']  ?? 0).toDouble();
        final double kanan = (data['Kanan'] ?? 0).toDouble();
        final String keseimbangan = (data['Keseimbangan'] ?? '-').toString();
        final String rawStatus    = (data['Status'] ?? 'IDLE').toString().toUpperCase();
        final String statusModul  = (data['Status_Modul'] ?? 'OFFLINE').toString().toUpperCase();

        // Hitung persentase kiri/kanan
        final double total = kiri + kanan;
        final double kiriPct  = total > 0 ? (kiri  / total * 100) : 0;
        final double kananPct = total > 0 ? (kanan / total * 100) : 0;

        // Mapping status → format yang dipakai HomeScreen card Modul 3
        // Prioritas: Status_Modul → Monitor/Status → Keseimbangan
        String mappedStatus;
        if (statusModul != 'ONLINE') {
          // Modul offline (perangkat mati / tidak terkoneksi)
          mappedStatus = 'offline';
        } else if (rawStatus == 'IDLE') {
          // Tidak ada aktivitas duduk → tampilkan sebagai offline (abu-abu)
          mappedStatus = 'offline';
        } else if (rawStatus == 'BERDIRI') {
          // Berdiri — tidak sedang duduk
          mappedStatus = 'offline';
        } else if (rawStatus == 'DUDUK') {
          // Sedang duduk → cek keseimbangan
          if (keseimbangan.toLowerCase().contains('tidak')) {
            mappedStatus = 'warning'; // duduk tapi tidak seimbang
          } else {
            mappedStatus = 'ideal';   // duduk dengan posisi seimbang
          }
        } else {
          // Status tidak dikenal → fallback ke keseimbangan
          mappedStatus = keseimbangan.toLowerCase().contains('tidak') ? 'warning' : 'ideal';
        }

        _pressure = PressureData(
          leftPct: kiriPct,
          rightPct: kananPct,
          status: mappedStatus,
          durationMinutes: 0, // dikelola lokal di Module3Screen
        );

        // Update chart buffer
        _pressureBuffer.add(ChartDataPoint(
          timestamp: DateTime.now(),
          value1: kiriPct,
          value2: kananPct,
          status: mappedStatus,
        ));
        if (_pressureBuffer.length > 60) _pressureBuffer.removeAt(0);

        // Simpan ke SQLite history (throttled 10 detik) - disabled
        if (!_historyDisabled &&
            mappedStatus != 'offline' &&
            DateTime.now().difference(_lastSaveModule3).inSeconds >= 10) {
          _lastSaveModule3 = DateTime.now();
          _historyService.saveModule3Data(uid, _pressure).catchError((e) {
            debugPrint('[HistoryService] Save module3 (Firebase) failed: $e');
          });
        }

        // Baca field Notifikasi dari Firebase
        // true  → kirim peringatan ke user
        // false → tidak ada notifikasi (jangan panggil _checkPressureStatus)
        final bool notifikasi = data['Notifikasi'] == true;
        if (notifikasi) {
          _triggerModule3Notif(
            kiriPct: kiriPct,
            kananPct: kananPct,
            keseimbangan: keseimbangan,
          );
        }

        notifyListeners();

        debugPrint('[AppProvider] Monitor → kiri=${kiriPct.toStringAsFixed(1)}% kanan=${kananPct.toStringAsFixed(1)}% status=$mappedStatus notifikasi=$notifikasi');
      } catch (e) {
        debugPrint('[AppProvider] Firebase Monitor parse error: $e');
      }
    }, onError: (e) {
      debugPrint('[AppProvider] Firebase Monitor stream error: $e');
    });
  }

  Future<void> _refreshNotifications() async {
    if (_historyDisabled) return;
    debugPrint('[DEBUG] Refreshing notifications for UID: $uid');
    _notifications = await _historyService.getNotifications(uid);
    debugPrint('[DEBUG] Found ${_notifications.length} notifications');
    notifyListeners();
  }

  void _startWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final currentEpoch =
          DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final diffSeconds = currentEpoch - _lastActiveEpoch;

      // If we haven't received data for 15s, mark as offline.
      // Do NOT mark offline while calibration is active (any non-idle, non-success state).
      // Also keep alive when state is 'failed' — firmware may still be streaming
      // CAL:EMG packets that will trigger a re-validate, and we don't want the
      // watchdog to kill the device before that can happen.
      final isCalibratingNow = _svc.isCalibrating;
      final isCalibrationFailed =
          _svc.calibrationPhase == CalibrationPhase.failed;

      if (diffSeconds > 15 && _isDeviceOnline &&
          !isCalibratingNow && !isCalibrationFailed) {
        debugPrint('[DEBUG Watchdog] Device timed out (diff=$diffSeconds). Going offline.');
        _isDeviceOnline = false;
        _module1 = _createOfflineModule1Data();
        _fhp = _createOfflineFHPData();
        _pressure = _createOfflinePressureData();
        notifyListeners();
      }
    });
  }

  Module1Data _createOfflineModule1Data() => Module1Data(
        timestamp: '',
        lastActiveEpoch: 0,
        posture: PostureData(
          pitch: 0,
          roll: 0,
          yaw: 0,
          status: 'offline',
          direction: 'offline',
          angle: 0,
        ),
        muscle: MuscleData(
          rmsVoltage: 0,
          mvcPct: 0,
          status: 'offline',
          zScore: 0,
          rms: 0,
          mean: 0,
          std: 0,
          skor: 0,
          activityLevel: 0,
          fatigueLevel: 0,
          compensation: 'Offline',
        ),
      );

  FHPData _createOfflineFHPData() => FHPData(
        cvaAngle: 0,
        durationFhpMin: 0,
        status: 'offline',
        sensorActive: false,
      );

  PressureData _createOfflinePressureData() => PressureData(
        leftPct: 0,
        rightPct: 0,
        status: 'offline',
        durationMinutes: 0,
      );

  /// Copy the live SQLite database to the public Downloads/ErgoSense folder
  /// so the user can access it with a file manager or pull it with ADB.
  Future<String> copyDatabaseToDownloads() async {
    try {
      final file = await _historyService.copyDatabaseToDownloads();
      return file.path;
    } catch (e) {
      debugPrint('[AppProvider] copyDatabaseToDownloads failed: $e');
      rethrow;
    }
  }

  Future<void> loadHistory({String period = 'day'}) async {
    if (uid.isEmpty) {
      _historySummary = HistorySummary.empty();
      _historyEntries = [];
      _historyLoading = false;
      notifyListeners();
      return;
    }

    _historyLoading = true;
    notifyListeners();

    try {
      _historySummary =
          await _historyService.getHistorySummary(uid, period: period);
      _historyEntries =
          await _historyService.getAllHistory(uid, period: period);
    } catch (e) {
      debugPrint('[History] Load failed: $e');
      _historySummary = HistorySummary.empty();
      _historyEntries = [];
    }

    _historyLoading = false;
    notifyListeners();
  }

  Future<void> markNotificationRead(String notifId) async {
    if (_historyDisabled) return;
    await _historyService.markNotificationRead(uid, notifId);
    await _refreshNotifications();
  }

  // Expose FHP write for camera inference results
  Future<void> writeFHPResult({
    required double cvaAngle,
    required String status,
    required double durationMin,
  }) async {
    await _svc.writeFHPResult(
      uid: uid,
      cvaAngle: cvaAngle,
      status: status,
      durationMin: durationMin,
    );
  }

  Future<void> _pushNotification({
    required int module,
    required String title,
    required String body,
    required String severity,
  }) async {
    final notif = AppNotification(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      ts: DateTime.now().toIso8601String(),
      type: 'alert',
      module: module,
      title: title,
      body: body,
      severity: severity,
      read: false,
    );
    if (!_historyDisabled) {
      await _historyService.saveNotification(uid, notif);
      debugPrint('[DEBUG] Notification saved to SQLite: ${notif.title}');
      await _refreshNotifications();
      debugPrint('[Local NOTIF] Pushed and saved to SQLite: $title');
    }
  }

  bool _dialogInFlight = false;
  DateTime? _lastDialogShownAt;

  void _showModernDialog({
    required String title,
    required String message,
    required String severity,
  }) {
    // Rate limit + single-flight guard to prevent dialog spam from fast streams.
    final now = DateTime.now();
    if (_dialogInFlight) return;
    if (_lastDialogShownAt != null &&
        now.difference(_lastDialogShownAt!).inSeconds < 20) {
      return;
    }

    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;

    _dialogInFlight = true;
    _lastDialogShownAt = now;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        showDialog(
          context: ctx,
          barrierDismissible: true,
          builder: (context) => Dialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            elevation: 8,
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: severity == 'bad'
                      ? AppColors.statusBad.withValues(alpha: 0.3)
                      : AppColors.accent.withValues(alpha: 0.3),
                  width: 1.5,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 48,
                    color: severity == 'bad'
                        ? AppColors.statusBad
                        : AppColors.statusWarn,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    style: AppTextStyle.subheading.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFamily: 'JetBrainsMono',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    style: AppTextStyle.body.copyWith(
                      fontFamily: 'JetBrainsMono',
                      height: 1.4,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding:
                                const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(
                            'OK',
                            style: AppTextStyle.body.copyWith(
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.accent,
                            padding:
                                const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                          },
                          child: Text(
                            'Detail',
                            style: AppTextStyle.body.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      } catch (e, st) {
        debugPrint('[AppProvider] _showModernDialog failed: $e\n$st');
      } finally {
        _dialogInFlight = false;
      }
    });
  }

  void _checkModule1Status(Module1Data data) {
    final now = DateTime.now();
    final fiveMinAgo  = now.subtract(const Duration(minutes: 5));
    final twoMinAgo   = now.subtract(const Duration(minutes: 2));
    // 'fatigued'/'bad' vibration raised from 10s → 30s to reduce spam.
    final thirtySecAgo = now.subtract(const Duration(seconds: 30));

    final effectivePostureStatus = data.posture.effectiveStatus;
    final isPostureBad     = effectivePostureStatus == 'bad';
    final isPostureWarning = effectivePostureStatus == 'warning';

    final isMuscleBad     = data.muscle.status == 'fatigued';
    final isMuscleWarning = data.muscle.status == 'warning';

    // ── Posture Logic ────────────────────────────────────────────────
    if (isPostureBad) {
      _postureConsecutiveBad++;
    } else {
      // Reset counter when status clears — any non-bad reading resets it
      // so a single stray packet can't carry over to the next tilt event.
      _postureConsecutiveBad = 0;
    }

    final postureConfirmed = _postureConsecutiveBad >= _kSustainedThreshold;

    if ((isPostureBad && postureConfirmed) || isPostureWarning) {
      final isBad = isPostureBad;
      // bad: vib every 30s (was 10s), notif every 2min (was 1min)
      // warning: vib every 5min, notif every 5min — unchanged
      final vibInterval   = isBad ? thirtySecAgo : fiveMinAgo;
      final notifInterval = isBad ? twoMinAgo    : fiveMinAgo;

      if (_lastPostureVib == null || _lastPostureVib!.isBefore(vibInterval)) {
        _lastPostureVib = now;
        _svc.vibrate();
      }

      if (_lastPostureNotif == null || _lastPostureNotif!.isBefore(notifInterval)) {
        _lastPostureNotif = now;

        final severity = isBad ? 'high' : 'medium';
        final title = 'Peringatan Postur';
        final body = 'Posisi duduk: ${data.posture.direction} '
            '${data.posture.angle.toStringAsFixed(1)}°';

        _pushNotification(module: 1, title: title, body: body, severity: severity);
        _showModernDialog(title: title, message: body, severity: severity);
      }
    }

    // ── Muscle Logic ────────────────────────────────────────────────
    if (isMuscleBad) {
      _muscleConsecutiveBad++;
    } else {
      _muscleConsecutiveBad = 0;
    }

    final muscleConfirmed = _muscleConsecutiveBad >= _kSustainedThreshold;

    if ((isMuscleBad && muscleConfirmed) || isMuscleWarning) {
      final isBad = isMuscleBad;
      // bad: vib every 30s (was 10s), notif every 2min (was 1min)
      // warning: vib every 5min, notif every 5min — unchanged
      final vibInterval   = isBad ? thirtySecAgo : fiveMinAgo;
      final notifInterval = isBad ? twoMinAgo    : fiveMinAgo;

      if (_lastMuscleVib == null || _lastMuscleVib!.isBefore(vibInterval)) {
        _lastMuscleVib = now;
        _svc.vibrate();
      }

      if (_lastMuscleNotif == null || _lastMuscleNotif!.isBefore(notifInterval)) {
        _lastMuscleNotif = now;

        final severity = isBad ? 'high' : 'medium';
        final title = 'Peringatan Otot';
        final body = 'Kelelahan otot terdeteksi: '
            '${data.muscle.activityLevel.toStringAsFixed(0)}% aktivitas';

        _pushNotification(module: 1, title: title, body: body, severity: severity);
        _showModernDialog(title: title, message: body, severity: severity);
      }
    }
  }

  void _checkFhpStatus(FHPData data) {
    final now = DateTime.now();
    final fiveMinAgo = now.subtract(const Duration(minutes: 5));
    final oneMinAgo = now.subtract(const Duration(minutes: 1));
    // Modul 2: semua interval minimal 1 menit agar tidak spam
    // bad → vibrasi 1 menit, notifikasi 1 menit
    // warning → vibrasi 5 menit, notifikasi 5 menit

    final isBad = data.status == 'bad';
    final isWarning = data.status == 'warning';

    if (isBad || isWarning) {
      final vibInterval = isBad ? oneMinAgo : fiveMinAgo;
      final notifInterval = isBad ? oneMinAgo : fiveMinAgo;

      // Vibration: minimal 1 menit (sebelumnya 10 detik untuk bad)
      if (_lastFhpVib == null || _lastFhpVib!.isBefore(vibInterval)) {
        _lastFhpVib = now;
        _svc.vibrate();
      }

      // Notification: minimal 1 menit
      if (_lastFhpNotif == null || _lastFhpNotif!.isBefore(notifInterval)) {
        _lastFhpNotif = now;

        _pushNotification(
          module: 2,
          title: 'Leher Condong Berlebihan!',
          body: 'Sudut CVA ${data.cvaAngle.toStringAsFixed(1)}° - Perbaiki posisi!',
          severity: isBad ? 'high' : 'medium',
        );

        _showModernDialog(
          title: 'FHP Warning',
          message: 'Kepala condong ${data.cvaAngle.toStringAsFixed(1)}° selama ${data.durationFhpMin.toStringAsFixed(0)} menit',
          severity: isBad ? 'high' : 'medium',
        );
      }
    }
  }

  /// Notifikasi khusus Modul 3 — dipicu oleh field Monitor/Notifikasi == true.
  /// Sepenuhnya terpisah dari _checkPressureStatus (yang dipakai modul 1/BLE).
  /// Debounce: vibrasi tiap 10 detik, notifikasi/dialog tiap 1 menit.
  void _triggerModule3Notif({
    required double kiriPct,
    required double kananPct,
    required String keseimbangan,
  }) {
    final now = DateTime.now();
    final tenSecAgo = now.subtract(const Duration(seconds: 10));
    final oneMinAgo = now.subtract(const Duration(minutes: 1));

    // Vibrasi ESP32 (debounced 10 detik)
    if (_lastPressureVib == null || _lastPressureVib!.isBefore(tenSecAgo)) {
      _lastPressureVib = now;
      _svc.vibrate();
    }

    // Notifikasi + dialog (debounced 1 menit)
    if (_lastPressureNotif == null || _lastPressureNotif!.isBefore(oneMinAgo)) {
      _lastPressureNotif = now;

      final String body =
          'Keseimbangan: $keseimbangan\n'
          'Kiri: ${kiriPct.toStringAsFixed(0)}% | Kanan: ${kananPct.toStringAsFixed(0)}%\n'
          'Sesuaikan posisi duduk Anda!';

      _pushNotification(
        module: 3,
        title: '⚠️ Peringatan Tekanan Duduk!',
        body: body,
        severity: 'high',
      );

      _showModernDialog(
        title: '⚠️ Peringatan Tekanan Duduk!',
        message: body,
        severity: 'high',
      );

      debugPrint('[Module3] Notifikasi dikirim: kiri=${kiriPct.toStringAsFixed(0)}% kanan=${kananPct.toStringAsFixed(0)}%');
    }
  }

  void _checkPressureStatus(PressureData data) {
    final now = DateTime.now();
    final fiveMinAgo = now.subtract(const Duration(minutes: 5));
    final oneMinAgo = now.subtract(const Duration(minutes: 1));
    final tenSecAgo = now.subtract(const Duration(seconds: 10));

    final isBad = data.status == 'bad';
    final imbalance = (data.leftPct - data.rightPct).abs() > 30;
    final isWarning = data.status == 'warning' || imbalance;

    if (isBad || isWarning) {
      final vibInterval = (isBad || imbalance) ? tenSecAgo : fiveMinAgo;
      final notifInterval = (isBad || imbalance) ? oneMinAgo : fiveMinAgo;

      // Vibration
      if (_lastPressureVib == null || _lastPressureVib!.isBefore(vibInterval)) {
        _lastPressureVib = now;
        _svc.vibrate();
      }

      // Notification
      if (_lastPressureNotif == null || _lastPressureNotif!.isBefore(notifInterval)) {
        _lastPressureNotif = now;

        _pushNotification(
          module: 3,
          title: 'Tekanan Duduk Tidak Seimbang!',
          body: 'Kiri: ${data.leftPct}% | Kanan: ${data.rightPct}%',
          severity: isBad ? 'high' : 'medium',
        );

        _showModernDialog(
          title: 'Pressure Imbalance',
          message: 'Distribusi duduk kiri ${data.leftPct}% kanan ${data.rightPct}%',
          severity: isBad ? 'high' : 'medium',
        );
      }
    }
  }

  @override
  void dispose() {
    _mod1Sub?.cancel();
    _fhpSub?.cancel();
    _pressureSub?.cancel();
    _notifSub?.cancel();
    _watchdogTimer?.cancel();
    _firebaseFhpSub?.cancel();      // Firebase FHP stream (Module 2)
    _sistemKontrolSub?.cancel();    // sistem_kontrol watch (Module 2)
    _fhpInactivityTimer?.cancel();  // inactivity timer (Module 2)
    _firebaseMonitorSub?.cancel();  // Firebase Monitor stream (Module 3)
    super.dispose();
  }
}

