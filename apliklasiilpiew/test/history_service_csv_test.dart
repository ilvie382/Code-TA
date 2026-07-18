import 'dart:io';

import 'package:ergosense/models/data_models.dart';
import 'package:ergosense/services/history_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appendModule1CsvRow creates CSV file with header and sample row', () async {
    final tempDir = await Directory.systemTemp.createTemp('ergosense_csv_test');
    final service = HistoryService();

    final file = await service.appendModule1CsvRow(
      data: const Module1Data(
        timestamp: '2026-07-02T10:00:00Z',
        lastActiveEpoch: 1719916800,
        posture: PostureData(
          pitch: 2.5,
          roll: -1.2,
          yaw: 90.0,
          status: 'ideal',
          direction: 'upright',
          angle: 2.7,
          classIndex: 1,
          confidence: 0.91,
        ),
        muscle: MuscleData(
          rmsVoltage: 0.42,
          mvcPct: 22.5,
          status: 'normal',
          zScore: 0.8,
          rms: 0.12,
          mean: 12.4,
          std: 1.1,
          skor: 3,
          activityLevel: 35.0,
          fatigueLevel: 10.0,
          compensation: 'Normal',
        ),
      ),
      uid: 'test_user',
      outputDirectory: tempDir.path,
    );

    expect(await file.exists(), isTrue);
    final content = await file.readAsString();
    expect(content, contains('timestamp,lastActiveEpoch'));
    expect(content, contains('2026-07-02T10:00:00Z'));
    expect(content, contains('22.5'));
  });
}
