import 'dart:math';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import '../models/data_models.dart';
import 'posture_monitor.dart';
import 'calibration.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart' as ble;
import 'package:permission_handler/permission_handler.dart';
import 'package:firebase_database/firebase_database.dart';

// Nama device ESP32 sesuai firmware (BLEDevice::init("ESP32_Posture"))
const String kEsp32DeviceName = 'ESP32_Posture';

// Stub BluetoothDevice class for temporary compatibility
class BluetoothDevice {
  final String name;
  final String address;
  final bool isConnected;

  BluetoothDevice({required this.name, required this.address, this.isConnected = false});
}

class Esp32Service {
  late final PostureMonitor _postureMonitor;

  Esp32Service() {
    _postureMonitor = PostureMonitor();
  }

  Stream<ble.DeviceConnectionState> get connectionStateStream => _postureMonitor.connectionStateStream;

  // Module1 ESP32 Stream
  Stream<Module1Data> module1Stream({required String deviceId, String? mac}) async* {
    print('[DEBUG ESP32] Starting module1Stream via PostureMonitor (mac: $mac)');
    
    while (true) {
      final connected = await _postureMonitor.connect(mac: mac);
      
      if (!connected) {
        print('[DEBUG ESP32] Connection failed, retrying in 5s...');
        yield Module1Data.empty();
        await Future.delayed(const Duration(seconds: 5));
        continue;
      }

      print('[DEBUG ESP32] Connected, yielding data stream');
      
      try {
        // yield* stays here as long as dataStream is active.
        // CAL:* packets emit heartbeats to keep this stream alive during
        // calibration. We use a generous timeout as a last-resort safety net —
        // if no data at all arrives for 60s, something is truly broken.
        yield* _postureMonitor.dataStream.map(_espDataToModule1).timeout(
          const Duration(seconds: 60),
          onTimeout: (sink) {
            // Only break for reconnect if NOT calibrating. During calibration
            // (including 'failed' state where firmware keeps streaming CAL:EMG
            // for re-validate), a timeout means packets are slow — don't abort.
            final stillCalibrating = _postureMonitor.isCalibrating ||
                _postureMonitor.calibrationPhase == CalibrationPhase.failed;
            if (!stillCalibrating) {
              print('[DEBUG ESP32] Data stream timeout (not calibrating), breaking for reconnect');
              sink.add(Module1Data.empty());
            } else {
              print('[DEBUG ESP32] Data stream timeout ignored — calibration in progress (phase=${_postureMonitor.calibrationPhase})');
            }
          },
        );
        
        // If yield* finishes (e.g. dataStream closed), we loop back to reconnect
        print('[DEBUG ESP32] Data stream ended, retrying connection...');
      } catch (e) {
        print('[DEBUG ESP32] Stream error: $e. Reconnecting...');
      }
      
      await Future.delayed(const Duration(seconds: 2));
    }
  }

