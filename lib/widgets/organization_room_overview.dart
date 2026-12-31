import 'dart:async';

import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/app_tokens.dart';
import 'noted_ui.dart';
import 'organization_ui.dart';
import 'reference_icon.dart';

/// The room's next tasks and latest notes, each with a way to the full list.
/// The lists load and refresh on their own. The links to the full pages are
/// always there, so a failed request never hides the room's content.
class OrgRoomOverview extends StatefulWidget {
  const OrgRoomOverview({
    super.key,
    required this.roomId,
    required this.tasks,
    required this.notes,
    required this.onOpenTask,
    required this.onOpenNote,
    required this.onAllTasks,
    required this.onAllNotes,
  });

  final String roomId;
  final OrganizationTaskRepository tasks;
  final RoomNoteRepository notes;
  final ValueChanged<OrganizationTask> onOpenTask;
  final ValueChanged<NoteModel> onOpenNote;
  final VoidCallback onAllTasks;
  final VoidCallback onAllNotes;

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
    unawaited(_realtime?.dispose());
    super.dispose();
  }

  void _refresh() {
    _tasks = widget.tasks.nextUp(widget.roomId)..ignore();
    _notes = widget.notes.recent()..ignore();
  }

  void _refreshIfVisible() {
    if (mounted &&
        widget.tasks.sameAccount &&
        ModalRoute.of(context)?.isCurrent == true) {
      setState(_refresh);
    }
  }

  String _taskDetails(BuildContext context, OrganizationTask task) {
    final due = task.dueOn;
    final today = DateUtils.dateOnly(DateTime.now());
    return [
      if (due != null)
        DateUtils.dateOnly(due).isBefore(today)
            ? 'Overdue'
            : DateUtils.isSameDay(due, today)
                ? 'Due today'
                : 'Due ${MaterialLocalizations.of(context).formatShortMonthDay(due)}',
      task.status.label,
      if (task.checklistTotal > 0)
        'Checklist ${task.checklistDone}/${task.checklistTotal}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Preview<OrganizationTask>(
            title: 'Tasks',
            items: _tasks,
            empty: 'No open tasks.',
            failure: 'Couldn’t load tasks.',
            allLabel: 'All tasks',
            onAll: widget.onAllTasks,
            itemBuilder: (task) => OrgNavTile(
              leading: const ReferenceIcon('checkSquare'),
              title: task.title,
              subtitle: _taskDetails(context, task),
              onTap: () => widget.onOpenTask(task),
            ),
          ),
          _Preview<NoteModel>(
            title: 'Notes',
            items: _notes,
            empty: 'No notes yet.',
            failure: 'Couldn’t load notes.',
            allLabel: 'All notes',
            onAll: widget.onAllNotes,
            itemBuilder: (note) => OrgNavTile(
              leading: const ReferenceIcon('notes'),
              title: note.title.trim().isEmpty ? 'Untitled note' : note.title,
              subtitle: '${note.category} · ${relativeTime(note.updatedAt)}',
              onTap: () => widget.onOpenNote(note),
            ),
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
    required this.itemBuilder,
  });

  final String title;
  final Future<List<T>> items;
  final String empty;
  final String failure;
  final String allLabel;
  final VoidCallback onAll;
  final Widget Function(T item) itemBuilder;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
        future: items,
        builder: (context, snapshot) {
          // A refresh keeps showing the previous list until the next arrives.
          final data = snapshot.data;
          final message = snapshot.hasError
              ? failure
              : data == null
                  ? 'Loading…'
                  : data.isEmpty
                      ? empty
                      : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeader(title),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(message,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              OrgSectionCard(
                children: [
                  if (!snapshot.hasError)
                    for (final item in data ?? List<T>.empty())
                      itemBuilder(item),
                  OrgNavTile(title: allLabel, onTap: onAll),
                ],
              ),
            ],
          );
        },
      );
}
