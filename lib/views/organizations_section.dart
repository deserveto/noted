import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_model.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../utils/error_messages.dart';
import '../utils/organization_links.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/pen_line.dart';
import 'organization_hierarchy_page.dart';
import 'organization_invitation_page.dart';
import 'organization_workspaces_page.dart';

/// The person's organizations, on the Teams tab. Creating one and joining with
/// a code live here too. Invitation emails name this path: "Teams >
/// Organizations > Enter invitation code".
class OrganizationsSection extends StatefulWidget {
  const OrganizationsSection({super.key, this.repository, this.active = true});

  final OrganizationRepository? repository;

  /// False while the tab is hidden. The list reloads when it comes back.
  final bool active;

  @override
  State<OrganizationsSection> createState() => _OrganizationsSectionState();
}

class _OrganizationsSectionState extends State<OrganizationsSection>
    with WidgetsBindingObserver {
  late final OrganizationRepository _repository =
      widget.repository ?? OrganizationRepository();
  StreamSubscription<AuthState>? _auth;
  List<Organization>? _items;
  bool _failed = false, _busy = false, _showArchived = false;
  int _load = 0;

  /// How far each organization is. Arrives after the list and never blocks it.
  Map<String, OrganizationTaskOverview> _progress = const {};

  /// Whose list this is. The repository always answers for the current session,
  /// so a change of account shows only against a copy.
  late String? _uid = _repository.userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth = _repository.authChanges?.listen((_) {
      final now = _repository.userId;
      if (!mounted || now == _uid) return;
      // Another account: nothing of the previous one may stay on screen.
      OrgRecentContext.clearUser(_uid);
      setState(() {
        _uid = now;
        _items = null;
        _progress = const {};
        _failed = false;
        _showArchived = false;
      });
      _refresh();
    });
    _refresh();
  }

  @override
  void didUpdateWidget(OrganizationsSection old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_auth?.cancel());
    super.dispose();
  }

  /// Keeps the list on screen until the new one arrives.
  Future<void> _refresh() async {
    if (_uid == null) return;
    final load = ++_load;
    final uid = _uid;
    List<Organization>? items;
    try {
      items = await _repository.list();
    } catch (_) {
      // Shown above the list.
    }
    // A late answer for the account before is dropped.
    if (!mounted || load != _load || uid != _repository.userId) return;
    setState(() {
      _failed = items == null;
      if (items != null) _items = items;
    });
    if (items != null) await _loadProgress(items, load);
  }

  Future<void> _loadProgress(List<Organization> items, int load) async {
    final tasks = OrganizationTaskRepository();
    final found = await Future.wait([
      // The first few are what fits on the screen.
      for (final item in items.where((item) => !item.isArchived).take(4))
        () async {
          try {
            final overview = await tasks.overview(item.id);
            return overview == null || overview.progress.total == 0
                ? null
                : MapEntry(item.id, overview);
          } catch (_) {
            return null; // The row works without it.
          }
        }(),
    ]);
    if (mounted && load == _load) {
      setState(() => _progress = Map.fromEntries(found.nonNulls));
    }
  }

  Future<void> _push(Widget page, String? name) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
        settings: RouteSettings(name: name), builder: (_) => page));
    if (mounted) await _refresh();
  }

  Future<void> _open(String id) => _push(
      OrganizationWorkspacesPage(repository: _repository, organizationId: id),
      orgOrganizationRouteName(id));

  Future<void> _add() async {
    final picked = await showNotedOptions<bool>(context,
        title: 'Organizations',
        options: const [
          NotedOption(true, 'Create an organization', icon: 'plus'),
          NotedOption(false, 'Enter invitation code', icon: 'mail'),
        ]);
    if (picked == null || !mounted) return;
    await (picked.value ? _create() : _join());
  }

  Future<void> _create() async {
    final profile = await askOrganizationProfile(context);
    if (profile == null || !mounted || _busy) return;
    setState(() => _busy = true);
    String? id;
    try {
      id = await _repository.create(profile.name, profile.description);
    } catch (error) {
      if (mounted) {
        notedToast(
            context,
            friendlyError(error,
                fallback: 'Couldn’t create the organization. Try again.'));
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (id != null) await _open(id);
  }

  Future<void> _join() async {
    final token = await showNotedSheet<String>(context,
        title: 'Enter invitation code',
        builder: (_) => const _InvitationCodeForm());
    if (token == null || !mounted) return;
    await _push(
        OrganizationInvitationPage(token: token, repository: _repository),
        organizationInviteRouteName);
  }

  @override
  Widget build(BuildContext context) {
    if (_uid == null) return const SizedBox.shrink();
    final items = _items;
    final active = items?.where((item) => !item.isArchived).toList();
    final archived = items?.where((item) => item.isArchived).toList();
    Widget row(Organization item) =>
        _OrganizationRow(item, _progress[item.id], onTap: () => _open(item.id));
    // The organization itself is one tap away already; a room is three.
    final recent = OrgRecentContext.forUser(_uid);
    final resume = recent != null &&
            (recent.roomId ?? recent.channelId) != null &&
            active?.any((item) => item.id == recent.organizationId) == true
        ? NotedRow(
            title: 'Continue in ${recent.roomName ?? recent.channelName}',
            subtitle: recent.organizationName,
            onTap: () => _push(
                OrganizationHierarchyPage(
                    repository: _repository,
                    organizationId: recent.organizationId,
                    organizationName: recent.organizationName,
                    channelId: recent.channelId,
                    channelName: recent.channelName,
                    roomId: recent.roomId),
                recent.roomId != null
                    ? orgRoomRouteName(recent.roomId!)
                    : orgChannelRouteName(recent.channelId!)))
        : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      NotedSection(
          title: 'Organizations',
          action: 'Add',
          onAction: _busy ? null : _add,
          children: [
            for (final item in active ?? const <Organization>[]) row(item),
            if (resume != null) resume,
          ]),
      if (_failed)
        NotedStatus.error('Couldn’t load your organizations.',
            onRetry: _refresh)
      else if (items == null)
        const NotedStatus.loading('Loading organizations')
      else if (active!.isEmpty)
        Text('Create one for your team, or join with a code.',
            style: Theme.of(context).textTheme.bodySmall),
      if (archived != null && archived.isNotEmpty)
        Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => setState(() => _showArchived = !_showArchived),
                child:
                    Text(_showArchived ? 'Hide archived' : 'Show archived'))),
      if (_showArchived && archived != null && archived.isNotEmpty)
        NotedSection(children: [for (final item in archived) row(item)]),
    ]);
  }
}

