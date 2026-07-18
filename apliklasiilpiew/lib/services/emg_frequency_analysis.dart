// emg_frequency_analysis.dart
// Helper utilities for simple frequency-domain features from EMG time series.
// The implementation is intentionally lightweight (no external FFT deps).

import 'dart:math';

class FrequencyFeatures {
  final double mnf; // Mean Frequency
  final double mdf; // Median Frequency

  const FrequencyFeatures({
    required this.mnf,
    required this.mdf,
  });
}

/// Compute MNF/MDF from a magnitude spectrum computed via direct DFT.
///
/// Notes:
/// - Complexity: O(N^2). Use small window sizes (e.g., 128..256 samples).
/// - Returns null if not enough samples.
/// - Assumes samples are uniformly spaced at [fs] Hz.
class EmgFrequencyAnalyzer {
  const EmgFrequencyAnalyzer();

  FrequencyFeatures? compute({
    required List<double> samples,
    required double fs,
  }) {
    if (samples.length < 16) return null;

    final n = samples.length;
    // Single-sided spectrum bins: k=0..N/2
    final maxK = (n ~/ 2);

    final magnitudes = List<double>.filled(maxK + 1, 0.0);
    final freqs = List<double>.generate(maxK + 1, (k) => k * fs / n);

    // DC term allowed
    for (var k = 0; k <= maxK; k++) {
      double re = 0.0;
      double im = 0.0;
      for (var t = 0; t < n; t++) {
        final angle = 2.0 * pi * k * t / n;
        re += samples[t] * cos(angle);
        im -= samples[t] * sin(angle);
      }
      // Power ~ re^2 + im^2. We use magnitude^2 as weight for MNF/MDF.
      magnitudes[k] = re * re + im * im;
    }

    // Ignore DC for MNF/MDF to reduce bias.
    final startBin = 1;
    final totalPower = magnitudes.sublist(startBin).fold(0.0, (a, b) => a + b);
    if (totalPower <= 0) return null;

    // MNF = sum(f_k * P_k) / sum(P_k)
    double mnfNum = 0.0;
    for (var k = startBin; k <= maxK; k++) {
      mnfNum += freqs[k] * magnitudes[k];
    }
    final mnf = mnfNum / totalPower;

    // MDF: frequency where cumulative power reaches half.
    final half = totalPower / 2.0;
    double cum = 0.0;
    double mdf = freqs[startBin].toDouble();
    for (var k = startBin; k <= maxK; k++) {
      cum += magnitudes[k];
      if (cum >= half) {
        mdf = freqs[k].toDouble();
        break;
      }
    }

    return FrequencyFeatures(mnf: mnf, mdf: mdf);
  }
}

