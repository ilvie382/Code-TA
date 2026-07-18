
// Data Models - Updated for EMG stats from posture_mobile_processing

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

class PostureData {
  final double pitch;
  final double roll;
  final double yaw;
  final String status;
  final String direction;
  final double angle;
  final int? classIndex;
  final double? confidence;
  final double? qualityScore;
  final String? qualityCategory;
  final int? alertLevel;
  final String? alertMessage;
  final double? sustainedDurationSec;
  final bool? isOutsideTolerance;

  const PostureData({
    required this.pitch,
    required this.roll,
    required this.yaw,
    required this.status,
    required this.direction,
    required this.angle,
    this.classIndex,
    this.confidence,
    this.qualityScore,
    this.qualityCategory,
    this.alertLevel,
    this.alertMessage,
    this.sustainedDurationSec,
    this.isOutsideTolerance,
  });

  factory PostureData.fromMap(Map<dynamic, dynamic> m) {
    double pitch = _toDoubleSafe(m['pitch'], 0.0);
    double roll = _toDoubleSafe(m['roll'], 0.0);
    double yaw = _toDoubleSafe(m['yaw'], 0.0);
    double angle = _toDoubleSafe(m['angle'], 0.0);
    if (angle == 0) {
      angle = pitch.abs() > roll.abs() ? pitch.abs() : roll.abs();
    }

    return PostureData(
      pitch: pitch,
      roll: roll,
      yaw: yaw,
      status: (m['status'] ?? 'ideal').toString(),
      direction: (m['direction'] ?? 'upright').toString(),
      angle: angle,
      classIndex: m['classIndex'] == null ? null : _toIntSafe(m['classIndex']),
      confidence: m['confidence'] == null ? null : _toDoubleSafe(m['confidence']),
      qualityScore: (m['qualityScore'] == null && m['score'] == null)
          ? null
          : _toDoubleSafe(m['qualityScore'] ?? m['score']),
      qualityCategory: (m['qualityCategory'] ?? m['scoreCategory'] ?? 'Poor').toString(),
      alertLevel: m['alertLevel'] == null ? null : _toIntSafe(m['alertLevel']),
      alertMessage: (m['alertMessage'] ?? 'normal movement').toString(),
      sustainedDurationSec: m['sustainedDurationSec'] == null
          ? null
          : _toDoubleSafe(m['sustainedDurationSec']),
      isOutsideTolerance: (m['isOutsideTolerance'] ?? false).toString().toLowerCase() == 'true',
    );
  }

  factory PostureData.empty() => const PostureData(
        pitch: 0,
        roll: 0,
        yaw: 0,
        status: 'offline',
        direction: 'offline',
        angle: 0,
        classIndex: null,
        confidence: null,
        qualityScore: null,
        qualityCategory: null,
        alertLevel: null,
        alertMessage: null,
        sustainedDurationSec: null,
        isOutsideTolerance: null,
      );

  String get effectiveStatus {
    if (alertLevel != null && alertLevel! >= 3) return 'bad';
    if (alertLevel != null && alertLevel! >= 1) return 'warning';
    if (qualityScore != null) {
      if (qualityScore! < 60) return 'bad';
      if (qualityScore! < 80) return 'warning';
    }
    return status;
  }
}

class MuscleData {
  final double rmsVoltage;
  final double mvcPct;
  final String status;
  final double zScore;
  final double rms;
  final double mean;
  final double std;
  final int skor;
  final double activityLevel; // 0–100 % aktivitas otot saat ini
  final double fatigueLevel;  // 0–100 % kelelahan akumulatif
  final double mnf; // Mean Frequency (Hz)
  final double mdf; // Median Frequency (Hz)
  final String compensation;  // deskripsi kondisi otot
  final bool sqiGood;         // true = sinyal elektroda baik
  final double sqiValue;      // noise ratio (rendah = baik, >2.5 = lepas)

  const MuscleData({
    required this.rmsVoltage,
    required this.mvcPct,
    required this.status,
    required this.zScore,
    required this.rms,
    required this.mean,
    required this.std,
    required this.skor,
    this.activityLevel = 0.0,
    this.fatigueLevel = 0.0,
    this.mnf = 0.0,
    this.mdf = 0.0,
    this.compensation = 'Otot dalam kondisi normal',
    this.sqiGood = true,
    this.sqiValue = 0.0,
  });

  factory MuscleData.fromMap(Map<dynamic, dynamic> m) => MuscleData(
        rmsVoltage: _toDoubleSafe(m['rms_voltage'], 0.0),
        mvcPct: _toDoubleSafe(m['mvc_pct'], 0.0),
        status: (m['status'] ?? 'normal').toString(),
        zScore: _toDoubleSafe(m['zScore'], 0.0),
        rms: _toDoubleSafe(m['rms'], 0.0),
        mean: _toDoubleSafe(m['mean'], 0.0),
        std: _toDoubleSafe(m['std'], 0.0),
        skor: _toIntSafe(m['skor'], 0),
        activityLevel: _toDoubleSafe(m['activation_level'] ?? m['activityLevel'], 0.0),
        fatigueLevel: _toDoubleSafe(
          // Prioritise the smooth display value (fatiguePercent / fatigue_display_pct).
          // These are the EMA-smoothed accumulator values from PostureMonitorProcessor.
          // Fallback chain: fatiguePercent → fatigue_display_pct → fatigue_debt_pct
          // (never use fatigue_dimitrov_pct — that is the raw instantaneous snapshot).
          m['fatiguePercent'] ?? m['fatigue_display_pct'] ?? m['fatigue_debt_pct'] ?? m['fatigueLevel'], 0.0),
        mnf: _toDoubleSafe(m['mnf'], 0.0),
        mdf: _toDoubleSafe(m['mdf'], 0.0),
        compensation: (m['compensation'] ?? 'Otot dalam kondisi normal').toString(),
        sqiGood: m['sqi_good'] == null ? true : (m['sqi_good'] == true),
        sqiValue: _toDoubleSafe(m['sqi_value'], 0.0),
      );

