import 'package:flutter/material.dart';
import '../theme.dart';
import '../models/data_models.dart';
// import '../services/firebase_service.dart';

// ─── ERGO CARD ───────────────────────────────────────────────────────────────
class ErgoCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final Color? color;
  final bool elevated;
  final VoidCallback? onTap;

  const ErgoCard({
    super.key, required this.child,
    this.padding, this.color, this.elevated = false, this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: color ?? (elevated ? AppColors.bgElevated : AppColors.bgCard),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.border, width: 1),
        ),
        padding: padding ?? const EdgeInsets.all(AppSpacing.md),
        child: child,
      ),
    );
  }
}

// ─── STATUS BADGE ────────────────────────────────────────────────────────────
class StatusBadge extends StatelessWidget {
  final String status;
  final bool large;

  const StatusBadge({super.key, required this.status, this.large = false});

  @override
  Widget build(BuildContext context) {
    final color = statusColor(status);
    final label = statusLabel(status);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 16 : 10,
        vertical: large ? 8 : 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6, height: 6,
            decoration: BoxDecoration(
              color: color, shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 4)],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: AppTextStyle.label.copyWith(
              color: color,
              fontSize: large ? 13 : 11,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── SECTION HEADER ──────────────────────────────────────────────────────────
class SectionHeader extends StatelessWidget {
  final String label;
  final Widget? trailing;

  const SectionHeader({super.key, required this.label, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(width: 3, height: 14,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(label, style: AppTextStyle.label.copyWith(
          color: AppColors.textSecondary, fontSize: 11,
        )),
        if (trailing != null) ...[const Spacer(), trailing!],
      ],
    );
  }
}

// ─── METRIC TILE ─────────────────────────────────────────────────────────────
// ─── METRIC TILE ─────────────────────────────────────────────────────────────
class MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final Color? valueColor;
  final Widget? trailing;

  const MetricTile({
    super.key,
    required this.label,
    this.value = '', // FIX: Removed 'required' and added default empty string
    this.unit,
    this.valueColor,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(label, style: AppTextStyle.bodySmall),
        ),
        if (trailing != null) trailing!
        else Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(value, style: AppTextStyle.mono.copyWith(
              color: valueColor ?? AppColors.textPrimary,
            )),
            if (unit != null) ...[
              const SizedBox(width: 2),
              Text(unit!, style: AppTextStyle.label),
            ],
          ],
        ),
      ],
    );
  }
}

// ─── MODULE CARD (HOME) ───────────────────────────────────────────────────────
class ModuleCard extends StatelessWidget {
  final String title;
  final String status;
  final List<Widget> details;
  final VoidCallback onDetails;

  const ModuleCard({
    super.key, required this.title, required this.status,
    required this.details, required this.onDetails,
  });

  @override
  Widget build(BuildContext context) {
    return ErgoCard(
      onTap: onDetails,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: AppTextStyle.body.copyWith(
                fontWeight: FontWeight.w700,
              ))),
              StatusBadge(status: status),
            ],
          ),
          const SizedBox(height: 12),
          ...details.map((d) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: d,
          )),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: GestureDetector(
              onTap: onDetails,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Details', style: AppTextStyle.bodySmall.copyWith(
                    color: AppColors.accent,
                  )),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right, size: 14, color: AppColors.accent),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── PROGRESS BAR ────────────────────────────────────────────────────────────
class ErgoProgressBar extends StatelessWidget {
  final double value;       // 0.0 – 1.0
  final Color? color;
  final double height;

  const ErgoProgressBar({
    super.key, required this.value, this.color, this.height = 6,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.accent;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: LinearProgressIndicator(
        value: value.clamp(0.0, 1.0),
        backgroundColor: AppColors.border,
        valueColor: AlwaysStoppedAnimation<Color>(c),
        minHeight: height,
      ),
    );
  }
}

// ─── NOTIFICATION TILE ───────────────────────────────────────────────────────
class NotificationTile extends StatelessWidget {
  final AppNotification notification;
  final VoidCallback? onTap;

  const NotificationTile({super.key, required this.notification, this.onTap});

  Color get _severityColor {
    switch (notification.severity) {
      case 'high': return AppColors.statusBad;
      case 'medium': return AppColors.statusWarn;
      default: return AppColors.accent;
    }
  }

  String get _timeAgo {
    try {
      final ts = DateTime.parse(notification.ts);
      final diff = DateTime.now().difference(ts);
      if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
      if (diff.inHours < 24) return '${diff.inHours} jam lalu';
      return '${diff.inDays} hari lalu';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: notification.read
              ? AppColors.bgCard
              : AppColors.bgCard.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: notification.read
                ? AppColors.border
                : _severityColor.withValues(alpha: 0.25),
          ),
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32, height: 32,
              decoration: BoxDecoration(
                color: _severityColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.warning_amber_rounded,
                size: 16, color: _severityColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(notification.title, style: AppTextStyle.body.copyWith(
                    fontWeight: FontWeight.w600,
                    color: notification.read
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                  )),
                  const SizedBox(height: 2),
                  Text(
                    'Modul ${notification.module}',
                    style: AppTextStyle.label.copyWith(color: AppColors.accent),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.access_time, size: 11, color: AppColors.textMuted),
                      const SizedBox(width: 4),
                      Text(_timeAgo, style: AppTextStyle.bodySmall.copyWith(
                        fontSize: 11, color: AppColors.textMuted,
                      )),
                    ],
                  ),
                ],
              ),
            ),
            if (!notification.read)
              Container(
                width: 7, height: 7,
                decoration: const BoxDecoration(
                  color: AppColors.accent, shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─── NAV BAR ─────────────────────────────────────────────────────────────────
class ErgoNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final int unreadCount;

  const ErgoNavBar({
    super.key, required this.currentIndex,
    required this.onTap, this.unreadCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.bgCard,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _NavItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded,
                  index: 0, current: currentIndex, onTap: onTap),
              _NavItem(icon: Icons.insert_chart_outlined, activeIcon: Icons.insert_chart_rounded,
                  index: 1, current: currentIndex, onTap: onTap),
              _NavItemBadge(icon: Icons.notifications_outlined,
                  activeIcon: Icons.notifications_rounded,
                  index: 2, current: currentIndex, onTap: onTap, badge: unreadCount),
              _NavItem(icon: Icons.person_outline, activeIcon: Icons.person_rounded,
                  index: 3, current: currentIndex, onTap: onTap),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final int index;
  final int current;
  final ValueChanged<int> onTap;

  const _NavItem({
    required this.icon, required this.activeIcon,
    required this.index, required this.current, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = current == index;
    return GestureDetector(
      onTap: () => onTap(index),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Icon(
          active ? activeIcon : icon,
          color: active ? AppColors.accent : AppColors.textMuted,
          size: 24,
        ),
      ),
    );
  }
}

class _NavItemBadge extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final int index;
  final int current;
  final ValueChanged<int> onTap;
  final int badge;

  const _NavItemBadge({
    required this.icon, required this.activeIcon,
    required this.index, required this.current,
    required this.onTap, required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final active = current == index;
    return GestureDetector(
      onTap: () => onTap(index),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(
              active ? activeIcon : icon,
              color: active ? AppColors.accent : AppColors.textMuted,
              size: 24,
            ),
            if (badge > 0)
              Positioned(
                right: -6, top: -4,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(
                    color: AppColors.statusBad, shape: BoxShape.circle,
                  ),
                  child: Text(
                    badge > 9 ? '9+' : '$badge',
                    style: const TextStyle(fontSize: 9, color: Colors.white,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
