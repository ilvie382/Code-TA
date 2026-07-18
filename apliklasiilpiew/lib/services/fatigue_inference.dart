import 'dart:typed_data';
import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'tflite_web_mock.dart' if (dart.library.ffi) 'package:tflite_flutter/tflite_flutter.dart';

/// ════════════════════════════════════════════════════════
///  CNN-LSTM MUSCLE FATIGUE INFERENCE SERVICE
///  Model: cnn_lstm_fatigue.tflite (on-device Android)
///
///  Input  : [1, WINDOW, 1] float32  — EMG RMS window
///  Output : [1, 3] float32          — [normal, warning, fatigued]
///
///  Training note:
///    - Architecture: Conv1D(32) → LSTM(64) → Dense(3, softmax)
///    - Input window: 50 samples @ 10Hz = 5s
///    - Labels: 0=normal, 1=warning, 2=fatigued
///    - Dataset: WESAD or custom sEMG session recordings
/// ════════════════════════════════════════════════════════

class FatigueInferenceService {
  static const String _modelPath = 'assets/models/cnn_lstm_fatigue.tflite';
  static const int    _windowSize = 100;    // 5 seconds @ 10Hz
  static const double _mvcRef     = 2.5;   // Calibrated MVC reference (V)

  Interpreter? _interpreter;
  bool _ready = false;
  bool get isReady => _ready;

  // Ring buffer for incoming EMG values
  final List<double> _buffer = List.filled(_windowSize, 0.0);
  int _bufferIdx = 0;
  int _sampleCount = 0;

  // ── Init ─────────────────────────────────────────────
  Future<void> init() async {
    if (kIsWeb) {
      _ready = true; // Web: always ready (mock)
      print('[Fatigue] Web mock ready');
      return;
    }
    
    try {
      final options = InterpreterOptions()
        ..threads = 2;

      _interpreter = await Interpreter.fromAsset(
        _modelPath, options: options,
      );
      _ready = true;
    } catch (e) {
      _ready = false;
      print('[Fatigue] Load error: $e - using rule-based');
    }
  }

  /// Add one EMG sample (raw voltage in Volts)
  void addSample(double voltageV) {
    _buffer[_bufferIdx] = voltageV;
    _bufferIdx = (_bufferIdx + 1) % _windowSize;
    _sampleCount++;
  }

  /// Run inference when buffer is full enough
  /// Returns FatigueResult with status and confidence
  FatigueResult run() {
    if (_sampleCount < _windowSize) {
      return FatigueResult(
        status: 'normal', confidence: 1.0, mvcPct: 0,
        method: 'pending',
      );
    }

    // Compute current RMS for display (always available)
    final rms = _computeRMS();
    final mvcPct = (rms / _mvcRef) * 100.0;

    // ── CNN-LSTM inference if model loaded ────────────
    if (_ready && _interpreter != null) {
      return _runCNNLSTM(rms, mvcPct);
    }

    // ── Fallback: Rule-based ──────────────────────────
    return _ruleBasedClassify(rms, mvcPct);
  }

  FatigueResult _runCNNLSTM(double rms, double mvcPct) {
    // Build ordered window from ring buffer
    final ordered = List<double>.filled(_windowSize, 0.0);
    for (int i = 0; i < _windowSize; i++) {
      ordered[i] = _buffer[(_bufferIdx + i) % _windowSize];
    }

    // Normalize to [0, 1] using MVC reference
    for (int i = 0; i < _windowSize; i++) {
      ordered[i] = (ordered[i] / _mvcRef).clamp(0.0, 1.0);
    }

    // Input: [1, WINDOW, 1]
    final input = [ordered.map((v) => [v]).toList()];

    // Output: [1, 3]
    final output = [List<double>.filled(3, 0.0)];

    try {
      _interpreter!.run(input, output);

      final probs = output[0];
      int maxIdx = 0;
      double maxP = probs[0];
      for (int i = 1; i < probs.length; i++) {
        if (probs[i] > maxP) { maxP = probs[i]; maxIdx = i; }
      }

      const labels = ['normal', 'warning', 'fatigued'];
      return FatigueResult(
        status: labels[maxIdx],
        confidence: maxP,
        mvcPct: mvcPct,
        method: 'cnn_lstm',
        rawProbs: probs,
      );
    } catch (_) {
      return _ruleBasedClassify(rms, mvcPct);
    }
  }

  FatigueResult _ruleBasedClassify(double rms, double mvcPct) {
    String status;
    if (mvcPct >= 80) {
      status = 'fatigued';
    } else if (mvcPct >= 60) {
      status = 'warning';
    } else {
      status = 'normal';
    }

    return FatigueResult(
      status: status,
      confidence: 1.0,
      mvcPct: mvcPct,
      method: 'rule_based',
    );
  }

  double _computeRMS() {
    double sumSq = 0.0;
    for (final v in _buffer) {
      sumSq += v * v;
    }
    final meanSq = sumSq / _windowSize;
    if (meanSq <= 0) return 0.0;
    return sqrt(meanSq);
  }

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _ready = false;
  }
}

class FatigueResult {
  final String status;       // normal | warning | fatigued
  final double confidence;   // model confidence (0-1)
  final double mvcPct;       // %MVC for display
  final String method;       // cnn_lstm | rule_based | pending
  final List<double>? rawProbs;

  const FatigueResult({
    required this.status,
    required this.confidence,
    required this.mvcPct,
    required this.method,
    this.rawProbs,
  });
}

/// ════════════════════════════════════════════════════════
///  CNN-LSTM MODEL ARCHITECTURE REFERENCE
///  (For training script in Python/Google Colab)
/// ════════════════════════════════════════════════════════
///
///  import tensorflow as tf
///  from tensorflow.keras import layers, Model
///
///  WINDOW = 50    # 5s @ 10Hz
///  N_CLASS = 3    # normal, warning, fatigued
///
///  def build_cnn_lstm():
///      inp = layers.Input(shape=(WINDOW, 1), name='emg_window')
///
///      # CNN feature extraction
///      x = layers.Conv1D(32, kernel_size=5, padding='same',
///                        activation='relu')(inp)
///      x = layers.BatchNormalization()(x)
///      x = layers.MaxPooling1D(pool_size=2)(x)
///      x = layers.Dropout(0.2)(x)
///
///      x = layers.Conv1D(64, kernel_size=3, padding='same',
///                        activation='relu')(x)
///      x = layers.BatchNormalization()(x)
///      x = layers.MaxPooling1D(pool_size=2)(x)
///      x = layers.Dropout(0.2)(x)
///
///      # LSTM temporal modelling
///      x = layers.LSTM(64, return_sequences=False)(x)
///      x = layers.Dropout(0.3)(x)
///
///      # Classification head
///      x = layers.Dense(32, activation='relu')(x)
///      out = layers.Dense(N_CLASS, activation='softmax')(x)
///
///      model = Model(inp, out, name='cnn_lstm_fatigue')
///      model.compile(
///          optimizer='adam',
///          loss='sparse_categorical_crossentropy',
///          metrics=['accuracy']
///      )
///      return model
///
///  # Convert to TFLite
///  converter = tf.lite.TFLiteConverter.from_keras_model(model)
///  converter.optimizations = [tf.lite.Optimize.DEFAULT]
///  tflite_model = converter.convert()
///  with open('cnn_lstm_fatigue.tflite', 'wb') as f:
///      f.write(tflite_model)
