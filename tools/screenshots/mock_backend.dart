import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

/// Example content for screenshots. Nothing here reads or writes real data.
const me = '11111111-1111-4111-8111-111111111111';
const jordan = '11111111-1111-4111-8111-111111111112';
const priya = '11111111-1111-4111-8111-111111111113';
const sam = '11111111-1111-4111-8111-111111111114';
const org = '22222222-2222-4222-8222-222222222221';
const org2 = '22222222-2222-4222-8222-222222222222';
const channelA = '33333333-3333-4333-8333-333333333331';
const roomA = '44444444-4444-4444-8444-444444444441';
const roomB = '44444444-4444-4444-8444-444444444442';
const taskA = '55555555-5555-4555-8555-555555555551';
const inviteToken =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final _now = DateTime.now();
String _ago(Duration d) => _now.subtract(d).toUtc().toIso8601String();
String _day(int offset) =>
    _now.add(Duration(days: offset)).toIso8601String().substring(0, 10);

NoteModel note(String id, String title, String content, String category,
        String color, Duration age,
        {bool favorite = false,
        List<String> live = const [],
        String owner = me,
        List<String> pending = const [],
        bool deleted = false}) =>
    NoteModel.empty(owner, ownerName: owner == me ? 'Maya Chen' : 'Jordan Lee')
        .copyWith(
            noteId: id,
            title: title,
            content: content,
            category: category,
            color: color,
            isFavorite: favorite,
            liveMemberIds: live,
            liveRoles: {for (final id in live) id: 'edit'},
            pendingSharedWithUserIds: pending,
            deletedAt: deleted ? _now.subtract(const Duration(days: 2)) : null,
            createdAt: _now.subtract(age + const Duration(hours: 5)),
            updatedAt: _now.subtract(age));

final notes = [
  note(
      'n1',
      'Q1 launch plan',
      '**Goal:** ship the beta to all teams by the end of January.\n\n'
          '## Before launch\n\n- [x] Confirm scope with design\n'
          '- [x] Draft the release notes\n- [ ] Review pricing page copy\n'
          '- [ ] Book the go/no-go meeting\n\n'
          '> Keep the first release small. Everything else waits for February.\n\n'
          '## Owners\n\nJordan runs QA. Priya owns the announcement.',
      'Projects',
      'yellow',
      const Duration(minutes: 12),
      favorite: true,
      live: [jordan, priya]),
  note(
      'n2',
      'Design review, Tuesday',
      'Navigation feels heavy on small phones. Try fewer rows on Home and move filters into one place.',
      'Meetings',
      'blue',
      const Duration(hours: 3)),
  note(
      'n3',
      'Customer interview: onboarding',
      'They skipped the tour and looked for an import button first. Two people asked about shared folders.',
      'Research',
      'mint',
      const Duration(days: 1),
      favorite: true),
  note('n4', 'Hiring loop', 'Three stages, one take-home, decision in a week.',
      'Strategy', 'pink', const Duration(days: 2)),
  note(
      'n5',
      'Vendor contract questions',
      'Ask about the notice period, data location, and who signs off on renewals.',
      'For later',
      'peach',
      const Duration(days: 4)),
  note(
      'n6',
      'Weekly retro',
      'What went well: fewer handoffs. What to change: smaller pull requests.',
      'Meetings',
      'lav',
      const Duration(days: 6),
      live: [jordan]),
  note('d1', 'Old budget draft', 'Replaced by the January version.', 'Projects',
      'blue', const Duration(days: 3),
      deleted: true),
  note('d2', 'Parking lot', 'Ideas that did not make the cut.', 'For later',
      'pink', const Duration(days: 5),
      deleted: true),
];

final pendingNote = note(
    'p1',
    'Brand voice guide',
    '## Tone\n\nPlain words first. Say what happens next.\n\n- Short sentences\n- No jargon',
    'Research',
    'mint',
    const Duration(hours: 2),
    owner: jordan,
    pending: [me]);

Map<String, dynamic> _noteRow(NoteModel n) => {
      ...n.toInsertRow(),
      'note_id': n.noteId,
      'user_id': n.userId,
      'owner_name': n.ownerName,
      'is_favorite': n.isFavorite,
      'pending_shared_with_user_ids': n.pendingSharedWithUserIds,
      'live_member_ids': n.liveMemberIds,
      'live_roles': n.liveRoles,
      'deleted_at': n.deletedAt?.toIso8601String(),
      'revision': 3,
      'created_at': n.createdAt.toIso8601String(),
      'updated_at': n.updatedAt.toIso8601String(),
    };

