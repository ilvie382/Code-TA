import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/app_provider.dart';
import '../services/history_service.dart';

class Module2Screen extends StatefulWidget {
  const Module2Screen({super.key});

  @override
  State<Module2Screen> createState() => _Module2ScreenState();
}

class _Module2ScreenState extends State<Module2Screen> with SingleTickerProviderStateMixin {
  // --- FIREBASE ---
  final DatabaseReference _dbRef = FirebaseDatabase.instance.ref();

  // --- REALTIME STATE ---
  String _currentStatus = "Offline";
  double _currentCvaAngle = 0.0;
  bool _isSlumping = false;
  bool _isSystemActive = false;
  bool _isBuzzerActive = false;

  DateTime? _slumpStartTime;
  Duration _currentSlumpDuration = Duration.zero;
  Timer? _durationTimer;

  // Inactivity detection: jika tidak ada data baru selama N detik → Offline
  Timer? _inactivityTimer;
  static const int _inactivitySec = 120; // 2 menit tanpa data → Offline

  // ── Daily FHP Accumulation (SharedPreferences) ────────────────────────────
  // Durasi FHP dihitung lokal — TIDAK dari Firebase (tidak ada field durasi).
  int _dailyFhpSec = 0;         // total detik bungkuk hari ini
  Timer? _dailyFhpTimer;        // naik 1 detik saat sedang bungkuk
  String _fhpLastResetDate = '';

  List<FlSpot> _chartDataPoints = [];
  int _dataCounter = 0;
  final int _maxDataPoints = 10;

  // --- HISTORY STATE ---
  final HistoryService _historyService = HistoryService();
  List<Map<String, dynamic>> _historyEntries = [];
  List<FlSpot> _historyChartSpots = [];
  String _selectedPeriod = 'day';
  bool _isLoadingHistory = false;

  // --- TAB ---
  late TabController _tabController;

