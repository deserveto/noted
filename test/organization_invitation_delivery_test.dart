import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/organization_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/organization_links.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/views/organization_members_page.dart';
import 'package:noted/widgets/activity_sheet.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

import 'support/fonts.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _org = '22222222-2222-4222-8222-222222222222';
const _channel = '33333333-3333-4333-8333-333333333333';
const _room = '44444444-4444-4444-8444-444444444444';
const _member = '55555555-5555-4555-8555-555555555555';
const _invitation = '66666666-6666-4666-8666-666666666666';
final _code = 'ab' * 32;

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

class _Auth extends AuthViewModel {
  _Auth() : super(_AuthRepository());

  @override
  bool get isInitializing => false;

  @override
  bool get isAuthenticated => true;

  @override
  UserModel? get user => UserModel(
      uid: _actor,
      name: 'Maya Chen',
      email: 'maya@example.com',
      createdAt: DateTime(2026));
}

class _AuthRepository extends Fake implements AuthRepository {}

class _Failure {
  const _Failure(this.status, this.code);
  final int status;
  final String code;
}

const _missingFunction = _Failure(404, 'PGRST202');

/// Answers by the last path segment. A function value receives the JSON body.
class _Backend {
  _Backend(this.answers);

  final Map<String, Object?> answers;
  final calls = <(String, Map<String, dynamic>)>[];

  Iterable<Map<String, dynamic>> bodies(String name) =>
      calls.where((call) => call.$1 == name).map((call) => call.$2);

