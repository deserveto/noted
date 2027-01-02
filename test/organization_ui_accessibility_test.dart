import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/models/organization_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_channel_progress_page.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/views/organization_members_page.dart';
import 'package:noted/views/organization_task_page.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:noted/views/organizations_section.dart';
import 'package:noted/views/room_notes_page.dart';
import 'package:noted/views/room_tasks_page.dart';
import 'package:noted/widgets/activity_sheet.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';
import 'support/progress.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _orgId = '22222222-2222-4222-8222-222222222222';
const _channelId = '33333333-3333-4333-8333-333333333333';
const _roomId = '44444444-4444-4444-8444-444444444444';

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

SupabaseClient _client(MockClient transport) => SupabaseClient(
      'https://example.invalid',
      'test-key',
      httpClient: transport,
      isolate: _InlineJson(),
      postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

Future<void> _signIn(SupabaseClient client) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': _actor,
        'email': 'maya@example.com',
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

class _FakeAuthRepo extends Fake implements AuthRepository {}

class _TestAuth extends AuthViewModel {
  _TestAuth() : super(_FakeAuthRepo());

  @override
  UserModel get user => UserModel(
        uid: _actor,
        name: 'Maya Chen',
        email: 'maya@example.com',
        createdAt: DateTime(2026),
      );
}

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance() + 0.05;
  final l2 = b.computeLuminance() + 0.05;
  return l1 > l2 ? l1 / l2 : l2 / l1;
}

http.Response _jsonOrObject(
  Map<String, dynamic> single,
  List<Map<String, dynamic>> list,
  http.BaseRequest request,
) {
  final wantsObject =
      (request.headers['accept'] ?? '').contains('vnd.pgrst.object+json');
  return _json(wantsObject ? single : list, request);
}