Map<String, dynamic> _task(String id, String title, String status,
        {String? assignee, int? due, String description = '', String? room}) =>
    {
      'id': id,
      'room_id': room ?? roomA,
      'created_by': me,
      'assignee_id': assignee,
      'note_id': null,
      'title': title,
      'description': description,
      'status': status,
      'due_on': due == null ? null : _day(due),
      'revision': 1,
      'archived_at': null,
      'created_at': _ago(const Duration(days: 3)),
      'updated_at': _ago(const Duration(hours: 4)),
    };

final _tasks = [
  _task(taskA, 'Review pricing page copy', 'in_progress',
      assignee: me,
      due: 2,
      description:
          'Check the plan names against the contract and flag anything unclear.'),
  _task('t2', 'Record the walkthrough video', 'todo', assignee: jordan, due: 5),
  _task('t3', 'Fix the broken export link', 'todo', assignee: priya, due: -1),
  _task('t4', 'Book the go/no-go meeting', 'completed', assignee: me),
];

Map<String, dynamic> _member(String id, String name, String role) =>
    {'user_id': id, 'display_name': name, 'role': role};

Map<String, dynamic> _connection(
        String id, String from, String fromName, String to, String toName,
        {String status = 'accepted'}) =>
    {
      'connection_id': id,
      'from_user_id': from,
      'from_name': fromName,
      'from_email': '${fromName.split(' ').first.toLowerCase()}@example.com',
      'to_user_id': to,
      'to_name': toName,
      'to_email': '${toName.split(' ').first.toLowerCase()}@example.com',
      'status': status,
      'created_at': _ago(const Duration(days: 20)),
      'updated_at': _ago(const Duration(days: 3)),
    };

