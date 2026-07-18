import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

// ─── COLOUR PALETTE ──────────────────────────────────────────────────────────
class AppColors {
  // Backgrounds
  static const bg         = Color(0xFFF8FAFC);   // Light blue-gray
  static const bgCard     = Color(0xFFFFFFFF);   // White
  static const bgElevated = Color(0xFFF1F5F9);   // Light slate
  static const bgInput    = Color(0xFFF8FAFC);

  // Accent
  static const accent     = Color(0xFF10B981);   // Emerald green
  static const accentGlow = Color(0x3310B981);
  static const accentDim  = Color(0xFF059669);

  // Status
  static const statusGood    = Color(0xFF10B981);  // Green
  static const statusIdeal   = Color(0xFF10B981);  // Green
  static const statusWarn    = Color(0xFFF59E0B);  // Amber
  static const statusBad     = Color(0xFFEF4444);  // Red
  static const statusNormal  = Color(0xFF10B981);
  static const statusFatigue = Color(0xFFEF4444);

  // Text
  static const textPrimary   = Color(0xFF0F172A);
  static const textSecondary = Color(0xFF475569);
  static const textMuted     = Color(0xFF64748B);

  // Border
  static const border        = Color(0xFFE2E8F0);
  static const borderActive  = Color(0xFF10B981);

  // Chart
  static const chartLine     = Color(0xFF10B981);
  static const chartFill     = Color(0x1A10B981);
}

// ─── TYPOGRAPHY ──────────────────────────────────────────────────────────────
class AppTextStyle {
static TextStyle display = GoogleFonts.poppins(
    fontSize: 28, fontWeight: FontWeight.w800,
    color: AppColors.textPrimary, letterSpacing: -0.5,
  );

  static TextStyle heading = GoogleFonts.poppins(
    fontSize: 20, fontWeight: FontWeight.w700,
    color: AppColors.textPrimary, letterSpacing: -0.3,
  );

  static TextStyle subheading = GoogleFonts.poppins(
    fontSize: 14, fontWeight: FontWeight.w600,
    color: AppColors.textSecondary, letterSpacing: 0.8,
  );

  static TextStyle body = GoogleFonts.poppins(
    fontSize: 14, fontWeight: FontWeight.w400,
    color: AppColors.textPrimary,
  );

  static TextStyle bodySmall = GoogleFonts.poppins(
    fontSize: 12, fontWeight: FontWeight.w400,
    color: AppColors.textSecondary,
  );

  static TextStyle mono = const TextStyle(
    fontFamily: 'JetBrainsMono',
    fontSize: 13, fontWeight: FontWeight.w500,
    color: AppColors.textPrimary, letterSpacing: 0.5,
  );

  static TextStyle monoLarge = const TextStyle(
    fontFamily: 'JetBrainsMono',
    fontSize: 22, fontWeight: FontWeight.w500,
    color: AppColors.accent, letterSpacing: 1.0,
  );

  static TextStyle label = GoogleFonts.poppins(
    fontSize: 11, fontWeight: FontWeight.w700,
    color: AppColors.textMuted, letterSpacing: 1.5,
  );

}

// ─── THEME ───────────────────────────────────────────────────────────────────
ThemeData buildAppTheme() {
  return ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: const ColorScheme.light(
      surface: AppColors.bgCard,
      primary: AppColors.accent,
      secondary: AppColors.accentDim,
      error: AppColors.statusBad,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: const IconThemeData(color: AppColors.textPrimary),
      foregroundColor: AppColors.textPrimary,
      titleTextStyle: GoogleFonts.poppins(
        fontSize: 17, fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: AppColors.bgCard,
      selectedItemColor: AppColors.accent,
      unselectedItemColor: AppColors.textSecondary,
      type: BottomNavigationBarType.fixed,
      elevation: 0,
      showSelectedLabels: true,
      showUnselectedLabels: true,
    ),
    textTheme: GoogleFonts.poppinsTextTheme(ThemeData.light().textTheme).copyWith(
      bodyMedium: AppTextStyle.body,
    ),
    dividerColor: AppColors.border,
    cardColor: AppColors.bgCard,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.bgInput,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
      ),
      labelStyle: AppTextStyle.bodySmall,
      hintStyle: AppTextStyle.bodySmall,
    ),
  );
}

// ─── CONSTANTS ───────────────────────────────────────────────────────────────
class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

class AppRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
}

// Status → Color
Color statusColor(String status) {
  switch (status.toLowerCase()) {
    case 'ideal':
    case 'normal':
      return AppColors.statusIdeal;
    case 'warning':
    case 'waspada':
      return AppColors.statusWarn;
    case 'bad':
    case 'fatigued':
    case 'buruk':
      return AppColors.statusBad;
    case 'offline':
    case 'tidak tersedia':
      return AppColors.statusBad;
    default:
      return AppColors.textSecondary;
  }
}

String statusLabel(String status) {
  switch (status.toLowerCase()) {
    case 'ideal': return 'IDEAL';
    case 'normal': return 'NORMAL';
    case 'warning': return 'WASPADA';
    case 'bad': return 'BURUK';
    case 'fatigued': return 'LELAH';
    case 'offline': return 'OFFLINE';
    default: return status.toUpperCase();
  }
}
