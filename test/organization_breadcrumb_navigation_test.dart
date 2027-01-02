import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:noted/views/organizations_section.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

const _actor = '41111111-1111-4111-8111-111111111111';
const _org = '42222222-2222-4222-8222-222222222222';
const _channel = '43333333-3333-4333-8333-333333333333';
const _room = '44444444-4444-4444-8444-444444444444';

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

/// Mocks the small slice of the backend needed to walk
/// Organization -> Room -> Room tasks as a plain member.
SupabaseClient _hierarchyClient({bool severalChannels = false}) => _client(MockClient((request) async {
      return switch (request.url.path) {
        '/rest/v1/organizations' => _json([
            {
              'id': _org,
              'owner_id': _actor,
              'name': 'Studio',
              'description': '',
              'archived_at': null,
            }
          ], request),
        '/rest/v1/organization_channels' => _json([
            {'id': _channel, 'name': 'Design', 'archived_at': null},
            if (severalChannels &&
                !request.url.queryParameters.containsKey('id'))
              {'id': _org, 'name': 'Sales', 'archived_at': null},
          ], request),
        '/rest/v1/organization_channel_members' ||
        '/rest/v1/organization_room_notes' =>
          _json([], request),
        '/rest/v1/organization_rooms' => _json([
            {
              'id': _room,
              'name': 'Workshop',
              'archived_at': null,
              'channel_id': _channel,
            }
          ], request),
        '/rest/v1/organization_tasks' => _json([], request),
        '/rest/v1/rpc/organization_role' => _json('member', request),
        '/rest/v1/rpc/organization_scope_role' => _json('member', request),
        '/rest/v1/rpc/organization_room_content_role' =>
          _json('member', request),
        '/rest/v1/rpc/list_organization_members' => _json([
            {'user_id': _actor, 'display_name': 'Member', 'role': 'member'}
          ], request),
        _ => throw StateError('Unexpected request path: ${request.url.path}'),
      };
    }));

/// Drives the UI from the organization list down to the room's Tasks page,
/// the same path a member follows in the app: list -> organization detail
/// -> room -> room tasks.
Future<void> _openRoomTasks(WidgetTester tester, SupabaseClient client) async {
  await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>(
    create: (_) => AuthViewModel(AuthRepository()),
    child: MaterialApp(
      navigatorObservers: [OrgRouteTracker.instance],
      home: Scaffold(
 body: ListView(children: [OrganizationsSection(repository: OrganizationRepository(client: client))])),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Studio'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Workshop'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Workshop'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text('All tasks'), 200,
      scrollable: find.byType(Scrollable).first);
  await tester.tap(find.text('All tasks'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    OrgRouteTracker.instance.clearForTest();
    // OrgRecentContext is also a process-wide singleton; clear the "Continue
    // in..." shortcut a previous test may have left for this actor so the
    // organization list renders the same way every test starts.
    OrgRecentContext.clearUser(_actor);
  });

  testWidgets('a short path stays on one line at 360px', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: OrgBreadcrumb([
      (label: 'PTI', onTap: () {}),
      (label: 'Operations', onTap: () {}),
    ]))));
    expect(tester.getCenter(find.text('PTI')).dy,
        tester.getCenter(find.text('Operations')).dy);
    expect(tester.getSize(find.byType(InkWell).first).height,
        greaterThanOrEqualTo(44));
  });

  testWidgets(
      'tapping the organization breadcrumb segment from room tasks pops to the organization page',
      (tester) async {
    final client = _hierarchyClient();
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    // RoomTasksPage builds its own repository from the global service
    // client rather than taking one as a constructor parameter.
    SupabaseService.setTestClient(client);
    addTearDown(() => SupabaseService.setTestClient(null));
    await _openRoomTasks(tester, client);

    // Confirm we are on Room tasks before navigating away from it.
    expect(find.text('Studio'), findsOneWidget); // breadcrumb segment
    // The only channel is not worth naming.
    expect(find.text('Design'), findsNothing);
    expect(find.text('Workshop'), findsOneWidget); // page heading

    await tester.tap(find.text('Studio'));
    await tester.pumpAndSettle();

    // Landed on the organization detail page, which lists the room.
    expect(find.text('Members'), findsOneWidget);
    expect(find.text('Rooms'), findsOneWidget);
    expect(find.text('Workshop'), findsOneWidget);
    expect(find.text('Room tasks'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'tapping the channel breadcrumb segment from room tasks opens the channel page',
      (tester) async {
    final client = _hierarchyClient(severalChannels: true);
    addTearDown(client.dispose);
    await _signIn(client, _actor);
    SupabaseService.setTestClient(client);
    addTearDown(() => SupabaseService.setTestClient(null));
    await _openRoomTasks(tester, client);

    await tester.tap(find.text('Design'));
    await tester.pumpAndSettle();

    // Landed on the channel page: its "Rooms" section and the room it
    // lists are visible; the room tasks heading is gone.
    expect(find.text('Rooms'), findsOneWidget);
    expect(find.text('Workshop'), findsOneWidget);
    expect(find.text('Room tasks'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'a breadcrumb segment whose route is not on the stack pushes a fresh page instead of popping to an unrelated one',
      (tester) async {
    // Room tasks pushed directly as the only route: nothing it points back
    // to (organization, channel) was ever actually pushed, so OrgRouteTracker
    // has no record of those route names.
    final client = _hierarchyClient();
    addTearDown(client.dispose);
    await _signIn(client, _actor);

    final repo = OrganizationRepository(client: client);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      navigatorObservers: [OrgRouteTracker.instance],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: OrgBreadcrumb([
              (
                label: 'Studio',
                onTap: () => navigateToOrgLevel(
                  context,
                  routeName: orgOrganizationRouteName(_org),
                  fallback: (_) => OrganizationWorkspacesPage(
                    repository: repo,
                    organizationId: _org,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(navigatorKey.currentState!.canPop(), isFalse);
    await tester.tap(find.text('Studio'));
    await tester.pumpAndSettle();

    // A fresh organization page was pushed (not a pop to something else):
    // its own content is visible, and the original page is still beneath it.
    expect(find.text('Members'), findsOneWidget);
    expect(navigatorKey.currentState!.canPop(), isTrue);
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Studio'), findsOneWidget);
    expect(find.text('Members'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
