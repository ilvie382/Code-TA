import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme.dart';
import '../providers/app_provider.dart';
import '../widgets/common_widgets.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
// ── Impor file modul terpisah ──────────────────────────────────────────────
import 'module1_screen.dart'; // Module1Screen, Module1RealtimeChart, BluetoothConnectionScreen, HelpScreen
import 'module2_screen.dart'; // Module2Screen (FHP — Firebase Realtime DB)
import 'module3_screen.dart'; // Module3Screen

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _ctrl.forward();

    Future.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      if (FirebaseAuth.instance.currentUser != null) {
        Navigator.pushReplacementNamed(context, '/home');
      } else {
        Navigator.pushReplacementNamed(context, '/auth_entry');
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: FadeTransition(
          opacity: _fade,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Image.asset(
                  'assets/images/logo.png',
                  width: 72,
                  height: 72,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    // Fallback jika file logo belum terbaca/termuat
                    return Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                      ),
                      child: const Icon(Icons.sensors,
                          color: AppColors.accent, size: 36),
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),
              Text('ErgoSense', style: AppTextStyle.display),
              const SizedBox(height: 8),
              Text('Ergonomic Monitoring System',
                  style: AppTextStyle.bodySmall
                      .copyWith(color: AppColors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class AuthEntryScreen extends StatelessWidget {
  const AuthEntryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Image.asset(
                  'assets/images/logo.png',
                  height: 80,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    // Fallback jika file logo belum terbaca/termuat
                    return Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                      ),
                      child: const Icon(Icons.sensors,
                          color: AppColors.accent, size: 36),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
              Text('ErgoSense',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.display.copyWith(fontSize: 36)),
              const SizedBox(height: 8),
              Text('Pilih aksi Anda',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.bodySmall
                      .copyWith(color: AppColors.textMuted)),
              const SizedBox(height: 48),
              ElevatedButton(
                onPressed: () => Navigator.pushNamed(context, '/register'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.bgElevated,
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
                child: Text('Daftar Akun Baru',
                    style: AppTextStyle.body
                        .copyWith(fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => Navigator.pushNamed(context, '/login'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  side: BorderSide(color: AppColors.accent, width: 2),
                ),
                child: Text('Sudah Punya Akun? Masuk',
                    style: AppTextStyle.body.copyWith(
                        color: AppColors.accent, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md, AppSpacing.lg, AppSpacing.md, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Halo, ${p.userName}',
                              style: AppTextStyle.heading),
                          const SizedBox(height: 4),
                          Text('Sudahkah Anda Duduk Dengan Posisi Benar?',
                              style: AppTextStyle.bodySmall),
                        ],
                      ),
                    ),
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.bgElevated,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: const Icon(Icons.person_outline,
                          color: AppColors.textSecondary, size: 22),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md, AppSpacing.lg, AppSpacing.md, 0),
                child: _ActivitySummary(p: p),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md, AppSpacing.lg, AppSpacing.md, 0),
                child: SectionHeader(label: 'STATUS MODUL'),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.all(AppSpacing.md),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // Module 1: Postur & Otot
                  ModuleCard(
                    title: 'Modul 1: Postur & Otot',
                    status: p.module1WorstStatus,
                    details: [
                      MetricTile(
                        label: 'Kemiringan',
                        value: (p.module1.posture.direction.toLowerCase() == 'upright' ||
                                p.module1.posture.direction.toLowerCase() == 'baik')
                            ? 'Tegak'
                            : '${p.module1.posture.direction} ${p.module1.posture.angle.toStringAsFixed(2)}°',
                        valueColor: statusColor(p.module1.posture.effectiveStatus),
                      ),
                      MetricTile(
                        label: 'Aktivitas Otot',
                        value: '${p.module1.muscle.activityLevel.toStringAsFixed(0)}%',
                        valueColor: p.module1.muscle.activityLevel > 65 ? AppColors.statusBad : p.module1.muscle.activityLevel > 35 ? AppColors.statusWarn : AppColors.statusGood,
                      ),
                      MetricTile(
                        label: 'Kelelahan Otot',
                        value: '${p.module1.muscle.fatigueLevel.toStringAsFixed(0)}%',
                        valueColor: p.module1.muscle.fatigueLevel > 50 ? AppColors.statusBad : p.module1.muscle.fatigueLevel > 25 ? AppColors.statusWarn : AppColors.statusGood,
                      ),
                    ],
                    onDetails: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const Module1Screen())),
                  ),
                  const SizedBox(height: 12),

                  // Module 2: FHP
                  ModuleCard(
                    title: 'Modul 2: Forward Head Posture',
                    status: p.fhp.status,
                    details: [
                      MetricTile(
                        label: 'Sudut CVA',
                        value: '${p.fhp.cvaAngle.toStringAsFixed(2)}°',
                        valueColor: statusColor(p.fhp.status),
                      ),
                      MetricTile(
                        label: 'Durasi FHP Sesi Ini',
                        value: p.fhp.durationFhpMin.toStringAsFixed(0),
                        unit: 'menit',
                      ),
                    ],
                    onDetails: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const Module2Screen())),
                  ),
                  const SizedBox(height: 12),

                  // Module 3: Pressure
                  ModuleCard(
                    title: 'Modul 3: Tekanan Duduk',
                    status: p.pressure.status,
                    details: [
                      MetricTile(
                        label: 'Postur Tekanan',
                        value: p.pressure.status == 'ideal' ? 'Seimbang' : 'Tidak Seimbang',
                        valueColor: statusColor(p.pressure.status),
                        trailing: Row(
                          children: [
                            Text('Kiri: ', style: AppTextStyle.bodySmall),
                            Text('${p.pressure.leftPct.toStringAsFixed(0)}%',
                                style: AppTextStyle.mono),
                            const SizedBox(width: 8),
                            Text('Kanan: ', style: AppTextStyle.bodySmall),
                            Text('${p.pressure.rightPct.toStringAsFixed(0)}%',
                                style: AppTextStyle.mono),
                          ],
                        ),
                      ),
                      MetricTile(
                        label: 'Durasi Duduk',
                        value: '${p.pressure.durationMinutes}',
                        unit: 'menit',
                      ),
                    ],
                    onDetails: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const Module3Screen())),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Fixed header (never scrolls away) ───────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    Text('Riwayat', style: AppTextStyle.display),
                    const SizedBox(height: 16),
                    const SectionHeader(label: 'PILIH PERIODE'),
                    const SizedBox(height: 10),
                    _PeriodSelector(
                      current: p.historyPeriod,
                      onSelect: (period) => p.loadHistory(period: period),
                    ),
                    const SizedBox(height: 12),
                    TabBar(
                      controller: _tabController,
                      labelColor: AppColors.accent,
                      unselectedLabelColor: AppColors.textSecondary,
                      indicatorColor: AppColors.accent,
                      tabs: const [
                        Tab(text: 'Ringkas'),
                        Tab(text: 'Modul 1'),
                        Tab(text: 'Modul 2'),
                        Tab(text: 'Modul 3'),
                      ],
                    ),
                  ],
                ),
              ),
              // ── Tab content (each tab is its own ListView) ───────────────
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  // Disable swipe to avoid conflict with vertical scroll
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    // ── Tab 0: Ringkas ─────────────────────────────────────
                    p.historyLoading
                        ? const Center(
                            child: CircularProgressIndicator(
                                color: AppColors.accent))
                        : ListView(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            children: [
                              ErgoCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SectionHeader(
                                        label: 'GRAFIK RINGKAS'),
                                    const SizedBox(height: 12),
                                    SizedBox(
                                        height: 120,
                                        child: _HistoryChart(
                                            entries: p.historyEntries)),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              ErgoCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SectionHeader(label: 'RINGKASAN'),
                                    const SizedBox(height: 12),
                                    MetricTile(
                                      label: 'Postur buruk',
                                      value:
                                          '${p.historySummary.badPostureMinutes}',
                                      unit: 'menit',
                                    ),
                                    const SizedBox(height: 8),
                                    MetricTile(
                                      label: 'Kelelahan otot',
                                      value:
                                          '${p.historySummary.fatigueEvents}',
                                      unit: 'event',
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                    // ── Tab 1: Modul 1 ─────────────────────────────────────
                    ListView(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      children: [
                        ErgoCard(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SectionHeader(label: 'Export'),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () async {
                                          final svc = p.historyExportService;
                                          final file =
                                              await svc.exportModule1HistoryCsv(
                                            uid: p.uid,
                                            period: p.historyPeriod,
                                            fileName:
                                                'module1_history_${p.historyPeriod}.csv',
                                          );
                                          if (!context.mounted) return;
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(
                                                  content: Text(
                                                      'CSV tersimpan: ${file.path}')));
                                        },
                                        icon: const Icon(Icons.download),
                                        label: const Text('Export CSV'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () async {
                                          final svc = p.historyExportService;
                                          final file =
                                              await svc.exportModule1HistoryPdf(
                                            uid: p.uid,
                                            period: p.historyPeriod,
                                            fileName:
                                                'module1_history_${p.historyPeriod}.pdf',
                                          );
                                          if (!context.mounted) return;
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(
                                                  content: Text(
                                                      'PDF tersimpan: ${file.path}')));
                                        },
                                        icon:
                                            const Icon(Icons.picture_as_pdf),
                                        label: const Text('Export PDF'),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.accent,
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size.fromHeight(40),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () async {
                                    try {
                                      final path = await p.copyDatabaseToDownloads();
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text(
                                                  'Database SQLite disalin ke: $path')));
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text(
                                                  'Gagal menyalin database: $e')));
                                    }
                                  },
                                  icon: const Icon(Icons.storage),
                                  label: const Text('Export SQLite Database File (.db)'),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (p.module1ChartData.isNotEmpty)
                          ErgoCard(
                            child: Column(
                              children: [
                                const SectionHeader(label: 'Realtime'),
                                const SizedBox(height: 12),
                                SizedBox(
                                  height: 140,
                                  child: Module1RealtimeChart(
                                      data: p.module1ChartData),
                                ),
                              ],
                            ),
                          ),
                        ErgoCard(
                          child: Column(
                            children: [
                              const SectionHeader(label: 'History'),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 120,
                                child:
                                    _HistoryChart(entries: p.historyEntries),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SectionHeader(label: 'LOG RIWAYAT'),
                        const SizedBox(height: 8),
                        _HistoryList(
                            entries: p.historyEntries, moduleFilter: 1),
                      ],
                    ),
                    // ── Tab 2: Modul 2 ─────────────────────────────────────
                    ListView(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      children: [
                        ErgoCard(
                          child: Column(
                            children: [
                              const SectionHeader(label: 'STATISTIK FHP'),
                              const SizedBox(height: 12),
                              MetricTile(
                                label: 'Rata-rata CVA',
                                value:
                                    '${p.historySummary.avgCva.toStringAsFixed(1)}°',
                              ),
                              const SizedBox(height: 8),
                              MetricTile(
                                label: 'Total Durasi FHP',
                                value: '${p.historySummary.totalFhpMinutes}',
                                unit: 'menit',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SectionHeader(label: 'LOG RIWAYAT'),
                        const SizedBox(height: 8),
                        _HistoryList(
                            entries: p.historyEntries, moduleFilter: 2),
                      ],
                    ),
                    // ── Tab 3: Modul 3 ─────────────────────────────────────
                    ListView(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      children: [
                        ErgoCard(
                          child: Column(
                            children: [
                              const SectionHeader(
                                  label: 'STATISTIK TEKANAN'),
                              const SizedBox(height: 12),
                              MetricTile(
                                label: 'Total Waktu Duduk',
                                value:
                                    '${p.historySummary.totalSittingMinutes}',
                                unit: 'menit',
                              ),
                              const SizedBox(height: 8),
                              MetricTile(
                                label: 'Event Imbalance',
                                value: '${p.historySummary.imbalanceEvents}',
                                unit: 'kali',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SectionHeader(label: 'LOG RIWAYAT'),
                        const SizedBox(height: 8),
                        _HistoryList(
                            entries: p.historyEntries, moduleFilter: 3),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NotificationScreen extends StatelessWidget {
  const NotificationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Text('Notifikasi', style: AppTextStyle.display),
              const SizedBox(height: 20),
              Expanded(
                child: p.notifications.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.notifications_none,
                                size: 48, color: AppColors.textMuted),
                            const SizedBox(height: 12),
                            Text('Tidak ada notifikasi',
                                style: AppTextStyle.bodySmall),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: p.notifications.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (_, i) {
                          final n = p.notifications[i];
                          return NotificationTile(
                            notification: n,
                            onTap: () => p.markNotificationRead(n.id),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _descController = TextEditingController();
  XFile? _photoFile;
  bool _isUpdating = false;
  final _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppProvider>().loadProfile();
      _descController.text = context.read<AppProvider>().desc;
    });
  }

  @override
  void dispose() {
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        imageQuality: 85,
      );
      if (picked != null) {
        setState(() => _photoFile = XFile(picked.path));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih foto: $e')),
      );
    }
  }

  Future<void> _updateProfile() async {
    setState(() => _isUpdating = true);
    try {
      await context.read<AppProvider>().updateProfile(
            photo: _photoFile,
            newDesc: _descController.text.trim().isEmpty
                ? null
                : _descController.text.trim(),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profil berhasil diperbarui!')),
        );
        setState(() => _photoFile = null);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final user = provider.user;
    final photoUrl = provider.photoUrl;
    final photoBytes = provider.photoBytes;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Text('Profil', style: AppTextStyle.display),
              const SizedBox(height: 24),

              // Avatar & Photo Picker
              Center(
                child: GestureDetector(
                  onTap: _pickPhoto,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      CircleAvatar(
                        radius: 52,
                        backgroundColor: AppColors.bgElevated,
                        backgroundImage: _photoFile == null
                            ? (photoBytes != null
                                ? MemoryImage(photoBytes)
                                : (photoUrl != null && !photoUrl.startsWith('local://')
                                    ? NetworkImage(photoUrl) as ImageProvider
                                    : null))
                            : null,
                        child: _photoFile != null
                            ? ClipOval(
                                child: Image.file(File(_photoFile!.path),
                                    fit: BoxFit.cover, width: 104, height: 104))
                            : (_photoFile == null && photoBytes == null && (photoUrl == null || photoUrl.startsWith('local://'))
                                ? const Icon(Icons.person,
                                    size: 52, color: AppColors.textSecondary)
                                : null),
                      ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: AppColors.accent,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Color(0x8010B981),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.camera_alt,
                              color: Colors.white, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 32),

              // User Info
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                            child: Text(
                          user?.displayName ?? 'Pengguna',
                          style: AppTextStyle.heading.copyWith(fontSize: 18),
                        )),
                        const Icon(Icons.verified, color: AppColors.accent, size: 18),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(user?.email ?? '',
                        style: AppTextStyle.bodySmall.copyWith(
                          color: AppColors.textSecondary,
                        )),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Description Editor
              ErgoCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Deskripsi Profil',
                        style: AppTextStyle.label.copyWith(fontSize: 12)),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descController,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: 'Ceritakan tentang diri Anda...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide:
                              const BorderSide(color: AppColors.accent, width: 2),
                        ),
                      ),
                      style: AppTextStyle.body.copyWith(fontSize: 15),
                    ),
                  ],
                ),
              ),
              const Spacer(),

              // Save Button
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: ElevatedButton(
                    onPressed: _isUpdating ? null : _updateProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      elevation: 0,
                    ),
                    child: _isUpdating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.save, size: 20),
                              const SizedBox(width: 8),
                              Text('Simpan Perubahan',
                                  style: AppTextStyle.body.copyWith(
                                    fontWeight: FontWeight.w600,
                                  )),
                            ],
                          ),
                  ),
                ),
              ),

              // Logout (bottom)
              ErgoCard(
                onTap: () async {
                  await context.read<AppProvider>().logout();
                  if (context.mounted) {
                    Navigator.pushReplacementNamed(context, '/auth_entry');
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Row(
                    children: [
                      const Icon(Icons.logout, size: 18, color: AppColors.accent),
                      const SizedBox(width: 12),
                      Text('Keluar',
                          style: AppTextStyle.body.copyWith(
                            color: AppColors.accent,
                          )),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivitySummary extends StatelessWidget {
  final AppProvider p;
  const _ActivitySummary({required this.p});

  @override
  Widget build(BuildContext context) {
    return ErgoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('RINGKASAN AKTIVITAS HARI INI', style: AppTextStyle.label),
          const SizedBox(height: 12),
          _SummaryRow(
            label: 'Kelelahan Otot Live',
            value: p.liveMuscleLoad,
            color: statusColor(p.module1.muscle.status),
          ),
          const SizedBox(height: 8),
          _SummaryRow(
            label: 'FHP Risiko Live',
            value: p.liveFhpRisk,
            color: statusColor(p.fhp.status),
          ),
          const SizedBox(height: 8),
          _SummaryRow(
            label: 'Imbalance Tekanan Live',
            value: p.livePressureImbalance,
            color: statusColor(p.pressure.status),
          ),
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final double value;
  final Color color;
  const _SummaryRow(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyle.bodySmall),
        const SizedBox(height: 4),
        ErgoProgressBar(value: value.clamp(0, 1), color: color, height: 7),
      ],
    );
  }
}

class _PeriodSelector extends StatelessWidget {
  final String current;
  final ValueChanged<String> onSelect;

  const _PeriodSelector({required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final opts = [['Hari', 'day'], ['Minggu', 'week'], ['Bulan', 'month']];
    return Row(
      children: opts.map((o) {
        final active = current == o[1];
        return Expanded(
          child: GestureDetector(
            onTap: () => onSelect(o[1]),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: active
                    ? AppColors.accent.withValues(alpha: 0.15)
                    : AppColors.bgCard,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(
                  color: active ? AppColors.accent : AppColors.border,
                ),
              ),
              child: Text(
                o[0],
                textAlign: TextAlign.center,
                style: AppTextStyle.body.copyWith(
                  color: active ? AppColors.accent : AppColors.textSecondary,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _HistoryChart extends StatelessWidget {
  final List<Map<String, dynamic>> entries;
  const _HistoryChart({required this.entries});

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Center(
          child: Text('Belum ada data', style: AppTextStyle.bodySmall));
    }

    final spots = entries.asMap().entries.map((e) {
      final entry = e.value;
      double val = 0;
      // module1: prefer mvc_pct, fallback to activation_level
      if (entry.containsKey('muscle_mvc_pct') && entry['muscle_mvc_pct'] != null) {
        val = (entry['muscle_mvc_pct'] as num).toDouble();
      } else if (entry.containsKey('muscle_rms_ratio') && entry['muscle_rms_ratio'] != null) {
        val = (entry['muscle_rms_ratio'] as num).toDouble();
      } else if (entry.containsKey('muscle_activation_level') && entry['muscle_activation_level'] != null) {
        val = (entry['muscle_activation_level'] as num).toDouble();
      } else if (entry.containsKey('cva_angle')) {
        val = (entry['cva_angle'] as num? ?? 0).toDouble();
      } else if (entry.containsKey('left_pct')) {
        val = (entry['left_pct'] as num? ?? 0).toDouble();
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

class _HistoryList extends StatelessWidget {
  final List<Map<String, dynamic>> entries;
  final int moduleFilter; // 1, 2, or 3

  const _HistoryList({required this.entries, required this.moduleFilter});

  @override
  Widget build(BuildContext context) {
    final filtered = entries.where((e) {
      if (moduleFilter == 1) return e.containsKey('posture_status');
      if (moduleFilter == 2) return e.containsKey('cva_angle');
      if (moduleFilter == 3) return e.containsKey('pressure_status');
      return false;
    }).toList();

    if (filtered.isEmpty) {
      return Center(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Text('Tidak ada log riwayat', style: AppTextStyle.bodySmall),
          ));
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: filtered.length,
      itemBuilder: (context, i) {
        final item = filtered[i];
        final dt = DateTime.fromMillisecondsSinceEpoch(item['timestamp'] as int);
        final timeStr =
            '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';

        if (moduleFilter == 1) {
          return _Module1HistoryCard(item: item, timeStr: timeStr);
        }

        String title = '';
        String subtitle = '';

        if (moduleFilter == 2) {
          title = 'CVA Angle: ${(item['cva_angle'] as num? ?? 0).toStringAsFixed(1)}°';
          subtitle = 'Status: ${item['status']} | Durasi FHP: ${item['duration_fhp_min']} min';
        } else if (moduleFilter == 3) {
          title = 'Tekanan: ${item['pressure_status']}';
          subtitle =
              'Kiri: ${(item['left_pct'] as num? ?? 0).toStringAsFixed(1)}% | '
              'Kanan: ${(item['right_pct'] as num? ?? 0).toStringAsFixed(1)}%';
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.bgElevated,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Text(timeStr,
                  style: AppTextStyle.label.copyWith(color: AppColors.accent)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: AppTextStyle.body
                            .copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: AppTextStyle.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Card khusus Modul 1 — menampilkan data postur & EMG lengkap
class _Module1HistoryCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final String timeStr;
  const _Module1HistoryCard({required this.item, required this.timeStr});

  String _s(dynamic v, [int d = 1]) {
    if (v == null) return '-';
    if (v is num) return v.toStringAsFixed(d);
    return v.toString();
  }

  Color _statusColor(String? s) {
    switch (s) {
      case 'fatigued':
      case 'bad':
        return AppColors.statusBad;
      case 'warning':
        return AppColors.statusWarn;
      case 'ideal':
      case 'fresh':
        return AppColors.statusGood;
      default:
        return AppColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final postureStatus = item['posture_status']?.toString() ?? '-';
    final muscleStatus = item['muscle_status']?.toString() ?? '-';
    final mvcPct = item['muscle_mvc_pct'] ?? item['muscle_rms_ratio'];
    final fatigue = item['muscle_fatigue_level'] ?? item['muscle_fatigue_debt'];
    final zScore = item['muscle_zscore'];
    final rmsVoltage = item['muscle_rms_voltage'];
    final mnf = item['mnf'];
    final mdf = item['mdf'];
    final activation = item['muscle_activation_level'];
    final compensation = item['muscle_compensation']?.toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.bgElevated,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header row ──────────────────────────────────────────
          Row(
            children: [
              Text(timeStr,
                  style: AppTextStyle.label
                      .copyWith(color: AppColors.accent, fontSize: 11)),
              const SizedBox(width: 10),
              // Posture badge
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: _statusColor(postureStatus).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Postur: ${item['posture_direction'] ?? '-'} ($postureStatus)',
                  style: AppTextStyle.bodySmall.copyWith(
                    color: _statusColor(postureStatus),
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              // Muscle badge
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: _statusColor(muscleStatus).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Otot: $muscleStatus',
                  style: AppTextStyle.bodySmall.copyWith(
                    color: _statusColor(muscleStatus),
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // ── EMG metrics grid ────────────────────────────────────
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _metricChip('Aktivasi', '${_s(activation)}%'),
              _metricChip('Kelelahan', '${_s(fatigue)}%'),
              _metricChip('MVC', '${_s(mvcPct)}%'),
              _metricChip('Z-Score', _s(zScore, 2)),
              _metricChip('RMS', _s(rmsVoltage, 2)),
              _metricChip('MNF', '${_s(mnf)} Hz'),
              _metricChip('MDF', '${_s(mdf)} Hz'),
              _metricChip('Sudut', '${_s(item['posture_angle'])}°'),
            ],
          ),
          if (compensation != null && compensation.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              compensation,
              style: AppTextStyle.bodySmall
                  .copyWith(color: AppColors.textMuted, fontSize: 10),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricChip(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: AppTextStyle.bodySmall
                .copyWith(color: AppColors.textMuted, fontSize: 9)),
        Text(value,
            style: AppTextStyle.mono.copyWith(
                fontSize: 11, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
