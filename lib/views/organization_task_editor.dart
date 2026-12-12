import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

Future<bool> editOrganizationTask(
  BuildContext context, {
  required OrganizationTaskRepository repository,
  required String roomId,
  required bool mayAssign,
  OrganizationTask? task,
}) async {
  final notes = await RoomNoteRepository(roomId).list();
  final assignees = mayAssign
      ? await repository.eligibleAssignees(roomId)
      : const <String, String>{};
  if (!context.mounted || !repository.sameAccount) return false;
  final draft = await showDialog<OrganizationTaskDraft>(
    context: context,
    builder: (_) => _TaskEditor(
        task: task, notes: notes, assignees: assignees, mayAssign: mayAssign),
  );
  if (draft == null || !context.mounted || !repository.sameAccount) {
    return false;
  }
  await repository.save(roomId, draft, existing: task, assign: mayAssign);
  if (context.mounted) {
    notedToast(context, task == null ? 'Task created.' : 'Task saved.');
  }
  return true;
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.task,
    required this.notes,
    required this.assignees,
    required this.mayAssign,
  });

  final OrganizationTask? task;
  final List<NoteModel> notes;
  final Map<String, String> assignees;
  final bool mayAssign;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  final _form = GlobalKey<FormState>();
  late String _title = widget.task?.title ?? '';
  late String _description = widget.task?.description ?? '';
  late String? _assignee = widget.assignees.containsKey(widget.task?.assigneeId)
      ? widget.task?.assigneeId
      : null;
  late String? _note = widget.task?.noteId;
  late DateTime? _due = widget.task?.dueOn;

  Future<void> _chooseDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final due = await showDatePicker(
      context: context,
      initialDate: _due ?? today,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (mounted && due != null) setState(() => _due = due);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.task == null ? 'New task' : 'Edit task'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                initialValue: _title,
                autofocus: true,
                maxLength: 200,
                decoration: const InputDecoration(labelText: 'Task title'),
                onChanged: (value) => _title = value,
                validator: (value) =>
                    _title.trim().isEmpty ? 'Enter a task title.' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: _description,
                minLines: 2,
                maxLines: 4,
                maxLength: 10000,
                decoration: const InputDecoration(labelText: 'Description'),
                onChanged: (value) => _description = value,
              ),
              const SizedBox(height: 12),
              if (widget.mayAssign) ...[
                DropdownButtonFormField<String>(
                  initialValue: _assignee,
                  isExpanded: true,
                  icon: const ReferenceIcon('downArrow', size: 16),
                  decoration: const InputDecoration(labelText: 'Assignee'),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Unassigned')),
                    for (final item in widget.assignees.entries)
                      DropdownMenuItem(
                          value: item.key,
                          child: Text(item.value,
                              overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (value) => _assignee = value,
                ),
                const SizedBox(height: 14),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Only room managers can assign or reassign tasks.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
              DropdownButtonFormField<String>(
                initialValue: _note,
                isExpanded: true,
                icon: const ReferenceIcon('downArrow', size: 16),
                decoration:
                    const InputDecoration(labelText: 'Linked room note'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('No note')),
                  if (widget.task?.noteId != null &&
                      !widget.notes
                          .any((note) => note.noteId == widget.task!.noteId))
                    DropdownMenuItem(
                      value: widget.task!.noteId,
                      child: const Text('Unavailable room note'),
                    ),
                  for (final note in widget.notes)
                    DropdownMenuItem(
                        value: note.noteId,
                        child: Text(
                            note.title.trim().isEmpty ? 'Untitled' : note.title,
                            overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (value) => _note = value,
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const ReferenceIcon('cal'),
                title: Text(_due == null
                    ? 'Set due date'
                    : MaterialLocalizations.of(context)
                        .formatMediumDate(_due!)),
                onTap: _chooseDate,
                trailing: _due == null
                    ? null
                    : IconButton(
                        tooltip: 'Clear due date',
                        icon: const ReferenceIcon('x', size: 16),
                        onPressed: () => setState(() => _due = null),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (_form.currentState!.validate()) {
                Navigator.pop(
                    context,
                    OrganizationTaskDraft(
                      title: _title,
                      description: _description,
                      assigneeId: _assignee,
                      noteId: _note,
                      dueOn: _due,
                    ));
              }
            },
            child: const Text('Save'),
          ),
        ],
      );
}
