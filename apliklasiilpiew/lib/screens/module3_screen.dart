import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 📱 Module3Screen — Tekanan Duduk (Firebase Realtime Database: Monitor/)
// Firebase fields dipakai: Kiri, Kanan, Keseimbangan, Status, Status_Modul
// Durasi & Total_Duduk DIABAIKAN — dihitung lokal di sini.
// ─────────────────────────────────────────────────────────────────────────────

class Module3Screen extends StatefulWidget {
  const Module3Screen({super.key});

  @override
  State<Module3Screen> createState() => _Module3ScreenState();
}

class _Module3ScreenState extends State<Module3Screen>
    with SingleTickerProviderStateMixin {
  // ── Firebase ────────────────────────────────────────────────────────────
  final DatabaseReference _dbRef =
      FirebaseDatabase.instance.ref('Monitor');
  StreamSubscription<DatabaseEvent>? _dataSub;

  // ── Realtime State (dari Firebase) ──────────────────────────────────────
  double _kanan = 0;
  double _kiri = 0;
  String _keseimbangan = '-';
  String _status = 'IDLE';
  String _statusModul = 'OFFLINE';
  bool _isOnline = false;

  // ── Local Session Tracking ───────────────────────────────────────────────
  // Durasi dan total sesi dihitung lokal — TIDAK dari Firebase.
  bool _isSessionActive = false;  // apakah sesi duduk sedang berlangsung
  int _localDurasiSec = 0;        // detik durasi sesi ini
  int _totalSesi = 0;             // jumlah sesi duduk yang telah selesai
  Timer? _durationTimer;          // timer +1 detik setiap tick
  Timer? _inactivityTimer;        // reset jika tidak ada input N detik
  static const int _inactivitySec = 5; // detik tanpa input → sesi berakhir

  // ── Daily Accumulation (SharedPreferences) ─────────────────────────────
  // Terakumulasi sepanjang hari (reset otomatis tengah malam).
  int _dailyDurationSec = 0;  // total detik duduk hari ini
  int _dailySessions = 0;     // total sesi selesai hari ini
  String _lastResetDate = ''; // format yyyy-MM-dd, untuk deteksi hari baru

  // ── Chart ───────────────────────────────────────────────────────────────
  final List<FlSpot> _kiriSpots = [];
  final List<FlSpot> _kananSpots = [];
  int _dataCounter = 0;
  static const int _maxPoints = 20;

  // ── Tab ─────────────────────────────────────────────────────────────────
  late TabController _tabController;

  // ── Colors ──────────────────────────────────────────────────────────────
  static const Color _bgLight      = Color(0xFFF5F7FA);
  static const Color _cardBg       = Colors.white;
  static const Color _accentGreen  = Color(0xFF388E3C);
  static const Color _accentRed    = Color(0xFFD32F2F);
  static const Color _accentBlue   = Color(0xFF1565C0);
  static const Color _accentOrange = Color(0xFFE65100);
  static const Color _primaryDark  = Color(0xFF1A1F26);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadDailyData(); // load akumulasi harian dari SharedPreferences
    _listenToFirebase();
  }

  @override
  void dispose() {
    _dataSub?.cancel();
    _durationTimer?.cancel();
    _inactivityTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  // ─── Firebase Listener ──────────────────────────────────────────────────

  void _listenToFirebase() {
    _dataSub = _dbRef.onValue.listen((DatabaseEvent event) {
      if (!mounted) return;

      final raw = event.snapshot.value;
      if (raw == null || raw is! Map) {
        // Node hilang → offline, hentikan sesi jika aktif
        _endSessionIfActive();
        setState(() {
          _isOnline = false;
          _statusModul = 'OFFLINE';
          _status = 'IDLE';
        });
        return;
      }

      final data = Map<String, dynamic>.from(raw);

      // Hanya ambil field yang relevan — Durasi & Total_Duduk DIABAIKAN
      final double kiri  = (data['Kiri']  ?? 0).toDouble();
      final double kanan = (data['Kanan'] ?? 0).toDouble();
      final String keseimbangan = (data['Keseimbangan'] ?? '-').toString();
      final String status       = (data['Status'] ?? 'IDLE').toString();
      final String statusModul  = (data['Status_Modul'] ?? 'OFFLINE').toString();

      // Update chart
      _dataCounter++;
      _kiriSpots.add(FlSpot(_dataCounter.toDouble(), kiri));
      _kananSpots.add(FlSpot(_dataCounter.toDouble(), kanan));
      if (_kiriSpots.length > _maxPoints) {
        _kiriSpots.removeAt(0);
        _kananSpots.removeAt(0);
      }

      // ── Local session tracking ──────────────────────────────────────────
      final bool hasInput = (kiri > 0 || kanan > 0);
      if (hasInput) {
        _onInputReceived();
      }

      setState(() {
        _kiri        = kiri;
        _kanan       = kanan;
        _keseimbangan = keseimbangan;
        _status      = status;
        _statusModul = statusModul;
        _isOnline    = statusModul.toUpperCase() == 'ONLINE';
      });
    }, onError: (e) {
      debugPrint('[Module3] Firebase error: $e');
      if (mounted) setState(() => _isOnline = false);
    });
  }

  // ─── Local Session Logic ──────────────────────────────────────────────────

  /// Dipanggil setiap kali ada input tekanan (Kiri/Kanan > 0).
  void _onInputReceived() {
    // Mulai sesi baru jika belum aktif
    if (!_isSessionActive) {
      _isSessionActive = true;
      _localDurasiSec = 0;
      // Timer naik 1 detik setiap tick
      _durationTimer?.cancel();
      _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _localDurasiSec++);
      });
    }

    // Reset inactivity timer (perpanjang jika sudah berjalan)
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(const Duration(seconds: _inactivitySec), () {
      _endSessionIfActive();
    });
  }

  /// Akhiri sesi yang sedang berjalan dan tambah counter total sesi.
  void _endSessionIfActive() {
    if (!_isSessionActive) return;
    _durationTimer?.cancel();
    _inactivityTimer?.cancel();

    // Akumulasi ke daily
    final int finishedDurasi = _localDurasiSec;
    _dailyDurationSec += finishedDurasi;
    _dailySessions++;
    _totalSesi++;
    _saveDailyData(); // simpan ke SharedPreferences

    if (mounted) {
      setState(() {
        _isSessionActive = false;
        _localDurasiSec = 0;
      });
    } else {
      _isSessionActive = false;
      _localDurasiSec = 0;
    }
  }

  // ─── Helpers ─────────────────────────────────────────────────────────────

  /// Muat akumulasi harian dari SharedPreferences.
  /// Jika tanggal berbeda (hari baru), reset ke 0 secara otomatis.
  Future<void> _loadDailyData() async {
    final prefs = await SharedPreferences.getInstance();
    final todayStr = _todayString();
    final savedDate = prefs.getString('m3_date') ?? '';

    if (savedDate != todayStr) {
      // Hari baru → reset
      await prefs.setString('m3_date', todayStr);
      await prefs.setInt('m3_daily_sec', 0);
      await prefs.setInt('m3_daily_sessions', 0);
      if (mounted) {
        setState(() {
          _dailyDurationSec = 0;
          _dailySessions = 0;
          _lastResetDate = todayStr;
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _dailyDurationSec = prefs.getInt('m3_daily_sec') ?? 0;
          _dailySessions    = prefs.getInt('m3_daily_sessions') ?? 0;
          _lastResetDate    = savedDate;
        });
      }
    }
  }

  /// Simpan akumulasi harian ke SharedPreferences.
  Future<void> _saveDailyData() async {
    final prefs = await SharedPreferences.getInstance();
    // Auto-reset jika hari sudah berganti saat app masih berjalan
    final todayStr = _todayString();
    if (_lastResetDate.isNotEmpty && _lastResetDate != todayStr) {
      _dailyDurationSec = 0;
      _dailySessions    = 0;
      _lastResetDate    = todayStr;
    }
    await prefs.setString('m3_date', todayStr);
    await prefs.setInt('m3_daily_sec', _dailyDurationSec);
    await prefs.setInt('m3_daily_sessions', _dailySessions);
  }

  /// Tanggal hari ini dalam format yyyy-MM-dd.
  String _todayString() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Color get _statusColor {
    if (!_isOnline) return Colors.grey;
    final s = _status.toUpperCase();
    if (s == 'IDLE')    return Colors.blueGrey;
    if (s == 'DUDUK')   return _accentGreen;
    if (s == 'BERDIRI') return _accentOrange;
    return Colors.blueGrey;
  }

  Color get _keseimbanganColor {
    final k = _keseimbangan.toLowerCase();
    if (k == 'seimbang')        return _accentGreen;
    if (k == 'tidak seimbang')  return _accentRed;
    return Colors.blueGrey;
  }

  /// Format detik ke jam:mm:ss (untuk daily yang bisa > 1 jam)
  String _formatSec(int totalSec) {
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// Format durasi sesi saat ini (mm:ss)
  String get _durasiFormatted => _formatSec(_localDurasiSec);

  /// Format akumulasi harian (hh:mm:ss jika > 1 jam)
  String get _dailyDurasiFormatted => _formatSec(_dailyDurationSec);

  double get _totalPct => _kiri + _kanan;

  double get _kiriPct =>
      _totalPct > 0 ? (_kiri / _totalPct * 100) : 0;

  double get _kananPct =>
      _totalPct > 0 ? (_kanan / _totalPct * 100) : 0;

  // ─── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgLight,
      appBar: AppBar(
        backgroundColor: _cardBg,
        elevation: 0,
        title: const Text(
          'Tekanan Duduk',
          style: TextStyle(
              color: _primaryDark,
              fontWeight: FontWeight.bold,
              fontSize: 18),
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
            Tab(text: 'Info Sesi'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildMonitorTab(),
          _buildSessionTab(),
        ],
      ),
    );
  }

  // ─── TAB 1: MONITOR ──────────────────────────────────────────────────────

  Widget _buildMonitorTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Status Header ──────────────────────────────────────────
          _buildStatusHeader(),
          const SizedBox(height: 20),

          // ── Distribusi Tekanan ─────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('DISTRIBUSI TEKANAN'),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _pressureGauge('KIRI', _kiriPct, _accentBlue),
                    Container(
                      width: 1,
                      height: 80,
                      color: Colors.grey.shade200,
                    ),
                    _pressureGauge('KANAN', _kananPct, _accentOrange),
                  ],
                ),
                const SizedBox(height: 20),
                // Progress bars
                _labeledBar('Kiri', _kiriPct / 100, _accentBlue),
                const SizedBox(height: 10),
                _labeledBar('Kanan', _kananPct / 100, _accentOrange),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Chart Realtime ─────────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('GRAFIK TEKANAN REALTIME'),
                const SizedBox(height: 16),
                SizedBox(
                  height: 180,
                  child: _kiriSpots.isEmpty
                      ? const Center(
                          child: Text('Menunggu data...',
                              style: TextStyle(color: Colors.grey)))
                      : LineChart(_buildLineChartData()),
                ),
                const SizedBox(height: 12),
                // Legend
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _legendDot(_accentBlue, 'Kiri'),
                    const SizedBox(width: 24),
                    _legendDot(_accentOrange, 'Kanan'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Keseimbangan ───────────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('STATUS KESEIMBANGAN'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _keseimbanganColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _keseimbangan.toLowerCase() == 'seimbang'
                            ? Icons.balance
                            : Icons.warning_amber_rounded,
                        color: _keseimbanganColor,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _keseimbangan,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: _keseimbanganColor,
                          ),
                        ),
                        Text(
                          'Selisih: ${(_kiriPct - _kananPct).abs().toStringAsFixed(1)}%',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── TAB 2: INFO SESI ─────────────────────────────────────────────────────

  Widget _buildSessionTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Ringkasan Hari Ini ────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('HARI INI (AKUMULASI 24 JAM)'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _metricCard(
                        icon: Icons.today_outlined,
                        label: 'Total Durasi',
                        value: _dailyDurasiFormatted,
                        unit: _dailyDurationSec >= 3600 ? 'hh:mm:ss' : 'mm:ss',
                        color: const Color(0xFF6A1B9A),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _metricCard(
                        icon: Icons.repeat_outlined,
                        label: 'Total Sesi',
                        value: '$_dailySessions',
                        unit: 'sesi hari ini',
                        color: const Color(0xFF00695C),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Progress bar durasi (target 8 jam = 28800 detik)
                _buildDailyProgressBar(),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── SESI BERJALAN ──────────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('SESI BERJALAN'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _metricCard(
                        icon: _isSessionActive
                            ? Icons.timer
                            : Icons.timer_outlined,
                        label: _isSessionActive
                            ? 'Durasi Sesi Ini'
                            : 'Menunggu Sesi',
                        value: _isSessionActive
                            ? _durasiFormatted
                            : '--:--',
                        unit: _isSessionActive ? 'mm:ss (berjalan)' : 'tidak ada aktivitas',
                        color: _isSessionActive ? _accentGreen : Colors.blueGrey,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _metricCard(
                        icon: Icons.event_seat_outlined,
                        label: 'Sesi Selesai',
                        value: '$_totalSesi',
                        unit: 'kali',
                        color: _accentBlue,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Detail Sensor ──────────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('DETAIL SENSOR'),
                const SizedBox(height: 16),
                _infoRow('Status Aktivitas', _status, _statusColor),
                const Divider(height: 24),
                _infoRow('Sesi Aktif', _isSessionActive ? 'Ya' : 'Tidak',
                    _isSessionActive ? _accentGreen : Colors.blueGrey),
                const Divider(height: 24),
                _infoRow('Sesi Selesai', '$_totalSesi kali', _accentBlue),
                const Divider(height: 24),
                _infoRow('Status Modul', _statusModul,
                    _isOnline ? _accentGreen : Colors.red),
                const Divider(height: 24),
                _infoRow('Nilai Kiri (raw)', _kiri.toStringAsFixed(0),
                    _accentBlue),
                const Divider(height: 24),
                _infoRow('Nilai Kanan (raw)', _kanan.toStringAsFixed(0),
                    _accentOrange),
                const Divider(height: 24),
                _infoRow('Keseimbangan', _keseimbangan, _keseimbanganColor),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Tips ───────────────────────────────────────────────────
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionLabel('TIPS ERGONOMI DUDUK'),
                const SizedBox(height: 12),
                const Text(
                  'Distribusi tekanan yang ideal adalah 50% kiri dan 50% kanan. '
                  'Duduk miring secara konsisten dapat menyebabkan nyeri punggung '
                  'dan ketidakseimbangan otot jangka panjang.',
                  style: TextStyle(
                      fontSize: 13, color: Colors.black87, height: 1.6),
                ),
                const SizedBox(height: 14),
                const Text(
                  '• Posisikan pinggul sejajar\n'
                  '• Kedua kaki menapak rata di lantai\n'
                  '• Hindari menyilangkan kaki terlalu lama',
                  style: TextStyle(
                      fontSize: 13, color: Colors.black87, height: 1.7),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Helper Widgets ───────────────────────────────────────────────────────

  /// Progress bar: durasi duduk hari ini vs target 8 jam (28800 detik).
  Widget _buildDailyProgressBar() {
    const int targetSec = 28800; // 8 jam
    final double progress = (_dailyDurationSec / targetSec).clamp(0.0, 1.0);
    final int pct = (progress * 100).round();
    const Color purple = Color(0xFF6A1B9A);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Target Duduk Harian',
              style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
            ),
            Text(
              '$pct% dari 8 jam',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: pct >= 100 ? _accentGreen : purple),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            backgroundColor: Colors.grey.shade200,
            valueColor: AlwaysStoppedAnimation<Color>(
                pct >= 100 ? _accentGreen : purple),
            minHeight: 10,
          ),
        ),
      ],
    );
  }

  Widget _buildStatusHeader() {
    return Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: _isOnline ? _accentGreen : Colors.red,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: (_isOnline ? _accentGreen : Colors.red)
                    .withValues(alpha: 0.4),
                blurRadius: 6,
              )
            ],
          ),
        ),
        const SizedBox(width: 8),
        const Text(
          'Pressure Distribution Monitor',
          style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: Colors.blueGrey),
        ),
        const Spacer(),
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: (_isOnline ? _accentGreen : Colors.grey)
                .withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: (_isOnline ? _accentGreen : Colors.grey)
                  .withValues(alpha: 0.3),
            ),
          ),
          child: Text(
            _statusModul.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: _isOnline ? _accentGreen : Colors.grey,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          )
        ],
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String label) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: _accentBlue,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Colors.blueGrey,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }

  Widget _pressureGauge(String label, double pct, Color color) {
    return Column(
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.blueGrey)),
        const SizedBox(height: 8),
        Text(
          '${pct.toStringAsFixed(1)}%',
          style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: color),
        ),
      ],
    );
  }

  Widget _labeledBar(String label, double value, Color color) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(label,
              style:
                  const TextStyle(fontSize: 12, color: Colors.blueGrey)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              backgroundColor: Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 10,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${(value * 100).toStringAsFixed(0)}%',
          style:
              TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
        ),
      ],
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration:
              BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label,
            style:
                const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      ],
    );
  }

  Widget _metricCard({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: color)),
          Text(unit,
              style:
                  const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          const SizedBox(height: 4),
          Text(label,
              style:
                  const TextStyle(fontSize: 12, color: Colors.blueGrey)),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, Color valueColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style:
                const TextStyle(fontSize: 13, color: Colors.blueGrey)),
        Text(
          value,
          style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: valueColor),
        ),
      ],
    );
  }

  LineChartData _buildLineChartData() {
    final allY = [..._kiriSpots.map((e) => e.y), ..._kananSpots.map((e) => e.y)];
    final minY = allY.isNotEmpty
        ? (allY.reduce((a, b) => a < b ? a : b) - 5).clamp(0.0, double.infinity)
        : 0.0;
    final maxY = allY.isNotEmpty
        ? allY.reduce((a, b) => a > b ? a : b) + 5
        : 100.0;

    return LineChartData(
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        horizontalInterval: 20,
        getDrawingHorizontalLine: (v) => FlLine(
          color: Colors.grey.shade200,
          strokeWidth: 1,
        ),
      ),
      titlesData: FlTitlesData(
        show: true,
        rightTitles:
            const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        topTitles:
            const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        bottomTitles:
            const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 32,
            getTitlesWidget: (v, _) => Text(
              v.toInt().toString(),
              style: const TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ),
        ),
      ),
      borderData: FlBorderData(show: false),
      minX: _kiriSpots.isNotEmpty ? _kiriSpots.first.x : 0,
      maxX: _kiriSpots.isNotEmpty ? _kiriSpots.last.x : 1,
      minY: minY,
      maxY: maxY,
      lineBarsData: [
        LineChartBarData(
          spots: _kiriSpots,
          isCurved: true,
          color: _accentBlue,
          barWidth: 2.5,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            color: _accentBlue.withValues(alpha: 0.08),
          ),
        ),
        LineChartBarData(
          spots: _kananSpots,
          isCurved: true,
          color: _accentOrange,
          barWidth: 2.5,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            color: _accentOrange.withValues(alpha: 0.08),
          ),
        ),
      ],
    );
  }
}
