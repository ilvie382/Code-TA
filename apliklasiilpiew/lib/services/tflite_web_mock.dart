// Mock TFLite for web (no dart:ffi)
// Replace real Interpreter on Chrome target

class Interpreter {
  static Future<Interpreter> fromAsset(
    String assetPath, {
    InterpreterOptions? options,
  }) async {
    return Interpreter();
  }

  void run(List<dynamic> input, List<dynamic> output) {
    // Mock EMG/posture inference
    final probs = [0.7, 0.2, 0.1]; // normal, warning, fatigued
    if (output.isNotEmpty && output[0] is List) {
      final outList = output[0] as List;
      for (int i = 0; i < outList.length && i < probs.length; i++) {
        outList[i] = probs[i];
      }
    }
  }

  void close() {}

  Tensor getInputTensor(int index) => Tensor(shape: [1, 50, 6]);
  Tensor getOutputTensor(int index) => Tensor(shape: [1, 3]);
}

class InterpreterOptions {
  int threads = 1;
}

class Tensor {
  final List<int> shape;
  final dynamic type;

  Tensor({required this.shape, this.type});
}
