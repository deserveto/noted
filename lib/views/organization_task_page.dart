import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/pen_line.dart';
import '../widgets/text_controller_scope.dart';
import '../utils/app_tokens.dart';
import 'add_edit_note_page.dart';
import 'organization_hierarchy_page.dart';
import 'organization_task_editor.dart';

class OrganizationTaskPage extends StatefulWidget {
  const OrganizationTaskPage({
    super.key,
    required this.taskId,
    required this.roomId,
    required this.organizationId,
  });

  final String taskId;
  final String roomId;
  final String organizationId;

  @override
  State<OrganizationTaskPage> createState() => _OrganizationTaskPageState();
}

typedef _TaskDetails = ({
  OrganizationTask task,
  ScopeRole role,
  List<TaskChecklistItem> checklist,
  Map<String, String> names,

  /// Where the task lives. Null when that could not be read.
  OrganizationScope? room,
});

enum _ItemAction { rename, remove }

class _OrganizationTaskPageState extends State<OrganizationTaskPage>
    with WidgetsBindingObserver {
  final _repository = OrganizationTaskRepository();
  late Future<_TaskDetails?> _details;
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
      channelName: 'org-task-${widget.taskId}',
      watches: [
        (
          table: 'organization_tasks',
          filterColumn: 'id',
          filterValue: widget.taskId,
        ),
        (
          table: 'organization_task_checklist',
          filterColumn: 'task_id',
          filterValue: widget.taskId,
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
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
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
    _details = _load().then((value) {
      if (gen != _loadGen) throw StateError('Stale refresh');
      return value;
    });
    _details.ignore();
  }

  Future<_TaskDetails?> _load() async {
    final task = await _repository.find(widget.taskId);
    if (task == null || task.roomId != widget.roomId) return null;
    final role = await _repository.role(task.roomId);
    if (role == null) return null;
    final checklist = await _repository.checklist(task.id);
    final organizations = OrganizationRepository();
    final members = await organizations.members(widget.organizationId);
    OrganizationScope? room;
    try {
      room = (await organizations.rooms(widget.organizationId))
          .where((room) => room.id == widget.roomId)
          .firstOrNull;
    } catch (_) {
      // The task is worth showing without its room's name.
    }
    return (
      room: room,
      task: task,
      role: role,
      checklist: checklist,
      names: {for (final member in members) member.userId: member.name}
    );
  }

  bool _mayEdit(_TaskDetails data) =>
      data.role == ScopeRole.manager ||
      (data.role == ScopeRole.member &&
          data.task.creatorId == _repository.userId);

  bool _mayProgress(_TaskDetails data) =>
      data.task.mayFinish(data.role, _repository.userId);

  /// Runs [operation], showing a friendly message on failure. Returns
  /// whether it completed without error, so callers can decide whether a
  /// follow-up action (like offering Undo) still makes sense.
  Future<bool> _run(Future<void> Function() operation) async {
    if (_busy || !_repository.sameAccount) return false;
    setState(() => _busy = true);
    var succeeded = false;
    try {
      await operation();
      succeeded = true;
    } on PostgrestException catch (error) {
      if (mounted) {
        notedToast(
            context,
            switch (error.code) {
              '40001' => 'This task changed. Review it and try again.',
              '42501' => 'This task or action is no longer available.',
              _ => 'Couldn’t save this task change. Try again.',
            });
      }
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Couldn’t complete this task action. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
    return succeeded;
  }

  Future<void> _archive() async {
    final page = Navigator.of(context).context;
    await _run(() async {
      await _repository.archive(widget.taskId);
      if (!mounted) return;
      Navigator.pop(context);
      if (!page.mounted) return;
      notedToast(page, 'Task archived', undo: () async {
        try {
          await _repository.restore(widget.taskId);
        } catch (_) {
          if (page.mounted) notedToast(page, 'Couldn’t restore this task.');
        }
      });
    });
  }

  Future<void> _editChecklist([TaskChecklistItem? item]) async {
    final value = await showNotedSheet<String>(context,
        title: item == null ? 'New checklist item' : 'Rename checklist item',
        builder: (_) => TextControllerScope(
            text: item?.title ?? '',
            builder: (_, controller) => StatefulBuilder(
                builder: (context, setSheet) =>
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      NotedField(
                          controller: controller,
                          label: 'Checklist item',
                          autofocus: true,
                          maxLength: 200,
                          onChanged: (_) => setSheet(() {})),
                      const SizedBox(height: 20),
                      NotedButton('Save',
                          onPressed: controller.text.trim().isEmpty
                              ? null
                              : () => Navigator.pop(
                                  context, controller.text.trim())),
                    ]))));
    if (value == null || !mounted) return;
    await _run(() => _repository.changeChecklist(
        widget.taskId, TaskChecklistAction.save,
        itemId: item?.id, title: value));
  }

  Future<void> _checklistAction(
      TaskChecklistItem item, _ItemAction action) async {
    if (action == _ItemAction.rename) {
      await _editChecklist(item);
      return;
    }
    final removed = await _run(() => _repository.changeChecklist(
        widget.taskId, TaskChecklistAction.delete,
        itemId: item.id));
    if (removed && mounted) {
      notedToast(
        context,
        'Checklist item removed.',
        undo: () =>
            _run(() => _repository.restoreChecklistItem(widget.taskId, item)),
      );
    }
  }

  Future<void> _openNote(String noteId) async {
    await _run(() async {
      final room = RoomNoteRepository(widget.roomId);
      final note = await room.find(noteId);
      if (!mounted) return;
      if (note == null) {
        notedToast(context, 'The linked room note is unavailable.');
        return;
      }
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => AddEditNotePage(
                note: note,
                roomNotes: room,
                organizationId: widget.organizationId,
              )));
    });
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    return FutureBuilder(
        future: _repository.sameAccount ? _details : null,
        builder: (context, snapshot) {
          final data = snapshot.data;
          return NotedPage(
              title: data?.task.title ?? 'Task',
              titleInBody: data != null,
              actions: [
                if (data != null && _mayEdit(data))
                  NotedMenuButton<bool>(
                      tooltip: 'Manage task',
                      enabled: !_busy,
                      options: const [
                        NotedOption(false, 'Edit task'),
                        NotedOption(true, 'Archive task', danger: true),
                      ],
                      onSelected: (archive) => archive
                          ? _archive()
                          : _run(() async {
                              await editOrganizationTask(context,
                                  repository: _repository,
                                  roomId: data.task.roomId,
                                  mayAssign: data.role == ScopeRole.manager,
                                  task: data.task);
                            })),
              ],
              body: !_repository.sameAccount
                  ? const NotedStatus.empty('Sign in to view this task')
                  : snapshot.hasError
                      ? Padding(
                          padding: const EdgeInsets.all(AppSpacing.gutter),
                          child: NotedStatus.error('Couldn’t load this task.',
                              onRetry: () => setState(_refresh)))
                      : data != null
                          ? _content(data)
                          : snapshot.connectionState == ConnectionState.waiting
                              ? const NotedStatus.loading('Loading task')
                              : const NotedStatus.empty('Task unavailable',
                                  message:
                                      'This task may have been archived or your access changed.'));
        });
  }

  Widget _content(_TaskDetails data) {
    final theme = Theme.of(context);
    final task = data.task;
    final mayEdit = _mayEdit(data);
    final mayProgress = _mayProgress(data);
    final done = data.checklist.where((item) => item.completed).length;
    final completed = task.status == OrganizationTaskStatus.completed;
    return RefreshIndicator(
        onRefresh: () async {
          setState(_refresh);
          await _details.then<void>((_) {}, onError: (Object _) {});
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.gutter, 0, AppSpacing.gutter, 40),
            children: [
              NotedTitle(task.title),
              if (task.description.isNotEmpty) ...[
                Text(task.description, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 16),
              ],
              if (mayProgress)
                NotedPickerField<OrganizationTaskStatus>(
                    label: 'Status',
                    value: task.status,
                    options: [
                      for (final status in OrganizationTaskStatus.values)
                        NotedOption(status, status.label),
                    ],
                    onChanged: _busy
                        ? null
                        : (status) =>
                            _run(() => _repository.setStatus(task.id, status)))
              else
                NotedStatus.notice(data.role == ScopeRole.viewer
                    ? 'Status: ${task.status.label}. Viewers cannot change task progress.'
                    : 'Status: ${task.status.label}. Only the assignee or a room manager can update progress.'),
              const SizedBox(height: 16),
              NotedSection(children: [
                if (data.room case final room?)
                  NotedRow(
                      title: 'Room',
                      value: room.name,
                      onTap: () => navigateToOrgLevel(context,
                          routeName: orgRoomRouteName(room.id),
                          fallback: (_) => OrganizationHierarchyPage(
                              repository: OrganizationRepository(),
                              organizationId: widget.organizationId,
                              channelId: room.channelId,
                              roomId: room.id))),
                NotedRow(
                    title: 'Assignee',
                    value: task.assigneeId == null
                        ? 'Unassigned'
                        : data.names[task.assigneeId] ?? 'Member'),
                if (task.dueOn != null)
                  NotedRow(
                      title:
                          dueLabel(context, task.dueOn!, completed: completed),
                      danger: isOverdue(task.dueOn, completed: completed)),
                if (task.noteId != null)
                  NotedRow(
                      title: 'Open linked room note',
                      onTap: _busy ? null : () => _openNote(task.noteId!)),
              ]),
              NotedSection(
                  title: data.checklist.isEmpty
                      ? 'Checklist'
                      : 'Checklist · $done/${data.checklist.length}',
                  action: mayEdit ? 'Add item' : null,
                  onAction: _busy ? null : _editChecklist),
              if (data.checklist.isNotEmpty) ...[
                PenLine(
                    value: done / data.checklist.length,
                    semanticsLabel: 'Checklist'),
                const SizedBox(height: 8),
                NotedSection(children: [
                  for (final item in data.checklist)
                    NotedRow(
                        title: item.title,
                        struck: item.completed,
                        leading: NotedCheck(
                            label: item.title,
                            value: item.completed,
                            onChanged: !mayProgress || _busy
                                ? null
                                : (checked) => _run(() =>
                                    _repository.changeChecklist(
                                        task.id, TaskChecklistAction.toggle,
                                        itemId: item.id, completed: checked))),
                        trailing: !mayEdit
                            ? null
                            : NotedMenuButton<_ItemAction>(
                                tooltip: 'Manage ${item.title}',
                                enabled: !_busy,
                                options: const [
                                  NotedOption(_ItemAction.rename, 'Rename'),
                                  NotedOption(_ItemAction.remove, 'Remove',
                                      danger: true),
                                ],
                                onSelected: (action) =>
                                    _checklistAction(item, action))),
                ]),
              ],
              if (data.checklist.isEmpty && !mayEdit)
                Text('No checklist items', style: theme.textTheme.bodySmall),
            ]));
  }
}
