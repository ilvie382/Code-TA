import 'package:flutter_test/flutter_test.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'dart:io';

void main() {
  test('Inspect TFLite models', () async {
    final modelFiles = [
      'assets/models/imu_cnn_model_v4.tflite',
      'assets/models/imu_cnn_model.tflite',
      'assets/models/model_postur.tflite',
    ];

    for (final m in modelFiles) {
      final file = File(m);
      if (!file.existsSync()) {
        print('$m does not exist');
        continue;
      }
      try {
        final interpreter = Interpreter.fromFile(file);
        print('Model: $m');
        print('  Input: ${interpreter.getInputTensor(0).shape} - ${interpreter.getInputTensor(0).type}');
        print('  Output: ${interpreter.getOutputTensor(0).shape} - ${interpreter.getOutputTensor(0).type}');
        interpreter.close();
      } catch (e) {
        print('Error loading $m: $e');
      }
    }
  });
}
