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
import 'organization_task_page.dart';

class OrganizationChannelProgressPage extends StatefulWidget {
  const OrganizationChannelProgressPage({
    super.key,
    required this.organizationId,
    required this.channelId,
  });

  final String organizationId;
  final String channelId;

  @override
  State<OrganizationChannelProgressPage> createState() =>
      _OrganizationChannelProgressPageState();
}

typedef _Dashboard = ({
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

  Widget _filter<T>({
    required String label,
    required String all,
    T? value,
    required Map<T, String> choices,
    required ValueChanged<T?> onChanged,
  }) =>
      SizedBox(
        width: 216,
        child: DropdownButtonFormField<T>(
          key: ValueKey((label, value)),
          decoration: InputDecoration(labelText: label),
          initialValue: choices.containsKey(value) ? value : null,
          isExpanded: true,
          hint: Text(value == null ? all : 'Unavailable'),
          items: [
            DropdownMenuItem<T>(value: null, child: Text(all)),
            for (final choice in choices.entries)
              DropdownMenuItem<T>(
                  value: choice.key,
                  child: Text(choice.value, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: onChanged,
        ),
      );

  Widget _metric(String label, int value) => Semantics(
        label: '$label, $value',
        excludeSemantics: true,
        child: SizedBox(
          width: 110,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$value', style: Theme.of(context).textTheme.headlineSmall),
            Text(label),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Channel progress')),
      body: Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: !_tasks.sameAccount
            ? const Text('Sign in to view channel progress.')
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
                    return const Text('This channel is unavailable.');
                  }
                  final progress = data.data.progress;
                  final rooms = {
                    for (final room in data.rooms) room.id: room.name
                  };
                  final percent = progress.completionPercent;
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
                        Wrap(spacing: 12, runSpacing: 8, children: [
                          _filter(
                              label: 'Room',
                              all: 'All rooms',
                              value: _room,
                              choices: rooms,
                              onChanged: (value) =>
                                  _changeFilter(() => _room = value)),
                          _filter(
                              label: 'Assignee',
                              all: 'All assignees',
                              value: _assignee,
                              choices: data.members,
                              onChanged: (value) =>
                                  _changeFilter(() => _assignee = value)),
                          _filter(
                              label: 'Status',
                              all: 'All statuses',
                              value: _status,
                              choices: {
                                for (final status
                                    in OrganizationTaskStatus.values)
                                  status: status.label
                              },
                              onChanged: (value) =>
                                  _changeFilter(() => _status = value)),
                        ]),
                        const SizedBox(height: 24),
                        Wrap(spacing: 12, runSpacing: 12, children: [
                          _metric('Active tasks', progress.total),
                          _metric('To Do', progress.todo),
                          _metric('In Progress', progress.inProgress),
                          _metric('Completed', progress.completed),
                        ]),
                        const SizedBox(height: 16),
                        Text(
                            '${percent.toStringAsFixed(percent % 1 == 0 ? 0 : 1)}% complete'),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: percent / 100),
                        const Divider(height: 32),
                        if (data.data.tasks.isEmpty)
                          const Text('No tasks match.'),
                        for (final task in data.data.tasks)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(task.title),
                            subtitle: Text(
                                '${rooms[task.roomId] ?? 'Room'} · ${task.status.label}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _open(task),
                          ),
                        if (data.start > 0 ||
                            data.start + _pageSize < progress.total)
                          Wrap(spacing: 8, children: [
                            TextButton(
                                onPressed: data.start == 0
                                    ? null
                                    : () => setState(() {
                                          _start = data.start - _pageSize;
                                          _refresh();
                                        }),
                                child: const Text('Previous')),
                            TextButton(
                                onPressed:
                                    data.start + _pageSize >= progress.total
                                        ? null
                                        : () => setState(() {
                                              _start = data.start + _pageSize;
                                              _refresh();
                                            }),
                                child: const Text('Next')),
                          ]),
                      ],
                    ),
                  );
                },
              ),
      )),
    );
  }
}
