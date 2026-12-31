import 'package:flutter/material.dart';

import '../models/organization_task.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

/// Maps a raw backend invitation status ('pending', 'accepted', 'declined',
/// 'revoked', 'expired') to the label shown to people.
String invitationStatusLabel(String status) => switch (status) {
      'pending' => 'Pending',
      'accepted' => 'Accepted',
      'declined' => 'Declined',
      'revoked' => 'Revoked',
      'expired' => 'Expired',
      _ => status,
    };

/// Route name for an organization's own detail page (never the list).
String orgOrganizationRouteName(String organizationId) =>
    'org-organization:$organizationId';

/// Route name for a channel-level [OrganizationHierarchyPage].
String orgChannelRouteName(String channelId) => 'org-channel:$channelId';

/// Route name for a room-level [OrganizationHierarchyPage].
String orgRoomRouteName(String roomId) => 'org-room:$roomId';

const _orgRouteNamePrefix = 'org-';

/// A `NavigatorObserver` that tracks which organization-level routes
/// (named with [orgOrganizationRouteName], [orgChannelRouteName] or
/// [orgRoomRouteName]) are currently on the navigator stack.
///
/// Breadcrumb segments do not map 1:1 to a fixed number of routes: a room
/// page can be reached from an Activity deep link that skipped the channel
/// page, or a channel can be revisited through a "Continue" shortcut. So
/// instead of popping a guessed number of routes, [navigateToOrgLevel]
/// asks this tracker whether the target route is actually still around.
///
/// Register the singleton [OrgRouteTracker.instance] as one of
/// `MaterialApp.navigatorObservers`.
class OrgRouteTracker extends NavigatorObserver {
  OrgRouteTracker._();

  static final OrgRouteTracker instance = OrgRouteTracker._();

  final List<String> _stack = [];

  /// Whether a route named [name] is currently on the stack.
  bool contains(String name) => _stack.contains(name);