/// An organization with its initials, and how far its tasks are.
class _OrganizationRow extends StatelessWidget {
  const _OrganizationRow(this.item, this.progress, {required this.onTap});
  final Organization item;
  final OrganizationTaskOverview? progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = progress;
    final words = item.name.trim().split(RegExp(r'\s+'));
    final initials =
        words.take(2).map((word) => word.characters.take(1)).join();
    return Semantics(
        button: true,
        child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Row(children: [
                  ExcludeSemantics(
                      child: Container(
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              color: data == null
                                  ? scheme.onSurface.withValues(alpha: .08)
                                  : scheme.onSurface,
                              borderRadius: BorderRadius.circular(12)),
                          child: Text(initials.toUpperCase(),
                              textScaler: TextScaler.noScaling,
                              style: theme.textTheme.titleSmall?.copyWith(
                                  fontSize: 14,
                                  color: data == null
                                      ? null
                                      : theme.scaffoldBackgroundColor)))),
                  const SizedBox(width: 14),
                  Expanded(
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium),
                        if (data != null)
                          Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: PenLine(
                                  value: data.progress.completionPercent / 100,
                                  semanticsLabel: 'Tasks done')),
                      ])),
                  if (data != null && data.overdue > 0) ...[
                    const SizedBox(width: 14),
                    Text('${data.overdue} late',
                        style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: scheme.error)),
                  ],
                ]))));
  }
}

class _InvitationCodeForm extends StatefulWidget {
  const _InvitationCodeForm();

  @override
  State<_InvitationCodeForm> createState() => _InvitationCodeFormState();
}

class _InvitationCodeFormState extends State<_InvitationCodeForm> {
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final token =
        organizationInviteTokenFromLink(_input.text.trim(), allowRawCode: true);
    if (token == null) {
      setState(() => _error = 'Paste the full invitation code or link.');
    } else {
      Navigator.pop(context, token);
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        NotedField(
            controller: _input,
            label: 'Invitation code or link',
            error: _error,
            autofocus: true,
            autocorrect: false,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit()),
        const SizedBox(height: 20),
        NotedButton('Review invitation', onPressed: _submit),
      ]);
}