  Future<http.Response> handle(http.Request request) async {
    final name = request.url.pathSegments.last;
    final body = request.body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    calls.add((name, body));
    if (!answers.containsKey(name)) throw StateError('Unexpected call: $name');
    var answer = answers[name];
    if (answer is Object? Function(Map<String, dynamic>)) answer = answer(body);
    final failure = answer is _Failure ? answer : null;
    if (answer is List &&
        (request.headers['accept'] ?? '').contains('vnd.pgrst.object')) {
      answer = answer.single;
    }
    return http.Response(
      jsonEncode(failure == null
          ? answer
          : {'code': failure.code, 'message': 'Refused.'}),
      failure?.status ?? 200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  }
}

Map<String, Object?> _area(String id, String name, {bool archived = false}) => {
      'id': id,
      'name': name,
      'archived_at': archived ? '2026-12-11T00:00:00Z' : null,
    };

Map<String, Object?> _answers([Map<String, Object?> overrides = const {}]) => {
      'organizations': [
        {
          'id': _org,
          'owner_id': _actor,
          'name': 'Studio',
          'description': '',
          'archived_at': null,
        }
      ],
      'organization_role': 'owner',
      'organization_scope_role': 'manager',
      'organization_channels': [_area(_channel, 'Design')],
      'organization_rooms': [
        {..._area(_room, 'Print'), 'channel_id': _channel}
      ],
      'organization_tasks': const [],
      'organization_room_notes': const [],
      'organization_channel_members': const [],
      'organization_room_members': const [],
      'list_organization_members': [
        {'user_id': _actor, 'display_name': 'Maya Chen', 'role': 'owner'},
        {'user_id': _member, 'display_name': 'Sam Okoro', 'role': 'member'},
      ],
      'list_organization_invitations': const [],
      'list_organization_area_invitations': const [],
      'list_organization_scope_invitations': const [],
      'list_organization_room_inherited_access': const [],
      ...overrides,
    };

Future<_Backend> _pump(
  WidgetTester tester,
  Widget Function(OrganizationRepository) page,
  Map<String, Object?> answers, {
  Size size = const Size(360, 900),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = _Backend(answers);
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
      'id': _actor,
      'email': 'maya@example.com',
      'aud': 'authenticated',
      'app_metadata': {},
      'user_metadata': {},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
  SupabaseService.setTestClient(client);
  addTearDown(() => SupabaseService.setTestClient(null));
  await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>(
    create: (_) => _Auth(),
    child: MaterialApp(
      theme: AppTheme.light,
      home: page(OrganizationRepository(client: client)),
    ),
  ));
  await tester.pumpAndSettle();
  return backend;
}

Widget _members(OrganizationRepository repository) => OrganizationMembersPage(
      organization: Organization.fromMap(const {
        'id': _org,
        'owner_id': _actor,
        'name': 'Studio',
        'description': '',
        'archived_at': null,
      }),
      repository: repository,
    );

Widget Function(OrganizationRepository) _areaPage({String? roomId = _room}) =>
    (repository) => OrganizationHierarchyPage(
          repository: repository,
          organizationId: _org,
          organizationName: 'Studio',
          channelId: _channel,
          channelName: 'Design',
          roomId: roomId,
        );

Future<void> _invite(WidgetTester tester, {required bool byEmail}) async {
  final open = find.text('Invite member');
  for (var i = 0; i < 20 && open.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(open.first);
  await tester.pumpAndSettle();
  await tester.tap(open.first);
  await tester.pumpAndSettle();
  if (byEmail) {
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    expect(find.text('Noted emails the code to this address.'), findsOneWidget);
  } else {
    expect(
        find.text('Appears in their Noted Activity. You get a code to share.'),
        findsOneWidget);
  }
  await tester.enterText(find.byType(TextFormField), 'sam@example.com');
  final submit = find.text(byEmail ? 'Send email' : 'Create invitation');
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadNotedFonts);

  test('a shared message holds one code, no web link, and can be pasted whole',
      () {
    final message = organizationInviteMessage(
        area: 'Studio', email: 'sam@example.com', code: _code);
    expect(message, contains('noted://app/org-invite/$_code'));
    expect(message, contains('Teams > Organizations > Enter invitation code'));
    expect(message, isNot(contains('http')));
    expect(
        organizationInviteTokenFromLink(message, allowRawCode: true), _code);
    expect(organizationInviteTokenFromLink(message), isNull);
    expect(
        organizationInviteTokenFromLink('$_code and ${'c' * 64}',
            allowRawCode: true),
        isNull);
    expect(
        organizationInviteTokenFromLink('a' * 65, allowRawCode: true), isNull);
  });

  testWidgets('a direct invitation offers its code to copy', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    final backend = await _pump(
        tester,
        _members,
        _answers({
          'organization-invitations': {
            'id': _invitation,
            'delivery': 'direct',
            'emailSent': false,
            'code': _code,
          },
        }));
    await _invite(tester, byEmail: false);

    expect(backend.bodies('organization-invitations').single, {
      'organizationId': _org,
      'email': 'sam@example.com',
      'role': 'member',
      'delivery': 'direct',
    });
    expect(find.text('Invitation created'), findsOneWidget);
    expect(find.textContaining('Invitation sent'), findsNothing);
    await tester.tap(find.text('Copy message'));
    await tester.pumpAndSettle();
    expect(find.text('Message copied.'), findsOneWidget);
    expect(copied, contains(_code));
    expect(copied, contains('invited to Studio on Noted'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('inviting works at 320px with 200% text', (tester) async {
    await _pump(
        tester,
        _members,
        _answers({
          'organization-invitations': {
            'id': _invitation,
            'delivery': 'direct',
            'emailSent': false,
            'code': _code,
          },
        }),
        size: const Size(320, 640),
        textScale: 2);
    await _invite(tester, byEmail: false);
    for (final action in ['Copy message', 'Share message']) {
      await tester.ensureVisible(find.text(action));
      await tester.pumpAndSettle();
      expect(find.text(action).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('an emailed room invitation names the address and keeps the code',
      (tester) async {
    final backend = await _pump(
        tester,
        _areaPage(),
        _answers({
          'organization-invitations': {
            'id': _invitation,
            'delivery': 'email',
            'emailSent': true,
            'code': _code,
          },
        }));
    await _invite(tester, byEmail: true);

    final body = backend.bodies('organization-invitations').single;
    expect([body['delivery'], body['channelId'], body['roomId']],
        ['email', _channel, _room]);
    expect(find.text('Invitation sent to sam@example.com.'), findsOneWidget);
    await tester.tap(find.text('Share code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('invited to Print in Studio on Noted'),
        findsOneWidget);
  });

  testWidgets('a failed email still hands the inviter a usable code',
      (tester) async {
    await _pump(
        tester,
        _members,
        _answers({
          'organization-invitations': {
            'id': _invitation,
            'delivery': 'email',
            'emailSent': false,
            'code': _code,
          },
        }));
    await _invite(tester, byEmail: true);
    expect(find.textContaining('couldn’t confirm the email to sam@example.com'),
        findsOneWidget);
    expect(find.textContaining('Invitation sent'), findsNothing);
    expect(find.textContaining(_code), findsOneWidget);
  });

  testWidgets('an older backend that only emails is reported as sent',
      (tester) async {
    await _pump(tester, _members,
        _answers({'organization-invitations': {'id': _invitation}}));
    await _invite(tester, byEmail: false);
    expect(find.text('Invitation sent to sam@example.com.'), findsOneWidget);
    expect(find.text('Share code'), findsNothing);
  });

  testWidgets('Members lists and revokes channel and room invitations',
      (tester) async {
    final backend = await _pump(
        tester,
        _members,
        _answers({
          'list_organization_area_invitations': [
            {
              'id': _invitation,
              'email': 'room@example.com',
              'scope_role': 'manager',
              'status': 'pending',
              'channel_name': 'Design',
              'room_name': 'Print',
              'area_archived': true,
            },
          ],
          'revoke_organization_invitation': null,
        }));
    await tester.scrollUntilVisible(find.text('Revoke'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Revoke'));
    await tester.pumpAndSettle();
    expect(find.text('Channel and room invitations'), findsOneWidget);
    expect(find.text('Manager · Pending · Design / Print (archived)'),
        findsOneWidget);
    await tester.tap(find.text('Revoke'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revoke').last);
    await tester.pumpAndSettle();
    expect(backend.bodies('revoke_organization_invitation').single,
        {'p_organization_id': _org, 'p_invitation_id': _invitation});
  });

  testWidgets('pages still load before the new functions are deployed',
      (tester) async {
    await _pump(tester, _members,
        _answers({'list_organization_area_invitations': _missingFunction}));
    expect(find.text('Sam Okoro'), findsOneWidget);
    expect(find.text('Channel and room invitations'), findsNothing);

    await _pump(
        tester,
        _areaPage(),
        _answers({
          'list_organization_room_inherited_access': _missingFunction,
          'organization_channel_members': [
            {'user_id': _member, 'role': 'viewer'},
          ],
        }));
    expect(find.text('Viewer · Access to all rooms'), findsOneWidget);
  });

  testWidgets('a room-only manager sees access inherited from the channel',
      (tester) async {
    await _pump(
        tester,
        _areaPage(),
        _answers({
          'organization_role': 'member',
          'organization_scope_role': (Map<String, dynamic> body) =>
              body['p_room_id'] == null ? null : 'manager',
          'list_organization_members': [
            {'user_id': _actor, 'display_name': 'Maya Chen', 'role': 'member'},
            {'user_id': _member, 'display_name': 'Sam Okoro', 'role': 'member'},
          ],
          'list_organization_room_inherited_access': [
            {'user_id': _member, 'role': 'member'},
          ],
          'organization_channels': [
            _area(_channel, 'Design'),
            _area(_org, 'Sales'),
          ],
        }));
    expect(find.text('Member · From the channel'), findsOneWidget);
    expect(find.text('No access'), findsNothing);
  });

  testWidgets('an archived area with content explains why it stays',
      (tester) async {
    for (final (roomId, reason) in [
      (_room, 'because it has notes or tasks'),
      (null, 'because it has rooms'),
    ]) {
      await _pump(
          tester,
          _areaPage(roomId: roomId),
          _answers({
            'organization_channels': [
              _area(_channel, 'Design', archived: roomId == null)
            ],
            'organization_rooms': [_area(_room, 'Print', archived: true)],
            'organization_area_has_content': true,
          }));
      expect(find.textContaining(reason), findsOneWidget);
      await tester.tap(
          find.byTooltip(roomId == null ? 'Manage channel' : 'Manage room'));
      await tester.pumpAndSettle();
      expect(find.text('Restore'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a refused deletion does not ask for impossible cleanup',
      (tester) async {
    await _pump(
        tester,
        _areaPage(),
        _answers({
          'organization_rooms': [_area(_room, 'Print', archived: true)],
          'organization_area_has_content': _missingFunction,
          'manage_organization_scope': const _Failure(409, '23503'),
        }));
    await tester.tap(find.byTooltip('Manage room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('because it has notes or tasks'),
        findsOneWidget);
    expect(find.textContaining('Remove the remaining content'), findsNothing);
  });

  group('Activity', () {
    final activity = {
      'notifications': [
        {
          'id': 'activity',
          'user_id': _actor,
          'type': 'organization',
          'title': 'Organization invitation',
          'body': 'Open to review and respond, or use your invitation code.',
          'actor_id': _member,
          'actor_name': 'Sam Okoro',
          'read': true,
          'created_at': '2026-12-30T00:00:00Z',
        },
      ],
      'organization_activity_destination': {
        'organization_id': _org,
        'channel_id': null,
        'room_id': null,
        'event': 'invitation',
        'entity_id': _invitation,
      },
      'organization_role': 'member',
    };
    Widget sheet(OrganizationRepository _) =>
        const Scaffold(body: ActivitySheet(uid: _actor));

    testWidgets('opens an invitation and accepts it without a code',
        (tester) async {
      final backend = await _pump(
          tester,
          sheet,
          _answers({
            ...activity,
            'preview_organization_invitation_by_id': {
              'organization_id': _org,
              'organization_name': 'Studio',
              'scope_kind': 'organization',
              'role': 'member',
              'inviter_name': 'Sam Okoro',
              'expires_at': '2027-01-05T00:00:00Z',
            },
            'respond_to_organization_invitation_by_id': 'accepted',
          }));
      await tester.tap(find.text('Organization invitation'));
      await tester.pumpAndSettle();
      expect(find.text('Invited by Sam Okoro'), findsOneWidget);
      expect(
          backend.bodies('respond_to_organization_invitation_by_id'), isEmpty);
      await tester.tap(find.text('Accept invitation'));
      await tester.pumpAndSettle();
      expect(
          backend.bodies('respond_to_organization_invitation_by_id').single,
          {'p_invitation_id': _invitation, 'p_accept': true});
      expect(find.text('Rooms'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('points to the code when the backend cannot open it yet',
        (tester) async {
      await _pump(
          tester,
          sheet,
          _answers({
            ...activity,
            'preview_organization_invitation_by_id': _missingFunction,
          }));
      await tester.tap(find.text('Organization invitation'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter invitation code'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Use another account'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
