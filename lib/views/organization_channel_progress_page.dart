import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_progress.dart';
import '../widgets/organization_ui.dart';
import '../utils/app_tokens.dart';
import 'organization_task_page.dart';
import 'organization_workspaces_page.dart';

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
    final picked = await showNotedOptions<T?>(context, title: title, options: [
      NotedOption(null, allLabel, selected: current == null),
      for (final entry in choices.entries)
        NotedOption(entry.key, entry.value, selected: entry.key == current),
    ]);
    if (picked != null && mounted) {
      _changeFilter(() => onSelected(picked.value));
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    final theme = Theme.of(context);
    return NotedPage(
        title: 'Task progress',
        body: !_tasks.sameAccount
            ? const Padding(
                padding: EdgeInsets.all(AppSpacing.gutter),
                child: Text('Sign in to view task progress.'),
              )
            : FutureBuilder(
                future: _snapshot,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        child: NotedStatus.error('Couldn’t load task progress.',
                            onRetry: () => setState(_refresh)));
                  }
                  if (!snapshot.hasData &&
                      snapshot.connectionState != ConnectionState.done) {
                    return const NotedStatus.loading('Loading task progress');
                  }
                  final data = snapshot.data;
                  if (data == null) {
                    return const Padding(
                      padding: EdgeInsets.all(AppSpacing.gutter),
                      child: NotedStatus.empty('Tasks unavailable',
                          message:
                              'These rooms are archived or no longer available to your account.'),
                    );
                  }
                  final progress = data.data.progress;
                  final rooms = {
                    for (final room in data.rooms) room.id: room.name
                  };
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
                      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter,
                          AppSpacing.sm, AppSpacing.gutter, 40),
                      children: [
                        if (widget.organizationName != null &&
                            widget.organizationName!.trim().isNotEmpty)
                          OrgBreadcrumb([
                            (
                              label: widget.organizationName!,
                              onTap: () => navigateToOrgLevel(
                                    context,
                                    routeName: orgOrganizationRouteName(
                                        widget.organizationId),
                                    fallback: (_) => OrganizationWorkspacesPage(
                                      repository: _organizations,
                                      organizationId: widget.organizationId,
                                    ),
                                  ),
                            ),
                            if (widget.channelName != 'All rooms')
                              (label: data.channelName, onTap: null),
                          ]),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            NotedChip(
                                _room == null
                                    ? 'All rooms'
                                    : (rooms[_room] ?? 'Room'),
                                selected: _room != null,
                                caret: true,
                                onTap: () => _pickFilter<String>(
                                      title: 'Filter by room',
                                      allLabel: 'All rooms',
                                      current: _room,
                                      choices: rooms,
                                      onSelected: (v) => _room = v,
                                    )),
                            NotedChip(
                                _assignee == null
                                    ? 'All assignees'
                                    : (data.members[_assignee] ?? 'Assignee'),
                                selected: _assignee != null,
                                caret: true,
                                onTap: () => _pickFilter<String>(
                                      title: 'Filter by assignee',
                                      allLabel: 'All assignees',
                                      current: _assignee,
                                      choices: data.members,
                                      onSelected: (v) => _assignee = v,
                                    )),
                            NotedChip(
                                _status == null
                                    ? 'All statuses'
                                    : _status!.label,
                                selected: _status != null,
                                caret: true,
                                onTap: () =>
                                    _pickFilter<OrganizationTaskStatus>(
                                      title: 'Filter by status',
                                      allLabel: 'All statuses',
                                      current: _status,
                                      choices: {
                                        for (final s
                                            in OrganizationTaskStatus.values)
                                          s: s.label,
                                      },
                                      onSelected: (v) => _status = v,
                                    )),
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
                        OrgProgressPanel(
                            progress: progress, overdue: data.data.overdue),
                        if (_room == null && roomSummaries.length > 1) ...[
                          NotedSection(title: 'Rooms', children: [
                            for (final summary in roomSummaries)
                              OrgRoomProgressTile(
                                name: rooms[summary.roomId] ?? 'Room',
                                summary: summary,
                                onTap: () =>
                                    _changeFilter(() => _room = summary.roomId),
                              ),
                          ]),
                        ],
                        const NotedSection(title: 'Tasks'),
                        if (data.data.tasks.isEmpty)
                          NotedStatus.empty('No tasks match',
                              actionLabel: hasFilters ? 'Reset filters' : null,
                              onAction: hasFilters
                                  ? () => _changeFilter(() {
                                        _room = null;
                                        _assignee = null;
                                        _status = null;
                                      })
                                  : null)
                        else
                          NotedSection(
                            children: [
                              for (final task in data.data.tasks)
                                TaskRow(task,
                                    details: [
                                      rooms[task.roomId],
                                      data.members[task.assigneeId],
                                    ],
                                    onTap: () => _open(task)),
                            ],
                          ),
                        if (data.start > 0 ||
                            data.start + _pageSize < data.data.taskCount) ...[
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
                                onPressed: data.start + _pageSize >=
                                        data.data.taskCount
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
              ));
  }
}
