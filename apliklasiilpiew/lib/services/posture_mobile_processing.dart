/// Deprecated: this file is no longer used by the app.
/// It is kept only so older imports don’t crash, but it must stay
/// syntactically valid because the Dart analyzer compiles it.
///
/// The real implementation lives in:
/// - `lib/services/posture_mobile_processing_fixed.dart`
///
/// If you need to use it again, update imports to the fixed file.
class MobileEsp32Packet {
  final double pitch, roll, yaw;
  final double emgRaw;

  MobileEsp32Packet({
    required this.pitch,
    required this.roll,
    required this.yaw,
    required this.emgRaw,
  });

  static MobileEsp32Packet? parse(String raw) {
    return null; // deprecated stub
  }
}

class ImuCnnProcessor {
  Future<void> loadModel() async {}
  void addSample(MobileEsp32Packet packet) {}
  Map<String, dynamic> infer() => {'confidence': 0.0};
  void reset() {}
  void dispose() {}
}