void main() {
  for (final dark in [false, true]) {
    testWidgets(
        'chipTheme selected and unselected labels meet WCAG AA contrast in ${dark ? 'dark' : 'light'} mode',
        (tester) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Wrap(
            children: [
              ChoiceChip(
                label: const Text('Selected Chip'),
                selected: true,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('Unselected Chip'),
                selected: false,
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      for (final (label, bg) in [
        ('Selected Chip', theme.chipTheme.selectedColor!),
        ('Unselected Chip', theme.chipTheme.backgroundColor!),
      ]) {
        final fg =
            DefaultTextStyle.of(tester.element(find.text(label))).style.color!;
        expect(_contrastRatio(fg, bg), greaterThanOrEqualTo(4.5),
            reason:
                '$label failed contrast in ${dark ? 'dark' : 'light'} mode');
      }
    });
  }

  testWidgets('a task row says it is overdue in words, not only in red',
      (tester) async {
    Future<void> show(DateTime due, {bool completed = false}) =>
        tester.pumpWidget(MaterialApp(
            theme: AppTheme.light,
            home: Builder(
                builder: (context) =>
                    Text(dueLabel(context, due, completed: completed)))));
    await show(DateTime(2020, 1, 5));
    expect(find.textContaining('Overdue ·'), findsOneWidget);
    await show(DateTime(2020, 1, 5), completed: true);
    expect(find.textContaining('Overdue'), findsNothing);
    await show(DateTime.now());
    expect(find.text('Due today'), findsOneWidget);
    expect(isOverdue(DateTime.now()), isFalse);
    expect(isOverdue(null), isFalse);
  });

  for (final (width, scale, dark) in [
    (320.0, 2.0, false),
    (320.0, 2.0, true),
    (360.0, 1.0, false),
    (360.0, 2.0, true),
    (390.0, 1.0, true),
    (430.0, 1.0, false),
  ]) {
    testWidgets(
        'organization screens render without overflow at ${width}px ${scale}x ${dark ? 'dark' : 'light'}',
        (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      OrgRecentContext.clearUser(_actor);
      addTearDown(() => OrgRecentContext.clearUser(_actor));

      const orgRow = {
        'id': _orgId,
        'owner_id': _actor,
        'name': 'North Studio Creative Workspace',
        'description': 'Cross-functional product launch and design review',
        'archived_at': null,
      };
      const channelRow = {
        'id': _channelId,
        'name': 'Design Systems & Research',
        'archived_at': null,
      };
      const roomRow = {
        'id': _roomId,
        'name': 'Product launch sprint',
        'archived_at': null,
        'channel_id': _channelId,
      };
      const taskRow = {
        'id': _roomId,
        'room_id': _roomId,
        'note_id': _roomId,
        'assignee_id': _actor,
        'created_by': _actor,
        'title': 'Finalize mobile responsiveness and accessibility review',
        'description': 'Check narrow 320px screens',
        'status': 'in_progress',
        'due_on': '2020-01-01',
        'revision': 1,
      };

      const noteRow = {
        'note_id': _roomId,
        'room_id': _roomId,
        'created_by': _actor,
        'updated_by': _actor,
        'title': 'Release readiness checklist notes',
        'content': '[{"insert":"Verify touch targets\\n"}]',
        'category': 'Design',
        'color': 'blue',
        'revision': 2,
        'archived_at': null,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-02T00:00:00Z',
      };
      var orgRoleName = 'owner';
      var scopeRoleName = 'manager';
      var contentRoleName = 'manager';

      final client = _client(MockClient((request) async {
        return switch (request.url.path) {
          '/rest/v1/organizations' => _jsonOrObject(orgRow, [orgRow], request),
          '/rest/v1/organization_channels' =>
            _jsonOrObject(channelRow, [channelRow], request),
          '/rest/v1/organization_rooms' =>
            _jsonOrObject(roomRow, [roomRow], request),
          '/rest/v1/rpc/organization_role' => _json(orgRoleName, request),
          '/rest/v1/rpc/organization_scope_role' =>
            _json(scopeRoleName, request),
          '/rest/v1/rpc/list_organization_members' => _json([
              {'user_id': _actor, 'display_name': 'Maya Chen', 'role': 'owner'},
            ], request),
          '/rest/v1/rpc/list_organization_invitations' => _json([
              {
                'id': _roomId,
                'email': 'alex@example.com',
                'role': 'member',
                'status': 'pending',
                'created_at': '2026-01-01T00:00:00Z',
                'expires_at': '2026-01-08T00:00:00Z',
              },
            ], request),
          '/rest/v1/rpc/list_organization_area_invitations' => _json([
              {
                'id': _channelId,
                'email': 'contractor.with.a.long.address@example.com',
                'scope_role': 'manager',
                'status': 'pending',
                'channel_name': 'Design Systems & Research',
                'room_name': 'Product launch sprint',
                'area_archived': true,
              },
            ], request),
          '/rest/v1/rpc/list_organization_scope_invitations' =>
            _json(const [], request),
          '/rest/v1/organization_channel_members' => _json([
              {
                'user_id': _actor,
                'role': 'manager',
                'channel_id': _channelId,
              },
            ], request),
          '/rest/v1/organization_room_members' => _json([
              {'user_id': _actor, 'role': scopeRoleName},
            ], request),
          '/rest/v1/rpc/organization_room_content_role' =>
            _json(contentRoleName, request),
          '/rest/v1/organization_room_notes' =>
            _jsonOrObject(noteRow, [noteRow], request),
          '/rest/v1/organization_tasks' =>
            _jsonOrObject(taskRow, [taskRow], request),
          '/rest/v1/organization_task_checklist' => _json([
              {
                'id': '55555555-5555-4555-8555-555555555555',
                'task_id': _roomId,
                'title': 'Check contrast on selected chips',
                'completed': false,
                'position': 0,
              },
            ], request),
          '/rest/v1/rpc/organization_channel_dashboard' => _json({
              'progress': {
                'total': 3,
                'todo': 1,
                'in_progress': 1,
                'completed': 1,
                'completion_percent': 33.3,
              },
              'overdue': 1,
              'room_summary': [
                {'room_id': _roomId, 'total': 3, 'completed': 1, 'overdue': 1},
              ],
              'tasks': [taskRow],
            }, request),
          '/rest/v1/rpc/organization_task_overview' => _json({
              'progress': {
                'total': 3,
                'todo': 1,
                'in_progress': 1,
                'completed': 1,
                'completion_percent': 33.3,
              },
              'overdue': 1,
              'room_count': 2,
              'rooms': [
                {
                  'room_id': _roomId,
                  'name': 'Product launch sprint',
                  'channel_name': 'Design Systems & Research',
                  'total': 3,
                  'completed': 1,
                  'overdue': 1,
                },
              ],
            }, request),
          '/rest/v1/notifications' => _json([
              {
                'id': '66666666-6666-4666-8666-666666666666',
                'user_id': _actor,
                'type': 'organization_task_assigned',
                'organization_id': _orgId,
                'actor_id': _actor,
                'actor_name': 'Maya Chen',
                'organization_name': 'North Studio Creative Workspace',
                'channel_name': 'Design Systems & Research',
                'room_name': 'Product launch sprint',
                'task_title': 'Finalize mobile responsiveness',
                'read': false,
                'created_at': '2026-01-02T00:00:00Z',
              },
            ], request),
          _ => throw StateError('Unexpected path: ${request.url.path}'),
        };
      }));
      addTearDown(client.dispose);
      await _signIn(client);
      SupabaseService.setTestClient(client);
      addTearDown(() => SupabaseService.setTestClient(null));

      final repo = OrganizationRepository(client: client);
      final auth = _TestAuth();
      addTearDown(auth.dispose);

      Widget wrap(Widget child) => ChangeNotifierProvider<AuthViewModel>.value(
            value: auth,
            child: MaterialApp(
              theme: dark ? AppTheme.dark : AppTheme.light,
              builder: (context, widget) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: widget!,
              ),
              home: child,
            ),
          );

      Future<void> checkScrolled(String text) async {
        if (find.textContaining(text).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            find.textContaining(text),
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        expect(find.textContaining(text), findsAtLeastNWidgets(1));
        expect(tester.takeException(), isNull);
      }

      // 1. Directory
      await tester.pumpWidget(wrap(Scaffold(
 body: ListView(children: [OrganizationsSection(key: const ValueKey('dir'),
        repository: repo)]))));
      await tester.pumpAndSettle();
      await checkScrolled('North Studio Creative Workspace');

      // 2. Organization home
      await tester.pumpWidget(wrap(OrganizationWorkspacesPage(
        key: const ValueKey('home'),
        repository: repo,
        organizationId: _orgId,
      )));
      await tester.pumpAndSettle();
      await checkScrolled('Product launch sprint');
      expect(find.text('Design Systems & Research'), findsNothing);

      // 3. Members
      await tester.pumpWidget(wrap(OrganizationMembersPage(
        key: const ValueKey('members'),
        organization: Organization.fromMap(orgRow),
        repository: repo,
      )));
      await tester.pumpAndSettle();
      await checkScrolled('alex@example.com');

      // 4. Hierarchy: Channel view
      await tester.pumpWidget(wrap(OrganizationHierarchyPage(
        key: const ValueKey('channel'),
        repository: repo,
        organizationId: _orgId,
        organizationName: 'North Studio Creative Workspace',
        channelId: _channelId,
        channelName: 'Design Systems & Research',
      )));
      await tester.pumpAndSettle();
      await checkScrolled('Product launch sprint');

      // 5. Hierarchy: Room view with viewer restrictions
      orgRoleName = 'viewer';
      scopeRoleName = 'viewer';
      contentRoleName = 'viewer';
      await tester.pumpWidget(wrap(OrganizationHierarchyPage(
        key: const ValueKey('room'),
        repository: repo,
        organizationId: _orgId,
        organizationName: 'North Studio Creative Workspace',
        channelId: _channelId,
        channelName: 'Design Systems & Research',
        roomId: _roomId,
      )));
      await tester.pumpAndSettle();
      await checkScrolled('View only');
      expect(find.text('Room access'), findsNothing);
      expect(find.text('Invite to room'), findsNothing);

      // 6. Room notes
      await tester.pumpWidget(wrap(const RoomNotesPage(
        roomId: _roomId,
        organizationId: _orgId,
        roomName: 'Product launch sprint',
        roomLabel: 'North Studio / Design',
      )));
      await tester.pumpAndSettle();
      await checkScrolled('Release readiness checklist notes');

      // 7. Room tasks
      orgRoleName = 'owner';
      scopeRoleName = 'manager';
      contentRoleName = 'manager';
      await tester.pumpWidget(wrap(const RoomTasksPage(
        roomId: _roomId,
        organizationId: _orgId,
        roomName: 'Product launch sprint',
        roomLabel: 'North Studio / Design',
      )));
      await tester.pumpAndSettle();
      expect(
          find.byWidgetPredicate((widget) =>
              widget is NotedAvatar && widget.name == 'Maya Chen'),
          findsWidgets);

      // 8. Task detail
      await tester.pumpWidget(wrap(const OrganizationTaskPage(
        taskId: _roomId,
        roomId: _roomId,
        organizationId: _orgId,
      )));
      await tester.pumpAndSettle();
      await checkScrolled('Check contrast on selected chips');

      // 9. Channel progress
      await tester.pumpWidget(wrap(const OrganizationChannelProgressPage(
        organizationId: _orgId,
        channelId: _channelId,
        channelName: 'Design Systems & Research',
        organizationName: 'North Studio',
      )));
      await tester.pumpAndSettle();
      await checkScrolled('1 overdue');
      expect(tasksDone(33), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 10. Activity sheet
      await tester.pumpWidget(wrap(const Scaffold(
        body: ActivitySheet(
          uid: _actor,
          organizationId: _orgId,
        ),
      )));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
