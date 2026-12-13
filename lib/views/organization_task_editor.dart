import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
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
  final draft = await Navigator.of(context).push<OrganizationTaskDraft>(
    MaterialPageRoute(
      builder: (_) => _TaskEditorPage(
          task: task, notes: notes, assignees: assignees, mayAssign: mayAssign),
    ),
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

class _TaskEditorPage extends StatefulWidget {
  const _TaskEditorPage({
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
  State<_TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends State<_TaskEditorPage> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.task?.title);
  late final _description = TextEditingController(text: widget.task?.description);
  late String? _assignee = widget.assignees.containsKey(widget.task?.assigneeId)
      ? widget.task?.assigneeId
      : null;
  late String? _note = widget.task?.noteId;
  late DateTime? _due = widget.task?.dueOn;
  late bool _titleValid = _title.text.trim().isNotEmpty;

  bool get _creating => widget.task == null;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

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

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      OrganizationTaskDraft(
        title: _title.text,
        description: _description.text,
        assigneeId: _assignee,
        noteId: _note,
        dueOn: _due,
      ),
    );
  }

  Widget _dropdownLabel(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurface)),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_creating ? 'New task' : 'Edit task'),
          actions: [
            TextButton(
              onPressed: _titleValid ? _submit : null,
              child: Text(_creating ? 'Create task' : 'Save changes'),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
              child: Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(AppSpacing.gutter),
                  children: [
                    OrgField(
                      controller: _title,
                      label: 'Task title',
                      autofocus: true,
                      maxLength: 200,
                      onChanged: (value) =>
                          setState(() => _titleValid = value.trim().isNotEmpty),
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? 'Enter a task title.'
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    OrgField(
                      controller: _description,
                      label: 'Description',
                      minLines: 3,
                      maxLines: 6,
                      maxLength: 10000,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    if (widget.mayAssign) ...[
                      _dropdownLabel('Assignee'),
                      DropdownButtonFormField<String>(
                        initialValue: _assignee,
                        isExpanded: true,
                        icon: const ReferenceIcon('chevronDown', size: 16),
                        items: [
                          const DropdownMenuItem(
                              value: null, child: Text('Unassigned')),
                          for (final item in widget.assignees.entries)
                            DropdownMenuItem(
                                value: item.key,
                                child: Text(item.value,
                                    overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (value) => setState(() => _assignee = value),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                    ] else ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                        child: Text(
                          'Only room managers can assign or reassign tasks.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                    _dropdownLabel('Linked room note'),
                    DropdownButtonFormField<String>(
                      initialValue: _note,
                      isExpanded: true,
                      icon: const ReferenceIcon('chevronDown', size: 16),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('No note')),
                        if (widget.task?.noteId != null &&
                            !widget.notes.any(
                                (note) => note.noteId == widget.task!.noteId))
                          DropdownMenuItem(
                            value: widget.task!.noteId,
                            child: const Text('Unavailable room note'),
                          ),
                        for (final note in widget.notes)
                          DropdownMenuItem(
                              value: note.noteId,
                              child: Text(
                                  note.title.trim().isEmpty
                                      ? 'Untitled'
                                      : note.title,
                                  overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (value) => setState(() => _note = value),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    OrgSectionCard(
                      children: [
                        OrgNavTile(
                          leading: const ReferenceIcon('cal'),
                          title: _due == null
                              ? 'Set due date'
                              : MaterialLocalizations.of(context)
                                  .formatMediumDate(_due!),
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
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