  // Bluetooth Device Discovery — scan BLE aktif selama [scanDurationSec] detik
  // Mengembalikan semua device yang ditemukan (ada nama), diurutkan: ESP32_Posture dahulu.
  Future<List<BluetoothDevice>> getBondedDevices({int scanDurationSec = 5}) async {
    final flutterBle = ble.FlutterReactiveBle();
    final devices = <BluetoothDevice>[];

    // Minta semua izin BLE yang diperlukan
    try {
      if (Platform.isAndroid) {
        await [
          Permission.bluetoothScan,
          Permission.bluetoothConnect,
          Permission.location,
        ].request();
      }
    } catch (e) {
      print('[BLE] Permission request error: $e');
    }

    // Scan tanpa filter service UUID agar semua device terlihat
    try {
      final sub = flutterBle
          .scanForDevices(
            withServices: [],
            scanMode: ble.ScanMode.lowLatency,
          )
          .listen((device) {
        if (device.name.isNotEmpty) {
          final existing = devices.indexWhere((d) => d.address == device.id);
          if (existing == -1) {
            devices.add(BluetoothDevice(
              name: device.name,
              address: device.id,
              // Tandai sebagai ErgoSense jika nama cocok dengan firmware
              isConnected: device.name == kEsp32DeviceName,
            ));
            print('[BLE SCAN] Found: ${device.name} (${device.id})');
          }
        }
      }, onError: (e) {
        print('[BLE SCAN] Scan error: $e');
      });

      await Future.delayed(Duration(seconds: scanDurationSec));
      await sub.cancel();
    } catch (e) {
      print('[BLE SCAN] Fatal scan error: $e');
    }

    // Urutkan: ESP32_Posture (ErgoSense) tampil paling atas
    devices.sort((a, b) {
      final aIsErgo = a.name == kEsp32DeviceName ? 0 : 1;
      final bIsErgo = b.name == kEsp32DeviceName ? 0 : 1;
      return aIsErgo.compareTo(bIsErgo);
    });

    print('[BLE SCAN] Total devices found: ${devices.length}');
    return devices;
  }

  Future<bool> isBluetoothEnabled() async {
    // Cek status BLE melalui permission — jika BLUETOOTH_CONNECT ditolak
    // berarti BLE tidak bisa digunakan
    try {
      if (Platform.isAndroid) {
        final connectStatus = await Permission.bluetoothConnect.status;
        final scanStatus = await Permission.bluetoothScan.status;
        // Jika permanently denied, return false
        if (connectStatus.isPermanentlyDenied || scanStatus.isPermanentlyDenied) {
          return false;
        }
      }
      return true;
    } catch (e) {
      print('[BLE] isBluetoothEnabled error: $e');
      return true; // default assume enabled jika tidak bisa cek
    }
  }

  Future<void> openSettings() async {
    // Buka pengaturan aplikasi agar user bisa grant izin BLE yang ditolak
    await openAppSettings();
  }


  double _toDoubleSafe(dynamic v, [double fallback = 0.0]) {
    if (v == null) return fallback;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? fallback;
  }

  int _toIntSafe(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? fallback;
  }

  Module1Data _espDataToModule1(Map<String, dynamic> espData) {
    // Calibration heartbeat — no real sensor data, return a sentinel so
    // app_provider can skip the update without overwriting live module1 data.
    if (espData['is_heartbeat'] == true) {
      return Module1Data.heartbeat();
    }

    final ts = (espData['ts'] ?? '').toString();
    final epoch = _toIntSafe(espData['last_active'], 0);
    final postureMap = espData['posture'] as Map? ?? {};
    final muscleMap = espData['muscle'] as Map? ?? {};
    final rawAngle = _toDoubleSafe(postureMap['angle'], 0.0);
    final pitch = _toDoubleSafe(postureMap['pitch'], 0.0);
    final roll = _toDoubleSafe(postureMap['roll'], 0.0);
    final derivedAngle = rawAngle > 0.0
        ? rawAngle
        : ((pitch.abs() > roll.abs() ? pitch.abs() : roll.abs()).clamp(0.0, 90.0));

    return Module1Data(
      timestamp: ts,
      lastActiveEpoch: epoch,
      posture: PostureData(
        pitch: pitch,
        roll: roll,
        yaw: _toDoubleSafe(postureMap['yaw'], 0.0),
        status: (postureMap['status'] ?? 'ideal').toString(),
        direction: (postureMap['direction'] ?? 'unknown').toString(),
        angle: derivedAngle,
        classIndex: postureMap['classIndex'] == null ? null : _toIntSafe(postureMap['classIndex']),
        confidence: postureMap['confidence'] == null ? null : _toDoubleSafe(postureMap['confidence']),
        qualityScore: postureMap['qualityScore'] == null ? null : _toDoubleSafe(postureMap['qualityScore']),
        qualityCategory: postureMap['qualityCategory']?.toString(),
        alertLevel: postureMap['alertLevel'] == null ? null : _toIntSafe(postureMap['alertLevel']),
        alertMessage: postureMap['alertMessage']?.toString(),
        sustainedDurationSec: postureMap['sustainedDurationSec'] == null
            ? null
            : _toDoubleSafe(postureMap['sustainedDurationSec']),
        isOutsideTolerance: postureMap['isOutsideTolerance'] == true,
      ),
      muscle: MuscleData.fromMap(muscleMap),
      // Timing fields emitted by PostureMonitorProcessor
      packetReceivedAt   : _toIntSafe(espData['packet_received_at'],  0),
      feedbackGivenAt    : _toIntSafe(espData['feedback_given_at'],   0),
      processingLatencyMs: _toIntSafe(espData['processing_latency_ms'], 0),
      statusChanged      : espData['status_changed'] == 1,
    );
  }

