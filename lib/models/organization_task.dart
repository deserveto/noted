import 'organization_scope.dart';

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
        revision = row['revision'] as int,
        checklistTotal = _checklist(row).length,
        checklistDone =
            _checklist(row).where((item) => item['completed'] == true).length;

  static Iterable<Map<String, dynamic>> _checklist(Map<String, dynamic> row) =>
      (row['organization_task_checklist'] as List? ?? const [])
          .whereType<Map<String, dynamic>>();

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

  /// Zero unless the query embedded the checklist, as the room list does.
  final int checklistTotal;
  final int checklistDone;

  bool get completed => status == OrganizationTaskStatus.completed;

  /// The server's rule: a room manager, or the member it is assigned to.
  bool mayFinish(ScopeRole? role, String? userId) =>
      role == ScopeRole.manager ||
      (role == ScopeRole.member && userId != null && assigneeId == userId);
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

enum TaskChecklistAction { save, toggle, delete, restore }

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
        overdue = row['overdue'] as int? ?? 0,
        name = row['name'] as String?,
        channelName = row['channel_name'] as String?;

  final String roomId;
  final int total;
  final int completed;
  final int overdue;

  /// Sent with the organization overview only.
  final String? name;
  final String? channelName;
}

/// Progress across the rooms of an organization, or of a single room.
class OrganizationTaskOverview {
  OrganizationTaskOverview.fromMap(Map<String, dynamic> row)
      : progress = OrganizationChannelProgress.fromMap(
            row['progress'] as Map<String, dynamic>),
        overdue = row['overdue'] as int,
        roomCount = row['room_count'] as int,
        rooms = (row['rooms'] as List)
            .cast<Map<String, dynamic>>()
            .map(OrganizationRoomProgressSummary.fromMap)
            .toList();

  OrganizationTaskOverview.room(OrganizationChannelDashboard dashboard)
      : progress = dashboard.progress,
        overdue = dashboard.overdue,
        roomCount = null,
        rooms = const [];

  final OrganizationChannelProgress progress;
  final int overdue;

  /// Rooms the caller can open, with or without tasks. Null for one room.
  final int? roomCount;

  /// Rooms with active tasks, those needing attention first.
  final List<OrganizationRoomProgressSummary> rooms;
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
        taskCount = row['task_count'] as int? ??
            (row['progress'] as Map<String, dynamic>)['total'] as int,
        tasks = (row['tasks'] as List)
            .cast<Map<String, dynamic>>()
            .map(OrganizationTask.fromMap)
            .toList();

  final OrganizationChannelProgress progress;
  final int overdue;
  final List<OrganizationRoomProgressSummary> roomSummary;

  /// Tasks matching every filter, across all pages. [progress] ignores the
  /// status filter, so it cannot be used for paging.
  final int taskCount;
  final List<OrganizationTask> tasks;
}