  /// Clears all tracked route names. Test-only: this singleton outlives
  /// any one test, so a widget test that exercises navigation should call
  /// this during setup to start from an empty stack regardless of how a
  /// previous test's routes were torn down.
  @visibleForTesting
  void clearForTest() => _stack.clear();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _record(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _forget(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _forget(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _forget(oldRoute);
    if (newRoute != null) _record(newRoute);
  }

  void _record(Route<dynamic> route) {
    final name = route.settings.name;
    if (name != null && name.startsWith(_orgRouteNamePrefix)) _stack.add(name);
  }

  void _forget(Route<dynamic> route) {
    final name = route.settings.name;
    if (name == null) return;
    final index = _stack.lastIndexOf(name);
    if (index != -1) _stack.removeAt(index);
  }
}

/// Pops to the organization-level route named [routeName] when it is still
/// on the stack (per [OrgRouteTracker]); otherwise pushes [fallback] under
/// that same name, since the ancestor was reached by a path that never put
/// it on this stack (for example, an Activity deep link).
Future<void> navigateToOrgLevel(
  BuildContext context, {
  required String routeName,
  required WidgetBuilder fallback,
}) async {
  final navigator = Navigator.of(context);
  if (OrgRouteTracker.instance.contains(routeName)) {
    navigator.popUntil(ModalRoute.withName(routeName));
    return;
  }
  await navigator.push<void>(
    MaterialPageRoute(
      settings: RouteSettings(name: routeName),
      builder: fallback,
    ),
  );
}

/// Pops every organization-level route off the stack (the ones named by
/// [orgOrganizationRouteName]/[orgChannelRouteName]/[orgRoomRouteName]),
/// landing wherever the organization feature was entered from. Used after
/// leaving an organization, since its channels, rooms and the rest of the
/// stack built to reach them are no longer available to the member.
void popOutOfOrganizationFlow(BuildContext context) {
  final navigator = Navigator.of(context);
  // The caller is always standing on an organization screen (that is the
  // point of calling this), so pop it unconditionally first: it may be an
  // unnamed page, such as the members list, that sits above a named
  // organization/channel/room route rather than being one itself.
  if (navigator.canPop()) navigator.pop();
  navigator.popUntil((route) {
    final name = route.settings.name;
    return name == null || !name.startsWith(_orgRouteNamePrefix);
  });
}

/// One segment of an [OrgBreadcrumb]: its label, and what tapping it does.
/// A `null` [onTap] renders the segment as plain, non-interactive text (for
/// example when the caller cannot resolve where tapping it should go).
typedef OrgBreadcrumbSegment = ({String label, VoidCallback? onTap});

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
        borderRadius: BorderRadius.circular(AppRadii.pill),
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
        style: theme.textTheme.bodySmall?.copyWith(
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
        borderRadius: BorderRadius.circular(AppRadii.pill),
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
              style: theme.textTheme.bodySmall?.copyWith(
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
        borderRadius: BorderRadius.circular(AppRadii.pill),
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
              style: theme.textTheme.bodySmall?.copyWith(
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

/// A row of ancestor names above a page's heading (for example
/// "Acme / Engineering"). Each segment pops the navigator back to the point
/// where that ancestor was the most specific context, so segment `i` of
/// `n` pops `n - i` routes. Every segment keeps a 44px touch target.
class OrgBreadcrumb extends StatelessWidget {
  const OrgBreadcrumb(this.segments, {super.key});

  final List<OrgBreadcrumbSegment> segments;

  @override
  Widget build(BuildContext context) {
    final clean = segments.where((s) => s.label.trim().isNotEmpty).toList();
    if (clean.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final plainStyle =
        theme.textTheme.labelSmall;
    final linkStyle = plainStyle?.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: theme.dividerColor,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < clean.length; i++) ...[
            if (i > 0)
              Text(
                ' / ',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            if (clean[i].onTap == null)
              Text(
                clean[i].label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: plainStyle,
              )
            else
              Semantics(
                button: true,
                label: 'Back to ${clean[i].label}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.iconButton),
                  onTap: clean[i].onTap,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    // Without a width factor each link fills its own line.
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        clean[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: linkStyle,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ],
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
        borderRadius: BorderRadius.circular(AppRadii.surface),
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

/// The organization feature's navigation row. Delegates to [NotedListTile],
/// the app-wide navigation row, so organization pages stay visually
/// consistent with the rest of Noted. Kept as its own type so existing call
/// sites in this feature do not need to change.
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
  Widget build(BuildContext context) => NotedListTile(
        title: title,
        subtitle: subtitle,
        leading: leading,
        trailing: trailing,
        onTap: onTap,
        danger: danger,
      );
}

typedef OrgNameRequest = ({String name, String? choice});

/// Asks for a name and, only when there is more than one of [choices], where
/// it belongs. It owns its text controller, which has to outlive the closing
/// animation.
class OrgNameDialog extends StatefulWidget {
  const OrgNameDialog({
    super.key,
    required this.title,
    required this.label,
    required this.confirmLabel,
    this.initialName = '',
    this.choiceLabel = '',
    this.choices = const {},
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String initialName;
  final String choiceLabel;

  /// Names by ID. The first one is selected.
  final Map<String, String> choices;

  @override
  State<OrgNameDialog> createState() => _OrgNameDialogState();
}

class _OrgNameDialogState extends State<OrgNameDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);
  late String? _choice = widget.choices.keys.firstOrNull;
  late bool _valid = widget.initialName.trim().isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OrgField(
                controller: _name,
                label: widget.label,
                autofocus: true,
                maxLength: 100,
                onChanged: (value) =>
                    setState(() => _valid = value.trim().isNotEmpty),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
              ),
              if (widget.choices.length > 1) ...[
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  initialValue: _choice,
                  isExpanded: true,
                  icon: const ReferenceIcon('chevronDown', size: 16),
                  decoration: InputDecoration(labelText: widget.choiceLabel),
                  items: [
                    for (final entry in widget.choices.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child:
                            Text(entry.value, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => _choice = value,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: !_valid
                ? null
                : () {
                    if (_form.currentState!.validate()) {
                      Navigator.pop(
                          context, (name: _name.text.trim(), choice: _choice));
                    }
                  },
            child: Text(widget.confirmLabel),
          ),
        ],
      );
}

/// A labelled text field matching CustomTextField's look (the label sits
/// above the field, never floating) for organization forms that still need
/// `maxLength` or a multi-line field, which CustomTextField does not
/// expose.
class OrgField extends StatelessWidget {
  const OrgField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.maxLength,
    this.minLines,
    this.maxLines = 1,
    this.autofocus = false,
    this.validator,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final int? maxLength;
  final int? minLines;
  final int maxLines;
  final bool autofocus;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(
              label,
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: label,
            child: TextFormField(
              controller: controller,
              autofocus: autofocus,
              minLines: minLines,
              maxLines: maxLines,
              maxLength: maxLength,
              validator: validator,
              onChanged: onChanged,
              decoration: InputDecoration(hintText: hint),
            ),
          ),
        ],
      );
}

/// A pill-shaped filter control with a 44px touch target, used for the
/// task and channel filters across the organization feature so every filter
/// row looks and behaves the same way.
class OrgFilterChip extends StatelessWidget {
  const OrgFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailingCaret = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool trailingCaret;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? scheme.onSurface : scheme.surface,
          foregroundColor:
              selected ? theme.scaffoldBackgroundColor : scheme.onSurface,
          side: BorderSide(
              color: selected ? scheme.onSurface : theme.dividerColor),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          minimumSize: const Size(44, 44),
          textStyle: theme.textTheme.labelSmall,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailingCaret) ...[
              const SizedBox(width: 6),
              ReferenceIcon(
                'chevronDown',
                size: 14,
                color: selected
                    ? theme.scaffoldBackgroundColor
                    : scheme.onSurfaceVariant,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
