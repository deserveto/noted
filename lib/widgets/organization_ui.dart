import 'package:flutter/material.dart';

import '../models/organization_task.dart';
import '../utils/app_colors.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

/// In-memory last-visited organization scope per authenticated user.
/// Never persisted to disk so revoked/signed-out context never lingers.
class OrgRecentContext {
  OrgRecentContext._();

  static final Map<
      String,
      ({
        String organizationId,
        String organizationName,
        String? channelId,
        String? channelName,
        String? roomId,
        String? roomName
      })> _byUser = {};

  static void record(
    String? uid, {
    required String organizationId,
    required String organizationName,
    String? channelId,
    String? channelName,
    String? roomId,
    String? roomName,
  }) {
    if (uid == null || uid.isEmpty) return;
    _byUser[uid] = (
      organizationId: organizationId,
      organizationName: organizationName,
      channelId: channelId,
      channelName: channelName,
      roomId: roomId,
      roomName: roomName,
    );
  }

  static ({
    String organizationId,
    String organizationName,
    String? channelId,
    String? channelName,
    String? roomId,
    String? roomName,
  })? forUser(String? uid) => uid == null || uid.isEmpty ? null : _byUser[uid];

  static void clearUser(String? uid) {
    if (uid == null || uid.isEmpty) return;
    _byUser.remove(uid);
  }
}

class OrgRolePill extends StatelessWidget {
  const OrgRolePill(this.label, {super.key, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = accent
        ? AppColors.noteColorFor(theme.brightness, 2)
        : scheme.surfaceContainerHighest;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(
          color: accent
              ? scheme.primary.withValues(alpha: 0.35)
              : theme.dividerColor,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
    );
  }
}

class OrgStatusBadge extends StatelessWidget {
  const OrgStatusBadge(this.status, {super.key});

  final OrganizationTaskStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, bg, borderColor) = switch (status) {
      OrganizationTaskStatus.todo => (
          'clock',
          scheme.surfaceContainerHighest,
          theme.dividerColor,
        ),
      OrganizationTaskStatus.inProgress => (
          'radio',
          AppColors.noteColorFor(theme.brightness, 3),
          scheme.outline,
        ),
      OrganizationTaskStatus.completed => (
          'check',
          AppColors.noteColorFor(theme.brightness, 2),
          scheme.primary.withValues(alpha: 0.35),
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ReferenceIcon(icon, size: 13, color: scheme.onSurface),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              status.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class OrgDueDateChip extends StatelessWidget {
  const OrgDueDateChip({
    super.key,
    required this.dueOn,
    this.completed = false,
  });

  final DateTime dueOn;
  final bool completed;

  bool get isOverdue {
    if (completed) return false;
    final today = DateUtils.dateOnly(DateTime.now());
    return DateUtils.dateOnly(dueOn).isBefore(today);
  }

  bool get isDueToday {
    if (completed) return false;
    final today = DateUtils.dateOnly(DateTime.now());
    return DateUtils.isSameDay(dueOn, today);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formatted = MaterialLocalizations.of(context).formatMediumDate(dueOn);
    final overdue = isOverdue;
    final dueToday = isDueToday;
    final text = overdue
        ? 'Overdue · $formatted'
        : dueToday
            ? 'Due today'
            : 'Due $formatted';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: overdue
            ? scheme.error.withValues(alpha: 0.1)
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(
          color: overdue
              ? scheme.error.withValues(alpha: 0.45)
              : theme.dividerColor,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ReferenceIcon(
            'cal',
            size: 13,
            color: overdue ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight:
                    overdue || dueToday ? FontWeight.w600 : FontWeight.w500,
                color: overdue ? scheme.error : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class OrgBreadcrumb extends StatelessWidget {
  const OrgBreadcrumb(this.segments, {super.key});

  final List<String> segments;

  @override
  Widget build(BuildContext context) {
    final clean = segments.where((s) => s.trim().isNotEmpty).toList();
    if (clean.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        clean.join(' / '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
      ),
    );
  }
}

class OrgNoticeBanner extends StatelessWidget {
  const OrgNoticeBanner({
    super.key,
    required this.icon,
    required this.message,
    this.danger = false,
    this.action,
  });

  final String icon;
  final String message;
  final bool danger;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: danger
              ? scheme.error.withValues(alpha: 0.08)
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: danger
                ? scheme.error.withValues(alpha: 0.4)
                : theme.dividerColor,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ReferenceIcon(
              icon,
              size: 18,
              color: danger ? scheme.error : scheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  color: scheme.onSurface,
                ),
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: 8),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class OrgSectionCard extends StatelessWidget {
  const OrgSectionCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return SurfacePanel(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class OrgNavTile extends StatelessWidget {
  const OrgNavTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.danger = false,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      minVerticalPadding: 10,
      leading: leading,
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w500,
          color: danger ? scheme.error : scheme.onSurface,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
            ),
      trailing: trailing ??
          (onTap == null
              ? null
              : ReferenceIcon(
                  'next',
                  size: 16,
                  color: scheme.onSurfaceVariant,
                )),
      onTap: onTap,
    );
  }
}