  factory MuscleData.empty() => const MuscleData(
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
    mnf: 0,
    mdf: 0,
    compensation: 'Offline',
    sqiGood: true,
    sqiValue: 0.0,
  );

}

class Module1Data {
  final String timestamp;
  final int lastActiveEpoch;
  final PostureData posture;
  final MuscleData muscle;

  // ── Pipeline timing fields ────────────────────────────────────────────
  final int packetReceivedAt;    // epoch ms: when raw BLE line arrived
  final int feedbackGivenAt;     // epoch ms: when onEmit completed
  final int processingLatencyMs; // feedbackGivenAt - packetReceivedAt
  final bool statusChanged;      // true if posture or muscle status changed

  const Module1Data({
    required this.timestamp,
    required this.lastActiveEpoch,
    required this.posture,
    required this.muscle,
    this.packetReceivedAt    = 0,
    this.feedbackGivenAt     = 0,
    this.processingLatencyMs = 0,
    this.statusChanged       = false,
  });

  factory Module1Data.fromMap(Map<dynamic, dynamic> m) {
    final lastActiveEpoch = m['last_active'] is num
        ? m['last_active'].toInt()
        : int.tryParse(m['last_active']?.toString() ?? '0') ?? 0;

    int toInt(dynamic v) =>
        v is num ? v.toInt() : int.tryParse(v?.toString() ?? '0') ?? 0;

    return Module1Data(
      timestamp            : m['ts'] ?? '',
      lastActiveEpoch      : lastActiveEpoch,
      posture              : PostureData.fromMap(m['posture'] ?? {}),
      muscle               : MuscleData.fromMap(m['muscle'] ?? {}),
      packetReceivedAt     : toInt(m['packet_received_at']),
      feedbackGivenAt      : toInt(m['feedback_given_at']),
      processingLatencyMs  : toInt(m['processing_latency_ms']),
      statusChanged        : (m['status_changed'] == 1 || m['status_changed'] == true),
    );
  }

  factory Module1Data.empty() => Module1Data(
        timestamp: '',
        lastActiveEpoch: 0,
        posture: PostureData.empty(),
        muscle: MuscleData.empty(),
      );

  /// Sentinel returned for calibration heartbeat packets.
  /// The app_provider listener checks [isHeartbeat] and skips updating
  /// the displayed module1 data, while still refreshing the watchdog timer.
  factory Module1Data.heartbeat() => Module1Data(
        timestamp: '__heartbeat__',
        lastActiveEpoch: 0,
        posture: PostureData.empty(),
        muscle: MuscleData.empty(),
      );

  bool get isHeartbeat => timestamp == '__heartbeat__';
}

// Rest unchanged...
class FHPData {
  final double cvaAngle;
  final double durationFhpMin;
  final String status;
  final bool sensorActive;

  const FHPData({
    required this.cvaAngle,
    required this.durationFhpMin,
    required this.status,
    required this.sensorActive,
  });

  factory FHPData.empty() => const FHPData(
      cvaAngle: 0, durationFhpMin: 0, status: 'offline', sensorActive: false);
}

class PressureData {
  final double leftPct;
  final double rightPct;
  final String status;
  final int durationMinutes;

  const PressureData({
    required this.leftPct,
    required this.rightPct,
    required this.status,
    required this.durationMinutes,
  });

  factory PressureData.empty() => const PressureData(
      leftPct: 0, rightPct: 0, status: 'offline', durationMinutes: 0);
}

class AppNotification {
  final String id;
  final String ts;
  final String type;
  final int module;
  final String title;
  final String body;
  final String severity;
  final bool read;

  const AppNotification({
    required this.id,
    required this.ts,
    required this.type,
    required this.module,
    required this.title,
    required this.body,
    required this.severity,
    required this.read,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) => AppNotification(
    id: json['id'],
    ts: json['ts'],
    type: json['type'],
    module: json['module'],
    title: json['title'],
    body: json['body'],
    severity: json['severity'],
    read: json['read'],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ts': ts,
    'type': type,
    'module': module,
    'title': title,
    'body': body,
    'severity': severity,
    'read': read,
  };

  AppNotification copyWith({bool? read}) => AppNotification(
    id: id,
    ts: ts,
    type: type,
    module: module,
    title: title,
    body: body,
    severity: severity,
    read: read ?? this.read,
  );
}

class HistorySummary {
  final String period;
  final int badPostureMinutes;
  final int fatigueEvents;
  final double avgMvcPct;
  final double avgCva;
  final int totalFhpMinutes;
  final int totalSittingMinutes;
  final int imbalanceEvents;
  final int totalSamples;

  const HistorySummary({
    required this.period,
    required this.badPostureMinutes,
    required this.fatigueEvents,
    required this.avgMvcPct,
    this.avgCva = 0.0,
    this.totalFhpMinutes = 0,
    this.totalSittingMinutes = 0,
    this.imbalanceEvents = 0,
    required this.totalSamples,
  });

  factory HistorySummary.empty() => const HistorySummary(
        period: 'day',
        badPostureMinutes: 0,
        fatigueEvents: 0,
        avgMvcPct: 0,
        avgCva: 0.0,
        totalFhpMinutes: 0,
        totalSittingMinutes: 0,
        imbalanceEvents: 0,
        totalSamples: 0,
      );
}

class LocalUser {
  final String uid;
  final String name;
  final String email;

  String get displayName => name;

  const LocalUser({
    required this.uid,
    required this.name,
    required this.email,
  });
}

