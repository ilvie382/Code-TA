import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'dart:math';
import '../theme.dart';
import '../providers/app_provider.dart';
import '../widgets/common_widgets.dart';
import '../services/esp32_service.dart';
import '../services/calibration.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 📊 Module1RealtimeChart — dipakai di Module1Screen dan HistoryScreen
// ─────────────────────────────────────────────────────────────────────────────
class Module1RealtimeChart extends StatelessWidget {
  final List data;
  const Module1RealtimeChart({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) {
      return Center(
          child: Text('Belum ada data', style: AppTextStyle.bodySmall));
    }

    final spots = data.asMap().entries.map((e) {
      final entry = e.value;
      double val = 0;
      if (entry is ChartDataPoint) {
        val = entry.value1;
      } else if (entry is Map) {
        val = (entry['value'] ?? 0).toDouble();
      }
      return FlSpot(e.key.toDouble(), val);
    }).toList();

    return LineChart(
      LineChartData(
        gridData: const FlGridData(show: false),
        titlesData: const FlTitlesData(show: false),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            color: AppColors.accent,
            barWidth: 2,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              color: AppColors.accent.withValues(alpha: 0.1),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 📱 Module1Screen — Screen utama Modul 1: Postur & Otot
// ─────────────────────────────────────────────────────────────────────────────
class Module1Screen extends StatefulWidget {
  const Module1Screen({super.key});

  @override
  State<Module1Screen> createState() => _Module1ScreenState();
}

class _Module1ScreenState extends State<Module1Screen> {
  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text('Modul 1 - Postur & Otot', style: AppTextStyle.subheading),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(Icons.bluetooth, color: p.isDeviceOnline ? AppColors.statusGood : AppColors.statusBad),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const BluetoothConnectionScreen()),
            ),
            tooltip: 'Koneksi Bluetooth',
          ),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Help',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const HelpScreen(),
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── KALIBRASI PANEL ──────────────────────────────────────────
            _buildCalibrationPanel(p),
            const SizedBox(height: 16),

            // GRAFIK REAL-TIME
            ErgoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Grafik Aktivasi Otot (MVC %)', style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 200,
                    child: p.svc.isCalibrating
                        ? Center(
                            child: Text(
                              'Menunggu kalibrasi...\nChart akan muncul setelah CAL:OK',
                              textAlign: TextAlign.center,
                              style: AppTextStyle.bodySmall,
                            ),
                          )
                        : Module1RealtimeChart(data: p.module1ChartData),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 📐 POSTUR CARD
            ErgoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.accessibility_new, color: AppColors.accent),
                      const SizedBox(width: 8),
                      Text('DASHBOARD POSTUR (IMU)', style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      StatusBadge(status: p.module1.posture.effectiveStatus),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Circular Radar Visualizer on the Left
                      PostureRadarVisualizer(
                        pitch: p.module1.posture.pitch,
                        roll: p.module1.posture.roll,
                        deviation: p.module1.posture.angle,
                      ),
                      const SizedBox(width: 16),
                      // Metrics on the Right
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Kemiringan: ${p.module1.posture.direction.toUpperCase()}',
                              style: AppTextStyle.body.copyWith(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Sudut Deviasi: ${p.module1.posture.angle.toStringAsFixed(1)}°',
                              style: AppTextStyle.bodySmall.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                            ),
                            const SizedBox(height: 6),
                            // Quality Score Gauge/Progress
                            Row(
                              children: [
                                Text('Skor Kualitas:', style: AppTextStyle.bodySmall),
                                const SizedBox(width: 6),
                                Text(
                                  '${(p.module1.posture.qualityScore ?? 100).toStringAsFixed(0)}/100',
                                  style: AppTextStyle.bodySmall.copyWith(fontWeight: FontWeight.bold, color: AppColors.accent),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ErgoProgressBar(
                              value: (p.module1.posture.qualityScore ?? 100) / 100,
                              color: (p.module1.posture.qualityScore ?? 100) > 80
                                  ? AppColors.statusIdeal
                                  : (p.module1.posture.qualityScore ?? 100) > 50
                                      ? AppColors.statusWarn
                                      : AppColors.statusBad,
                            ),
                            const SizedBox(height: 12),
                            // Timers and alerts
                            Row(
                              children: [
                                const Icon(Icons.timer_outlined, size: 14, color: AppColors.textMuted),
                                const SizedBox(width: 4),
                                Text(
                                  'Slouching: ${p.module1.posture.sustainedDurationSec?.toStringAsFixed(1) ?? '0.0'}s',
                                  style: AppTextStyle.bodySmall,
                                ),
                              ],
                            ),
                            if (p.module1.posture.alertLevel != null && p.module1.posture.alertLevel! > 0) ...[
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.statusBad.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: AppColors.statusBad.withOpacity(0.3)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.warning_amber_rounded, size: 12, color: AppColors.statusBad),
                                    const SizedBox(width: 4),
                                    Text(
                                      'LEVEL ${p.module1.posture.alertLevel}: ${p.module1.posture.alertMessage}',
                                      style: AppTextStyle.bodySmall.copyWith(
                                        color: AppColors.statusBad,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // CALIBRATED SENSOR OFFSETS CARD
            if (p.svc.hasValidCalibration && p.module1.posture.status != 'offline') ...[
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.tune, color: AppColors.accent, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'DATA HASIL KALIBRASI',
                          style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Pitch Offset', style: AppTextStyle.bodySmall),
                              Text('${p.svc.lastCalibration?.pitchOffset.toStringAsFixed(2)}°',
                                  style: AppTextStyle.mono.copyWith(fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Roll Offset', style: AppTextStyle.bodySmall),
                              Text('${p.svc.lastCalibration?.rollOffset.toStringAsFixed(2)}°',
                                  style: AppTextStyle.mono.copyWith(fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('EMG Mean Baseline', style: AppTextStyle.bodySmall),
                              Text('${p.svc.lastCalibration?.emgBaselineMean.toStringAsFixed(1)}',
                                  style: AppTextStyle.mono.copyWith(fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildCalibrationQualitySummary(p),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // VIBRATION CONTROLLER
            if (p.isDeviceOnline && p.module1.posture.status != 'offline') ...[
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.vibration, color: AppColors.statusWarn, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'KONTROL VIBRASI ALAT',
                          style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Picu pola getaran untuk menguji haptic feedback pada alat:',
                      style: AppTextStyle.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.statusWarn,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => p.svc.vibrate(),
                            child: const Text('Getar Keras', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppColors.accent),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () {
                              p.svc.triggerCustomVibration(150, 100, 2);
                            },
                            child: const Text('Getar Lembut', style: TextStyle(color: AppColors.accent, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppColors.statusBad),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () {
                              p.svc.triggerCustomVibration(400, 200, 3);
                            },
                            child: const Text('Getar Warning', style: TextStyle(color: AppColors.statusBad, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            SizedBox(height: 16),

            // ── PIPELINE LATENCY AUDIT CARD ─────────────────────────────
            if (p.isDeviceOnline && p.module1.posture.status != 'offline') ...[
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.speed_outlined, color: AppColors.accent, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'AUDIT LATENSI PIPELINE',
                          style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.module1.processingLatencyMs < 100
                                ? AppColors.statusIdeal.withOpacity(0.1)
                                : AppColors.statusBad.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            p.module1.processingLatencyMs < 100 ? 'OPTIMAL' : 'DELAY',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: p.module1.processingLatencyMs < 100
                                  ? AppColors.statusIdeal
                                  : AppColors.statusBad,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Mengukur waktu pemrosesan dari penerimaan paket data mentah (IMU + EMG) hingga penentuan status dan pengiriman getaran / feedback.',
                      style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Paket Diterima', style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted)),
                              const SizedBox(height: 2),
                              Text(
                                p.module1.packetReceivedAt > 0
                                    ? (() {
                                        final dt = DateTime.fromMillisecondsSinceEpoch(p.module1.packetReceivedAt);
                                        return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}.${dt.millisecond.toString().padLeft(3, '0')}';
                                      })()
                                    : '-',
                                style: AppTextStyle.mono.copyWith(fontWeight: FontWeight.bold, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Feedback & Status', style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted)),
                              const SizedBox(height: 2),
                              Text(
                                p.module1.feedbackGivenAt > 0
                                    ? (() {
                                        final dt = DateTime.fromMillisecondsSinceEpoch(p.module1.feedbackGivenAt);
                                        return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}.${dt.millisecond.toString().padLeft(3, '0')}';
                                      })()
                                    : '-',
                                style: AppTextStyle.mono.copyWith(fontWeight: FontWeight.bold, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Durasi Proses', style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted)),
                              const SizedBox(height: 2),
                              Text(
                                '${p.module1.processingLatencyMs} ms',
                                style: AppTextStyle.mono.copyWith(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                  color: p.module1.processingLatencyMs < 100
                                      ? AppColors.statusIdeal
                                      : AppColors.statusBad,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // 💪 OTOT CARD
            _MuscleCard(p: p),
            SizedBox(height: 16),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => p.svc.startCalibration(),
        child: Icon(Icons.tune),
        tooltip: 'Kalibrasi Cepat',
      ),
    );
  }

  // ── NEW: Full-featured calibration panel with countdown + step guide ──────
  Widget _buildCalibrationPanel(AppProvider p) {
    final phase = p.calibrationPhase;
    final isCalibrating = p.svc.isCalibrating;
    final hasValid = p.svc.hasValidCalibration;

    // ── FAILED: show error reason + retry button ─────────────────────────
    if (!isCalibrating && phase == CalibrationPhase.failed) {
      final failTitle   = p.calibrationTitle ?? 'Kalibrasi Gagal';
      final failGuide   = p.calibrationGuide ?? 'Data kalibrasi tidak valid. Coba lagi.';
      final retryCount  = p.autoRetryCount;
      final maxReached  = p.maxRetryReached;
      // Auto-retry is in progress when phase=failed but count < max
      // AND the system just scheduled a retry (within the 2-second delay).
      // We detect this by retryCount > 0 and not yet maxReached.
      final autoRetrying = retryCount > 0 && !maxReached;

      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.statusBad.withOpacity(0.07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.statusBad.withOpacity(0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──────────────────────────────────────────────────
            Row(
              children: [
                Icon(
                  autoRetrying ? Icons.refresh : Icons.error_outline,
                  color: autoRetrying ? AppColors.statusWarn : AppColors.statusBad,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    autoRetrying
                        ? 'Percobaan $retryCount/3 — Mengulang kalibrasi...'
                        : failTitle,
                    style: AppTextStyle.label.copyWith(
                      fontWeight: FontWeight.bold,
                      color: autoRetrying ? AppColors.statusWarn : AppColors.statusBad,
                    ),
                  ),
                ),
                if (autoRetrying)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(AppColors.statusWarn),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            // ── Reason text ─────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.statusBad.withOpacity(0.06),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.statusBad.withOpacity(0.25)),
              ),
              child: Text(
                failGuide,
                style: AppTextStyle.bodySmall.copyWith(
                  color: AppColors.textPrimary,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 14),
            // ── Tips ────────────────────────────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lightbulb_outline, size: 14, color: AppColors.statusWarn),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Tips: Pastikan elektroda menempel, otot rileks saat tahap 1, '
                    'dan kontraksikan otot jelas saat tahap 2.',
                    style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // ── Auto-retry status bar ────────────────────────────────────
            if (autoRetrying) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.statusWarn.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.statusWarn.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.autorenew, size: 14, color: AppColors.statusWarn),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Mengulang otomatis dalam 2 detik... ($retryCount/3)',
                        style: AppTextStyle.bodySmall.copyWith(
                          color: AppColors.statusWarn,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (maxReached) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.statusBad.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.statusBad.withValues(alpha: 0.30)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.block, size: 14, color: AppColors.statusBad),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Auto-retry habis (3/3). Periksa elektroda & tekan Coba Lagi.',
                        style: AppTextStyle.bodySmall.copyWith(
                          color: AppColors.statusBad,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            // ── Action buttons ──────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: autoRetrying
                          ? AppColors.statusBad.withValues(alpha: 0.4)
                          : AppColors.statusBad,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(
                      autoRetrying ? 'Menunggu...' : 'Coba Lagi',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    // Disable while auto-retry is counting down
                    onPressed: autoRetrying ? null : () => p.svc.retryCalibration(),
                  ),
                ),
                if (hasValid) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.accent),
                        foregroundColor: AppColors.accent,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text(
                        'Gunakan Sebelumnya',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      onPressed: () => p.svc.skipCalibration(),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    // ── Idle / done: compact header card ────────────────────────────────
    if (!isCalibrating) {
      final borderColor = hasValid ? AppColors.statusGood : AppColors.statusWarn;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: borderColor.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          children: [
            Icon(
              hasValid ? Icons.check_circle : Icons.tune,
              color: borderColor,
              size: 26,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasValid ? 'Kalibrasi Selesai ✓' : 'Kalibrasi Diperlukan',
                    style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    hasValid
                        ? 'Sensor siap memantau postur & otot.'
                        : 'Lakukan kalibrasi agar pengukuran akurat.',
                    style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: hasValid ? AppColors.accent.withOpacity(0.15) : AppColors.accent,
                foregroundColor: hasValid ? AppColors.accent : Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.tune, size: 16),
              label: Text(hasValid ? 'Ulang' : 'Mulai'),
              onPressed: () => p.svc.startCalibration(),
            ),
          ],
        ),
      );
    }

    // ── Active calibration: full guided panel ────────────────────────────
    final remainMs = p.calibrationPhaseRemainingMs;
    final totalMs = p.calibrationPhaseTotalMs;
    final remainSec = (remainMs / 1000.0).clamp(0.0, 999.0);
    final progress = totalMs > 0 ? (1.0 - remainMs / totalMs).clamp(0.0, 1.0) : 0.0;

    // Phase-specific visuals
    Color phaseColor;
    IconData phaseIcon;
    String phaseName;
    String instruction;
    String subInstruction;

    switch (phase) {
      case CalibrationPhase.rest:
        phaseColor = AppColors.statusGood;
        phaseIcon = Icons.self_improvement;
        phaseName = 'TAHAP 1 — RILEKS';
        instruction = 'Duduk tegak, rilekskan bahu dan otot punggung sepenuhnya.';
        subInstruction = 'Jangan bergerak. Tahan posisi ini sampai hitungan habis.';
        break;
      case CalibrationPhase.mvc:
        phaseColor = AppColors.statusBad;
        phaseIcon = Icons.fitness_center;
        phaseName = 'TAHAP 2 — KONTRAKSI';
        instruction = 'Kontraksikan otot punggung secara jelas dan kuat.';
        subInstruction = 'Tahan kontraksi sampai hitungan habis, lalu rileks kembali.';
        break;
      case CalibrationPhase.validating:
        phaseColor = AppColors.accent;
        phaseIcon = Icons.verified_outlined;
        phaseName = 'VALIDASI DATA';
        instruction = 'Memproses data kalibrasi...';
        subInstruction = 'Harap tunggu sebentar.';
        break;
      case CalibrationPhase.waiting:
        phaseColor = AppColors.statusWarn;
        phaseIcon = Icons.bluetooth_searching;
        phaseName = 'MENUNGGU SENSOR';
        instruction = 'Menghubungkan ke perangkat ESP32...';
        subInstruction = 'Pastikan Bluetooth aktif dan perangkat didekatkan.';
        break;
      case CalibrationPhase.imu:
        phaseColor = AppColors.accent;
        phaseIcon = Icons.sensors;
        phaseName = 'KALIBRASI IMU';
        instruction = 'Duduk tegak dan diam. Mengumpulkan data posisi sensor.';
        subInstruction = 'Proses ini berjalan otomatis.';
        break;
      default:
        phaseColor = AppColors.statusWarn;
        phaseIcon = Icons.hourglass_top;
        phaseName = 'MENYIAPKAN';
        instruction = 'Bersiaplah untuk kalibrasi...';
        subInstruction = 'Proses akan dimulai dalam beberapa saat.';
    }

    final showCountdown = totalMs > 0 &&
        (phase == CalibrationPhase.rest || phase == CalibrationPhase.mvc);

    return Container(
      decoration: BoxDecoration(
        color: phaseColor.withOpacity(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: phaseColor.withOpacity(0.4), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Phase header ──────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: phaseColor.withOpacity(0.12),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
            ),
            child: Row(
              children: [
                Icon(phaseIcon, color: phaseColor, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'KALIBRASI SENSOR — $phaseName',
                    style: AppTextStyle.label.copyWith(
                      color: phaseColor,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Big countdown circle + instruction ────────────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Countdown ring
                    if (showCountdown) ...[
                      SizedBox(
                        width: 80,
                        height: 80,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 7,
                              backgroundColor: phaseColor.withOpacity(0.15),
                              valueColor: AlwaysStoppedAnimation<Color>(phaseColor),
                            ),
                            Center(
                              child: Text(
                                remainSec.toStringAsFixed(1),
                                style: AppTextStyle.mono.copyWith(
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                  color: phaseColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                    ] else ...[
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: phaseColor.withOpacity(0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(phaseIcon, color: phaseColor, size: 28),
                      ),
                      const SizedBox(width: 16),
                    ],
                    // Instruction text
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            instruction,
                            style: AppTextStyle.body.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subInstruction,
                            style: AppTextStyle.bodySmall.copyWith(
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // ── Progress bar (only for timed phases) ─────────────
                if (showCountdown) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: phaseColor.withOpacity(0.15),
                      valueColor: AlwaysStoppedAnimation<Color>(phaseColor),
                    ),
                  ),
                ],

                // ── Step checklist ────────────────────────────────────
                const SizedBox(height: 14),
                _buildCalibrationChecklist(p),

                // ── Action hint (when waiting for user to start) ──────
                if (phase == CalibrationPhase.mvc) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.statusBad.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.statusBad.withOpacity(0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 14, color: AppColors.statusBad),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Kontraksikan otot sekarang! Kencangkan otot punggung bawah — tidak perlu maksimal, cukup terasa tegang.',
                            style: AppTextStyle.bodySmall.copyWith(color: AppColors.statusBad),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCalibrationChecklist(AppProvider p) {
    final phase = p.calibrationPhase;

    final bool restDone = phase == CalibrationPhase.mvc ||
        phase == CalibrationPhase.validating ||
        phase == CalibrationPhase.success;
    final bool mvcDone = phase == CalibrationPhase.validating ||
        phase == CalibrationPhase.success;
    final bool validateDone = phase == CalibrationPhase.success;
    final bool restActive = phase == CalibrationPhase.rest ||
        phase == CalibrationPhase.imu ||
        phase == CalibrationPhase.waiting;
    final bool mvcActive = phase == CalibrationPhase.mvc;
    final bool validateActive = phase == CalibrationPhase.validating;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _checkLinePhase(
          'Tahap 1 — Kumpulkan data rileks (baseline)',
          active: restActive,
          done: restDone,
        ),
        _checkLinePhase(
          'Tahap 2 — Kontraksikan otot (MVC)',
          active: mvcActive,
          done: mvcDone,
        ),
        _checkLinePhase(
          'Tahap 3 — Validasi & simpan kalibrasi',
          active: validateActive,
          done: validateDone,
        ),
      ],
    );
  }

  Widget _checkLinePhase(
    String text, {
    required bool active,
    required bool done,
  }) {
    IconData icon;
    Color color;

    if (done) {
      icon = Icons.check_circle;
      color = AppColors.statusGood;
    } else if (active) {
      icon = Icons.radio_button_checked;
      color = AppColors.accent;
    } else {
      icon = Icons.radio_button_off;
      color = AppColors.textMuted;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            text,
            style: AppTextStyle.bodySmall.copyWith(
              color: done || active ? AppColors.textPrimary : AppColors.textMuted,
              fontWeight: active ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }


  Widget _buildCalibrationQualitySummary(AppProvider p) {
    final c = p.svc.lastCalibration;
    if (c == null) return const SizedBox.shrink();

    final rest  = c.emgBaselineMean;
    final mvc   = c.emgMvcMean;
    final gap   = (mvc - rest).clamp(0.0, double.infinity);
    final ratio = c.emgMvcRatio; // mvc / rest, from CalibrationResult getter

    // ── 3-tier quality classification ─────────────────────────────────────
    // Tier | Ratio       | Meaning
    // GOOD  | ≥ 3.0×     | Kontraksi kuat — semua metrik reliabel
    // WARN  | 1.5–3.0×   | Kontraksi cukup — monitoring valid tapi kurang ideal
    // BAD   | < 1.5×     | Kontraksi lemah — kalibrasi tidak valid, minta ulang
    //
    // Note: ratio < 1.5 seharusnya sudah ditolak oleh _validate() (CAL_MVC_RATIO_MIN_FACTOR=1.5),
    // tapi bisa muncul jika data lama dimuat atau bypass. Tampilkan tetap.

    final Color tierColor;
    final IconData tierIcon;
    final String tierLabel;
    final String tierAdvice;

    if (ratio >= 3.0) {
      tierColor  = AppColors.statusGood;
      tierIcon   = Icons.verified;
      tierLabel  = 'BAIK';
      tierAdvice = 'Kontraksi kuat terdeteksi. Semua metrik EMG reliabel.';
    } else if (ratio >= 1.5) {
      tierColor  = AppColors.statusWarn;
      tierIcon   = Icons.info_outline;
      tierLabel  = 'CUKUP';
      tierAdvice = 'Kontraksi cukup terbaca. Disarankan ulangi kalibrasi '
                   'dengan kontraksi lebih kuat untuk akurasi optimal.';
    } else {
      tierColor  = AppColors.statusBad;
      tierIcon   = Icons.warning_amber_rounded;
      tierLabel  = 'BURUK';
      tierAdvice = 'Kontraksi terlalu lemah. Ulangi kalibrasi dan '
                   'kontraksikan otot sekuat mungkin selama 2–3 detik.';
    }

    // Absolute gap check (secondary indicator)
    final minGap = (rest * CAL_MVC_MIN_RATIO)
        .clamp(CAL_MVC_ABS_GAP_MIN, CAL_MVC_ABS_GAP_MAX);
    final gapOk = gap >= minGap;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tierColor.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tierColor.withValues(alpha: 0.40)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header row ─────────────────────────────────────────────────
          Row(
            children: [
              Icon(tierIcon, size: 16, color: tierColor),
              const SizedBox(width: 6),
              Text(
                'Kualitas Kalibrasi: $tierLabel',
                style: AppTextStyle.bodySmall.copyWith(
                  fontWeight: FontWeight.bold,
                  color: tierColor,
                ),
              ),
              const Spacer(),
              // Ratio badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: tierColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${ratio.toStringAsFixed(2)}×',
                  style: AppTextStyle.mono.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: tierColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // ── Numeric details ────────────────────────────────────────────
          Text(
            'Rest (p20): ${rest.toStringAsFixed(1)}'
            '  |  MVC (p80): ${mvc.toStringAsFixed(1)}'
            '  |  Gap: ${gap.toStringAsFixed(1)}'
            '  |  Min gap: ${minGap.toStringAsFixed(1)}',
            style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 4),
          // ── Ratio bar ──────────────────────────────────────────────────
          LayoutBuilder(builder: (ctx, box) {
            // Bar spans 0–5× ratio; clamp visually at 5×
            final fill = (ratio / 5.0).clamp(0.0, 1.0);
            return Stack(
              children: [
                Container(
                  height: 6,
                  width: box.maxWidth,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Container(
                  height: 6,
                  width: box.maxWidth * fill,
                  decoration: BoxDecoration(
                    color: tierColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // Markers at 1.5× and 3.0×
                Positioned(
                  left: box.maxWidth * (1.5 / 5.0) - 1,
                  child: Container(width: 2, height: 6,
                      color: AppColors.textMuted.withValues(alpha: 0.5)),
                ),
                Positioned(
                  left: box.maxWidth * (3.0 / 5.0) - 1,
                  child: Container(width: 2, height: 6,
                      color: AppColors.textMuted.withValues(alpha: 0.5)),
                ),
              ],
            );
          }),
          const SizedBox(height: 2),
          // Tier labels below bar
          Row(
            children: [
              Text('0×', style: AppTextStyle.bodySmall.copyWith(fontSize: 9, color: AppColors.textMuted)),
              SizedBox(width: (48 - 4).toDouble()), // approximate spacing
              Text('1.5×', style: AppTextStyle.bodySmall.copyWith(fontSize: 9, color: AppColors.statusWarn)),
              const Spacer(),
              Text('3×', style: AppTextStyle.bodySmall.copyWith(fontSize: 9, color: AppColors.statusGood)),
              const Spacer(),
              Text('5×', style: AppTextStyle.bodySmall.copyWith(fontSize: 9, color: AppColors.textMuted)),
            ],
          ),
          const SizedBox(height: 6),
          // ── Advice text ────────────────────────────────────────────────
          Text(
            tierAdvice,
            style: AppTextStyle.bodySmall.copyWith(
              color: tierColor,
              fontStyle: FontStyle.italic,
            ),
          ),
          // Gap check warning (secondary)
          if (!gapOk) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.error_outline, size: 12, color: AppColors.statusBad),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Gap absolut terlalu kecil (${gap.toStringAsFixed(1)} < ${minGap.toStringAsFixed(1)}). '
                    'Ulangi kalibrasi.',
                    style: AppTextStyle.bodySmall.copyWith(
                      color: AppColors.statusBad,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 💪 _MuscleCard — Card otot EMG dengan activity bar, fatigue bar, dan status
// ─────────────────────────────────────────────────────────────────────────────
class _MuscleCard extends StatelessWidget {
  final AppProvider p;
  const _MuscleCard({required this.p});

  @override
  Widget build(BuildContext context) {
    final m = p.module1.muscle;
    final statusClr = statusColor(m.status);

    Color activityColor;
    if (m.activityLevel < 35) {
      activityColor = AppColors.statusGood;
    } else if (m.activityLevel < 65) {
      activityColor = AppColors.statusWarn;
    } else {
      activityColor = AppColors.statusBad;
    }

    return ErgoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.fitness_center, color: AppColors.statusWarn, size: 20),
              const SizedBox(width: 8),
              Text(
                'OTOT (EMG)',
                style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusClr.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusClr.withOpacity(0.5)),
                ),
                child: Text(
                  m.status == 'fatigued'
                      ? '🔴 FATIGUED'
                      : m.status == 'warning'
                          ? '🟡 WARNING'
                          : m.status == 'offline'
                              ? '⚫ OFFLINE'
                              : '🟢 IDEAL',
                  style: AppTextStyle.bodySmall.copyWith(
                    color: statusClr,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),

          // ── SQI Warning Banner ──────────────────────────────────────────
          if (!m.sqiGood && m.status != 'offline') ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.statusWarn.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.statusWarn.withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.sensors_off, size: 15, color: AppColors.statusWarn),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Sinyal EMG tidak stabil — periksa posisi elektroda. '
                      'Aktivasi & kelelahan dijeda sementara.',
                      style: AppTextStyle.bodySmall.copyWith(
                        color: AppColors.statusWarn,
                        fontWeight: FontWeight.w500,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Aktivitas Otot', style: AppTextStyle.bodySmall),
                    const SizedBox(height: 4),
                    Text(
                      '${m.activityLevel.toStringAsFixed(0)}%',
                      style: AppTextStyle.heading.copyWith(color: activityColor),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Kelelahan Otot', style: AppTextStyle.bodySmall),
                    const SizedBox(height: 4),
                    Text(
                      '${m.fatigueLevel.toStringAsFixed(0)}%',
                      style: AppTextStyle.heading.copyWith(
                        color: m.fatigueLevel > 50
                            ? AppColors.statusBad
                            : m.fatigueLevel > 25
                                ? AppColors.statusWarn
                                : AppColors.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: statusClr.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: statusClr.withOpacity(0.25)),
            ),
            child: Row(
              children: [
                Icon(
                  m.status == 'fatigued'
                      ? Icons.warning_amber_rounded
                      : m.status == 'warning'
                          ? Icons.info_outline
                          : Icons.check_circle_outline,
                  size: 16,
                  color: statusClr,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    m.compensation,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: statusClr,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              _DebugChip(label: 'Z', value: m.zScore.toStringAsFixed(2)),
              const SizedBox(width: 8),
              _DebugChip(label: 'RMS', value: m.rms.toStringAsFixed(0)),
            ],
          ),
        ],
      ),
    );
  }
}

class _DebugChip extends StatelessWidget {
  final String label;
  final String value;
  const _DebugChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.border),
      ),
      child: RichText(
        text: TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: AppTextStyle.bodySmall.copyWith(
                color: AppColors.textMuted,
                fontSize: 10,
              ),
            ),
            TextSpan(
              text: value,
              style: AppTextStyle.mono.copyWith(
                fontSize: 11,
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 📡 BluetoothConnectionScreen — Diakses dari Module1Screen
// ─────────────────────────────────────────────────────────────────────────────
class BluetoothConnectionScreen extends StatefulWidget {
  const BluetoothConnectionScreen({super.key});

  @override
  State<BluetoothConnectionScreen> createState() => _BluetoothConnectionScreenState();
}

class _BluetoothConnectionScreenState extends State<BluetoothConnectionScreen> {
  List<BluetoothDevice> _devices = [];
  bool _isScanning = false;
  String _scanStatus = '';
  int _scanCountdown = 5;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  Future<void> _startScan() async {
    if (_isScanning) return;
    setState(() {
      _isScanning = true;
      _devices = [];
      _scanStatus = 'Memulai scan BLE...';
      _scanCountdown = 5;
    });

    final p = context.read<AppProvider>();
    final enabled = await p.svc.isBluetoothEnabled();
    if (!enabled) {
      setState(() {
        _isScanning = false;
        _scanStatus = 'Bluetooth atau izin tidak aktif.';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Izin Bluetooth ditolak. Buka pengaturan.')),
        );
      }
      return;
    }

    setState(() => _scanStatus = 'Scanning BLE (5 detik)...');

    // Countdown timer untuk UX
    for (int i = 5; i >= 1; i--) {
      if (!mounted) return;
      setState(() => _scanCountdown = i);
      await Future.delayed(const Duration(seconds: 1));
    }

    if (!mounted) return;
    final devices = await p.svc.getBondedDevices(scanDurationSec: 5);

    if (!mounted) return;
    setState(() {
      _devices = devices;
      _isScanning = false;
      _scanStatus = devices.isEmpty
          ? 'Tidak ada perangkat ditemukan. Pastikan ESP32 menyala.'
          : '${devices.length} perangkat ditemukan.';
    });
  }

  Future<void> _selectDevice(BluetoothDevice device) async {
    final p = context.read<AppProvider>();
    await p.setDeviceMac(device.address);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Menghubungkan ke ${device.name}...'),
          duration: const Duration(seconds: 2),
        ),
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text('Pairing Bluetooth', style: AppTextStyle.subheading),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Scan ulang',
            onPressed: _isScanning ? null : _startScan,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Pengaturan',
            onPressed: () => p.svc.openSettings(),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status koneksi saat ini
            ErgoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        p.isDeviceOnline ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
                        color: p.isDeviceOnline ? AppColors.statusGood : AppColors.statusBad,
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Status Koneksi',
                        style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    p.isDeviceOnline ? 'Terhubung ke ESP32_Posture ✓' : 'Belum Terhubung',
                    style: AppTextStyle.body.copyWith(
                      color: p.isDeviceOnline ? AppColors.statusGood : AppColors.textSecondary,
                    ),
                  ),
                  if (p.selectedDeviceMac.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'MAC: ${p.selectedDeviceMac}',
                      style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Scan progress bar
            if (_isScanning) ...[
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.accent,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Scanning... $_scanCountdown detik',
                          style: AppTextStyle.body.copyWith(color: AppColors.accent),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: (5 - _scanCountdown) / 5,
                      backgroundColor: AppColors.accent.withValues(alpha: 0.2),
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Status scan
            if (_scanStatus.isNotEmpty && !_isScanning) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _scanStatus,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: _devices.isEmpty ? AppColors.statusBad : AppColors.statusGood,
                  ),
                ),
              ),
            ],

            Text('PERANGKAT BLE TERDETEKSI', style: AppTextStyle.label),
            const SizedBox(height: 12),

            Expanded(
              child: _isScanning
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: AppColors.accent),
                          const SizedBox(height: 12),
                          Text(
                            'Mencari perangkat BLE...',
                            style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    )
                  : _devices.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.bluetooth_searching, size: 56, color: AppColors.textMuted),
                              const SizedBox(height: 12),
                              const Text(
                                'Tidak ada perangkat BLE ditemukan.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.textMuted),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Pastikan ESP32_Posture menyala dan BLE aktif.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: _startScan,
                                icon: const Icon(Icons.refresh, size: 18),
                                label: const Text('Scan Ulang'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.accent,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: _devices.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final device = _devices[index];
                            final isSelected = p.selectedDeviceMac == device.address;
                            // Kenali perangkat ErgoSense berdasarkan nama firmware
                            final isErgo = device.name == kEsp32DeviceName ||
                                device.name.contains('ErgoSense') ||
                                device.name.contains('ESP32');

                            return ErgoCard(
                              onTap: () => _selectDevice(device),
                              color: isSelected ? AppColors.accent.withValues(alpha: 0.1) : null,
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: isErgo
                                          ? AppColors.accent.withValues(alpha: 0.15)
                                          : AppColors.textMuted.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(
                                      isErgo ? Icons.sensors : Icons.bluetooth,
                                      color: isErgo ? AppColors.accent : AppColors.textMuted,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              device.name,
                                              style: AppTextStyle.body.copyWith(
                                                fontWeight: FontWeight.bold,
                                                color: isErgo ? AppColors.accent : AppColors.textPrimary,
                                              ),
                                            ),
                                            if (isErgo) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: AppColors.accent.withValues(alpha: 0.2),
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  'ErgoSense',
                                                  style: AppTextStyle.bodySmall.copyWith(
                                                    color: AppColors.accent,
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          device.address,
                                          style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    const Icon(Icons.check_circle, color: AppColors.accent)
                                  else
                                    const Icon(Icons.chevron_right, color: AppColors.textMuted),
                                ],
                              ),
                            );
                          },
                        ),
            ),

            const SizedBox(height: 16),
            // Instruksi
            ErgoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Panduan Koneksi:',
                    style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  _buildInstructionItem('1. Nyalakan perangkat ESP32_Posture.'),
                  _buildInstructionItem('2. Pastikan Bluetooth HP aktif.'),
                  _buildInstructionItem('3. Tekan tombol Refresh (🔄) di atas.'),
                  _buildInstructionItem('4. Pilih "ESP32_Posture" dari daftar.'),
                  _buildInstructionItem('5. Tunggu status berubah menjadi "Terhubung".'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInstructionItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('• ', style: TextStyle(color: AppColors.textMuted)),
          Expanded(child: Text(text, style: AppTextStyle.bodySmall)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ❓ HelpScreen — Panduan sensor placement & kalibrasi
// ─────────────────────────────────────────────────────────────────────────────
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('Help & Tutorial', style: AppTextStyle.subheading),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.accent.withOpacity(0.08),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.accent.withOpacity(0.15)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(Icons.help_outline, color: AppColors.accent, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Panduan ErgoSense', style: AppTextStyle.heading.copyWith(fontSize: 20)),
                        const SizedBox(height: 6),
                        Text(
                          'Pelajari cara pemasangan sensor dan posisi kalibrasi yang benar.',
                          style: AppTextStyle.bodySmall.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            _buildSectionCard(
              title: 'Placement Sensor',
              icon: Icons.place_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pasang sensor pada salah satu sisi area L5.', style: AppTextStyle.bodySmall),
                  const SizedBox(height: 18),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset('assets/images/sensor_15.png', fit: BoxFit.cover),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _buildSectionCard(
              title: 'Cara Pemasangan',
              icon: Icons.build_circle_outlined,
              child: Column(
                children: [
                  _stepItem(number: '1', text: 'Bersihkan area kulit sebelum pemasangan.'),
                  _stepItem(number: '2', text: 'Tempel sensor pada salah satu sisi area L5.'),
                  _stepItem(number: '3', text: 'Pastikan sensor menempel dengan kuat.'),
                  _stepItem(number: '4', text: 'Hindari sensor bergeser saat digunakan.'),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _buildSectionCard(
              title: 'Posisi Kalibrasi',
              icon: Icons.accessibility_new_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Duduk tegak dan rileks saat proses kalibrasi IMU dan EMG.', style: AppTextStyle.bodySmall),
                  const SizedBox(height: 18),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset('assets/images/calibration_pose.png', fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 20),
                  _checkItem('Pandangan lurus ke depan.'),
                  _checkItem('Bahu rileks dan tidak tegang.'),
                  _checkItem('Telapak kaki menapak lantai.'),
                  _checkItem('Jangan bergerak selama kalibrasi.'),
                ],
              ),
            ),
            const SizedBox(height: 16),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.statusWarn.withOpacity(0.08),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.statusWarn.withOpacity(0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.warning_amber_rounded, color: AppColors.statusWarn),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Kalibrasi dilakukan dalam posisi duduk normal untuk mendapatkan baseline sensor yang akurat.',
                      style: AppTextStyle.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard({required String title, required IconData icon, required Widget child}) {
    return ErgoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.accent),
              const SizedBox(width: 10),
              Text(title, style: AppTextStyle.label.copyWith(fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 18),
          child,
        ],
      ),
    );
  }

  Widget _stepItem({required String number, required String text}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(14)),
            child: Center(child: Text(number, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
          ),
          const SizedBox(width: 12),
          Expanded(child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, style: AppTextStyle.bodySmall))),
        ],
      ),
    );
  }

  Widget _checkItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.check_circle, size: 18, color: AppColors.accent),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: AppTextStyle.bodySmall)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 📐 PostureRadarVisualizer & Painter — visualisasi real-time deviasi postur
// ─────────────────────────────────────────────────────────────────────────────
class PostureRadarVisualizer extends StatelessWidget {
  final double pitch;
  final double roll;
  final double deviation;

  const PostureRadarVisualizer({
    super.key,
    required this.pitch,
    required this.roll,
    required this.deviation,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 120,
      height: 120,
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            spreadRadius: 1,
          )
        ],
        border: Border.all(color: AppColors.border, width: 1),
      ),
      child: ClipOval(
        child: CustomPaint(
          painter: _RadarPainter(pitch: pitch, roll: roll, deviation: deviation),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double pitch;
  final double roll;
  final double deviation;

  _RadarPainter({required this.pitch, required this.roll, required this.deviation});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = min(size.width, size.height) / 2 * 0.92;

    // Draw grid lines and concentric circles
    final paintGrid = Paint()
      ..color = AppColors.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final paintZones = Paint()..style = PaintingStyle.stroke;

    // Scale to max 25 degrees
    const maxDeg = 25.0;
    double getRadius(double deg) => (deg / maxDeg) * maxRadius;

    // Zone 1: Ideal target (5 deg) - Green target
    paintZones.color = AppColors.statusIdeal.withOpacity(0.3);
    paintZones.strokeWidth = 1.2;
    canvas.drawCircle(center, getRadius(5.0), paintZones);

    // Zone 2: Light warning zone (12 deg) - Yellow circle
    paintZones.color = AppColors.statusWarn.withOpacity(0.2);
    canvas.drawCircle(center, getRadius(12.0), paintZones);

    // Zone 3: Medium warning zone (20 deg) - Red circle
    paintZones.color = AppColors.statusBad.withOpacity(0.15);
    canvas.drawCircle(center, getRadius(20.0), paintZones);

    // Grid crosshair
    canvas.drawLine(Offset(center.dx - maxRadius, center.dy), Offset(center.dx + maxRadius, center.dy), paintGrid);
    canvas.drawLine(Offset(center.dx, center.dy - maxRadius), Offset(center.dx, center.dy + maxRadius), paintGrid);

    // Draw labels for the circles
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
    );

    void drawText(String text, double radius) {
      textPainter.text = TextSpan(
        text: text,
        style: AppTextStyle.bodySmall.copyWith(fontSize: 8, color: AppColors.textMuted.withOpacity(0.7), fontWeight: FontWeight.bold),
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(center.dx + 4, center.dy - radius - 9));
    }

    drawText('5°', getRadius(5.0));
    drawText('12°', getRadius(12.0));
    drawText('20°', getRadius(20.0));

    // Calculate dot offset
    final dx = (roll / maxDeg).clamp(-1.0, 1.0) * maxRadius;
    final dy = (-pitch / maxDeg).clamp(-1.0, 1.0) * maxRadius;
    final dotOffset = Offset(center.dx + dx, center.dy + dy);

    // Determine dot color based on classification rules
    Color dotColor = AppColors.statusIdeal;
    if (deviation > 20.0) {
      dotColor = AppColors.statusBad;
    } else if (deviation > 12.0) {
      dotColor = AppColors.statusWarn;
    } else if (deviation > 5.0) {
      dotColor = AppColors.statusWarn.withOpacity(0.85);
    }

    // Paint shadow glow for the dot
    final paintGlow = Paint()
      ..color = dotColor.withOpacity(0.4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawCircle(dotOffset, 10, paintGlow);

    // Paint inner dot
    final paintDot = Paint()
      ..color = dotColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(dotOffset, 5, paintDot);
    
    // Draw center reticle
    final paintCenter = Paint()
      ..color = AppColors.textMuted.withOpacity(0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(center, 2.5, paintCenter);
  }

  @override
  bool shouldRepaint(covariant _RadarPainter oldDelegate) {
    return oldDelegate.pitch != pitch || oldDelegate.roll != roll || oldDelegate.deviation != deviation;
  }
}
