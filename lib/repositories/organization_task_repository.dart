import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../services/supabase_service.dart';
import 'paginated_query.dart';

/// A task from any team, with the names needed for a label and navigation.
class MyTask {
  const MyTask({
    required this.id,
    required this.roomId,
    required this.roomName,
    required this.channelId,
    required this.channelName,
    required this.organizationId,
    required this.organizationName,
    required this.title,
    required this.status,
    required this.dueOn,
    required this.createdBy,
    required this.assigneeId,
    required this.archivedAt,
    required this.revision,
  });

  final String id, roomId, roomName, channelId, channelName;
  final String organizationId, organizationName, title, status;
  final DateTime? dueOn;
  final String? createdBy, assigneeId;
  final DateTime? archivedAt;
  final int revision;

  bool get isOverdue =>
      dueOn != null &&
      status != 'completed' &&
      dueOn!.isBefore(DateTime(DateTime.now().year, DateTime.now().month,
          DateTime.now().day));

  factory MyTask.fromMap(Map<String, dynamic> row) => MyTask(
        id: row['id'].toString(),
        roomId: row['room_id'].toString(),
        roomName: row['room_name']?.toString() ?? 'Room',
        channelId: row['channel_id'].toString(),
        channelName: row['channel_name']?.toString() ?? '',
        organizationId: row['organization_id'].toString(),
        organizationName: row['organization_name']?.toString() ?? 'Team',
        title: row['title']?.toString() ?? 'Untitled task',
        status: row['status']?.toString() ?? 'todo',
        dueOn: DateTime.tryParse(row['due_on']?.toString() ?? ''),
        createdBy: row['created_by']?.toString(),
        assigneeId: row['assignee_id']?.toString(),
        archivedAt: DateTime.tryParse(row['archived_at']?.toString() ?? ''),
        revision: (row['revision'] as num?)?.toInt() ?? 0,
      );
}

class OrganizationTaskRepository {
  OrganizationTaskRepository({SupabaseClient? client})
      : _override = client,
        userId = (client ?? SupabaseService.maybeClient)?.auth.currentUser?.id;

  final SupabaseClient? _override;
  SupabaseClient get _client => _override ?? SupabaseService.client;
  final String? userId;

  bool get sameAccount =>
      userId != null && _client.auth.currentUser?.id == userId;

  Future<ScopeRole?> role(String roomId) async {
    final value =
        await _rpc('organization_room_content_role', {'p_room_id': roomId});
    return value == null ? null : ScopeRole.values.byName(value as String);
  }

  Future<List<OrganizationTask>> list(String roomId,
      {OrganizationTaskStatus? status}) async {
    _checkAccount();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) {
      final query =
          _client.from('organization_tasks').select().eq('room_id', roomId);
      final selected = status == null ? query : query.eq('status', status.key);
      return selected
          .order('due_on', nullsFirst: false)
          .order('id')
          .range(start, end);
    });
    _checkAccount();
    return rows.map(OrganizationTask.fromMap).toList();
  }

  Future<List<MyTask>> myTasks() async {
    _checkAccount();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .rpc<List<Map<String, dynamic>>>('my_organization_tasks')
            .order('due_on', nullsFirst: false)
            .order('id')
            .range(start, end));
    _checkAccount();
    return rows.map(MyTask.fromMap).toList();
  }

  Future<OrganizationTask?> find(String id) async {
    _checkAccount();
    final row = await _client
        .from('organization_tasks')
        .select()
        .eq('id', id)
        .maybeSingle();
    _checkAccount();
    return row == null ? null : OrganizationTask.fromMap(row);
  }

  Future<List<TaskChecklistItem>> checklist(String id) async {
    _checkAccount();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organization_task_checklist')
            .select()
            .eq('task_id', id)
            .order('created_at')
            .order('id')
            .range(start, end));
    _checkAccount();
    return rows.map(TaskChecklistItem.fromMap).toList();
  }

  Future<Map<String, String>> eligibleAssignees(String roomId) async {
    _checkAccount();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .rpc<List<Map<String, dynamic>>>('organization_task_assignees',
                params: {'p_room_id': roomId})
            .order('display_name')
            .order('user_id')
            .range(start, end));
    _checkAccount();
    return {
      for (final row in rows)
        row['user_id'] as String: row['display_name'] as String
    };
  }

  Future<String> save(
    String roomId,
    OrganizationTaskDraft draft, {
    OrganizationTask? existing,
    required bool assign,
  }) async =>
      (await _rpc('save_organization_task', {
        'p_room_id': roomId,
        'p_task_id': existing?.id,
        'p_fields': {
          'title': draft.title.trim(),
          'description': draft.description.trim(),
          'note_id': draft.noteId,
          'due_on': draft.dueOn == null
              ? null
              : DateFormat('yyyy-MM-dd').format(draft.dueOn!),
          if (assign) 'assignee_id': draft.assigneeId,
          if (!assign && existing == null && userId != null)
            'assignee_id': userId,
          if (existing != null) 'expected_revision': existing.revision,
        },
      })) as String;

  Future<void> setStatus(String id, OrganizationTaskStatus status) async {
    await _rpc('set_organization_task_status',
        {'p_task_id': id, 'p_status': status.key});
  }

  Future<void> archive(String id) async {
    await _rpc('archive_organization_task', {'p_task_id': id});
  }

  /// Lists archived tasks in a room. The room SELECT policy only exposes
  /// active tasks (`archived_at IS NULL`), so this calls a manager-only RPC
  /// that reads past that filter; a non-manager simply sees an empty list.
  Future<List<OrganizationTask>> listArchived(String roomId) async {
    _checkAccount();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .rpc<List<Map<String, dynamic>>>(
                'list_archived_organization_tasks',
                params: {'p_room_id': roomId})
            .order('due_on', nullsFirst: false)
            .order('id')
            .range(start, end));
    _checkAccount();
    return rows.map(OrganizationTask.fromMap).toList();
  }

  /// Restores an archived task. Allowed for the same people who may
  /// archive it: a room manager, or the member who created it.
  Future<void> restore(String id) async {
    await _rpc('restore_organization_task', {'p_task_id': id});
  }

  Future<void> changeChecklist(
    String id,
    TaskChecklistAction action, {
    String? itemId,
    String? title,
    bool? completed,
  }) async {
    await _rpc('manage_organization_task_checklist', {
      'p_task_id': id,
      'p_item_id': itemId,
      'p_action': action.name,
      'p_title': title,
      'p_completed': completed,
    });
  }

  Future<OrganizationChannelDashboard> dashboard(
    String channelId, {
    String? roomId,
    String? assigneeId,
    OrganizationTaskStatus? status,
    int start = 0,
    int limit = 50,
  }) async {
    final result = await _rpc('organization_channel_dashboard', {
      'p_channel_id': channelId,
      'p_room_id': roomId,
      'p_assignee_id': assigneeId,
      'p_status': status?.key,
      'p_start': start,
      'p_limit': limit,
    });
    return OrganizationChannelDashboard.fromMap(result as Map<String, dynamic>);
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    _checkAccount();
    final result = await _client.rpc(name, params: params);
    _checkAccount();
    return result;
  }

  void _checkAccount() {
    if (!sameAccount) throw StateError('The active account changed.');
  }
}
