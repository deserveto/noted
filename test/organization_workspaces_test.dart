import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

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
      expect(request.url.path, '/rest/v1/rpc/commit_organization_room_note');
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

  testWidgets('member can open organization details without owner controls',
      (tester) async {
    final client = _client(MockClient((request) async {
      return switch (request.url.path) {
        '/rest/v1/organizations' => _json([_row()], request),
        '/rest/v1/organization_channels' => _json([
            {'id': _owner, 'name': 'Design', 'archived_at': null}
          ], request),
        '/rest/v1/organization_rooms' => _json([
            {'id': _workspace, 'name': 'Research', 'archived_at': null}
          ], request),
        '/rest/v1/rpc/organization_scope_role' => _json('viewer', request),
        '/rest/v1/rpc/organization_role' => _json('viewer', request),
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
      home: OrganizationWorkspacesPage(
        repository: OrganizationRepository(client: client),
      ),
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
    await tester.tap(find.text('Channels'));
    await tester.pumpAndSettle();
    expect(find.text('New channel'), findsNothing);
    await tester.tap(find.text('Design'));
    await tester.pumpAndSettle();
    expect(find.text('New room'), findsNothing);
    await tester.tap(find.text('Research'));
    await tester.pumpAndSettle();
    expect(find.text('Research'), findsOneWidget);
    expect(find.text('Rename'), findsNothing);
    for (var i = 0; i < 2; i++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Organizations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