final _tables = <String, List<Map<String, dynamic>>>{
  'notes': [...notes, pendingNote].map(_noteRow).toList(),
  'user_favorites': [],
  'personal_workspaces': [
    {'id': 'w1', 'name': 'Product', 'user_id': me},
    {'id': 'w2', 'name': 'Hiring', 'user_id': me},
  ],
  'personal_workspace_notes': [
    {'note_id': 'n1', 'workspace_id': 'w1', 'user_id': me},
    {'note_id': 'n2', 'workspace_id': 'w1', 'user_id': me},
    {'note_id': 'n4', 'workspace_id': 'w2', 'user_id': me},
  ],
  'connection_requests': [
    _connection('c1', me, 'Maya Chen', jordan, 'Jordan Lee'),
    _connection('c2', priya, 'Priya Nair', me, 'Maya Chen'),
    _connection('c3', sam, 'Sam Ortiz', me, 'Maya Chen', status: 'pending'),
  ],
  'user_invitations': [],
  'profiles': [
    {'id': me, 'name': 'Maya Chen', 'email': 'maya@example.com'},
  ],
  'note_presence': [],
  'notifications': [
    {
      'id': 'a1',
      'user_id': me,
      'type': 'copy',
      'title': 'Jordan sent you a copy',
      'body': 'Brand voice guide',
      'note_id': 'p1',
      'actor_id': jordan,
      'actor_name': 'Jordan Lee',
      'read': false,
      'created_at': _ago(const Duration(hours: 2)),
    },
    {
      'id': 'a2',
      'user_id': me,
      'type': 'organization',
      'title': 'Task assigned to you',
      'body': 'Review pricing page copy',
      'organization_id': org,
      'actor_id': priya,
      'actor_name': 'Priya Nair',
      'read': true,
      'created_at': _ago(const Duration(hours: 7)),
    },
    {
      'id': 'a3',
      'user_id': me,
      'type': 'request',
      'title': 'Sam wants to connect',
      'body': '',
      'actor_id': sam,
      'actor_name': 'Sam Ortiz',
      'read': true,
      'created_at': _ago(const Duration(days: 1)),
    },
  ],
  'ai_chats': [
    {
      'chat_id': 'h1',
      'user_id': me,
      'title': 'Action items from the launch plan',
      'scope': {'kind': 'all'},
      'updated_at': _ago(const Duration(hours: 1)),
    },
    {
      'chat_id': 'h2',
      'user_id': me,
      'title': 'Status update for the team',
      'scope': {'kind': 'all'},
      'updated_at': _ago(const Duration(days: 2)),
    },
  ],
  'ai_messages': [
    {
      'id': 'm1',
      'chat_id': 'h1',
      'user_id': me,
      'role': 'user',
      'text': 'Extract action items from my launch notes',
      'created_at': _ago(const Duration(hours: 1, minutes: 2)),
    },
    {
      'id': 'm2',
      'chat_id': 'h1',
      'user_id': me,
      'role': 'ai',
      'blocks': [
        {'t': 'p', 'x': 'Two items are still open before launch.'},
        {
          't': 'todo',
          'items': [
            {'x': 'Review pricing page copy', 'done': false},
            {'x': 'Book the go/no-go meeting', 'done': false},
          ]
        },
      ],
      'sources': ['n1'],
      'created_at': _ago(const Duration(hours: 1)),
    },
  ],
  'organizations': [
    {
      'id': org,
      'owner_id': me,
      'name': 'Northwind Studio',
      'description': 'Product and brand work for the spring release.',
      'archived_at': null,
    },
    {
      'id': org2,
      'owner_id': jordan,
      'name': 'Field Research Group',
      'description': '',
      'archived_at': null,
    },
  ],
  'organization_channels': [
    {
      'id': channelA,
      'organization_id': org,
      'name': 'Launch',
      'archived_at': null
    },
  ],
  'organization_rooms': [
    {
      'id': roomA,
      'organization_id': org,
      'channel_id': channelA,
      'name': 'Release checklist',
      'archived_at': null
    },
    {
      'id': roomB,
      'organization_id': org,
      'channel_id': channelA,
      'name': 'Announcement',
      'archived_at': null
    },
  ],
  'organization_channel_members': [
    {'channel_id': channelA, 'user_id': me, 'role': 'manager'},
    {'channel_id': channelA, 'user_id': jordan, 'role': 'member'},
  ],
  'organization_room_members': [
    {'room_id': roomA, 'user_id': jordan, 'role': 'member'},
  ],
  'organization_tasks': _tasks,
  'organization_task_checklist': [
    {
      'id': 'k1',
      'task_id': taskA,
      'title': 'Compare plan names',
      'completed': true,
      'created_at': _ago(const Duration(days: 1))
    },
    {
      'id': 'k2',
      'task_id': taskA,
      'title': 'Ask legal about the refund line',
      'completed': false,
      'created_at': _ago(const Duration(hours: 20))
    },
  ],
  'organization_room_notes': [
    for (final n in notes.take(3))
      {..._noteRow(n), 'room_id': roomA, 'created_by': me},
  ],
};

