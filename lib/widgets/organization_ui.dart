import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/organization_task.dart';
import '../utils/app_tokens.dart';
import 'finishable_row.dart';
import 'noted_ui.dart';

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
    final plainStyle = theme.textTheme.labelSmall;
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
                    constraints:
                        const BoxConstraints(minHeight: 44, minWidth: 44),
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

Future<OrgNameRequest?> askOrgName(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  String initialName = '',
  String choiceLabel = '',
  Map<String, String> choices = const {},
}) =>
    showNotedSheet<OrgNameRequest>(context,
        title: title,
        builder: (_) => OrgNameForm(
            label: label,
            confirmLabel: confirmLabel,
            initialName: initialName,
            choiceLabel: choiceLabel,
            choices: choices));

typedef OrgNameRequest = ({String name, String? choice});

/// The sheet that asks for a name, and for one of [choices] when there are
/// several. Open it with [askOrgName]. Owns its
/// text controller, which has to outlive the closing animation.
class OrgNameForm extends StatefulWidget {
  const OrgNameForm({
    super.key,
    required this.label,
    required this.confirmLabel,
    this.initialName = '',
    this.choiceLabel = '',
    this.choices = const {},
  });

  final String label;
  final String confirmLabel;
  final String initialName;
  final String choiceLabel;

  /// Names by ID. The first one is selected.
  final Map<String, String> choices;

  @override
  State<OrgNameForm> createState() => _OrgNameFormState();
}

class _OrgNameFormState extends State<OrgNameForm> {
  late final _name = TextEditingController(text: widget.initialName);
  late String? _choice = widget.choices.keys.firstOrNull;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        NotedField(
            controller: _name,
            label: widget.label,
            autofocus: true,
            maxLength: 100,
            onChanged: (_) => setState(() {})),
        if (widget.choices.length > 1) ...[
          const SizedBox(height: 16),
          NotedPickerField<String>(
              label: widget.choiceLabel,
              value: _choice!,
              options: [
                for (final choice in widget.choices.entries)
                  NotedOption(choice.key, choice.value)
              ],
              onChanged: (value) => setState(() => _choice = value)),
        ],
        const SizedBox(height: 20),
        NotedButton(widget.confirmLabel,
            onPressed: _name.text.trim().isEmpty
                ? null
                : () => Navigator.pop(
                    context, (name: _name.text.trim(), choice: _choice))),
      ]);
}

/// When a task is due, in the words its row uses.
String dueLabel(BuildContext context, DateTime dueOn,
    {bool completed = false}) {
  final date = MaterialLocalizations.of(context).formatMediumDate(dueOn);
  if (completed) return 'Due $date';
  if (isOverdue(dueOn)) return 'Overdue · $date';
  return DateUtils.isSameDay(dueOn, DateTime.now()) ? 'Due today' : 'Due $date';
}

bool isOverdue(DateTime? dueOn, {bool completed = false}) =>
    dueOn != null &&
    !completed &&
    DateUtils.dateOnly(dueOn).isBefore(DateUtils.dateOnly(DateTime.now()));

/// When a task is due, short enough for the end of a line.
String dueShort(DateTime dueOn) {
  final days = DateUtils.dateOnly(dueOn)
      .difference(DateUtils.dateOnly(DateTime.now()))
      .inDays;
  if (days < -1) return '${-days} d late';
  if (days < 2) return const ['Yesterday', 'Today', 'Tomorrow'][days + 1];
  return (days < 7 ? DateFormat.E() : DateFormat.MMMd()).format(dueOn);
}

/// A task as one line: its title, when it is due and who does it. Red means
/// late. With [setDone] it can be finished right here.
class TaskRow extends StatelessWidget {
  const TaskRow(this.task,
      {super.key,
      required this.onTap,
      this.assignee,
      this.place,
      this.setDone,
      this.leaves = false});
  final OrganizationTask task;
  final VoidCallback? onTap;

  /// The name of the person it is assigned to.
  final String? assignee;

  /// The room, in a list across rooms.
  final String? place;
  final SetDone? setDone;
  final bool leaves;

  @override
  Widget build(BuildContext context) => FinishableRow(
      key: ValueKey(task.id),
      title: task.title,
      subtitle: [
        if (place != null && place!.isNotEmpty) place!,
        // To do and done already show in the check.
        if (task.status == OrganizationTaskStatus.inProgress) task.status.label,
        if (task.checklistTotal > 0)
          '${task.checklistDone} of ${task.checklistTotal} steps',
      ].join(' · '),
      due: task.dueOn == null ? null : dueShort(task.dueOn!),
      who: task.assigneeId == null
          ? null
          : NotedAvatar(
              name: assignee ?? 'Member', uid: task.assigneeId!, size: 26),
      completed: task.completed,
      overdue: isOverdue(task.dueOn, completed: task.completed),
      leaves: leaves,
      setDone: setDone,
      onTap: onTap);
}
