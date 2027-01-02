import 'dart:async';

import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/app_tokens.dart';
import 'noted_ui.dart';
import 'organization_ui.dart';
import 'note_card.dart';

/// The room's next tasks and latest notes. The links to the full lists stay
/// even when a request fails.
class OrgRoomOverview extends StatefulWidget {
  const OrgRoomOverview({
    super.key,
    required this.roomId,
    required this.organizationId,
    required this.tasks,
    required this.notes,
    required this.onOpenTask,
    required this.onOpenNote,
    required this.onAllTasks,
    required this.onAllNotes,
    required this.onNewTask,
    required this.onNewNote,
  });

  final String roomId, organizationId;
  final OrganizationTaskRepository tasks;
  final RoomNoteRepository notes;
  final ValueChanged<OrganizationTask> onOpenTask;
  final ValueChanged<NoteModel> onOpenNote;
  final VoidCallback onAllTasks;
  final VoidCallback onAllNotes;
  final ValueChanged<ScopeRole> onNewTask;
  final VoidCallback onNewNote;

  @override
  State<OrgRoomOverview> createState() => _OrgRoomOverviewState();
}

class _OrgRoomOverviewState extends State<OrgRoomOverview>
    with WidgetsBindingObserver {
  late Future<List<OrganizationTask>> _tasks;
  late Future<List<NoteModel>> _notes;
  OrganizationRealtimeSubscription? _realtime;
  Timer? _timer;
  bool _wasCovered = false;
  StreamSubscription<bool>? _changes;
  Timer? _later;

  /// Names for the pictures beside the tasks. A row works without them.
  Map<String, String> _names = const {};

  /// Unknown until the server answers. Until then nothing can be changed.
  ScopeRole? _role;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _realtime = OrganizationRealtimeSubscription(
      channelName: 'room-overview-${widget.roomId}',
      watches: [
        for (final table in const [
          'organization_tasks',
          'organization_room_notes',
        ])
          (
            table: table,
            filterColumn: 'room_id',
            filterValue: widget.roomId,
          ),
      ],
      onInvalidate: _refreshIfVisible,
    );
    _timer =
        Timer.periodic(const Duration(seconds: 20), (_) => _refreshIfVisible());
    _changes = OrganizationTaskRepository.changes.listen((leaving) {
      _later?.cancel();
      _later = Timer(leaving ? const Duration(seconds: 1) : Duration.zero,
          _refreshIfVisible);
    });
  }

  // Tasks and notes are edited on pages pushed above this one.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.isCurrent == false;
    if (_wasCovered && !covered && widget.tasks.sameAccount) _refresh();
    _wasCovered = covered;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshIfVisible();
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
    _tasks = widget.tasks.nextUp(widget.roomId)..ignore();
    unawaited(_loadNames(_tasks));
    _notes = widget.notes.recent()..ignore();
    unawaited(_loadRole());
  }

  Future<void> _loadNames(Future<List<OrganizationTask>> loading) async {
    try {
      final tasks = await loading;
      if (tasks.every((task) =>
          task.assigneeId == null || _names.containsKey(task.assigneeId))) {
        return;
      }
      final members =
          await OrganizationRepository().members(widget.organizationId);
      if (mounted) {
        setState(() => _names = {for (final m in members) m.userId: m.name});
      }
    } catch (_) {
      // The pictures then show no initials.
    }
  }

  Future<void> _loadRole() async {
    ScopeRole? role;
    try {
      role = await widget.tasks.role(widget.roomId);
    } catch (_) {
      return; // Keeps what it knew. The server checks every change anyway.
    }
    if (mounted && role != _role) setState(() => _role = role);
  }

  void _refreshIfVisible() {
    if (mounted &&
        widget.tasks.sameAccount &&
        ModalRoute.of(context)?.isCurrent == true) {
      setState(_refresh);
    }
  }

  bool get _mayAdd => _role == ScopeRole.manager || _role == ScopeRole.member;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Preview<OrganizationTask>(
            title: 'Tasks',
            items: _tasks,
            empty: 'No open tasks.',
            failure: 'Couldn’t load tasks. Trying again shortly.',
            allLabel: 'All tasks',
            onAll: widget.onAllTasks,
            newLabel: 'New task',
            onNew: _mayAdd ? () => widget.onNewTask(_role!) : null,
            itemBuilder: (task) => TaskRow(task,
                assignee: _names[task.assigneeId],
                leaves: true,
                setDone: !task.mayFinish(_role, widget.tasks.userId)
                    ? null
                    : (done, {required leaving}) => widget.tasks.setDone(
                        task.id, done,
                        before: task.status, leaving: leaving),
                onTap: () => widget.onOpenTask(task)),
          ),
          _Preview<NoteModel>(
            title: 'Notes',
            items: _notes,
            empty: 'No notes yet.',
            failure: 'Couldn’t load notes. Trying again shortly.',
            allLabel: 'All notes',
            onAll: widget.onAllNotes,
            newLabel: 'New note',
            onNew: _mayAdd ? widget.onNewNote : null,
            itemsBuilder: (notes) =>
                NoteCards(notes, onOpen: (note, _) => widget.onOpenNote(note)),
          ),
        ],
      );
}

class _Preview<T> extends StatelessWidget {
  const _Preview({
    required this.title,
    required this.items,
    required this.empty,
    required this.failure,
    required this.allLabel,
    required this.onAll,
    required this.newLabel,
    required this.onNew,
    this.itemBuilder,
    this.itemsBuilder,
  });

  final String title;
  final Future<List<T>> items;
  final String empty;
  final String failure;
  final String allLabel;
  final VoidCallback onAll;
  final String newLabel;

  /// Null for people who can only read.
  final VoidCallback? onNew;

  /// Either one row at a time, or all of them together.
  final Widget Function(T item)? itemBuilder;
  final Widget Function(List<T> items)? itemsBuilder;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
        future: items,
        builder: (context, snapshot) {
          // A refresh keeps showing the previous list until the next arrives.
          final data = snapshot.data;
          final message = snapshot.hasError
              ? failure
              : data == null
                  ? 'Loading ${title.toLowerCase()}…'
                  : data.isEmpty
                      ? empty
                      : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NotedSection(
                  title: title,
                  action: onNew == null ? null : newLabel,
                  onAction: onNew),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(message,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              if (itemsBuilder != null &&
                  !snapshot.hasError &&
                  data != null &&
                  data.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: itemsBuilder!(data)),
              NotedSection(
                children: [
                  if (itemBuilder != null && !snapshot.hasError)
                    for (final item in data ?? List<T>.empty())
                      itemBuilder!(item),
                  NotedRow(title: allLabel, onTap: onAll),
                ],
              ),
            ],
          );
        },
      );
}
