import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import 'organization_task_editor.dart';
import 'organization_task_page.dart';

class RoomTasksPage extends StatefulWidget {
  const RoomTasksPage(
      {super.key, required this.roomId, required this.organizationId});

  final String roomId;
  final String organizationId;

  @override
  State<RoomTasksPage> createState() => _RoomTasksPageState();
}

class _RoomTasksPageState extends State<RoomTasksPage>
    with WidgetsBindingObserver {
  final _repository = OrganizationTaskRepository();
  late Future<({ScopeRole? role, List<OrganizationTask> tasks})> _snapshot;
  OrganizationTaskStatus? _status;
  Timer? _timer;
  OrganizationRealtimeSubscription? _realtime;
  int _loadGen = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _realtime = OrganizationRealtimeSubscription(
      channelName: 'room-tasks-${widget.roomId}',
      watches: [
        (
          table: 'organization_tasks',
          filterColumn: 'room_id',
          filterValue: widget.roomId,
        ),
        (
          table: 'organization_room_members',
          filterColumn: 'room_id',
          filterValue: widget.roomId,
        ),
      ],
      onInvalidate: () {
        if (mounted &&
            !_busy &&
            _repository.sameAccount &&
            ModalRoute.of(context)?.isCurrent == true) {
          setState(_refresh);
        }
      },
    );
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_busy &&
          _repository.sameAccount &&
          ModalRoute.of(context)?.isCurrent == true) {
        setState(_refresh);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _repository.sameAccount) {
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

  Future<({ScopeRole? role, List<OrganizationTask> tasks})> _load() async {
    final status = _status;
    final role = await _repository.role(widget.roomId);
    return (
      role: role,
      tasks: role == null
          ? const <OrganizationTask>[]
          : await _repository.list(widget.roomId, status: status)
    );
  }

  Future<void> _create(ScopeRole role) async {
    if (_busy || !_repository.sameAccount) return;
    setState(() => _busy = true);
    try {
      await editOrganizationTask(context,
          repository: _repository,
          roomId: widget.roomId,
          mayAssign: role == ScopeRole.manager);
    } catch (_) {
      if (mounted) {
        notedToast(context,
            'Couldn’t create the task. Check your access and try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  Future<void> _open(OrganizationTask task) async {
    if (!_repository.sameAccount) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OrganizationTaskPage(
              taskId: task.id,
              organizationId: widget.organizationId,
              roomId: task.roomId,
            )));
    if (mounted) setState(_refresh);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Room tasks')),
      body: Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: !_repository.sameAccount
            ? const Text('Sign in to view tasks.')
            : FutureBuilder(
                future: _snapshot,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(24),
                        child: InlineError('Couldn’t load tasks.',
                            onRetry: () => setState(_refresh)));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final data = snapshot.data!;
                  final role = data.role;
                  if (role == null) {
                    return const Text('This room is unavailable.');
                  }
                  return RefreshIndicator(
                    onRefresh: () async {
                      setState(_refresh);
                      await _snapshot.then<void>((_) {},
                          onError: (Object _) {});
                    },
                    child: ListView(
                      padding: const EdgeInsets.all(24),
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        if (role != ScopeRole.viewer)
                          ListTile(
                              leading: const ReferenceIcon('plus'),
                              title: const Text('New task'),
                              onTap: _busy ? null : () => _create(role)),
                        Wrap(spacing: 8, children: [
                          ChoiceChip(
                              label: const Text('All statuses'),
                              selected: _status == null,
                              onSelected: (_) => setState(() {
                                    _status = null;
                                    _refresh();
                                  })),
                          for (final status in OrganizationTaskStatus.values)
                            ChoiceChip(
                                label: Text(status.label),
                                selected: _status == status,
                                onSelected: (_) => setState(() {
                                      _status = status;
                                      _refresh();
                                    })),
                        ]),
                        if (data.tasks.isEmpty)
                          const ListTile(title: Text('No tasks match.')),
                        for (final task in data.tasks)
                          ListTile(
                            title: Text(task.title),
                            subtitle: Text(task.dueOn == null
                                ? task.status.label
                                : '${task.status.label} · Due ${MaterialLocalizations.of(context).formatMediumDate(task.dueOn!)}'),
                            onTap: () => _open(task),
                          ),
                      ],
                    ),
                  );
                },
              ),
      )),
    );
  }
}
