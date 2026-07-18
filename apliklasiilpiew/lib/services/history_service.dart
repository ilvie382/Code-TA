// history_service.dart - SQLite History Storage Service
import 'package:flutter/foundation.dart' show debugPrint;

import 'dart:async';
import 'dart:io';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/data_models.dart';

class HistoryService {
  // Singleton pattern
  static final HistoryService _instance = HistoryService._internal();
  factory HistoryService() => _instance;
  HistoryService._internal();

  static Database? _database;
  static Future<Database>? _dbOpenFuture;
  static const String _dbName = 'ergosense_history.db';
  // Version 6 adds: processing_latency_ms, packet_received_at,
  //                 feedback_given_at, status_changed columns.
  static const int _dbVersion = 6;

  // Table names
  static const String tableModule1 = 'module1_history';
  static const String tableModule2 = 'module2_history';
  static const String tableModule3 = 'module3_history';
  static const String tableNotifications = 'notifications_history';
  static const String tableExports = 'export_history';

  // Get database instance
  Future<Database> get database async {
    if (_database != null) return _database!;
    _dbOpenFuture ??= _initDatabase();
    return _dbOpenFuture!;
  }

  Future<Directory> _getStorageDirectory() async {
    Directory base;

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final downloads = await getDownloadsDirectory();
      base = downloads ?? await getApplicationDocumentsDirectory();
    } else if (Platform.isAndroid) {
      try {
        // Try the public Downloads directory first to make it accessible to users
        final publicDownloads = Directory('/storage/emulated/0/Download');
        if (await publicDownloads.exists()) {
          base = publicDownloads;
        } else {
          final downloadsDirs =
              await getExternalStorageDirectories(type: StorageDirectory.downloads);
          if (downloadsDirs != null && downloadsDirs.isNotEmpty) {
            base = downloadsDirs.first;
          } else {
            final extDir = await getExternalStorageDirectory();
            base = extDir ?? await getApplicationDocumentsDirectory();
          }
        }
      } catch (_) {
        base = await getApplicationDocumentsDirectory();
      }
    } else {
      base = await getApplicationDocumentsDirectory();
    }