  // Profile Storage (Firebase)
  Future<String?> saveProfilePhoto(String uid, XFile imageFile) async {
    try {
      final bytes = await File(imageFile.path).readAsBytes();
      final base64String = base64Encode(bytes);
      
      await FirebaseDatabase.instance.ref('users/$uid/profile').update({
        'photoBase64': base64String,
        'updated': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      return 'firebase://$uid';
    } catch (e) {
      print('Firebase photo save error: $e');
      return null;
    }
  }

  Future<void> setUserProfile(String uid, {String? desc}) async {
    await FirebaseDatabase.instance.ref('users/$uid/profile').update({
      'desc': desc ?? '',
      'updated': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    });
  }

  Future<Map<String, dynamic>?> getUserProfile(String uid) async {
    final event = await FirebaseDatabase.instance.ref('users/$uid/profile').once();
    final val = event.snapshot.value as Map<dynamic, dynamic>?;
    
    if (val == null) return null;
    
    return {
      'desc': val['desc'] ?? '',
      'updated': val['updated'] ?? 0,
      'photoUrl': val['photoBase64'] != null ? 'firebase://$uid' : null,
    };
  }

  Future<Uint8List?> getLocalPhoto(String uid) async {
    // Actually fetches from Firebase now, but keeping method name for compatibility
    final event = await FirebaseDatabase.instance.ref('users/$uid/profile/photoBase64').once();
    final base64 = event.snapshot.value as String?;
    
    if (base64 == null) return null;
    return base64Decode(base64);
  }

  // Local History Mocks (offline demo)
  Future<HistorySummary> getHistorySummary({required String period}) async {
    await Future.delayed(const Duration(milliseconds: 500));
    return HistorySummary(
      period: period,
      badPostureMinutes: 23,
      fatigueEvents: 4,
      avgCva: 65.2,
      totalFhpMinutes: 45,
      totalSittingMinutes: 320,
      imbalanceEvents: 12,
      avgMvcPct: 28.5,
      totalSamples: 156,
    );
  }

  Future<List<Map<String, dynamic>>> getHistoryEntries({
    required String uid,
    required String module,
    int limit = 100,
  }) async {
    await Future.delayed(const Duration(milliseconds: 800));
    final now = DateTime.now();
    return List.generate(limit, (i) => {
      'ts': now.subtract(Duration(minutes: limit - i)).toIso8601String(),
      'muscle_mvc_pct': 15 + (i * 0.8) + Random().nextDouble() * 5,
      'posture_bad_minutes': 1 + (i % 4),
      'fhp_duration': Random().nextDouble() * 5,
      'pressure_imbalance': Random().nextBool(),
    });
  }

  Stream<List<AppNotification>> notificationsStream(String uid) async* {
    final prefs = await SharedPreferences.getInstance();
    final notifsJson = prefs.getStringList('notifications_$uid') ?? [];
    final mockNotifs = notifsJson.map((json) => AppNotification.fromJson(jsonDecode(json))).toList();
    yield List.from(mockNotifs);
  }

  Future<void> markNotificationRead({required String uid, required String notifId}) async {
    final prefs = await SharedPreferences.getInstance();
    final notifsJson = prefs.getStringList('notifications_$uid') ?? [];
    final updated = notifsJson.map((json) {
      final n = AppNotification.fromJson(jsonDecode(json));
      if (n.id == notifId) {
        return jsonEncode((n.copyWith(read: true)).toJson());
      }
      return json;
    }).toList();
    await prefs.setStringList('notifications_$uid', List<String>.from(updated));
  }

  Future<void> writeFHPResult({
    required String uid,
    required double cvaAngle,
    required String status,
    required double durationMin,
  }) async {
    print('[Local] FHP Result: $uid, $cvaAngle° $status $durationMin min');
  }

  // Calibration access
  void startCalibration() => _postureMonitor.startCalibration();
  void retryCalibration() => _postureMonitor.retryCalibration();
  /// Reset failed calibration state back to idle without clearing the last
  /// valid calibration result, so normal monitoring can resume immediately.
  void skipCalibration() => _postureMonitor.skipCalibration();
  void vibrate() => _postureMonitor.vibrate();
  void triggerCustomVibration(int onMs, int offMs, int repeats) =>
      _postureMonitor.triggerCustomVibration(onMs, offMs, repeats);
  bool get hasValidCalibration => _postureMonitor.lastCalibration?.isValid == true;
  CalibrationResult? get lastCalibration => _postureMonitor.lastCalibration;
  bool get isCalibrating => _postureMonitor.isCalibrating;
  CalibrationPhase get calibrationPhase => _postureMonitor.calibrationPhase;
  int get calibrationPhaseRemainingMs => _postureMonitor.calibrationPhaseRemainingMs;
  int get calibrationPhaseTotalMs => _postureMonitor.calibrationPhaseTotalMs;
  String? get calibrationTitle => _postureMonitor.calibrationTitle;
  String? get calibrationGuide => _postureMonitor.calibrationGuide;
  int  get autoRetryCount   => _postureMonitor.autoRetryCount;
  bool get maxRetryReached  => _postureMonitor.maxRetryReached;

  void dispose() => _postureMonitor.dispose();
  Future<void> disconnect() => _postureMonitor.disconnect();

  // Firebase Streams for Module 2 and 3
  Stream<FHPData> fhpStream(String uid) {
    if (uid.isEmpty) return Stream.value(FHPData.empty());
    
    return FirebaseDatabase.instance
        .ref('users/$uid/fhp')
        .onValue
        .map((event) {
      final val = event.snapshot.value as Map<dynamic, dynamic>?;
      if (val == null) return FHPData.empty();
      
      return FHPData(
        cvaAngle: (val['cvaAngle'] ?? 0).toDouble(),
        durationFhpMin: (val['durationMin'] ?? 0).toDouble(),
        status: val['status']?.toString() ?? 'normal',
        sensorActive: true,
      );
    }).handleError((e) {
      print('FHP stream error: $e');
      return FHPData.empty();
    });
  }

  Stream<PressureData> pressureStream(String deviceId) {
    if (deviceId.isEmpty) return Stream.value(PressureData.empty());
    
    // Asumsikan tekanan duduk diunggah ke users/{deviceId}/pressure
    // karena stream dari provider menggunakan deviceId
    return FirebaseDatabase.instance
        .ref('users/$deviceId/pressure')
        .onValue
        .map((event) {
      final val = event.snapshot.value as Map<dynamic, dynamic>?;
      if (val == null) return PressureData.empty();
      
      return PressureData(
        leftPct: (val['leftPct'] ?? 0).toDouble(),
        rightPct: (val['rightPct'] ?? 0).toDouble(),
        status: val['status']?.toString() ?? 'normal',
        durationMinutes: (val['durationMinutes'] ?? 0).toInt(),
      );
    }).handleError((e) {
      print('Pressure stream error: $e');
      return PressureData.empty();
    });
  }
}

// LocalUser model extension removed
