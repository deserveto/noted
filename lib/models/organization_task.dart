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

class OrganizationChannelProgress {
  OrganizationChannelProgress.fromMap(Map<String, dynamic> row)
      : total = row['total'] as int,
        todo = row['todo'] as int,
        inProgress = row['in_progress'] as int,
        completed = row['completed'] as int,
        completionPercent = (row['completion_percent'] as num).toDouble();

  final int total;
  final int todo;
  final int inProgress;
  final int completed;
  final double completionPercent;
}

class OrganizationRoomProgressSummary {
  OrganizationRoomProgressSummary.fromMap(Map<String, dynamic> row)
      : roomId = row['room_id'] as String,
        total = row['total'] as int,
        completed = row['completed'] as int,
        overdue = row['overdue'] as int? ?? 0;

  final String roomId;
  final int total;
  final int completed;
  final int overdue;
}

class OrganizationChannelDashboard {
  OrganizationChannelDashboard.fromMap(Map<String, dynamic> row)
      : progress = OrganizationChannelProgress.fromMap(
            row['progress'] as Map<String, dynamic>),
        overdue = row['overdue'] as int? ?? 0,
        roomSummary = ((row['room_summary'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(OrganizationRoomProgressSummary.fromMap)
            .toList(),
        tasks = (row['tasks'] as List)
            .cast<Map<String, dynamic>>()
            .map(OrganizationTask.fromMap)
            .toList();

  final OrganizationChannelProgress progress;
  final int overdue;
  final List<OrganizationRoomProgressSummary> roomSummary;
  final List<OrganizationTask> tasks;
}
