import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../repositories/room_note_repository.dart';
import '../utils/app_tokens.dart';
import '../utils/error_messages.dart';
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
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _TaskEditorPage(
          task: task,
          notes: notes,
          assignees: assignees,
          mayAssign: mayAssign,
          save: (draft) => repository.save(roomId, draft,
              existing: task, assign: mayAssign)),
    ),
  );
  if (saved == true && task == null && context.mounted) {
    notedToast(context, 'Task created');
  }
  return saved == true;
}

class _TaskEditorPage extends StatefulWidget {
  const _TaskEditorPage({
    required this.task,
    required this.notes,
    required this.assignees,
    required this.mayAssign,
    required this.save,
  });

  final OrganizationTask? task;
  final List<NoteModel> notes;
  final Map<String, String> assignees;
  final bool mayAssign;

  /// The form stays open, with everything in it, until this succeeds.
  final Future<void> Function(OrganizationTaskDraft draft) save;

  @override
  State<_TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends State<_TaskEditorPage> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.task?.title);
  late final _description =
      TextEditingController(text: widget.task?.description);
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

  bool _saving = false, _leaving = false;
  String? _error;

  bool get _changed =>
      _title.text != (widget.task?.title ?? '') ||
      _description.text != (widget.task?.description ?? '') ||
      _assignee != widget.task?.assigneeId ||
      _note != widget.task?.noteId ||
      _due != widget.task?.dueOn;

  void _leave([bool saved = false]) {
    setState(() => _leaving = true);
    Navigator.pop(context, saved);
  }

  Future<void> _back() async {
    if (_saving) return;
    final leave = !_changed ||
        await notedConfirm(context,
            title: _creating ? 'Discard this task?' : 'Discard your changes?',
            message: 'What you typed is not saved.',
            confirmLabel: 'Discard',
            cancelLabel: 'Keep writing',
            destructive: true);
    if (leave && mounted) _leave();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(OrganizationTaskDraft(
        title: _title.text,
        description: _description.text,
        assigneeId: _assignee,
        noteId: _note,
        dueOn: _due,
      ));
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error,
              fallback: 'Couldn’t save the task. Your text is still here.');
        });
      }
      return;
    }
    if (mounted) _leave(true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: _leaving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: NotedPage(
          title: _creating ? 'New task' : 'Edit task',
          actions: [
            TextButton(
                onPressed: _titleValid && !_saving ? _submit : null,
                child: Text(_saving
                    ? 'Saving…'
                    : _creating
                        ? 'Create task'
                        : 'Save changes')),
          ],
          body: Form(
              key: _form,
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
                  children: [
                    if (_error != null) ...[
                      NotedStatus.error(_error!, onRetry: _submit),
                      const SizedBox(height: 12),
                    ],
                    NotedField(
                        controller: _title,
                        label: 'Task title',
                        autofocus: true,
                        maxLength: 200,
                        onChanged: (value) => setState(
                            () => _titleValid = value.trim().isNotEmpty),
                        validator: (value) => (value ?? '').trim().isEmpty
                            ? 'Enter a task title.'
                            : null),
                    const SizedBox(height: AppSpacing.lg),
                    NotedField(
                        controller: _description,
                        label: 'Description',
                        minLines: 3,
                        maxLines: 6,
                        maxLength: 10000),
                    const SizedBox(height: AppSpacing.lg),
                    if (widget.mayAssign)
                      NotedPickerField<String?>(
                          label: 'Assignee',
                          value: _assignee,
                          options: [
                            const NotedOption(null, 'Unassigned'),
                            for (final item in widget.assignees.entries)
                              NotedOption(item.key, item.value),
                          ],
                          onChanged: (value) =>
                              setState(() => _assignee = value))
                    else
                      Text('Only room managers can assign tasks.',
                          style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: AppSpacing.lg),
                    NotedPickerField<String?>(
                        label: 'Linked room note',
                        value: _note,
                        options: [
                          const NotedOption(null, 'No note'),
                          if (widget.task?.noteId != null &&
                              !widget.notes.any(
                                  (note) => note.noteId == widget.task!.noteId))
                            NotedOption(
                                widget.task!.noteId, 'Unavailable room note'),
                          for (final note in widget.notes)
                            NotedOption(
                                note.noteId,
                                note.title.trim().isEmpty
                                    ? 'Untitled'
                                    : note.title),
                        ],
                        onChanged: (value) => setState(() => _note = value)),
                    const SizedBox(height: AppSpacing.lg),
                    NotedSection(children: [
                      NotedRow(
                          title: _due == null
                              ? 'Set due date'
                              : 'Due ${MaterialLocalizations.of(context).formatMediumDate(_due!)}',
                          onTap: _chooseDate,
                          trailing: _due == null
                              ? null
                              : IconButton(
                                  tooltip: 'Clear due date',
                                  icon: const ReferenceIcon('x', size: 16),
                                  onPressed: () =>
                                      setState(() => _due = null))),
                    ]),
                  ]))));
}
