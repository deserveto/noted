import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import 'organization_task_page.dart';

class OrganizationChannelProgressPage extends StatefulWidget {
  const OrganizationChannelProgressPage({
    super.key,
    required this.organizationId,
    required this.channelId,
    this.channelName,
    this.organizationName,
  });

  final String organizationId;
  final String channelId;
  final String? channelName;
  final String? organizationName;

  @override
  State<OrganizationChannelProgressPage> createState() =>
      _OrganizationChannelProgressPageState();
}

typedef _Dashboard = ({
  String channelName,
  OrganizationChannelDashboard data,
  List<OrganizationScope> rooms,
  Map<String, String> members,
  int start,
});

class _OrganizationChannelProgressPageState
    extends State<OrganizationChannelProgressPage> with WidgetsBindingObserver {
  static const _pageSize = 50;
  final _organizations = OrganizationRepository();
  final _tasks = OrganizationTaskRepository();
  late Future<_Dashboard?> _snapshot;
  Timer? _timer;
  OrganizationRealtimeSubscription? _realtime;
  int _loadGen = 0;
  String? _room;
  String? _assignee;
  OrganizationTaskStatus? _status;
  int _start = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _realtime = OrganizationRealtimeSubscription(
      channelName: 'channel-progress-${widget.channelId}',
      watches: [
        (
          table: 'organization_tasks',
          filterColumn: null,
          filterValue: null,
        ),
        (
          table: 'organization_rooms',
          filterColumn: 'channel_id',
          filterValue: widget.channelId,
        ),
        (
          table: 'organization_channel_members',
          filterColumn: 'channel_id',
          filterValue: widget.channelId,
        ),
      ],
      onInvalidate: () {
        if (mounted &&
            _tasks.sameAccount &&
            ModalRoute.of(context)?.isCurrent == true) {
          setState(_refresh);
        }
      },
    );
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_tasks.sameAccount && ModalRoute.of(context)?.isCurrent == true) {
        setState(_refresh);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _tasks.sameAccount) {
      setState(_refresh);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_realtime?.dispose());
    super.dispose();
  }

  void _refresh() {
    final gen = ++_loadGen;
    _snapshot = _load().then((value) {
      if (gen != _loadGen) throw StateError('Stale refresh');
      return value;
    });
    _snapshot.ignore();
  }

  Future<_Dashboard?> _load() async {
    final channelId = widget.channelId;
    final organizationId = widget.organizationId;
    final room = _room;
    final assignee = _assignee;
    final status = _status;
    final start = _start;
    final channel = await _organizations.scope(organizationId, channelId, null);
    if (channel == null || channel.archived) return null;
    final rooms =
        (await _organizations.scopes(organizationId, channelId: channelId))
            .where((room) => !room.archived)
            .toList();
    final members = await _organizations.members(organizationId);
    final data = await _tasks.dashboard(channelId,
        roomId: room,
        assigneeId: assignee,
        status: status,
        start: start,
        limit: _pageSize);
    return (
      channelName: widget.channelName ?? channel.name,
      data: data,
      rooms: rooms,
      members: {for (final member in members) member.userId: member.name},
      start: start
    );
  }

  void _changeFilter(VoidCallback change) => setState(() {
        change();
        _start = 0;
        _refresh();
      });

  Future<void> _open(OrganizationTask task) async {
    if (!_tasks.sameAccount) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OrganizationTaskPage(
              taskId: task.id,
              roomId: task.roomId,
              organizationId: widget.organizationId,
            )));
    if (mounted) setState(_refresh);
  }

  Future<void> _pickFilter<T>({
    required String title,
    required String allLabel,
    required T? current,
    required Map<T, String> choices,
    required ValueChanged<T?> onSelected,
  }) async {
    var picked = false;
    T? selection;
    await notedSheet<void>(
      context,
      label: title,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(allLabel),
              trailing: current == null
                  ? ReferenceIcon('check',
                      color: Theme.of(ctx).colorScheme.primary)
                  : null,
              onTap: () {
                picked = true;
                selection = null;
                Navigator.pop(ctx);
              },
            ),
            for (final entry in choices.entries)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(entry.value),
                trailing: current == entry.key
                    ? ReferenceIcon('check',
                        color: Theme.of(ctx).colorScheme.primary)
                    : null,
                onTap: () {
                  picked = true;
                  selection = entry.key;
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
    if (picked && mounted) {
      _changeFilter(() => onSelected(selection));
    }
  }

  Widget _filterPill({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: active ? scheme.onSurface : scheme.surface,
        foregroundColor:
            active ? theme.scaffoldBackgroundColor : scheme.onSurface,
        side: BorderSide(color: active ? scheme.onSurface : theme.dividerColor),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        minimumSize: const Size(44, 44),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 6),
          ReferenceIcon(
            'downArrow',
            size: 14,
            color: active
                ? theme.scaffoldBackgroundColor
                : scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, int value, {bool highlightDanger = false}) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label, $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: highlightDanger
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Channel progress')),
      body: Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: !_tasks.sameAccount
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Sign in to view channel progress.'),
              )
            : FutureBuilder(
                future: _snapshot,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(24),
                        child: InlineError('Couldn’t load channel progress.',
                            onRetry: () => setState(_refresh)));
                  }
                  if (!snapshot.hasData &&
                      snapshot.connectionState != ConnectionState.done) {
                    return const Center(
                        child: CircularProgressIndicator(
                            semanticsLabel: 'Loading channel progress'));
                  }
                  final data = snapshot.data;
                  if (data == null) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: EmptyState(
                        title: 'Channel unavailable',
                        message:
                            'This channel is archived or no longer accessible.',
                      ),
                    );
                  }
                  final progress = data.data.progress;
                  final rooms = {
                    for (final room in data.rooms) room.id: room.name
                  };
                  final percent = progress.completionPercent;
                  final percentLabel =
                      '${percent.toStringAsFixed(percent % 1 == 0 ? 0 : 1)}% complete';
                  final hasFilters =
                      _room != null || _assignee != null || _status != null;
                  final roomSummaries = data.data.roomSummary
                      .where((s) => rooms.containsKey(s.roomId))
                      .toList();

                  return RefreshIndicator(
                    onRefresh: () async {
                      setState(_refresh);
                      await _snapshot.then<void>((_) {},
                          onError: (Object _) {});
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24),
                      children: [
                        if (widget.organizationName != null &&
                            widget.organizationName!.trim().isNotEmpty)
                          OrgBreadcrumb([widget.organizationName!]),
                        PageHeading(title: data.channelName),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _filterPill(
                              label: _room == null
                                  ? 'All rooms'
                                  : (rooms[_room] ?? 'Room'),
                              active: _room != null,
                              onTap: () => _pickFilter<String>(
                                title: 'Filter by room',
                                allLabel: 'All rooms',
                                current: _room,
                                choices: rooms,
                                onSelected: (v) => _room = v,
                              ),
                            ),
                            _filterPill(
                              label: _assignee == null
                                  ? 'All assignees'
                                  : (data.members[_assignee] ?? 'Assignee'),
                              active: _assignee != null,
                              onTap: () => _pickFilter<String>(
                                title: 'Filter by assignee',
                                allLabel: 'All assignees',
                                current: _assignee,
                                choices: data.members,
                                onSelected: (v) => _assignee = v,
                              ),
                            ),
                            _filterPill(
                              label: _status == null
                                  ? 'All statuses'
                                  : _status!.label,
                              active: _status != null,
                              onTap: () => _pickFilter<OrganizationTaskStatus>(
                                title: 'Filter by status',
                                allLabel: 'All statuses',
                                current: _status,
                                choices: {
                                  for (final s in OrganizationTaskStatus.values)
                                    s: s.label,
                                },
                                onSelected: (v) => _status = v,
                              ),
                            ),
                            if (hasFilters)
                              TextButton(
                                onPressed: () => _changeFilter(() {
                                  _room = null;
                                  _assignee = null;
                                  _status = null;
                                }),
                                child: const Text('Reset'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        SurfacePanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Expanded(
                                    child: Text(
                                      percentLabel,
                                      style: theme.textTheme.titleLarge,
                                    ),
                                  ),
                                  if (data.data.overdue > 0)
                                    Text(
                                      '${data.data.overdue} overdue',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.error,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${progress.completed} of ${progress.total} active tasks completed',
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(100),
                                child: LinearProgressIndicator(
                                  value: percent / 100,
                                  minHeight: 8,
                                  backgroundColor:
                                      scheme.surfaceContainerHighest,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Wrap(
                                spacing: 24,
                                runSpacing: 12,
                                children: [
                                  _metric('Active tasks', progress.total),
                                  _metric('To Do', progress.todo),
                                  _metric('In Progress', progress.inProgress),
                                  _metric('Completed', progress.completed),
                                  if (data.data.overdue > 0)
                                    _metric(
                                      'Overdue',
                                      data.data.overdue,
                                      highlightDanger: true,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (_room == null && roomSummaries.length > 1) ...[
                          const SectionHeader('Rooms'),
                          OrgSectionCard(
                            children: [
                              for (final summary in roomSummaries)
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 6),
                                  title: Text(
                                    rooms[summary.roomId] ?? 'Room',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(100),
                                          child: LinearProgressIndicator(
                                            value: summary.total == 0
                                                ? 0
                                                : summary.completed /
                                                    summary.total,
                                            minHeight: 5,
                                            backgroundColor:
                                                scheme.surfaceContainerHighest,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          '${summary.completed}/${summary.total} completed${summary.overdue > 0 ? ' · ${summary.overdue} overdue' : ''}',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  trailing:
                                      const ReferenceIcon('next', size: 16),
                                  onTap: () => _changeFilter(
                                      () => _room = summary.roomId),
                                ),
                            ],
                          ),
                        ],
                        const SectionHeader('Tasks'),
                        if (data.data.tasks.isEmpty)
                          EmptyState(
                            title: 'No tasks match',
                            message: hasFilters
                                ? 'Clear or adjust your filters to see tasks in this channel.'
                                : 'Tasks added to rooms in this channel will appear here.',
                            actionLabel: hasFilters ? 'Reset filters' : null,
                            onAction: hasFilters
                                ? () => _changeFilter(() {
                                      _room = null;
                                      _assignee = null;
                                      _status = null;
                                    })
                                : null,
                          )
                        else
                          OrgSectionCard(
                            children: [
                              for (final task in data.data.tasks)
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 6),
                                  title: Text(
                                    task.title,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        OrgStatusBadge(task.status),
                                        Text(
                                          rooms[task.roomId] ?? 'Room',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                        if (task.assigneeId != null &&
                                            data.members[task.assigneeId!] !=
                                                null)
                                          Text(
                                            data.members[task.assigneeId!]!,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        if (task.dueOn != null)
                                          OrgDueDateChip(
                                            dueOn: task.dueOn!,
                                            completed: task.status ==
                                                OrganizationTaskStatus
                                                    .completed,
                                          ),
                                      ],
                                    ),
                                  ),
                                  trailing:
                                      const ReferenceIcon('next', size: 16),
                                  onTap: () => _open(task),
                                ),
                            ],
                          ),
                        if (data.start > 0 ||
                            data.start + _pageSize < progress.total) ...[
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TextButton(
                                onPressed: data.start == 0
                                    ? null
                                    : () => setState(() {
                                          _start = data.start - _pageSize;
                                          _refresh();
                                        }),
                                child: const Text('Previous'),
                              ),
                              Text(
                                'Page ${(data.start ~/ _pageSize) + 1}',
                                style: theme.textTheme.bodySmall,
                              ),
                              TextButton(
                                onPressed:
                                    data.start + _pageSize >= progress.total
                                        ? null
                                        : () => setState(() {
                                              _start = data.start + _pageSize;
                                              _refresh();
                                            }),
                                child: const Text('Next'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
      )),
    );
  }
}
