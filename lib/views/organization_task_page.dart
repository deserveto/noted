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
import 'add_edit_note_page.dart';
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
    final members =
        await OrganizationRepository().members(widget.organizationId);
    return (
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
      data.role == ScopeRole.manager ||
      (data.role == ScopeRole.member &&
          data.task.assigneeId == _repository.userId);

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_repository.sameAccount) return;
    setState(() => _busy = true);
    try {
      await operation();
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
  }

  Future<void> _confirmArchive() async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Archive task?'),
              content: const Text(
                  'The task and its checklist will be hidden from the room and excluded from progress.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Archive')),
              ],
            ));
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await _repository.archive(widget.taskId);
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _editChecklist([TaskChecklistItem? item]) async {
    var title = item?.title ?? '';
    final form = GlobalKey<FormState>();
    final value = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(item == null
                  ? 'New checklist item'
                  : 'Rename checklist item'),
              content: Form(
                  key: form,
                  child: TextFormField(
                    autofocus: true,
                    initialValue: title,
                    maxLength: 200,
                    decoration:
                        const InputDecoration(labelText: 'Checklist item'),
                    onChanged: (value) => title = value,
                    validator: (_) =>
                        title.trim().isEmpty ? 'Enter a checklist item.' : null,
                  )),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel')),
                FilledButton(
                  onPressed: () {
                    if (form.currentState!.validate()) {
                      Navigator.pop(context, title.trim());
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            ));
    if (value == null || !mounted) return;
    await _run(() => _repository.changeChecklist(
        widget.taskId, TaskChecklistAction.save,
        itemId: item?.id, title: value));
  }

  Future<void> _checklistAction(
      TaskChecklistItem item, _ItemAction action) async {
    if (action == _ItemAction.rename) {
      await _editChecklist(item);
    } else {
      await _run(() => _repository.changeChecklist(
          widget.taskId, TaskChecklistAction.delete,
          itemId: item.id));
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
          builder: (_) => AddEditNotePage(note: note, roomNotes: room)));
    });
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Task')),
      body: Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: !_repository.sameAccount
            ? const Text('Sign in to view this task.')
            : FutureBuilder(
                future: _details,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(24),
                        child: InlineError('Couldn’t load this task.',
                            onRetry: () => setState(_refresh)));
                  }
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final data = snapshot.data;
                  if (data == null) {
                    return const Text('This task is unavailable.');
                  }
                  final task = data.task;
                  final mayEdit = _mayEdit(data);
                  final mayProgress = _mayProgress(data);
                  final done =
                      data.checklist.where((item) => item.completed).length;
                  return RefreshIndicator(
                    onRefresh: () async {
                      setState(_refresh);
                      await _details.then<void>((_) {}, onError: (Object _) {});
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24),
                      children: [
                        Text(task.title,
                            style: Theme.of(context).textTheme.headlineMedium),
                        if (task.description.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.only(top: 8, bottom: 8),
                              child: Text(task.description)),
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Assignee'),
                            subtitle: Text(task.assigneeId == null
                                ? 'Unassigned'
                                : data.names[task.assigneeId] ?? 'Member')),
                        if (task.dueOn != null)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Due date'),
                              subtitle: Text(MaterialLocalizations.of(context)
                                  .formatMediumDate(task.dueOn!))),
                        if (task.noteId != null)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Open linked room note'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap:
                                  _busy ? null : () => _openNote(task.noteId!)),
                        if (mayProgress)
                          DropdownButtonFormField<OrganizationTaskStatus>(
                            key: ValueKey(task.status),
                            decoration:
                                const InputDecoration(labelText: 'Status'),
                            initialValue: task.status,
                            items: [
                              for (final status
                                  in OrganizationTaskStatus.values)
                                DropdownMenuItem(
                                    value: status, child: Text(status.label)),
                            ],
                            onChanged: _busy
                                ? null
                                : (status) {
                                    if (status != null) {
                                      _run(() => _repository.setStatus(
                                          task.id, status));
                                    }
                                  },
                          )
                        else
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Status'),
                              subtitle: Text(task.status.label)),
                        if (mayEdit)
                          Wrap(spacing: 8, children: [
                            TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                          await editOrganizationTask(context,
                                              repository: _repository,
                                              roomId: task.roomId,
                                              mayAssign: data.role ==
                                                  ScopeRole.manager,
                                              task: task);
                                        }),
                                child: const Text('Edit task')),
                            TextButton(
                                onPressed: _busy ? null : _confirmArchive,
                                child: const Text('Archive task')),
                          ]),
                        const Divider(),
                        Text('Checklist · $done/${data.checklist.length}',
                            style: Theme.of(context).textTheme.titleMedium),
                        if (mayEdit)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.add),
                              title: const Text('Add item'),
                              onTap: _busy ? null : _editChecklist),
                        for (final item in data.checklist)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Checkbox(
                              semanticLabel: item.title,
                              value: item.completed,
                              onChanged: !mayProgress || _busy
                                  ? null
                                  : (checked) => _run(() =>
                                      _repository.changeChecklist(
                                          task.id, TaskChecklistAction.toggle,
                                          itemId: item.id, completed: checked)),
                            ),
                            title: Text(item.title),
                            trailing: !mayEdit
                                ? null
                                : PopupMenuButton<_ItemAction>(
                                    tooltip: 'Manage ${item.title}',
                                    enabled: !_busy,
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                          value: _ItemAction.rename,
                                          child: Text('Rename')),
                                      PopupMenuItem(
                                          value: _ItemAction.remove,
                                          child: Text('Remove')),
                                    ],
                                    onSelected: (action) =>
                                        _checklistAction(item, action),
                                  ),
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
