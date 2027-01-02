import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/error_messages.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';
import 'organization_task_editor.dart';
import 'organization_task_page.dart';

typedef _RoomTasksData = ({
  ScopeRole? role,
  List<OrganizationTask> tasks,
  Map<String, String> names,
});

class RoomTasksPage extends StatefulWidget {
  const RoomTasksPage({
    super.key,
    required this.roomId,
    required this.organizationId,
    this.roomName,
    this.roomLabel,
    this.breadcrumb,
  });

  final String roomId;
  final String organizationId;
  final String? roomName;
  final String? roomLabel;

  /// Ancestor breadcrumb segments (organization, channel) shown above the
  /// heading, each able to navigate back to that level. Falls back to a
  /// plain, non-interactive [roomLabel] when not provided.
  final List<OrgBreadcrumbSegment>? breadcrumb;

  @override
  State<RoomTasksPage> createState() => _RoomTasksPageState();
}

class _RoomTasksPageState extends State<RoomTasksPage>
    with WidgetsBindingObserver {
  final _repository = OrganizationTaskRepository();
  late Future<_RoomTasksData> _snapshot;
  OrganizationTaskStatus? _status;
  bool _onlyMine = false;
  bool _showArchived = false;
  Future<List<OrganizationTask>>? _archivedFuture;
  Timer? _timer;
  OrganizationRealtimeSubscription? _realtime;
  int _loadGen = 0;
  bool _busy = false;
  StreamSubscription<bool>? _changes;
  Timer? _later;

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
    _changes = OrganizationTaskRepository.changes.listen((leaving) {
      _later?.cancel();
      _later = Timer(leaving ? const Duration(seconds: 1) : Duration.zero, () {
        if (mounted && !_busy && _repository.sameAccount) setState(_refresh);
      });
    });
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
    _later?.cancel();
    unawaited(_changes?.cancel());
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

  Future<_RoomTasksData> _load() async {
    final status = _status;
    final role = await _repository.role(widget.roomId);
    if (role == null) {
      return (
        role: null,
        tasks: const <OrganizationTask>[],
        names: const <String, String>{},
      );
    }
    final tasks = await _repository.list(widget.roomId, status: status);
    var names = const <String, String>{};
    if (tasks.any((t) => t.assigneeId != null)) {
      try {
        final members =
            await OrganizationRepository().members(widget.organizationId);
        names = {for (final m in members) m.userId: m.name};
      } catch (_) {
        names = const <String, String>{};
      }
    }
    return (role: role, tasks: tasks, names: names);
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

  void _toggleArchived() {
    setState(() {
      _showArchived = !_showArchived;
      if (_showArchived) {
        _archivedFuture = _repository.listArchived(widget.roomId);
      }
    });
  }

  Future<void> _restore(OrganizationTask task) async {
    if (_busy || !_repository.sameAccount) return;
    setState(() => _busy = true);
    try {
      await _repository.restore(task.id);
      if (mounted) notedToast(context, 'Task restored.');
    } catch (error) {
      if (mounted) {
        notedToast(context,
            friendlyError(error, fallback: "Couldn't restore this task."));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
          _archivedFuture = _repository.listArchived(widget.roomId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    final uid = _repository.userId;
    return NotedPage(
        title: 'Tasks',
        actions: [
          FutureBuilder<_RoomTasksData>(
              future: _repository.sameAccount ? _snapshot : null,
              builder: (_, snapshot) => switch (snapshot.data?.role) {
                    null || ScopeRole.viewer => const SizedBox.shrink(),
                    final role => IconButton(
                        tooltip: 'New task',
                        onPressed: _busy ? null : () => _create(role),
                        icon: const ReferenceIcon('plus')),
                  }),
        ],
        body: !_repository.sameAccount
            ? const Padding(
                padding: EdgeInsets.all(AppSpacing.gutter),
                child: Text('Sign in to view tasks.'),
              )
            : FutureBuilder<_RoomTasksData>(
                future: _snapshot,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        child: NotedStatus.error('Couldn’t load tasks.',
                            onRetry: () => setState(_refresh)));
                  }
                  if (!snapshot.hasData) {
                    return const NotedStatus.loading('Loading tasks');
                  }
                  final data = snapshot.data!;
                  final role = data.role;
                  if (role == null) {
                    return const Padding(
                      padding: EdgeInsets.all(AppSpacing.gutter),
                      child: NotedStatus.empty('Room unavailable',
                          message: 'This room is no longer available.'),
                    );
                  }
                  final hasAssignedToMe =
                      uid != null && data.tasks.any((t) => t.assigneeId == uid);
                  final visibleTasks = _onlyMine && uid != null
                      ? data.tasks.where((t) => t.assigneeId == uid).toList()
                      : data.tasks;

                  return RefreshIndicator(
                    onRefresh: () async {
                      setState(_refresh);
                      await _snapshot.then<void>((_) {},
                          onError: (Object _) {});
                    },
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter,
                          AppSpacing.sm, AppSpacing.gutter, 40),
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        OrgBreadcrumb([
                          ...?widget.breadcrumb,
                          if (widget.roomName != null)
                            (
                              label: widget.roomName!,
                              onTap: () => Navigator.maybePop(context)
                            )
                          else if (widget.roomLabel != null)
                            (label: widget.roomLabel!, onTap: null),
                        ]),
                        if (role == ScopeRole.viewer)
                          const NotedStatus.notice('View only'),
                        const SizedBox(height: 16),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          NotedChip('All statuses',
                              selected: _status == null,
                              onTap: () => setState(() {
                                    _status = null;
                                    _refresh();
                                  })),
                          for (final status in OrganizationTaskStatus.values)
                            NotedChip(status.label,
                                selected: _status == status,
                                onTap: () => setState(() {
                                      _status = status;
                                      _refresh();
                                    })),
                          if (hasAssignedToMe || _onlyMine)
                            NotedChip('Assigned to me',
                                selected: _onlyMine,
                                onTap: () =>
                                    setState(() => _onlyMine = !_onlyMine)),
                        ]),
                        const SizedBox(height: 16),
                        if (visibleTasks.isEmpty)
                          NotedStatus.empty(
                              _status == null && !_onlyMine
                                  ? 'No tasks yet'
                                  : 'No matching tasks',
                              actionLabel: (_status != null || _onlyMine)
                                  ? 'Clear filters'
                                  : (role != ScopeRole.viewer
                                      ? 'New task'
                                      : null),
                              onAction: (_status != null || _onlyMine)
                                  ? () => setState(() {
                                        _status = null;
                                        _onlyMine = false;
                                        _refresh();
                                      })
                                  : (role != ScopeRole.viewer && !_busy
                                      ? () => _create(role)
                                      : null)),
                        if (visibleTasks.isNotEmpty)
                          NotedSection(children: [
                            for (final task in visibleTasks)
                              TaskRow(task,
                                  details: [
                                    if (task.assigneeId != null)
                                      data.names[task.assigneeId!] ?? 'Member'
                                  ],
                                  leaves: _status != null &&
                                      _status !=
                                          OrganizationTaskStatus.completed,
                                  setDone: !task.mayFinish(role, uid)
                                      ? null
                                      : (done, {required leaving}) =>
                                          _repository.setDone(task.id, done,
                                              before: task.status,
                                              leaving: leaving),
                                  onTap: () => _open(task)),
                          ]),
                        if (role != ScopeRole.viewer) ...[
                          NotedSection(
                              title: 'Archived',
                              action: _showArchived ? 'Hide' : 'Show',
                              onAction: _toggleArchived),
                          if (_showArchived)
                            FutureBuilder<List<OrganizationTask>>(
                              future: _archivedFuture,
                              builder: (context, archivedSnapshot) {
                                if (archivedSnapshot.hasError) {
                                  return NotedStatus.error(
                                      'Couldn’t load archived tasks.',
                                      onRetry: _toggleArchived);
                                }
                                if (!archivedSnapshot.hasData) {
                                  return const NotedStatus.loading(
                                      'Loading archived tasks');
                                }
                                final archived = archivedSnapshot.data!;
                                if (archived.isEmpty) {
                                  return const Padding(
                                    padding: EdgeInsets.only(bottom: 8),
                                    child: Text('No archived tasks.'),
                                  );
                                }
                                return NotedSection(
                                  children: [
                                    for (final task in archived)
                                      NotedRow(
                                          title: task.title,
                                          trailing: TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _restore(task),
                                            child: const Text('Restore'),
                                          )),
                                  ],
                                );
                              },
                            ),
                        ],
                      ],
                    ),
                  );
                },
              ));
  }
}
