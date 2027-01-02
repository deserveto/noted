import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

const _me = '61111111-1111-4111-8111-111111111111';
const _other = '62222222-2222-4222-8222-222222222222';
const _org = '63333333-3333-4333-8333-333333333333';
const _general = '64444444-4444-4444-8444-444444444444';
const _sales = '65555555-5555-4555-8555-555555555555';
const _it = '66666666-6666-4666-8666-666666666666';
const _partners = '67777777-7777-4777-8777-777777777777';
const _created = '68888888-8888-4888-8888-888888888888';

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);
  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

Map<String, Object?> _channelRow(String id, String name,
        {bool archived = false}) =>
    {'id': id, 'name': name, 'archived_at': archived ? '2026-12-01' : null};

Map<String, Object?> _roomRow(String id, String name, String channel,
        {bool archived = false}) =>
    {..._channelRow(id, name, archived: archived), 'channel_id': channel};

/// An organization the signed-in person sees through [role], with the
/// channels, rooms and grants a test needs.
class _Backend {
  _Backend({
    this.role = 'owner',
    this.channels = const [],
    this.rooms = const [],
    this.managed = const [],
    this.tasks = const [],
    this.notes = const [],
    this.hasCreateRoom = true,
    this.failTasks = false,
  });

  final String role;
  List<Map<String, Object?>> channels;
  List<Map<String, Object?>> rooms;
  final List<String> managed;
  final List<Map<String, Object?>> tasks;
  final List<Map<String, Object?>> notes;
  final bool hasCreateRoom;
  final bool failTasks;
  final calls = <(String, Map<String, dynamic>)>[];

  /// Rooms the progress list already knows and the page does not.
  List<Map<String, Object?>> addedElsewhere = const [];

  Iterable<Map<String, dynamic>> bodies(String name) =>
      calls.where((call) => call.$1 == name).map((call) => call.$2);

  bool get _managesAll => role == 'owner' || role == 'admin';

  Future<http.Response> handle(http.Request request) async {
    final name = request.url.pathSegments.last;
    final query = request.url.queryParameters;
    final body = request.method == 'POST' && request.body.isNotEmpty
        ? jsonDecode(request.body) as Map<String, dynamic>
        : <String, dynamic>{};
    calls.add((name, request.method == 'GET' ? query : body));
    http.Response reply(Object? value, [int status = 200]) => http.Response(
        jsonEncode(value), status,
        request: request, headers: {'content-type': 'application/json'});
    List<Map<String, Object?>> byId(List<Map<String, Object?>> rows) {
      final id = query['id']?.replaceFirst('eq.', '');
      final channel = query['channel_id']?.replaceFirst('eq.', '');
      return [
        for (final row in rows)
          if ((id == null || row['id'] == id) &&
              (channel == null || row['channel_id'] == channel))
            row
      ];
    }

    switch (name) {
      case 'organizations':
        return reply([
          {
            'id': _org,
            'owner_id': role == 'owner' ? _me : _other,
            'name': 'PTI',
            'description': '',
            'archived_at': null,
          }
        ]);
      case 'organization_role':
        return reply(role);
      case 'organization_channels':
        return reply(byId(channels));
      case 'organization_rooms':
        return reply(byId(rooms));
      case 'organization_channel_members':
        return reply([
          for (final channel in managed)
            {'channel_id': channel, 'user_id': _me, 'role': 'manager'}
        ]);
      case 'organization_scope_role':
        return reply(_managesAll ||
                managed.contains(body['p_channel_id']) ||
                managed.contains(body['p_room_id'])
            ? 'manager'
            : 'member');
      case 'list_organization_members':
        return reply([
          {'user_id': _me, 'display_name': 'Maya Chen', 'role': role},
          {'user_id': _other, 'display_name': 'Sam Okoro', 'role': 'member'},
        ]);
      case 'organization_task_overview':
        return reply({
          'progress': _progress(3, 1),
          'overdue': 0,
          'room_count': rooms.length,
          'rooms': [
            for (final room in [...rooms, ...addedElsewhere])
              {
                'room_id': room['id'],
                'name': room['name'],
                'channel_name': channels.firstWhere((channel) =>
                    channel['id'] == room['channel_id'])['name'],
                'total': 3,
                'completed': 1,
                'overdue': 0,
              }
          ],
        });
      case 'organization_channel_dashboard':
        return reply({
          'progress': _progress(3, 1),
          'overdue': 0,
          'room_summary': [],
          'task_count': 0,
          'tasks': [],
        });
      case 'organization_tasks':
        return failTasks
            ? reply({'code': '57014', 'message': 'timeout'}, 500)
            : reply(tasks);
      case 'organization_room_notes':
        return reply(notes);
      case 'organization_room_content_role':
        return reply('manager');
      case 'create_organization_room':
        if (!hasCreateRoom) return reply({'code': 'PGRST202'}, 404);
        final channel = body['p_channel_id'] as String? ??
            channels.firstOrNull?['id'] ??
            _general;
        return reply(_add(channel as String, body['p_name'] as String));
      case 'manage_organization_scope':
        if (body['p_kind'] == 'channel') {
          final id = channels.isEmpty ? _general : _sales;
          channels = [...channels, _channelRow(id, body['p_name'] as String)];
          return reply(id);
        }
        _add(body['p_channel_id'] as String, body['p_name'] as String);
        return reply(_created);
      case 'list_organization_scope_invitations' ||
            'organization_room_members':
        return reply([]);
      case 'list_organization_room_inherited_access':
        return reply([
          {'user_id': _other, 'role': 'member'}
        ]);
    }
    throw StateError('Unexpected call: $name');
  }