Object? _rpc(String name, Map<String, dynamic> params) => switch (name) {
      'organization_role' => 'owner',
      'organization_scope_role' => 'manager',
      'organization_room_content_role' => 'manager',
      'list_organization_members' => [
          _member(me, 'Maya Chen', 'owner'),
          _member(jordan, 'Jordan Lee', 'admin'),
          _member(priya, 'Priya Nair', 'member'),
          _member(sam, 'Sam Ortiz', 'viewer'),
        ],
      'list_organization_invitations' => [
          {
            'id': 'i1',
            'email': 'alex@example.com',
            'role': 'member',
            'status': 'pending',
            'created_at': _ago(const Duration(days: 1))
          }
        ],
      'organization_task_assignees' => [
          _member(me, 'Maya Chen', 'owner'),
          _member(jordan, 'Jordan Lee', 'admin'),
          _member(priya, 'Priya Nair', 'member'),
        ],
      'my_organization_tasks' => [
          for (final t in _tasks.where(
              (t) => t['assignee_id'] == me && t['status'] != 'completed'))
            {
              ...t,
              'organization_id': org,
              'organization_name': 'Northwind Studio',
              'room_name': 'Release checklist',
            },
        ],
      'organization_task_overview' => {
          'progress': {
            'total': 4,
            'todo': 2,
            'in_progress': 1,
            'completed': 1,
            'completion_percent': 25,
          },
          'overdue': 1,
          'room_count': 2,
          'rooms': [
            {
              'room_id': roomA,
              'name': 'Release checklist',
              'total': 4,
              'completed': 1,
              'overdue': 1
            },
            {
              'room_id': roomB,
              'name': 'Announcement',
              'total': 0,
              'completed': 0,
              'overdue': 0
            },
          ],
        },
      'organization_channel_dashboard' => {
          'progress': {
            'total': 4,
            'todo': 2,
            'in_progress': 1,
            'completed': 1,
            'completion_percent': 25,
          },
          'overdue': 1,
          'room_summary': [
            {'room_id': roomA, 'total': 4, 'completed': 1, 'overdue': 1},
            {'room_id': roomB, 'total': 0, 'completed': 0, 'overdue': 0},
          ],
          'tasks': _tasks,
        },
      'preview_organization_invitation' => {
          'organization_id': org2,
          'organization_name': 'Field Research Group',
          'scope_kind': 'organization',
          'role': 'member',
          'inviter_name': 'Jordan Lee',
          'expires_at':
              _now.add(const Duration(days: 6)).toUtc().toIso8601String(),
        },
      'get_peer_profile' => {
          'id': params['p_target_id'],
          'name': switch (params['p_target_id']) {
            jordan => 'Jordan Lee',
            priya => 'Priya Nair',
            _ => 'Sam Ortiz',
          },
        },
      _ => <Object>[],
    };

bool _matches(Map<String, dynamic> row, String key, String filter) {
  if (!row.containsKey(key)) return true;
  final value = row[key];
  if (filter.startsWith('eq.')) return '$value' == filter.substring(3);
  if (filter == 'is.null') return value == null;
  if (filter == 'not.is.null') return value != null;
  if (filter.startsWith('cs.')) {
    return value is List && value.any((v) => filter.contains('$v'));
  }
  return true;
}

http.Response _reply(http.BaseRequest request, Object? body) => http.Response(
      jsonEncode(body),
      200,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class MockBackend {
  MockBackend({this.empty = false});
  final bool empty;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.contains('/auth/')) return _reply(request, <String, Object>{});
    if (path.contains('/rpc/')) {
      return _reply(
          request,
          _rpc(
              path.split('/').last,
              (request.body.isEmpty ? null : jsonDecode(request.body))
                      as Map<String, dynamic>? ??
                  const {}));
    }
    if (request.method != 'GET') return _reply(request, <Object>[]);
    final query = request.url.queryParameters;
    final offset = int.tryParse(query['offset'] ?? '') ?? 0;
    final table = path.split('/').last;
    final rows = empty
        ? const <Map<String, dynamic>>[]
        : (_tables[table] ?? const [])
            .where((row) =>
                query.entries.every((q) => _matches(row, q.key, q.value)))
            .skip(offset)
            .toList();
    final single =
        (request.headers['accept'] ?? '').contains('vnd.pgrst.object');
    return _reply(request, single ? rows.firstOrNull : rows);
  }
}

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);
  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

class MockClientSupabase extends SupabaseClient {
  MockClientSupabase(MockBackend backend)
      : super('https://example.invalid', 'test-key',
            httpClient: MockClient(backend.handle),
            isolate: _InlineJson(),
            postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
            authOptions: const AuthClientOptions(autoRefreshToken: false));
  @override
  RealtimeChannel channel(String name,
          {RealtimeChannelConfig opts = const RealtimeChannelConfig()}) =>
      _SilentChannel(name, realtime);

  Future<void> signIn() => auth.setInitialSession(jsonEncode({
        'access_token': 'test-token',
        'refresh_token': 'test-refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': me,
          'email': 'maya@example.com',
          'aud': 'authenticated',
          'app_metadata': <String, Object>{},
          'user_metadata': <String, Object>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }));
}

class _SilentChannel extends RealtimeChannel {
  _SilentChannel(super.topic, super.socket);
  @override
  RealtimeChannel subscribe(
      [void Function(RealtimeSubscribeStatus, Object?)? callback,
      Duration? timeout]) {
    scheduleMicrotask(
        () => callback?.call(RealtimeSubscribeStatus.subscribed, null));
    return this;
  }

  @override
  Future<String> unsubscribe([Duration? timeout]) async => 'ok';
}
