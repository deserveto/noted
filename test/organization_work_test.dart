import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/organization_task.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/repositories/organization_task_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_channel_progress_page.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/views/organization_task_page.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:noted/views/room_notes_page.dart';
import 'package:noted/views/room_tasks_page.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

import 'support/fonts.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _org = '22222222-2222-4222-8222-222222222222';
const _channel = '33333333-3333-4333-8333-333333333333';
const _room = '44444444-4444-4444-8444-444444444444';
const _task = '55555555-5555-4555-8555-555555555555';

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

typedef _Handler = FutureOr<Object?> Function(http.Request request);

/// Thrown by a handler to answer with a PostgREST error.
class _Failure implements Exception {
  const _Failure(this.code, [this.status = 400]);
  const _Failure.missingRpc() : this('PGRST202', 404);
  final String code;
  final int status;
}

Future<SupabaseClient> _connect(Map<String, _Handler> routes) async {
  final client = SupabaseClient(
    'https://example.invalid',
    'test-key',
    httpClient: MockClient((request) async {
      final name = request.url.path.split('/').last;
      final handler = routes[name];
      if (handler == null) throw StateError('Unexpected request: $name');
      Object? body;
      var status = 200;
      try {
        body = await handler(request);
      } on _Failure catch (failure) {
        status = failure.status;
        body = {'code': failure.code, 'message': 'failed'};
      }
      final single =
          (request.headers['accept'] ?? '').contains('vnd.pgrst.object+json');
      return http.Response(
        jsonEncode(single && body is List ? body.single : body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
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
      'id': _actor,
      'aud': 'authenticated',
      'app_metadata': {},
      'user_metadata': {},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
  SupabaseService.setTestClient(client);
  addTearDown(() => SupabaseService.setTestClient(null));
  return client;
}

Future<void> _show(WidgetTester tester, Widget page,
    {bool dark = false, double textScale = 1}) async {
  await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>(
    create: (_) => AuthViewModel(AuthRepository()),
    child: MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: page,
    ),
  ));
}

Map<String, dynamic> _params(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

Map<String, dynamic> _note(String id, String title,
        {String updated = '2026-01-02T00:00:00Z'}) =>
    {
      'note_id': id,
      'created_by': _actor,
      'title': title,
      'category': 'Docs',
      'color': 'mint',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': updated,
    };

Map<String, dynamic> _taskRow(String title,
        {String id = _task, List<bool>? checklist}) =>
    {
      'id': id,
      'room_id': _room,
      'created_by': _actor,
      'assignee_id': null,
      'note_id': null,
      'title': title,
      'description': '',
      'status': 'todo',
      'due_on': null,
      'revision': 0,
      if (checklist != null)
        'organization_task_checklist': [
          for (final completed in checklist) {'completed': completed},
        ],
    };

Map<String, dynamic> _progress(int total, int completed) => {
      'total': total,
      'todo': total - completed,
      'in_progress': 0,
      'completed': completed,
      'completion_percent': total == 0 ? 0 : 100 * completed / total,
    };

String _today() => DateTime.now().toIso8601String().substring(0, 10);

void main() {
  setUpAll(loadNotedFonts);
  setUp(() => OrgRecentContext.clearUser(_actor));

  group('room notes', () {
    Map<String, _Handler> routes(_Handler search,
            {List<Map<String, dynamic>> Function()? notes, String? role}) =>
        {
          'organization_room_content_role': (_) => role ?? 'viewer',
          'organization_room_notes': (_) =>
              notes?.call() ??
              [_note('n1', 'Weekly sync'), _note('n2', 'Budget')],
          'search_organization_room_notes': search,
        };

    testWidgets('search matches note text through the server, debounced',
        (tester) async {
      final queries = <String>[];
      await _connect(routes((request) {
        expect(_params(request)['p_room_id'], _room);
        queries.add(_params(request)['p_query'] as String);
        return ['n2'];
      }));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();

      for (final text in ['qua', 'quart', 'quarterly ']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(queries, isEmpty);
      // Not "No matching notes": the answer is not known yet.
      expect(find.text('No matching notes'), findsNothing);
      expect(find.text('Searching inside notes…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(queries, ['quarterly']);
      expect(find.text('Budget'), findsOneWidget);
      expect(find.text('Weekly sync'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Weekly sync'), findsOneWidget);
      expect(queries, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a slow earlier search cannot replace a newer one',
        (tester) async {
      final first = Completer<Object?>();
      await _connect(routes((request) =>
          _params(request)['p_query'] == 'alpha' ? first.future : ['n2']));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'alpha');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(find.byType(TextField), 'beta');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Budget'), findsOneWidget);
      first.complete(['n1']);
      await tester.pumpAndSettle();
      expect(find.text('Budget'), findsOneWidget);
      expect(find.text('Weekly sync'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a failed text search keeps title matches and can be retried',
        (tester) async {
      var fail = true;
      await _connect(routes(
          (_) => fail ? throw const _Failure('57014', 500) : ['n1', 'n2']));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'budget');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Budget'), findsOneWidget);
      expect(find.textContaining('Couldn’t search inside notes'),
          findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.textContaining('Couldn’t search inside notes'), findsNothing);
      expect(find.text('Weekly sync'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a backend without the search RPC says so without a retry',
        (tester) async {
      await _connect(routes((_) => throw const _Failure.missingRpc()));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'budget');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Budget'), findsOneWidget);
      expect(find.textContaining('isn’t available yet'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('an open search runs again only when the notes changed',
        (tester) async {
      var searches = 0;
      var updated = '2026-01-02T00:00:00Z';
      await _connect(routes((_) {
        searches++;
        return searches == 1 ? <String>[] : ['n1'];
      }, notes: () => [_note('n1', 'Weekly sync', updated: updated)]));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'plan');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('No matching notes'), findsOneWidget);
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(searches, 1);
      updated = '2026-01-03T00:00:00Z';
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(searches, 2);
      expect(find.text('Weekly sync'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('app bar actions appear once the role is known',
        (tester) async {
      await _connect(routes((_) => [], role: 'member'));
      await _show(tester, const RoomNotesPage(roomId: _room));
      expect(find.byTooltip('New room note'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byTooltip('New room note'), findsOneWidget);
      expect(find.byTooltip('Room note actions'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('viewers never get the app bar actions', (tester) async {
      await _connect(routes((_) => []));
      await _show(tester, const RoomNotesPage(roomId: _room));
      await tester.pumpAndSettle();
      expect(find.byTooltip('New room note'), findsNothing);
      expect(find.byTooltip('Room note actions'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('checklists', () {
    for (final restoreSupported in [true, false]) {
      testWidgets(
          'Undo ${restoreSupported ? 'restores the removed item itself' : 'adds the title again on an older backend'}',
          (tester) async {
        final actions = <Map<String, dynamic>>[];
        await _connect({
          'organization_tasks': (_) => [_taskRow('Ship')],
          'organization_room_content_role': (_) => 'manager',
          'organization_task_checklist': (_) => [
                {'id': 'c1', 'title': 'Draft', 'completed': true},
              ],
          'list_organization_members': (_) => [],
          'manage_organization_task_checklist': (request) {
            final params = _params(request);
            actions.add(params);
            if (params['p_action'] == 'restore' && !restoreSupported) {
              throw const _Failure('22023');
            }
            return 'c1';
          },
        });
        await _show(
            tester,
            const OrganizationTaskPage(
                taskId: _task, roomId: _room, organizationId: _org));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.byTooltip('Manage Draft'), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.byTooltip('Manage Draft'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(actions.map((a) => a['p_action']),
            ['delete', 'restore', if (!restoreSupported) 'save']);
        expect(actions[1]['p_item_id'], 'c1');
        if (!restoreSupported) expect(actions[2]['p_title'], 'Draft');
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('room task cards show checklist progress from one request',
        (tester) async {
      var requests = 0;
      await _connect({
        'organization_room_content_role': (_) => 'member',
        'organization_tasks': (request) {
          requests++;
          expect(request.url.queryParameters['select'],
              contains('organization_task_checklist(completed)'));
          return [
            _taskRow('With steps', checklist: [true, false, true]),
            _taskRow('Without steps', id: _room, checklist: []),
          ];
        },
      });
      await _show(
          tester, const RoomTasksPage(roomId: _room, organizationId: _org));
      await tester.pumpAndSettle();
      expect(find.text('Without steps'), findsOneWidget);
      expect(find.text('Checklist 2/3'), findsOneWidget);
      expect(find.textContaining('Checklist '), findsOneWidget);
      expect(requests, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('progress', () {
    test('sends the local date and falls back on an older backend', () async {
      final calls = <Map<String, dynamic>>[];
      final client = await _connect({
        'organization_channel_dashboard': (request) {
          final params = _params(request);
          calls.add(params);
          if (params.containsKey('p_today')) throw const _Failure.missingRpc();
          return {'progress': _progress(2, 1), 'tasks': []};
        },
      });
      final data = await OrganizationTaskRepository(client: client)
          .dashboard(_channel, status: OrganizationTaskStatus.todo);
      expect(calls, hasLength(2));
      expect(calls.first['p_today'], _today());
      expect(calls.last.keys, isNot(contains('p_today')));
      expect(data.progress.total, 2);
    });

    testWidgets('paging follows the filtered list, not the progress total',
        (tester) async {
      await _connect({
        'organization_channels': (_) => [
              {'id': _channel, 'name': 'Design', 'archived_at': null}
            ],
        'organization_rooms': (_) => [],
        'list_organization_members': (_) => [],
        'organization_channel_dashboard': (request) => {
              'progress': _progress(120, 60),
              'overdue': 0,
              'room_summary': [],
              'task_count': _params(request)['p_status'] == null ? 120 : 1,
              'tasks': [_taskRow('Only match')],
            },
      });
      await _show(
          tester,
          const OrganizationChannelProgressPage(
              organizationId: _org, channelId: _channel));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Next'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All statuses'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Completed'));
      await tester.pumpAndSettle();
      expect(find.text('50% complete'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('Only match'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    Map<String, _Handler> screens({_Handler? overview, _Handler? dashboard}) =>
        {
          'organizations': (_) => [
                {
                  'id': _org,
                  'owner_id': _room,
                  'name': 'PTI',
                  'description': '',
                  'archived_at': null,
                }
              ],
          'organization_role': (_) => 'member',
          'organization_scope_role': (_) => 'member',
          'organization_room_content_role': (_) => 'member',
          'organization_channels': (_) => [
                {'id': _channel, 'name': 'Divisions', 'archived_at': null}
              ],
          'organization_rooms': (_) => [
                {
                  'id': _room,
                  'name': 'IT Helpdesk',
                  'archived_at': null,
                  'channel_id': _channel,
                }
              ],
          'organization_channel_members': (_) => [],
          'organization_room_notes': (_) => [],
          'list_organization_members': (_) => [],
          'organization_tasks': (_) => [],
          if (overview != null) 'organization_task_overview': overview,
          if (dashboard != null) 'organization_channel_dashboard': dashboard,
        };

    Map<String, dynamic> roomRow(String name, int total, int completed,
            [int overdue = 0]) =>
        {
          'room_id': name,
          'name': name,
          'channel_name': 'Divisions',
          'total': total,
          'completed': completed,
          'overdue': overdue,
        };

    Widget organization(SupabaseClient client) => OrganizationWorkspacesPage(
        repository: OrganizationRepository(client: client),
        organizationId: _org);

    Widget room(SupabaseClient client) => OrganizationHierarchyPage(
          repository: OrganizationRepository(client: client),
          organizationId: _org,
          channelId: _channel,
          roomId: _room,
        );

    testWidgets('organization page summarizes accessible rooms and refreshes',
        (tester) async {
      tester.view.physicalSize = const Size(400, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var completed = 1;
      final client = await _connect(screens(overview: (request) {
        expect(_params(request), {
          'p_organization_id': _org,
          'p_today': _today(),
        });
        return {
          'progress': _progress(4, completed),
          'overdue': 1,
          'room_count': 5,
          'rooms': [
            roomRow('Support', 1, 0, 1),
            roomRow('IT', 1, 1),
            roomRow('Marketing', 1, 0),
            roomRow('Sales', 1, 0),
          ],
        };
      }));
      await _show(tester, organization(client));
      await tester.pumpAndSettle();
      expect(find.text('Task progress'), findsOneWidget);
      expect(find.text('25% complete'), findsOneWidget);
      expect(find.text('1 of 4 active tasks completed'), findsOneWidget);
      expect(find.text('Counts tasks in the 5 rooms you can access.'),
          findsOneWidget);
      expect(find.text('Support'), findsNothing);
      await tester.tap(find.text('Show progress by room'));
      await tester.pumpAndSettle();
      expect(find.text('0/1 completed · 1 overdue'), findsOneWidget);
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Rooms'), findsOneWidget);

      completed = 2;
      await tester.pump(const Duration(seconds: 21));
      await tester.pumpAndSettle();
      expect(find.text('50% complete'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('organization page hides progress when it has nothing to count',
        (tester) async {
      for (final overview in <_Handler>[
        (_) => throw const _Failure.missingRpc(),
        (_) => {
              'progress': _progress(0, 0),
              'overdue': 0,
              'room_count': 0,
              'rooms': [],
            },
      ]) {
        final client = await _connect(screens(overview: overview));
        await _show(tester, organization(client));
        await tester.pumpAndSettle();
        expect(find.text('Rooms'), findsOneWidget);
        expect(find.text('Task progress'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('a progress failure leaves the page usable and can be retried',
        (tester) async {
      var fail = true;
      final client = await _connect(screens(
          overview: (_) => fail
              ? throw const _Failure('57014', 500)
              : {
                  'progress': _progress(0, 0),
                  'overdue': 0,
                  'room_count': 1,
                  'rooms': [],
                }));
      await _show(tester, organization(client));
      await tester.pumpAndSettle();
      expect(find.text('Rooms'), findsOneWidget);
      expect(find.text('Couldn’t load task progress.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('No active tasks in these rooms yet.'), findsOneWidget);
      expect(find.textContaining('% complete'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('room page shows its own progress and refreshes after Tasks',
        (tester) async {
      var completed = 1;
      final client = await _connect(screens(dashboard: (request) {
        expect(_params(request)['p_channel_id'], _channel);
        expect(_params(request)['p_room_id'], _room);
        return {
          'progress': _progress(2, completed),
          'overdue': 0,
          'room_summary': [],
          'task_count': 2,
          'tasks': [],
        };
      }));
      await _show(tester, room(client));
      await tester.pumpAndSettle();
      expect(find.text('50% complete'), findsOneWidget);
      expect(find.textContaining('you can access'), findsNothing);
      await tester.scrollUntilVisible(find.text('All tasks'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('All tasks'));
      await tester.pumpAndSettle();
      completed = 2;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(find.text('100% complete'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final dark in [false, true]) {
      for (final (width, scale) in [(360.0, 1.0), (360.0, 2.0)]) {
        testWidgets(
            'progress fits ${width.toInt()}px at ${scale}x ${dark ? 'dark' : 'light'}',
            (tester) async {
          tester.view.physicalSize = Size(width, 6000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final client = await _connect(screens(
            overview: (_) => {
              'progress': _progress(1240, 413),
              'overdue': 128,
              'room_count': 12,
              'rooms': [
                for (var i = 0; i < 12; i++)
                  roomRow('Regional customer support and escalations $i', 120,
                      40, 12),
              ],
            },
            dashboard: (_) => {
              'progress': _progress(1240, 413),
              'overdue': 128,
              'room_summary': [],
              'task_count': 1240,
              'tasks': [],
            },
          ));
          for (final page in [organization(client), room(client)]) {
            await _show(tester, page, dark: dark, textScale: scale);
            await tester.pumpAndSettle();
            expect(find.text('33.3% complete'), findsOneWidget);
            expect(find.text('128 overdue'), findsOneWidget);
            // At most two lines: a third means "complete" was split.
            expect(
                tester.getSize(find.text('33.3% complete')).height,
                lessThan(60 * scale));
            final byRoom = find.text('Show progress by room');
            if (byRoom.evaluate().isNotEmpty) {
              await tester.tap(byRoom);
              await tester.pumpAndSettle();
              expect(find.textContaining('Regional customer support'),
                  findsNWidgets(12));
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          }
        });
      }
    }
  });
}