    final dir = Directory(join(base.path, 'ErgoSense'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _ensureStoragePermission() async {
    if (Platform.isAndroid) {
      // First try requesting MANAGE_EXTERNAL_STORAGE for Android 11+
      // to permit file sharing, copying, and moving within public folders.
      final manageStatus = await Permission.manageExternalStorage.status;
      if (!manageStatus.isGranted) {
        final result = await Permission.manageExternalStorage.request();
        if (result.isGranted) return;
      } else {
        return;
      }

      // Fallback for older versions
      final status = await Permission.storage.status;
      if (!status.isGranted) {
        final result = await Permission.storage.request();
        if (!result.isGranted) {
          throw Exception('Storage permission denied');
        }
      }
    }
  }

  Future<File> appendLog(String message) async {
    final dir = await _getStorageDirectory();
    final file = File(join(dir.path, 'ergosense_log.txt'));
    final timestamp = DateTime.now().toIso8601String();
    await file.writeAsString('[$timestamp] $message\n',
        mode: FileMode.append, flush: true);
    return file;
  }

  // Initialize database
  Future<Database> _initDatabase() async {
    // PRIMARY path: getDatabasesPath() — always accessible via ADB
    // (adb shell run-as <package> cp databases/ergosense_history.db /sdcard/)
    // This avoids the "database locked" / permission issue on Android 10+
    // caused by storing the live DB on external storage.
    final dbDir  = await getDatabasesPath();
    final path   = join(dbDir, _dbName);

    // Keep external copy path for the user-facing "Export DB" feature.
    // The live DB is NOT stored there to avoid lock contention.
    await appendLog('Using database path: $path');

    final db = await openDatabase(
      path,
      version: _dbVersion,
      onCreate: _createTables,
      onUpgrade: _upgradeDatabase,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode=WAL;');
      },
    );
    _database = db;
    return db;
  }

  Future<void> _upgradeDatabase(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE $tableNotifications (
          id TEXT PRIMARY KEY,
          uid TEXT NOT NULL,
          ts TEXT NOT NULL,
          type TEXT NOT NULL,
          module INTEGER NOT NULL,
          title TEXT NOT NULL,
          body TEXT NOT NULL,
          severity TEXT NOT NULL,
          read INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL
        )
      ''');
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE $tableExports (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          uid TEXT NOT NULL,
          file_path TEXT NOT NULL,
          file_name TEXT NOT NULL,
          file_type TEXT NOT NULL,
          period TEXT NOT NULL,
          created_at INTEGER NOT NULL
        )
      ''');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_pitch REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_roll REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_yaw REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_class_index INTEGER');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_quality_score REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_quality_category TEXT');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_alert_level INTEGER');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_alert_message TEXT');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_sustained_duration_sec REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN posture_is_outside_tolerance INTEGER');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_raw REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_rms_ratio REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_baseline_mean REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_baseline_std REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_rms REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_mean REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_std REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_skor INTEGER');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_fatigue_debt REAL');
      await db.execute('ALTER TABLE $tableModule1 ADD COLUMN raw_payload_json TEXT');
    }
    if (oldVersion < 5) {
      // Add missing EMG analytics columns
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_mvc_pct REAL'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_rms_voltage REAL'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_fatigue_level REAL'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN muscle_compensation TEXT'); } catch(_) {}
    }
    if (oldVersion < 6) {
      // Processing latency & feedback timing columns for pipeline audit.
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN processing_latency_ms INTEGER'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN packet_received_at INTEGER'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN feedback_given_at INTEGER'); } catch(_) {}
      try { await db.execute('ALTER TABLE $tableModule1 ADD COLUMN status_changed INTEGER DEFAULT 0'); } catch(_) {}
    }
  }

  // Create tables
  Future<void> _createTables(Database db, int version) async {
    // Module 1 History Table
    await db.execute('''
      CREATE TABLE $tableModule1 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        posture_status TEXT NOT NULL,
        posture_direction TEXT NOT NULL,
        posture_angle REAL NOT NULL,
        posture_confidence REAL NOT NULL,
        muscle_status TEXT NOT NULL,
        muscle_activation_level REAL NOT NULL,
        muscle_zscore REAL NOT NULL,
        mnf REAL,
        mdf REAL,
        posture_pitch REAL,
        posture_roll REAL,
        posture_yaw REAL,
        posture_class_index INTEGER,
        posture_quality_score REAL,
        posture_quality_category TEXT,
        posture_alert_level INTEGER,
        posture_alert_message TEXT,
        posture_sustained_duration_sec REAL,
        posture_is_outside_tolerance INTEGER,
        muscle_raw REAL,
        muscle_rms_ratio REAL,
        muscle_baseline_mean REAL,
        muscle_baseline_std REAL,
        muscle_rms REAL,
        muscle_mean REAL,
        muscle_std REAL,
        muscle_skor INTEGER,
        muscle_fatigue_debt REAL,
        raw_payload_json TEXT,
        muscle_mvc_pct REAL,
        muscle_rms_voltage REAL,
        muscle_fatigue_level REAL,
        muscle_compensation TEXT,
        processing_latency_ms INTEGER,
        packet_received_at INTEGER,
        feedback_given_at INTEGER,
        status_changed INTEGER DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    // Module 2 History Table
    await db.execute('''
      CREATE TABLE $tableModule2 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        cva_angle REAL NOT NULL,
        status TEXT NOT NULL,
        duration_fhp_min REAL NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    // Module 3 History Table
    await db.execute('''
      CREATE TABLE $tableModule3 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        pressure_status TEXT NOT NULL,
        left_pct REAL NOT NULL,
        right_pct REAL NOT NULL,
        duration_minutes INTEGER NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    // Notifications Table
    await db.execute('''
      CREATE TABLE $tableNotifications (
        id TEXT PRIMARY KEY,
        uid TEXT NOT NULL,
        ts TEXT NOT NULL,
        type TEXT NOT NULL,
        module INTEGER NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        severity TEXT NOT NULL,
        read INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    // Export history table
    await db.execute('''
      CREATE TABLE $tableExports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_name TEXT NOT NULL,
        file_type TEXT NOT NULL,
        period TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  Future<File> appendModule1CsvRow({
    required Module1Data data,
    required String uid,
    String outputDirectory = '',
  }) async {
    // File name is uid-scoped so different users on the same device don't
    // overwrite each other's live CSV stream.
    final safeUid = uid.isEmpty ? 'anonymous' : uid.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final fileName = 'module1_sensor_${safeUid}.csv';

    final dir = outputDirectory.isEmpty
        ? await _getStorageDirectory()
        : Directory(outputDirectory);
    await dir.create(recursive: true);

    final file = File(join(dir.path, fileName));
    final exists = await file.exists();
    if (!exists) {
      await file.writeAsString(
        'timestamp,lastActiveEpoch,pitch,roll,yaw,postureStatus,postureDirection,postureAngle,postureClassIndex,postureConfidence,rmsVoltage,mvcPct,activationLevel,muscleStatus,zScore,mnf,mdf,rms,mean,std,skor,activityLevel,fatigueLevel,compensation\n',
      );
    }

    final line = [
      data.timestamp,
      data.lastActiveEpoch.toString(),
      data.posture.pitch.toString(),
      data.posture.roll.toString(),
      data.posture.yaw.toString(),
      data.posture.status,
      data.posture.direction,
      data.posture.angle.toString(),
      data.posture.classIndex?.toString() ?? '',
      data.posture.confidence?.toString() ?? '',
      data.muscle.rmsVoltage.toString(),
      data.muscle.mvcPct.toString(),
      data.muscle.activityLevel.toString(),
      data.muscle.status,
      data.muscle.zScore.toString(),
      data.muscle.mnf.toString(),
      data.muscle.mdf.toString(),
      data.muscle.rms.toString(),
      data.muscle.mean.toString(),
      data.muscle.std.toString(),
      data.muscle.skor.toString(),
      data.muscle.activityLevel.toString(),
      data.muscle.fatigueLevel.toString(),
      data.muscle.compensation,
    ]
        .map((value) => (value).toString().replaceAll('\n', ' ').replaceAll(',', ';'))
        .join(',');

    await file.writeAsString('${await file.readAsString()}$line\n',
        flush: true);
    return file;
  }

  // Save Module 1 data
  Future<void> saveModule1Data(String uid, Module1Data data) async {
    final db = await database;
    final timestamp = data.lastActiveEpoch > 0
        ? data.lastActiveEpoch * 1000
        : DateTime.now().millisecondsSinceEpoch;

    await db.insert(tableModule1, {
      'uid': uid,
      'timestamp': timestamp,
      // Posture
      'posture_status': data.posture.status,
      'posture_direction': data.posture.direction,
      'posture_angle': data.posture.angle,
      'posture_confidence': data.posture.confidence ?? 0.0,
      'posture_pitch': data.posture.pitch,
      'posture_roll': data.posture.roll,
      'posture_yaw': data.posture.yaw,
      'posture_class_index': data.posture.classIndex,
      'posture_quality_score': data.posture.qualityScore,
      'posture_quality_category': data.posture.qualityCategory,
      'posture_alert_level': data.posture.alertLevel,
      'posture_alert_message': data.posture.alertMessage,
      'posture_sustained_duration_sec': data.posture.sustainedDurationSec,
      'posture_is_outside_tolerance': (data.posture.isOutsideTolerance ?? false) ? 1 : 0,
      // Muscle – all EMG analytics
      // muscle_status is derived from fatigueLevel (the smooth accumulative
      // display value) so that the saved label stays consistent with what the
      // user sees — not from the real-time _calculateMuscleStatus() which can
      // lag behind because it uses _fatigueDebt (fast integrator).
      'muscle_status': _deriveMuscleStatusFromFatigue(
        fatigueLevel: data.muscle.fatigueLevel,
        activityLevel: data.muscle.activityLevel,
        rawStatus: data.muscle.status,
      ),
      'muscle_activation_level': data.muscle.activityLevel,
      'muscle_zscore': data.muscle.zScore,
      'muscle_rms_voltage': data.muscle.rmsVoltage,
      'muscle_mvc_pct': data.muscle.mvcPct,
      'muscle_rms': data.muscle.rms,
      'muscle_rms_ratio': data.muscle.mvcPct,   // alias for backward compat
      'muscle_mean': data.muscle.mean,
      'muscle_std': data.muscle.std,
      'muscle_raw': data.muscle.mean,             // alias
      'muscle_baseline_mean': data.muscle.mean,   // alias
      'muscle_baseline_std': data.muscle.std,     // alias
      'muscle_skor': data.muscle.skor,
      'muscle_fatigue_debt': data.muscle.fatigueLevel,
      'muscle_fatigue_level': data.muscle.fatigueLevel,
      'muscle_compensation': data.muscle.compensation,
      'mnf': data.muscle.mnf,
      'mdf': data.muscle.mdf,
      'raw_payload_json': '',
      // ── Pipeline timing columns ──────────────────────────────────────
      'processing_latency_ms': data.processingLatencyMs,
      'packet_received_at'   : data.packetReceivedAt,
      'feedback_given_at'    : data.feedbackGivenAt,
      'status_changed'       : data.statusChanged ? 1 : 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });

    try {
      await appendModule1CsvRow(data: data, uid: uid);
    } catch (error) {
      debugPrint('[CSV] Module 1 append failed: $error');
    }
  }

  Future<File> exportModule1HistoryCsv({
    required String uid,
    String period = 'day',
    String fileName = 'module1_history_export.csv',
  }) async {
    final history = await getModule1History(uid, period: period);
    await _ensureStoragePermission();
    final dir = await _getStorageDirectory();
    await dir.create(recursive: true);

    final file = File(join(dir.path, fileName));

    // Full header — semua field analitik EMG, postur, dan latensi pipeline
    const header =
        'uid,timestamp_ms,datetime,'
        'posture_status,posture_direction,posture_angle_deg,'
        'posture_pitch,posture_roll,posture_yaw,'
        'posture_quality_score,posture_quality_category,'
        'posture_alert_level,posture_sustained_sec,'
        'muscle_status,muscle_activation_pct,muscle_fatigue_pct,'
        'muscle_zscore,muscle_rms_voltage,muscle_mvc_pct,'
        'muscle_rms,muscle_mean,muscle_std,muscle_skor,'
        'mnf_hz,mdf_hz,muscle_compensation,'
        'packet_received_at,feedback_given_at,processing_latency_ms,status_changed,'
        'created_at\n';

    String safe(dynamic v) =>
        (v ?? '').toString().replaceAll('\n', ' ').replaceAll(',', ';');

    String fmtMs(int? ms) {
      if (ms == null || ms == 0) return '';
      final dt = DateTime.fromMillisecondsSinceEpoch(ms);
      return '${dt.year}-${dt.month.toString().padLeft(2,'0')}-${dt.day.toString().padLeft(2,'0')} '
             '${dt.hour.toString().padLeft(2,'0')}:${dt.minute.toString().padLeft(2,'0')}:${dt.second.toString().padLeft(2,'0')}';
    }

    final csvLines = history.map((row) {
      return [
        row['uid'],
        row['timestamp'],
        fmtMs(row['timestamp'] as int?),
        row['posture_status'],
        row['posture_direction'],
        row['posture_angle'],
        row['posture_pitch'],
        row['posture_roll'],
        row['posture_yaw'],
        row['posture_quality_score'],
        row['posture_quality_category'],
        row['posture_alert_level'],
        row['posture_sustained_duration_sec'],
        row['muscle_status'],
        row['muscle_activation_level'],
        row['muscle_fatigue_level'] ?? row['muscle_fatigue_debt'],
        row['muscle_zscore'],
        row['muscle_rms_voltage'],
        row['muscle_mvc_pct'] ?? row['muscle_rms_ratio'],
        row['muscle_rms'],
        row['muscle_mean'],
        row['muscle_std'],
        row['muscle_skor'],
        row['mnf'],
        row['mdf'],
        row['muscle_compensation'],
        row['packet_received_at'],
        row['feedback_given_at'],
        row['processing_latency_ms'],
        row['status_changed'],
        row['created_at'],
      ].map(safe).join(',');
    }).toList();

    await file.writeAsString('$header${csvLines.join('\n')}\n', flush: true);

    await saveExportRecord(
      uid: uid,
      filePath: file.path,
      fileName: fileName,
      fileType: 'csv',
      period: period,
    );

    await appendLog('Exported Module 1 history CSV (${history.length} rows): ${file.path}');
    return file;
  }

  Future<File> exportModule1HistoryPdf({
    required String uid,
    String period = 'day',
    String fileName = 'module1_history_export.pdf',
  }) async {
    final history = await getModule1History(uid, period: period);
    final pdf = pw.Document();

    String fmtTs(dynamic ms) {
      if (ms == null) return '-';
      final dt = DateTime.fromMillisecondsSinceEpoch(ms as int);
      return '${dt.day.toString().padLeft(2,'0')}/${dt.month.toString().padLeft(2,'0')} '
             '${dt.hour.toString().padLeft(2,'0')}:${dt.minute.toString().padLeft(2,'0')}';
    }
    String sv(dynamic v, [int decimals = 1]) {
      if (v == null) return '-';
      if (v is num) return v.toStringAsFixed(decimals);
      return v.toString();
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(12),
        build: (context) {
          return [
            pw.Header(
              level: 0,
              child: pw.Text(
                'ErgoSense — Riwayat Modul 1 (Postur & Otot)',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.Text('Periode: $period  |  Total: ${history.length} data',
                style: pw.TextStyle(fontSize: 10)),
            pw.SizedBox(height: 8),
            // ── Section 1: Postur ──────────────────────────────────
            pw.Text('POSTUR', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 7),
              headers: ['Waktu', 'Status', 'Arah', 'Sudut°', 'Pitch', 'Roll', 'Skor', 'Alert', 'Durasi(s)', 'Latency(ms)'],
              data: history.map((row) => [
                fmtTs(row['timestamp']),
                sv(row['posture_status'], 0),
                sv(row['posture_direction'], 0),
                sv(row['posture_angle']),
                sv(row['posture_pitch']),
                sv(row['posture_roll']),
                sv(row['posture_quality_score']),
                sv(row['posture_alert_level'], 0),
                sv(row['posture_sustained_duration_sec']),
                sv(row['processing_latency_ms'], 0),
              ]).toList(),
            ),
            pw.SizedBox(height: 12),
            // ── Section 2: EMG Otot ───────────────────────────────
            pw.Text('EMG OTOT', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 7),
              headers: ['Waktu', 'Status', 'Aktivasi%', 'Kelelahan%', 'Z-Score', 'RMS Volt', 'MVC%', 'RMS', 'Mean', 'Std', 'MNF Hz', 'MDF Hz', 'Kompensasi'],
              data: history.map((row) => [
                fmtTs(row['timestamp']),
                sv(row['muscle_status'], 0),
                sv(row['muscle_activation_level']),
                sv(row['muscle_fatigue_level'] ?? row['muscle_fatigue_debt']),
                sv(row['muscle_zscore'], 2),
                sv(row['muscle_rms_voltage'], 2),
                sv(row['muscle_mvc_pct'] ?? row['muscle_rms_ratio']),
                sv(row['muscle_rms'], 2),
                sv(row['muscle_mean'], 2),
                sv(row['muscle_std'], 2),
                sv(row['mnf']),
                sv(row['mdf']),
                sv(row['muscle_compensation'], 0),
              ]).toList(),
            ),
          ];
        },
      ),
    );

    final dir = await _getStorageDirectory();
    await dir.create(recursive: true);
    final file = File(join(dir.path, fileName));
    await file.writeAsBytes(await pdf.save(), flush: true);

    await saveExportRecord(
      uid: uid,
      filePath: file.path,
      fileName: fileName,
      fileType: 'pdf',
      period: period,
    );

    await appendLog('Exported Module 1 history PDF (${history.length} rows): ${file.path}');
    return file;
  }

  Future<void> saveExportRecord({
    required String uid,
    required String filePath,
    required String fileName,
    required String fileType,
    required String period,
  }) async {
    final db = await database;
    await db.insert(tableExports, {
      'uid': uid,
      'file_path': filePath,
      'file_name': fileName,
      'file_type': fileType,
      'period': period,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // Save Module 2 data
  Future<void> saveModule2Data(String uid, FHPData data) async {
    final db = await database;

    await db.insert(tableModule2, {
      'uid': uid,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'cva_angle': data.cvaAngle,
      'status': data.status,
      'duration_fhp_min': data.durationFhpMin,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // Save Module 3 data
  Future<void> saveModule3Data(String uid, PressureData data) async {
    final db = await database;

    await db.insert(tableModule3, {
      'uid': uid,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'pressure_status': data.status,
      'left_pct': data.leftPct,
      'right_pct': data.rightPct,
      'duration_minutes': data.durationMinutes,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // Save Notification
  Future<void> saveNotification(String uid, AppNotification notif) async {
    debugPrint('[SQLite] Saving notification for $uid: ${notif.title}');
    final db = await database;
    await db.insert(tableNotifications, {
      'id': notif.id,
      'uid': uid,
      'ts': notif.ts,
      'type': notif.type,
      'module': notif.module,
      'title': notif.title,
      'body': notif.body,
      'severity': notif.severity,
      'read': notif.read ? 1 : 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // Get Notifications
  Future<List<AppNotification>> getNotifications(String uid) async {
    debugPrint('[SQLite] Fetching notifications for $uid');
    final db = await database;
    final results = await db.query(
      tableNotifications,
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'created_at DESC',
      limit: 100,
    );

    debugPrint('[SQLite] Found ${results.length} records');

    return results.map((r) {
      return AppNotification(
        id: r['id'] as String,
        ts: r['ts'] as String,
        type: r['type'] as String,
        module: r['module'] as int,
        title: r['title'] as String,
        body: r['body'] as String,
        severity: r['severity'] as String,
        read: (r['read'] as int) == 1,
      );
    }).toList();
  }

  // Mark Notification Read
  Future<void> markNotificationRead(String uid, String notifId) async {
    final db = await database;
    await db.update(
      tableNotifications,
      {'read': 1},
      where: 'id = ? AND uid = ?',
      whereArgs: [notifId, uid],
    );
  }

  // Get Module 1 history
  Future<List<Map<String, dynamic>>> getModule1History(String uid,
      {String period = 'day'}) async {
    final db = await database;
    final now = DateTime.now();
    final startTime = _getPeriodStartTime(now, period);

    final results = await db.query(
      tableModule1,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
      orderBy: 'timestamp DESC',
    );

    return results;
  }

  // Get Module 2 history
  Future<List<Map<String, dynamic>>> getModule2History(String uid,
      {String period = 'day'}) async {
    final db = await database;
    final now = DateTime.now();
    final startTime = _getPeriodStartTime(now, period);

    final results = await db.query(
      tableModule2,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
      orderBy: 'timestamp DESC',
    );

    return results;
  }

  // Get Module 3 history
  Future<List<Map<String, dynamic>>> getModule3History(String uid,
      {String period = 'day'}) async {
    final db = await database;
    final now = DateTime.now();
    final startTime = _getPeriodStartTime(now, period);

    final results = await db.query(
      tableModule3,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
      orderBy: 'timestamp DESC',
    );

    return results;
  }

  // Get all history for summary
  Future<List<Map<String, dynamic>>> getAllHistory(String uid,
      {String period = 'day'}) async {
    final db = await database;
    final now = DateTime.now();
    final startTime = _getPeriodStartTime(now, period);

    final module1Data = await db.query(
      tableModule1,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
    );

    final module2Data = await db.query(
      tableModule2,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
    );

    final module3Data = await db.query(
      tableModule3,
      where: 'uid = ? AND timestamp >= ?',
      whereArgs: [uid, startTime.millisecondsSinceEpoch],
    );

    final allData = [...module1Data, ...module2Data, ...module3Data];
    allData.sort(
        (a, b) => (b['timestamp'] as int).compareTo(a['timestamp'] as int));

    return allData.cast<Map<String, dynamic>>();
  }

  // Calculate history summary
  Future<HistorySummary> getHistorySummary(String uid,
      {String period = 'day'}) async {
    final allHistory = await getAllHistory(uid, period: period);

    int badPostureMinutes = 0;
    int fatigueEvents = 0;
    double avgActivationLevel = 0;
    double avgCva = 0;
    int totalFhpMinutes = 0;
    int totalSittingMinutes = 0;
    int imbalanceEvents = 0;
    int totalSamples = allHistory.length;

    int cvaCount = 0;
    int activationCount = 0;

    for (final record in allHistory) {
      // Module 1 data
      if (record.containsKey('posture_status')) {
        if (record['posture_status'] == 'bad') badPostureMinutes++;
        if (record['muscle_status'] == 'fatigued') fatigueEvents++;
        final activationVal = record['muscle_activation_level'];
        if (activationVal is num) {
          avgActivationLevel += activationVal.toDouble();
          activationCount++;
        }
      }

      // Module 2 data
      if (record.containsKey('cva_angle')) {
        final cvaVal = record['cva_angle'];
        if (cvaVal is num) {
          avgCva += cvaVal.toDouble();
          cvaCount++;
        }
        final fhpVal = record['duration_fhp_min'];
        if (fhpVal is num) {
          totalFhpMinutes += fhpVal.toInt();
        }
      }

      // Module 3 data
      if (record.containsKey('pressure_status')) {
        final durationVal = record['duration_minutes'];
        if (durationVal is num) {
          totalSittingMinutes += durationVal.toInt();
        }
        final leftVal = record['left_pct'];
        final rightVal = record['right_pct'];
        if (leftVal is num && rightVal is num) {
          if ((leftVal - rightVal).abs() > 20) {
            imbalanceEvents++;
          }
        }
      }
    }

    if (activationCount > 0) avgActivationLevel /= activationCount;
    if (cvaCount > 0) avgCva /= cvaCount;

    return HistorySummary(
      period: period,
      badPostureMinutes: badPostureMinutes,
      fatigueEvents: fatigueEvents,
      avgMvcPct: avgActivationLevel, // keep field name in model for backward compatibility
      avgCva: avgCva,
      totalFhpMinutes: totalFhpMinutes,
      totalSittingMinutes: totalSittingMinutes,
      imbalanceEvents: imbalanceEvents,
      totalSamples: totalSamples,
    );
  }

  // Get period start time
  DateTime _getPeriodStartTime(DateTime now, String period) {
    switch (period) {
      case 'day':
        return DateTime(now.year, now.month, now.day);
      case 'week':
        final monday = now.subtract(Duration(days: now.weekday - 1));
        return DateTime(monday.year, monday.month, monday.day);
      case 'month':
        return DateTime(now.year, now.month, 1);
      default:
        return DateTime(now.year, now.month, now.day);
    }
  }

  // Clear old data (keep last 30 days)
  Future<void> clearOldData() async {
    final db = await database;
    final thirtyDaysAgo = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;

    await db.delete(tableModule1, where: 'timestamp < ?', whereArgs: [thirtyDaysAgo]);
    await db.delete(tableModule2, where: 'timestamp < ?', whereArgs: [thirtyDaysAgo]);
    await db.delete(tableModule3, where: 'timestamp < ?', whereArgs: [thirtyDaysAgo]);
  }

  // Close database
  Future<void> close() async {
    final db = await database;
    await db.close();
    _database = null;
    _dbOpenFuture = null;
  }

  /// Copy the live database to the public Downloads/ErgoSense folder.
  /// Call this from a UI button so the user can pull the file with a file manager
  /// or ADB without needing root.
  ///
  /// Returns the destination File on success.
  Future<File> copyDatabaseToDownloads() async {
    await _ensureStoragePermission();
    // Source: live DB in app's databases/ dir (always readable by the app)
    final srcPath = join(await getDatabasesPath(), _dbName);
    // Destination: public storage the user can browse
    final destDir = await _getStorageDirectory();
    await destDir.create(recursive: true);
    final destFile = File(join(destDir.path, _dbName));

    // Close DB before copying to avoid partial writes.
    if (_database != null) {
      await _database!.close();
      _database = null;
      _dbOpenFuture = null;
    }

    await File(srcPath).copy(destFile.path);
    await appendLog('DB copied to: ${destFile.path}');

    // Reopen
    _database = await _initDatabase();

    return destFile;
  }

  /// Derive a consistent muscle status label from the smooth fatigue display
  /// value and activation level, rather than from the real-time status string
  /// which can lag or disagree with the displayed percentage.
  ///
  /// Rules (mirrors the UI display thresholds):
  ///   fatigueLevel >= 50 → 'fatigued'
  ///   fatigueLevel >= 25 OR (activityLevel >= 60 AND fatigueLevel >= 15) → 'warning'
  ///   else → 'ideal'
  ///
  /// Falls back to rawStatus if fatigueLevel is 0 (sensor offline / no data).
  static String _deriveMuscleStatusFromFatigue({
    required double fatigueLevel,
    required double activityLevel,
    required String rawStatus,
  }) {
    if (fatigueLevel <= 0 && activityLevel <= 0) return rawStatus;
    if (fatigueLevel >= 50) return 'fatigued';
    if (fatigueLevel >= 25 || (activityLevel >= 60 && fatigueLevel >= 15)) {
      return 'warning';
    }
    return 'ideal';
  }
}