  // --- COLORS ---
  static const Color _primaryDark = Color(0xFF1A1F26);
  static const Color _bgLight = Color(0xFFF5F7FA);
  static const Color _cardBg = Colors.white;
  static const Color _accentRed = Color(0xFFD32F2F);
  static const Color _accentGreen = Color(0xFF388E3C);
  static const Color _accentBlue = Color(0xFF1565C0);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == 1 && _historyEntries.isEmpty) {
        _loadHistory();
      }
    });
    _loadDailyFhp(); // load akumulasi harian
    _listenToDeviceData();
    _listenToControlStatus();
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _inactivityTimer?.cancel();
    _dailyFhpTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  // ─── REALTIME ──────────────────────────────────────────────────────────────

  void _listenToDeviceData() {
    _dbRef
        .child('monitoring_postur')
        .orderByChild('timestamp')
        .limitToLast(1)
        .onValue
        .listen((DatabaseEvent event) {
      if (!mounted) return;
      final data = event.snapshot.value;
      if (data == null || data is! Map) {
        setState(() => _currentStatus = "Offline");
        _stopSlumpTimer();
        return;
      }

      final latestEntry = data.values.first;
      final String status = latestEntry['status'] ?? "Unknown";
      final double cva = (latestEntry['sudut_cva'] ?? 0.0).toDouble();

      // Reset inactivity timer setiap kali ada data baru masuk
      _resetInactivityTimer();

      setState(() {
        _currentStatus = status;
        _currentCvaAngle = cva;
        _isSlumping = status.toLowerCase() == "bungkuk";
        _updateChartData(cva);
      });

      _handleSlumpDuration();
    });
  }

  /// Reset timer inactivity. Jika tidak ada data baru selama [_inactivitySec],
  /// status berubah ke "Offline" dan slump timer dihentikan.
  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(Duration(seconds: _inactivitySec), () {
      if (mounted) {
        setState(() => _currentStatus = "Offline");
        _stopSlumpTimer();
        debugPrint('[Module2] Inactivity timeout → status Offline');
      }
    });
  }

  void _listenToControlStatus() {
    _dbRef.child('sistem_kontrol/status').onValue.listen((event) {
      if (!mounted) return;
      final data = event.snapshot.value;
      if (data != null && data is Map) {
        final bool isActive = data['is_active'] ?? false;
        setState(() {
          _isSystemActive = isActive;
          _isBuzzerActive = data['is_buzzer_active'] ?? false;
          // Jika sistem dimatikan → set Offline langsung
          if (!isActive) {
            _currentStatus = "Offline";
            _inactivityTimer?.cancel();
          }
        });
        if (!isActive) _stopSlumpTimer();
      }
    });
  }

  void _updateRemoteControl(String field, bool value) {
    _dbRef.child('sistem_kontrol/status').update({field: value}).catchError((error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Gagal mengupdate alat: $error")));
    });
  }

  void _handleSlumpDuration() {
    if (_isSlumping) {
      // Per-session slump timer (mm:ss)
      if (_slumpStartTime == null) {
        _slumpStartTime = DateTime.now();
        _startDurationUpdateTimer();
      }
      // Daily FHP timer — naik 1 detik selama bungkuk
      if (_dailyFhpTimer == null || !_dailyFhpTimer!.isActive) {
        _dailyFhpTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _dailyFhpSec++);
          // Auto-save setiap 10 detik
          if (_dailyFhpSec % 10 == 0) _saveDailyFhp();
        });
      }
    } else {
      _stopSlumpTimer();
    }
  }

  void _startDurationUpdateTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_slumpStartTime != null && mounted) {
        setState(() {
          _currentSlumpDuration = DateTime.now().difference(_slumpStartTime!);
        });
      }
    });
  }

  void _stopSlumpTimer() {
    _durationTimer?.cancel();
    _dailyFhpTimer?.cancel(); // pause daily FHP timer saat tidak bungkuk
    _dailyFhpTimer = null;
    _saveDailyFhp();           // simpan progress ke SharedPreferences
    _slumpStartTime = null;
    if (mounted) setState(() => _currentSlumpDuration = Duration.zero);
  }

  void _updateChartData(double newCva) {
    _dataCounter++;
    _chartDataPoints.add(FlSpot(_dataCounter.toDouble(), newCva));
    if (_chartDataPoints.length > _maxDataPoints) {
      _chartDataPoints.removeAt(0);
    }
  }

  // ─── Daily FHP Persistence ─────────────────────────────────────────

  Future<void> _loadDailyFhp() async {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayStr();
    final saved = prefs.getString('m2_date') ?? '';
    if (saved != today) {
      await prefs.setString('m2_date', today);
      await prefs.setInt('m2_daily_fhp_sec', 0);
      if (mounted) {
        setState(() {
          _dailyFhpSec = 0;
          _fhpLastResetDate = today;
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _dailyFhpSec = prefs.getInt('m2_daily_fhp_sec') ?? 0;
          _fhpLastResetDate = saved;
        });
      }
    }
  }

  Future<void> _saveDailyFhp() async {
    final prefs = await SharedPreferences.getInstance();
    final today = _todayStr();
    if (_fhpLastResetDate.isNotEmpty && _fhpLastResetDate != today) {
      _dailyFhpSec = 0;
      _fhpLastResetDate = today;
    }
    await prefs.setString('m2_date', today);
    await prefs.setInt('m2_daily_fhp_sec', _dailyFhpSec);
  }

  String _todayStr() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /// Format detik → hh:mm:ss atau mm:ss
  String _formatFhpDuration(int sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    return "${twoDigits(duration.inMinutes.remainder(60))}:${twoDigits(duration.inSeconds.remainder(60))}";
  }

  // ─── HISTORY ──────────────────────────────────────────────────────────────

  Future<void> _loadHistory({String? period}) async {
    if (period != null) setState(() => _selectedPeriod = period);
    setState(() => _isLoadingHistory = true);

    // Ambil uid dari AppProvider agar query SQLite cocok dengan data tersimpan
    final uid = context.read<AppProvider>().uid;

    try {
      final entries = await _historyService.getModule2History(
        uid,
        period: _selectedPeriod,
      );
      final spots = <FlSpot>[];
      for (int i = 0; i < entries.length; i++) {
        final cva = (entries[i]['cva_angle'] as num?)?.toDouble() ?? 0.0;
        spots.add(FlSpot(i.toDouble(), cva));
      }
      if (mounted) {
        setState(() {
          _historyEntries = entries;
          _historyChartSpots = spots.reversed.toList();
          _isLoadingHistory = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingHistory = false);
      debugPrint('[Module2] Load history error: $e');
    }
  }

  // ─── BUILD ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final Color statusColor = (_currentStatus == "Offline")
        ? Colors.grey
        : (_isSlumping ? _accentRed : _accentGreen);

    return Scaffold(
      backgroundColor: _bgLight,
      appBar: AppBar(
        backgroundColor: _cardBg,
        elevation: 0,
        title: const Text(
          "Forward Head Posture",
          style: TextStyle(color: _primaryDark, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        leading: const BackButton(color: _primaryDark),
        centerTitle: true,
        bottom: TabBar(
          controller: _tabController,
          labelColor: _accentBlue,
          unselectedLabelColor: Colors.blueGrey,
          indicatorColor: _accentBlue,
          tabs: const [
            Tab(text: 'Monitor'),
            Tab(text: 'Riwayat'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildMonitorTab(statusColor),
          _buildHistoryTab(),
        ],
      ),
    );
  }

  // ─── TAB 1: MONITOR ───────────────────────────────────────────────────────

  Widget _buildMonitorTab(Color statusColor) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Status header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    "CVA Angle Monitoring",
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.blueGrey),
                  ),
                ],
              ),
              Text(
                _currentStatus.toUpperCase(),
                style: TextStyle(fontWeight: FontWeight.bold, color: statusColor, fontSize: 14),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Realtime chart
          Container(
            height: 250,
            width: double.infinity,
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "REALTIME CVA ANGLE (°)",
                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12),
                ),
                const SizedBox(height: 15),
                Expanded(
                  child: _chartDataPoints.isEmpty
                      ? const Center(
                          child: Text("Menunggu data...", style: TextStyle(color: Colors.grey)))
                      : LineChart(LineChartData(
                          gridData: FlGridData(show: true, drawVerticalLine: false),
                          titlesData: FlTitlesData(
                            show: true,
                            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 35,
                                getTitlesWidget: (value, meta) => Text(
                                  "${value.toInt()}",
                                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                                ),
                              ),
                            ),
                          ),
                          borderData: FlBorderData(show: false),
                          minX: _chartDataPoints.isNotEmpty ? _chartDataPoints.first.x : 0,
                          maxX: _chartDataPoints.isNotEmpty ? _chartDataPoints.last.x : 0,
                          minY: 0,
                          maxY: 90,
                          lineBarsData: [
                            LineChartBarData(
                              spots: _chartDataPoints,
                              isCurved: true,
                              color: statusColor,
                              barWidth: 3,
                              isStrokeCapRound: true,
                              dotData: const FlDotData(show: false),
                              belowBarData: BarAreaData(
                                show: true,
                                color: statusColor.withValues(alpha: 0.1),
                              ),
                            ),
                          ],
                        )),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Metric cards
          Row(
            children: [
              Expanded(child: _metricCard("Sudut CVA Saat Ini", "${_currentCvaAngle.toStringAsFixed(2)}°", "Derajat", statusColor)),
              const SizedBox(width: 15),
              Expanded(child: _metricCard("Durasi FHP", _formatDuration(_currentSlumpDuration), "Menit:Detik", _isSlumping ? _accentRed : _accentGreen)),
            ],
          ),
          const SizedBox(height: 20),

          // Remote control
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("REMOTE KONTROL IOT",
                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12)),
                const SizedBox(height: 5),
                SwitchListTile(
                  title: const Text("Sistem Aktif",
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  value: _isSystemActive,
                  activeColor: _accentGreen,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => _updateRemoteControl('is_active', v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text("Alarm Buzzer",
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  value: _isBuzzerActive,
                  activeColor: Colors.orange,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => _updateRemoteControl('is_buzzer_active', v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Edukasi
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("EDUKASI FHP",
                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12)),
                const SizedBox(height: 10),
                const Text(
                  "Forward Head Posture (FHP) terjadi ketika kepala condong ke depan melewati bahu. Sudut CVA yang ideal adalah > 50°.",
                  style: TextStyle(fontSize: 13, color: Colors.black87, height: 1.5),
                ),
                const SizedBox(height: 15),
                RichText(
                  text: TextSpan(
                    style: const TextStyle(fontSize: 14, color: Colors.black87),
                    children: [
                      const TextSpan(text: "Sudut Anda saat ini: "),
                      TextSpan(
                        text: "${_currentCvaAngle.toStringAsFixed(1)}°",
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricCard(String label, String value, String unit, Color color) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.blueGrey, fontSize: 12)),
          const SizedBox(height: 10),
          Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
          Text(unit, style: const TextStyle(color: Colors.grey, fontSize: 12)),
        ],
      ),
    );
  }

  // ─── TAB 2: RIWAYAT ───────────────────────────────────────────────────────

  Widget _buildHistoryTab() {
    return Column(
      children: [
        // Period selector
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              _periodBtn('Hari', 'day'),
              const SizedBox(width: 8),
              _periodBtn('Minggu', 'week'),
              const SizedBox(width: 8),
              _periodBtn('Bulan', 'month'),
            ],
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _isLoadingHistory
              ? const Center(child: CircularProgressIndicator(color: _accentBlue))
              : _historyEntries.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history, size: 48, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          const Text(
                            'Belum ada riwayat tersimpan',
                            style: TextStyle(color: Colors.blueGrey, fontSize: 14),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Data akan muncul setelah sensor aktif',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                        ],
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          // Summary cards
                          _buildHistorySummaryCards(),
                          const SizedBox(height: 16),

                          // Chart
                          if (_historyChartSpots.isNotEmpty) ...[
                            Container(
                              height: 180,
                              padding: const EdgeInsets.all(15),
                              decoration: BoxDecoration(
                                color: _cardBg,
                                borderRadius: BorderRadius.circular(15),
                                border: Border.all(color: Colors.grey.shade200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text("GRAFIK CVA (°)",
                                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12)),
                                  const SizedBox(height: 10),
                                  Expanded(
                                    child: LineChart(LineChartData(
                                      gridData: const FlGridData(show: false),
                                      titlesData: const FlTitlesData(show: false),
                                      borderData: FlBorderData(show: false),
                                      lineBarsData: [
                                        LineChartBarData(
                                          spots: _historyChartSpots,
                                          isCurved: true,
                                          color: _accentBlue,
                                          barWidth: 2,
                                          dotData: const FlDotData(show: false),
                                          belowBarData: BarAreaData(
                                            show: true,
                                            color: _accentBlue.withValues(alpha: 0.1),
                                          ),
                                        ),
                                      ],
                                    )),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],

                          // Log list
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text("LOG RIWAYAT",
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12)),
                          ),
                          const SizedBox(height: 8),
                          ..._historyEntries.map((item) => _buildHistoryItem(item)),
                        ],
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _periodBtn(String label, String value) {
    final active = _selectedPeriod == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => _loadHistory(period: value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? _accentBlue.withValues(alpha: 0.12) : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? _accentBlue : Colors.grey.shade300),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: active ? _accentBlue : Colors.blueGrey,
              fontWeight: active ? FontWeight.bold : FontWeight.normal,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHistorySummaryCards() {
    final badCount = _historyEntries.where((e) => e['status'] == 'bad' || e['status'] == 'bungkuk').length;
    final avgCva = _historyEntries.isEmpty
        ? 0.0
        : _historyEntries.map((e) => (e['cva_angle'] as num?)?.toDouble() ?? 0.0).reduce((a, b) => a + b) /
            _historyEntries.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Card hari ini — dari timer lokal (SharedPreferences)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.orange.shade200),
          ),
          child: Row(
            children: [
              Icon(Icons.timer, color: Colors.orange.shade700, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Total Durasi FHP Hari Ini',
                      style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _formatFhpDuration(_dailyFhpSec),
                      style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange.shade700),
                    ),
                    Text(
                      _isSlumping ? '⏺ sedang bungkuk...' : 'Akumulasi sejak tengah malam',
                      style: TextStyle(
                          fontSize: 11,
                          color: _isSlumping ? _accentRed : Colors.grey),
                    ),
                  ],
                ),
              ),
              // Circular progress (target max 30 menit FHP)
              SizedBox(
                width: 48,
                height: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CircularProgressIndicator(
                      value: (_dailyFhpSec / 1800).clamp(0.0, 1.0),
                      backgroundColor: Colors.orange.shade100,
                      valueColor: AlwaysStoppedAnimation<Color>(
                          _dailyFhpSec > 1800 ? _accentRed : Colors.orange.shade700),
                      strokeWidth: 5,
                    ),
                    Center(
                      child: Text(
                        '${(_dailyFhpSec / 60).toStringAsFixed(0)}m',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Baris statistik dari SQLite
        Row(
          children: [
            Expanded(child: _summaryCard("Avg CVA", "${avgCva.toStringAsFixed(1)}°", _accentBlue)),
            const SizedBox(width: 10),
            Expanded(child: _summaryCard("FHP Events", "$badCount", _accentRed)),
          ],
        ),
      ],
    );
  }

  Widget _summaryCard(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.blueGrey), textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _buildHistoryItem(Map<String, dynamic> item) {
    final ts = DateTime.fromMillisecondsSinceEpoch(item['timestamp'] as int);
    final timeStr = '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}';
    final dateStr = '${ts.day.toString().padLeft(2, '0')}/${ts.month.toString().padLeft(2, '0')}';
    final cva = (item['cva_angle'] as num?)?.toDouble() ?? 0.0;
    final status = item['status']?.toString() ?? '-';
    final isBad = status == 'bad' || status == 'bungkuk';
    final statusColor = isBad ? _accentRed : _accentGreen;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Column(
            children: [
              Text(timeStr, style: TextStyle(color: _accentBlue, fontWeight: FontWeight.bold, fontSize: 13)),
              Text(dateStr, style: const TextStyle(color: Colors.grey, fontSize: 11)),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "CVA: ${cva.toStringAsFixed(1)}°",
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: _primaryDark),
                ),
                const SizedBox(height: 3),
                Text(
                  "Status: ${status.toUpperCase()} | FHP: ${(item['duration_fhp_min'] as num?)?.toStringAsFixed(1) ?? '0'} min",
                  style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
              ],
            ),
          ),
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
          ),
        ],
      ),
    );
  }
}