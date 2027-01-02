import '../models/note_model.dart';
import '../repositories/organization_task_repository.dart';
import 'note_preview.dart';

/// The one thing Noted AI points out before it is asked. It is worked out on
/// the phone from what is already there: nothing is sent until it is tapped.
typedef AiSuggestion = ({
  String text,
  String action,

  /// What to ask, and about which notes. Null for a task, which just opens.
  String? prompt,
  List<String> noteIds,
  MyTask? task,
});

/// Something late comes first, then open items in a note that has rested for a
/// day, then a week with enough notes to look back on.
AiSuggestion? aiSuggestion(List<NoteModel> notes, List<MyTask> tasks,
    {required DateTime now, String? uid}) {
  final today = DateTime(now.year, now.month, now.day);
  final late = [
    for (final task in tasks)
      if (task.dueOn != null &&
          task.dueOn!.isBefore(today) &&
          task.archivedAt == null &&
          task.status != 'completed' &&
          (uid == null || task.assigneeId == uid))
        task
  ]..sort((a, b) => a.dueOn!.compareTo(b.dueOn!));
  if (late.isNotEmpty) {
    final task = late.first;
    return (
      text: '“${_short(task.title)}” is late.'
          '${late.length > 1 ? ' So ${late.length == 2 ? 'is one more task' : 'are ${late.length - 1} more'}.' : ''}',
      action: 'Open task',
      prompt: null,
      noteIds: const [],
      task: task
    );
  }
  final resting = [
    for (final note in notes)
      if (now.difference(note.updatedAt) > const Duration(days: 1) &&
          now.difference(note.updatedAt) < const Duration(days: 60) &&
          NotePreview.of(note).openItems > 0)
        note
  ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  if (resting.isNotEmpty) {
    final note = resting.first;
    final open = NotePreview.of(note).openItems;
    return (
      text: '“${_short(note.title)}” still has '
          '${open == 1 ? '1 open item' : '$open open items'}.',
      action: 'Plan what’s next',
      prompt: 'What is still open in this note, and what should happen next? '
          'List the next actions as a checklist.',
      noteIds: [note.noteId],
      task: null
    );
  }
  final week = [
    for (final note in notes)
      if (now.difference(note.updatedAt) < const Duration(days: 7)) note
  ];
  if (week.length >= 3) {
    return (
      text: 'You worked on ${week.length} notes this week.',
      action: 'Sum up my week',
      prompt: 'Summarize what happened in these notes this week, '
          'and what should happen next',
      // As many as one question may read.
      noteIds: [for (final note in week.take(20)) note.noteId],
      task: null
    );
  }
  return null;
}

String _short(String title) {
  final text = title.trim().isEmpty ? 'Untitled' : title.trim();
  return text.length > 40 ? '${text.substring(0, 39).trimRight()}…' : text;
}
