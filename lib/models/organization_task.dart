enum OrganizationTaskStatus {
  todo('todo', 'To Do'),
  inProgress('in_progress', 'In Progress'),
  completed('completed', 'Completed');

  const OrganizationTaskStatus(this.key, this.label);
  final String key;
  final String label;

  static OrganizationTaskStatus fromKey(String key) =>
      values.firstWhere((status) => status.key == key);
}

class OrganizationTask {
  OrganizationTask.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        roomId = row['room_id'] as String,
        creatorId = row['created_by'] as String?,
        assigneeId = row['assignee_id'] as String?,
        noteId = row['note_id'] as String?,
        title = row['title'] as String,
        description = row['description'] as String,
        status = OrganizationTaskStatus.fromKey(row['status'] as String),
        dueOn = DateTime.tryParse(row['due_on'] as String? ?? ''),
        revision = row['revision'] as int;

  final String id;
  final String roomId;
  final String? creatorId;
  final String? assigneeId;
  final String? noteId;
  final String title;
  final String description;
  final OrganizationTaskStatus status;
  final DateTime? dueOn;
  final int revision;
}

class OrganizationTaskDraft {
  const OrganizationTaskDraft({
    required this.title,
    required this.description,
    this.assigneeId,
    this.noteId,
    this.dueOn,
  });

  final String title;
  final String description;
  final String? assigneeId;
  final String? noteId;
  final DateTime? dueOn;
}

class TaskChecklistItem {
  TaskChecklistItem.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        title = row['title'] as String,
        completed = row['completed'] as bool;

  final String id;
  final String title;
  final bool completed;
}

enum TaskChecklistAction { save, toggle, delete }
