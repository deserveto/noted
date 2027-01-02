import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/organization_model.dart';
import 'package:noted/models/organization_task.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_task_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_members_page.dart';
import 'package:noted/views/room_tasks_page.dart';
import 'package:noted/views/organization_channel_progress_page.dart';
import 'package:provider/provider.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/views/organizations_section.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';
import 'support/progress.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _owner = '22222222-2222-4222-8222-222222222222';
const _workspace = '33333333-3333-4333-8333-333333333333';

SupabaseClient _client(MockClient transport) => SupabaseClient(
      'https://example.invalid',
      'test-key',
      httpClient: transport,
      isolate: _InlineJson(),
      postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

Future<void> _signIn(SupabaseClient client, String uid) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': uid,
        'aud': 'authenticated',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));

http.Response _json(Object body, http.BaseRequest request) => http.Response(
      jsonEncode(body),
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object?> _row({String owner = _owner, String? archivedAt}) => {
      'id': _workspace,
      'owner_id': owner,
      'name': 'Studio',
      'description': 'Design team',
      'archived_at': archivedAt,
    };

void main() {
  test('unconfigured room repositories are safe and cannot write', () async {
    final room = RoomNoteRepository(_workspace);
    expect(room.sameAccount, isFalse);
    expect(OrganizationTaskRepository().sameAccount, isFalse);
    await expectLater(
        room.createNote(NoteModel.empty(_actor)), throwsStateError);
  });

  test('account switch during room poll rejects the previous response',
      () async {
    late final SupabaseClient client;
    client = _client(MockClient((request) async {
      await _signIn(client, _owner);
      return _json('manager', request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repo = RoomNoteRepository(_workspace, client: client);
    await expectLater(repo.refreshRole(), throwsStateError);
    expect(repo.canEdit, isFalse);
  });

  testWidgets('sole owner must confirm deletion of archived content',
      (tester) async {
    var purges = 0;
    final client = _client(MockClient((request) async {
      if (request.method == 'GET') {
        return _json(
            [_row(owner: _actor, archivedAt: '2026-12-11T00:00:00Z')], request);
      }
      expect(request.url.path, '/rest/v1/rpc/purge_archived_organization');
      expect(jsonDecode(request.body), {'p_organization_id': _workspace});
      purges++;
      return _json(true, request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
 body: ListView(children: [OrganizationsSection(repository: OrganizationRepository(client: client))]))));
    await tester.pumpAndSettle();
    // Archived ones stay out of the way until asked for.
    expect(find.text('Studio'), findsNothing);
    await tester.tap(find.text('Show archived'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Studio'));
    await tester.pumpAndSettle();
    for (final action in ['Cancel', 'Delete']) {
      await tester.tap(find.text('Delete organization'));
      await tester.pumpAndSettle();
      expect(find.textContaining('notes, attachments, tasks'), findsOneWidget);
      expect(purges, 0);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(purges, 1);
  });

  test('reads organization profile and creates through the owner RPC',
      () async {
    final client = _client(MockClient((request) async {
      if (request.method == 'GET') {
        expect(request.url.path, '/rest/v1/organizations');
        return _json(
            [_row(owner: _actor, archivedAt: '2026-12-11T00:00:00Z')], request);
      }
      expect(request.url.path, '/rest/v1/rpc/create_organization');
      expect(jsonDecode(request.body), {
        'p_name': 'Studio',
        'p_description': 'Design team',
      });
      return _json(_workspace, request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repository = OrganizationRepository(client: client);

    final organization = (await repository.list()).single;
    expect(organization.isArchived, isTrue);
    expect(organization.ownerId, _actor);
    expect(await repository.create('Studio', 'Design team'), _workspace);
  });

  test('submits the invitation code with an explicit decision', () async {
    final client = _client(MockClient((request) async {
      expect(
          request.url.path, '/rest/v1/rpc/respond_to_organization_invitation');
      expect(jsonDecode(request.body), {'p_token': 'ab12', 'p_accept': false});
      return _json('declined', request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repository = OrganizationRepository(client: client);
    await repository.respondToInvitation('  AB12 ', accept: false);
  });

  test('room note writes use only the room revision API and a retry-stable ID',
      () async {
    final ids = <String>[];
    final client = _client(MockClient((request) async {
      expect(
          request.url.path, '/rest/v1/rpc/commit_organization_room_note_once');
      final body = jsonDecode(request.body) as Map;
      expect(body['p_room_id'], _workspace);
      expect(body['p_expected_revision'], isNull);
      final id = body['p_note_id'] as String;
      ids.add(id);
      return _json({
        'note': {
          ...body['p_draft'] as Map,
          'note_id': id,
          'created_by': _actor,
          'revision': 0,
        },
      }, request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repo = RoomNoteRepository(_workspace, client: client);
    final note = NoteModel.empty(_actor).copyWith(title: 'Room document');
    expect(await repo.createNote(note), await repo.createNote(note));
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
  });

  test('creator task writes self-assign and keep the room note reference',
      () async {
    final client = _client(MockClient((request) async {
      expect(request.url.path, '/rest/v1/rpc/save_organization_task');
      final body = jsonDecode(request.body) as Map;
      expect(body['p_room_id'], _workspace);
      expect(body['p_fields'], {
        'title': 'Plan',
        'description': 'Draft',
        'note_id': _owner,
        'due_on': '2026-12-20',
        'assignee_id': _actor,
      });
      return _json(_actor, request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repo = OrganizationTaskRepository(client: client);
    final id = await repo.save(
        _workspace,
        OrganizationTaskDraft(
          title: 'Plan',
          description: 'Draft',
          noteId: _owner,
          assigneeId: _owner,
          dueOn: DateTime(2026, 12, 20),
        ),
        assign: false);
    expect(id, _actor);
  });

  testWidgets(
      'viewer can filter room tasks without receiving creation controls',
      (tester) async {
    String? filter;
    final client = _client(MockClient((request) async {
      if (request.url.path.endsWith('organization_room_content_role')) {
        return _json('viewer', request);
      }
      expect(request.url.path, '/rest/v1/organization_tasks');
      filter = request.url.queryParameters['status'];
      return _json([
        {
          'id': _owner,
          'room_id': _workspace,
          'title': 'Publish',
          'description': '',
          'status': 'completed',
          'revision': 0,
        },
      ], request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    SupabaseService.setTestClient(client);
    addTearDown(() => SupabaseService.setTestClient(null));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AuthViewModel(AuthRepository()),
      child: const MaterialApp(
          home: RoomTasksPage(roomId: _workspace, organizationId: _owner)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Publish'), findsOneWidget);
    expect(find.text('New task'), findsNothing);
    await tester.tap(find.widgetWithText(NotedChip, 'Completed'));
    await tester.pumpAndSettle();
    expect(filter, 'eq.completed');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('channel dashboard uses server totals and refreshes on a timer',
      (tester) async {
    var completed = 1;
    var requests = 0;
    final client = _client(MockClient((request) async {
      if (request.url.path.endsWith('organization_channels')) {
        return _json([
          {'id': _owner, 'name': 'Design', 'archived_at': null}
        ], request);
      }
      if (request.url.path.endsWith('organization_rooms') ||
          request.url.path.endsWith('list_organization_members')) {
        return _json([], request);
      }
      expect(request.url.path, '/rest/v1/rpc/organization_channel_dashboard');
      requests++;
      final params = jsonDecode(request.body) as Map;
      expect(params['p_limit'], 50);
      expect(params['p_channel_id'], _owner);
      return _json({
        'progress': {
          'total': 2,
          'todo': 2 - completed,
          'completed': completed,
          'in_progress': 0,
          'completion_percent': completed * 50,
        },
        'tasks': []
      }, request);
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    SupabaseService.setTestClient(client);
    addTearDown(() => SupabaseService.setTestClient(null));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AuthViewModel(AuthRepository()),
      child: const MaterialApp(
          home: OrganizationChannelProgressPage(
              organizationId: _workspace, channelId: _owner)),
    ));
    await tester.pumpAndSettle();
    expect(tasksDone(50), findsOneWidget);
    completed = 2;
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(tasksDone(100), findsOneWidget);
    expect(requests, greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('member can open organization details without owner controls',
      (tester) async {
    final client = _client(MockClient((request) async {
      return switch (request.url.path) {
        '/rest/v1/organizations' => _json([_row()], request),
        '/rest/v1/organization_channels' => _json([
            {'id': _owner, 'name': 'Design', 'archived_at': null}
          ], request),
        '/rest/v1/organization_rooms' => _json([
            {
              'id': _workspace,
              'name': 'Research',
              'archived_at': null,
              'channel_id': _owner,
            }
          ], request),
        '/rest/v1/organization_channel_members' ||
        '/rest/v1/organization_tasks' ||
        '/rest/v1/organization_room_notes' =>
          _json([], request),
        '/rest/v1/rpc/organization_scope_role' => _json('viewer', request),
        '/rest/v1/rpc/organization_role' => _json('viewer', request),
        '/rest/v1/rpc/organization_task_overview' => _json({
            'progress': {
              'total': 0,
              'todo': 0,
              'in_progress': 0,
              'completed': 0,
              'completion_percent': 0,
            },
            'overdue': 0,
            'room_count': 0,
            'rooms': [],
          }, request),
        '/rest/v1/rpc/list_organization_members' => _json([
            {
              'user_id': _owner,
              'display_name': 'Studio owner',
              'role': 'owner'
            },
            {'user_id': _actor, 'display_name': 'Guest', 'role': 'viewer'},
          ], request),
        _ => throw StateError('Unexpected request path: ${request.url.path}'),
      };
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
 body: ListView(children: [OrganizationsSection(repository: OrganizationRepository(client: client))])),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Studio'));
    await tester.pumpAndSettle();

    expect(find.text('Design team'), findsOneWidget);
    expect(find.text('Organization settings'), findsNothing);
    expect(find.text('Archive organization'), findsNothing);
    await tester.tap(find.text('Members'));
    await tester.pumpAndSettle();
    expect(find.text('Studio owner'), findsOneWidget);
    expect(find.text('Viewer'), findsOneWidget);
    expect(find.text('Invite member'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Channels'), findsNothing);
    expect(find.text('New room'), findsNothing);
    await tester.tap(find.text('Research'));
    await tester.pumpAndSettle();
    expect(find.text('Research'), findsOneWidget);
    expect(find.text('Rename'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Back on the organization list, which says its name once.
    expect(find.text('Organizations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a member can leave an organization and returns to where they came from',
      (tester) async {
    var left = 0;
    final client = _client(MockClient((request) async {
      if (request.url.path == '/rest/v1/rpc/leave_organization') {
        expect(jsonDecode(request.body), {'p_organization_id': _workspace});
        left++;
        return _json(true, request);
      }
      return switch (request.url.path) {
        '/rest/v1/organizations' => _json([_row(owner: _owner)], request),
        '/rest/v1/rpc/organization_role' => _json('member', request),
        '/rest/v1/rpc/list_organization_members' => _json([
            {'user_id': _owner, 'display_name': 'Owner', 'role': 'owner'},
            {'user_id': _actor, 'display_name': 'Me', 'role': 'member'},
          ], request),
        _ => throw StateError('Unexpected request path: ${request.url.path}'),
      };
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    final repo = OrganizationRepository(client: client);
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [OrgRouteTracker.instance],
      home: const Scaffold(body: Text('Home')),
    ));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push(MaterialPageRoute(
      builder: (_) => OrganizationMembersPage(
        organization: Organization.fromMap(_row(owner: _owner)),
        repository: repo,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Leave organization'), findsOneWidget);
    await tester.tap(find.text('Leave organization'));
    await tester.pumpAndSettle();
    // The confirm dialog spells out the consequence before leaving.
    expect(find.textContaining('lose access'), findsOneWidget);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();

    expect(left, 1);
    expect(find.text('Home'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a room manager can view and restore an archived task',
      (tester) async {
    var restores = 0;
    var archivedRows = [
      {
        'id': _owner,
        'room_id': _workspace,
        'title': 'Old task',
        'description': '',
        'status': 'todo',
        'revision': 0,
      },
    ];
    final client = _client(MockClient((request) async {
      if (request.url.path == '/rest/v1/rpc/restore_organization_task') {
        expect(jsonDecode(request.body), {'p_task_id': _owner});
        restores++;
        archivedRows = [];
        return _json(true, request);
      }
      return switch (request.url.path) {
        '/rest/v1/rpc/organization_room_content_role' =>
          _json('manager', request),
        '/rest/v1/organization_tasks' => _json([], request),
        '/rest/v1/rpc/list_archived_organization_tasks' =>
          _json(archivedRows, request),
        _ => throw StateError('Unexpected request path: ${request.url.path}'),
      };
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    SupabaseService.setTestClient(client);
    addTearDown(() => SupabaseService.setTestClient(null));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => AuthViewModel(AuthRepository()),
      child: const MaterialApp(
          home: RoomTasksPage(roomId: _workspace, organizationId: _owner)),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Archived'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(find.text('Old task'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Restore'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(restores, 1);
    expect(find.text('No archived tasks.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