  Map<String, Object?> _add(String channel, String name) {
    if (channels.isEmpty) channels = [_channelRow(channel, 'General')];
    rooms = [...rooms, _roomRow(_created, name, channel)];
    return {'channel_id': channel, 'room_id': _created};
  }
}

Map<String, Object?> _progress(int total, int completed) => {
      'total': total,
      'todo': total - completed,
      'in_progress': 0,
      'completed': completed,
      'completion_percent': 100 * completed / total,
    };

Map<String, Object?> _task(String title, String? due,
        {String status = 'todo'}) =>
    {
      'id': title,
      'room_id': _it,
      'created_by': _me,
      'assignee_id': null,
      'note_id': null,
      'title': title,
      'description': '',
      'status': status,
      'due_on': due,
      'revision': 1,
      'organization_task_checklist': [
        {'completed': true},
        {'completed': false},
      ],
    };

Map<String, Object?> _note(String title) => {
      'note_id': _created,
      'created_by': _me,
      'title': title,
      'category': 'Docs',
      'color': 'mint',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
    };

Future<void> _show(
  WidgetTester tester,
  _Backend backend, {
  String? roomId,
  Size size = const Size(390, 2400),
  double textScale = 1,
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final client = SupabaseClient(
    'https://example.invalid',
    'test-key',
    httpClient: MockClient(backend.handle),
    isolate: _InlineJson(),
    postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  addTearDown(client.dispose);
  await client.auth.setInitialSession(jsonEncode({
    'access_token': 'test-token',
    'refresh_token': 'test-refresh',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': _me,
      'aud': 'authenticated',
      'app_metadata': {},
      'user_metadata': {},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
  SupabaseService.setTestClient(client);
  addTearDown(() => SupabaseService.setTestClient(null));
  final repository = OrganizationRepository(client: client);
  await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>(
    create: (_) => AuthViewModel(AuthRepository()),
    child: MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      navigatorObservers: [OrgRouteTracker.instance],
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!),
      home: roomId == null
          ? OrganizationWorkspacesPage(
              repository: repository, organizationId: _org)
          : OrganizationHierarchyPage(
              repository: repository,
              organizationId: _org,
              channelId: _general,
              roomId: roomId),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

void main() {
  setUp(() {
    OrgRouteTracker.instance.clearForTest();
    OrgRecentContext.clearUser(_me);
  });

  final one = [_channelRow(_general, 'Operations')];
  final several = [
    _channelRow(_general, 'Operations'),
    _channelRow(_sales, 'Sales'),
  ];
  final itRoom = _roomRow(_it, 'IT', _general);
  final partnersRoom = _roomRow(_partners, 'Partners', _sales);

  testWidgets('one channel reads as a plain list of rooms', (tester) async {
    await _show(
        tester,
        _Backend(role: 'member', channels: [
          ...one,
          _channelRow(_sales, 'Old', archived: true),
        ], rooms: [
          itRoom
        ]));
    expect(find.text('Rooms'), findsOneWidget);
    expect(find.text('Operations'), findsNothing);
    expect(find.text('Channels'), findsNothing);
    expect(find.text('Administration'), findsNothing);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Task progress'), lessThan(top('IT')));
    expect(top('IT'), lessThan(top('Members')));
    await tester.tap(find.text('IT'));
    await tester.pumpAndSettle();
    expect(find.text('All notes'), findsOneWidget);
    expect(find.text('PTI'), findsOneWidget);
    expect(find.text('Operations'), findsNothing);
    await _close(tester);
  });

  testWidgets('several channels group their rooms and stay reachable',
      (tester) async {
    await _show(
        tester,
        _Backend(channels: several, rooms: [
          itRoom,
          partnersRoom,
          _roomRow(_created, 'Old desk', _sales, archived: true),
        ]));
    final positions = [
      for (final text in ['Operations', 'IT', 'Sales', 'Partners', 'Old desk'])
        tester.getTopLeft(find.text(text).first).dy
    ];
    expect(positions, [...positions]..sort());
    expect(find.text('View tasks'), findsNothing);
    await tester.tap(find.text('IT'));
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sales').first);
    await tester.pumpAndSettle();
    expect(find.text('Channel access'), findsOneWidget);
    await _close(tester);
  });

  for (final hasCreateRoom in [true, false]) {
    testWidgets(
        'the first room needs no channel ${hasCreateRoom ? '' : 'on an older database'}',
        (tester) async {
      final backend = _Backend(hasCreateRoom: hasCreateRoom);
      await _show(tester, backend);
      expect(find.text('No rooms yet'), findsOneWidget);
      await tester.tap(find.text('New room').first);
      await tester.pumpAndSettle();
      expect(find.text('Channel'), findsNothing);
      await tester.enterText(find.byType(TextField), ' Helpdesk ');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(backend.bodies('create_organization_room').single, {
        'p_organization_id': _org,
        'p_channel_id': null,
        'p_name': 'Helpdesk',
      });
      expect(
          backend.bodies('manage_organization_scope').map((b) => b['p_name']),
          hasCreateRoom ? isEmpty : ['General', 'Helpdesk']);
      // The new room opens right away.
      expect(find.text('Helpdesk'), findsOneWidget);
      expect(find.text('All tasks'), findsOneWidget);
      await _close(tester);
    });
  }

  testWidgets('a channel is asked for only when there is a choice',
      (tester) async {
    final backend =
        _Backend(channels: several, rooms: [itRoom, partnersRoom]);
    await _show(tester, backend);
    await tester.tap(find.text('New room'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Resellers');
    await tester.pump();
    await tester.tap(find.byType(NotedPickerField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sales').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(backend.bodies('create_organization_room').single['p_channel_id'],
        _sales);
    await _close(tester);
  });

  testWidgets('a Channel Manager adds rooms only where they manage',
      (tester) async {
    final backend = _Backend(
        role: 'member',
        channels: several,
        rooms: [itRoom, partnersRoom],
        managed: [_sales]);
    await _show(tester, backend);
    expect(find.text('Channels'), findsOneWidget);
    expect(find.text('Organization settings'), findsNothing);
    await tester.tap(find.text('New room'));
    await tester.pumpAndSettle();
    expect(find.byType(NotedPickerField<String>), findsNothing);
    await tester.enterText(find.byType(TextField), 'Resellers');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(backend.bodies('create_organization_room').single['p_channel_id'],
        _sales);
    await _close(tester);
  });

  testWidgets('members without rooms see why the list is empty',
      (tester) async {
    await _show(tester, _Backend(role: 'member'));
    expect(find.text('Rooms you are invited to will appear here.'),
        findsOneWidget);
    expect(find.text('New room'), findsNothing);
    await _close(tester);
  });

  testWidgets('channels stay available under Administration', (tester) async {
    await _show(tester, _Backend(channels: one, rooms: [itRoom]));
    await tester.tap(find.text('Channels'));
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    // Frame by frame, so the closing dialog is still on screen when the
    // request finishes.
    await tester.tap(find.byTooltip('New channel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sales');
    await tester.pump();
    await tester.tap(find.text('Create'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(find.text('Sales'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    expect(find.text('Sales'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a room added by someone else opens from the progress list',
      (tester) async {
    final backend = _Backend(role: 'member', channels: one, rooms: [
      itRoom,
      _roomRow(_partners, 'Support', _general),
    ]);
    final added = _roomRow(_created, 'Helpdesk', _general);
    backend.addedElsewhere = [added];
    await _show(tester, backend);
    await tester.tap(find.text('Show progress by room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Helpdesk'));
    await tester.pumpAndSettle();
    expect(find.text('This room is unavailable. Try again.'), findsOneWidget);
    expect(find.text('Rooms'), findsOneWidget);

    backend
      ..rooms = [...backend.rooms, added]
      ..addedElsewhere = const [];
    await tester.tap(find.text('Helpdesk').first);
    await tester.pumpAndSettle();
    expect(find.text('All tasks'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('an archived only channel is not mistaken for an empty start',
      (tester) async {
    await _show(
        tester,
        _Backend(channels: [
          _channelRow(_general, 'Operations', archived: true)
        ]));
    expect(find.text('No rooms yet'), findsNothing);
    expect(find.text('Rooms are archived'), findsOneWidget);
    await tester.tap(find.text('Open channels'));
    await tester.pumpAndSettle();
    expect(find.text('Operations'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the full task list does not mention a lone channel',
      (tester) async {
    await _show(tester, _Backend(channels: one, rooms: [itRoom]));
    await tester.tap(find.text('View tasks'));
    await tester.pumpAndSettle();
    expect(find.text('All rooms'), findsWidgets);
    expect(find.textContaining(RegExp('channel', caseSensitive: false)),
        findsNothing);
    expect(find.textContaining('Operations'), findsNothing);
    await _close(tester);
  });

  testWidgets('access from a channel is described only as far as it is known',
      (tester) async {
    await _show(tester, _Backend(channels: one, rooms: [itRoom]), roomId: _it);
    expect(find.text('Member · Access to all rooms'), findsOneWidget);
    await _close(tester);
    // A room manager sees one channel whether or not there are others.
    await _show(
        tester,
        _Backend(
            role: 'member', channels: one, rooms: [itRoom], managed: [_it]),
        roomId: _it);
    expect(find.text('Member · Inherited access'), findsOneWidget);
    expect(find.textContaining('all rooms'), findsNothing);
    await _close(tester);
  });

  testWidgets('progress by room opens the room and hides a lone channel',
      (tester) async {
    await _show(
        tester,
        _Backend(channels: one, rooms: [
          itRoom,
          _roomRow(_partners, 'Support', _general),
        ]));
    expect(find.text('View tasks'), findsOneWidget);
    await tester.tap(find.text('Show progress by room'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 done'), findsNWidgets(3));
    await tester.tap(find.text('Support').first);
    await tester.pumpAndSettle();
    expect(find.text('All tasks'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a room shows its next tasks and latest notes', (tester) async {
    final backend = _Backend(channels: one, rooms: [
      itRoom
    ], tasks: [
      _task('Renew certificates', '2020-01-01', status: 'in_progress'),
      _task('Plan migration', null),
    ], notes: [
      _note('Escalation guide'),
      _note(''),
    ]);
    await _show(tester, backend, roomId: _it);
    expect(find.textContaining(
            RegExp(r'^In Progress · Overdue · .* · Checklist 1/2$')), findsOneWidget);
    expect(find.text('To Do · Checklist 1/2'), findsOneWidget);
    expect(find.text('Escalation guide'), findsOneWidget);
    expect(find.text('Untitled'), findsOneWidget);
    final tasks = backend.bodies('organization_tasks').first;
    expect([tasks['status'], tasks['limit']], ['neq.completed', '3']);
    expect(tasks['order'], startsWith('due_on.asc.nullslast'));
    expect(backend.bodies('organization_room_notes').first['limit'], '3');
    await _close(tester);
  });

  test('lists run from A to Z and from the earliest due date', () async {
    // The client library sorts in reverse unless a direction is given.
    final backend = _Backend(channels: one, rooms: [itRoom], tasks: [
      _task('Plan migration', null),
    ]);
    final client = SupabaseClient('https://example.invalid', 'test-key',
        httpClient: MockClient(backend.handle), isolate: _InlineJson());
    addTearDown(client.dispose);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': _me,
        'aud': 'authenticated',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    final organizations = OrganizationRepository(client: client);
    await organizations.list();
    await organizations.scopes(_org);
    await organizations.rooms(_org);
    await organizations.tasks().list(_it);
    for (final (table, order) in [
      ('organizations', 'name.asc'),
      ('organization_channels', 'name.asc'),
      ('organization_rooms', 'name.asc'),
      ('organization_tasks', 'due_on.asc.nullslast'),
    ]) {
      expect(backend.bodies(table).last['order'], startsWith(order),
          reason: table);
    }
  });

  testWidgets('a failed task list leaves the rest of the room usable',
      (tester) async {
    await _show(
        tester,
        _Backend(
            channels: one,
            rooms: [itRoom],
            notes: [_note('Escalation guide')],
            failTasks: true),
        roomId: _it);
    expect(find.text('Couldn’t load tasks. Trying again shortly.'),
        findsOneWidget);
    expect(find.text('All tasks'), findsOneWidget);
    expect(find.text('Escalation guide'), findsOneWidget);
    await _close(tester);
  });

  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'long names fit 360px at ${scale}x ${dark ? 'dark' : 'light'}',
          (tester) async {
        const long = 'Regional customer support and escalations';
        final backend = _Backend(channels: [
          _channelRow(_general, long),
          _channelRow(_sales, '$long abroad'),
        ], rooms: [
          _roomRow(_it, '$long desk', _general),
        ], tasks: [
          _task('$long follow-up', '2020-01-01'),
        ], notes: [
          _note('$long guide'),
        ]);
        await _show(tester, backend,
            size: const Size(360, 5200), textScale: scale, dark: dark);
        expect(find.text('No rooms yet.'), findsOneWidget);
        await tester.tap(find.text('New room'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('$long desk'));
        await tester.pumpAndSettle();
        expect(find.text('$long guide'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _close(tester);
      });
    }
  }
}
