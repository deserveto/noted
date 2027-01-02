import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/utils/app_routes.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/organization_links.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/organization_invitation_page.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _orgId = '22222222-2222-4222-8222-222222222222';
const _channelId = '33333333-3333-4333-8333-333333333333';
const _roomId = '44444444-4444-4444-8444-444444444444';
final _token = 'a' * 64;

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

Future<void> _signIn(SupabaseClient client, String uid) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': uid,
        'email': 'member@example.com',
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

class _AuthRepository extends Fake implements AuthRepository {}

class _TestAuth extends AuthViewModel {
  _TestAuth({required bool signedIn})
      : _signedIn = signedIn,
        super(_AuthRepository());

  final bool _signedIn;

  @override
  bool get isInitializing => false;

  @override
  bool get isAuthenticated => _signedIn;

  @override
  UserModel? get user => _signedIn
      ? UserModel(
          uid: _actor,
          name: 'Maya Chen',
          email: 'member@example.com',
          createdAt: DateTime(2026),
        )
      : null;
}

void main() {
  test(
      'organization invitation link parser accepts native, https, and raw fallback cleanly',
      () {
    expect(
      organizationInviteLink(_token.toUpperCase()),
      'noted://app/org-invite/$_token',
    );
    expect(
      organizationInviteTokenFromLink(
          'noted://app/org-invite/${_token.toUpperCase()}'),
      _token,
    );
    expect(
      organizationInviteTokenFromLink(
          'https://noted.example/org-invite/$_token'),
      _token,
    );
    expect(
      organizationInviteTokenFromLink('/org-invite/$_token'),
      _token,
    );
    expect(
      organizationInviteTokenFromLink(_token),
      isNull,
    );
    expect(
      organizationInviteTokenFromLink(_token, allowRawCode: true),
      _token,
    );
    expect(
      organizationInviteTokenFromLink('noted://evil/org-invite/$_token'),
      isNull,
    );
    expect(
      organizationInviteTokenFromLink('noted://app/org-invite/not-a-token'),
      isNull,
    );
  });

  testWidgets(
      'unauthenticated deep link hides org details and routes to sign in',
      (tester) async {
    var previewCalled = false;
    final client = _client(MockClient((request) async {
      previewCalled = true;
      return _json({}, request);
    }));
    addTearDown(client.dispose);

    final auth = _TestAuth(signedIn: false);
    addTearDown(auth.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.light,
          routes: {
            AppRoutes.signIn: (_) => const Scaffold(body: Text('Sign in page')),
            AppRoutes.signUp: (_) => const Scaffold(body: Text('Sign up page')),
          },
          home: OrganizationInvitationPage(
            token: _token,
            repository: OrganizationRepository(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(previewCalled, isFalse);
    expect(find.textContaining('Sign in with the invited email address'),
        findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in page'), findsOneWidget);
  });

  testWidgets(
      'preview displays organization details and requires explicit accept before mutating',
      (tester) async {
    var responded = false;
    bool? acceptedDecision;
    final client = _client(MockClient((request) async {
      return switch (request.url.path) {
        '/rest/v1/rpc/preview_organization_invitation' => _json({
            'organization_id': _orgId,
            'organization_name': 'North Studio',
            'channel_id': _channelId,
            'channel_name': 'Design',
            'room_id': _roomId,
            'room_name': 'Product launch',
            'scope_kind': 'room',
            'role': 'member',
            'inviter_name': 'Jamie Lee',
            'expires_at': '2026-12-20T00:00:00Z',
            'role_conflict': false,
            'current_role': null,
            'already_granted': false,
          }, request),
        '/rest/v1/rpc/respond_to_organization_invitation' => () {
            responded = true;
            final body = jsonDecode(request.body) as Map;
            acceptedDecision = body['p_accept'] as bool?;
            return _json('accepted', request);
          }(),
        '/rest/v1/organizations' => _json([
            {
              'id': _orgId,
              'owner_id': _actor,
              'name': 'North Studio',
              'description': '',
              'archived_at': null,
            }
          ], request),
        '/rest/v1/rpc/organization_role' => _json('member', request),
        '/rest/v1/organization_channels' ||
        '/rest/v1/organization_tasks' ||
        '/rest/v1/organization_room_notes' =>
          _json([], request),
        '/rest/v1/organization_rooms' => _json([
            {
              'id': _roomId,
              'name': 'Product launch',
              'archived_at': null,
            }
          ], request),
        '/rest/v1/rpc/organization_scope_role' => _json('member', request),
        _ => throw StateError('Unexpected path: ${request.url.path}'),
      };
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);

    final auth = _TestAuth(signedIn: true);
    addTearDown(auth.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.light,
          home: OrganizationInvitationPage(
            token: _token,
            repository: OrganizationRepository(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(responded, isFalse);
    expect(find.text('North Studio'), findsOneWidget);
    expect(find.text('Design / Product launch'), findsOneWidget);
    expect(find.text('Invited by Jamie Lee'), findsOneWidget);
    expect(find.textContaining('Member'), findsOneWidget);

    await tester.tap(find.text('Accept invitation'));
    await tester.pumpAndSettle();

    expect(responded, isTrue);
    expect(acceptedDecision, isTrue);
    expect(find.text('Product launch'), findsOneWidget);
  });

  testWidgets('role conflict disables Accept while allowing Decline',
      (tester) async {
    var declined = false;
    final client = _client(MockClient((request) async {
      if (request.url.path == '/rest/v1/rpc/preview_organization_invitation') {
        return _json({
          'organization_id': _orgId,
          'organization_name': 'North Studio',
          'channel_id': _channelId,
          'channel_name': 'Design',
          'room_id': null,
          'room_name': null,
          'scope_kind': 'channel',
          'role': 'manager',
          'inviter_name': 'Jamie Lee',
          'expires_at': '2026-12-20T00:00:00Z',
          'role_conflict': true,
          'current_role': 'viewer',
          'already_granted': false,
        }, request);
      }
      if (request.url.path ==
          '/rest/v1/rpc/respond_to_organization_invitation') {
        final body = jsonDecode(request.body) as Map;
        expect(body['p_accept'], isFalse);
        declined = true;
        return _json('declined', request);
      }
      throw StateError('Unexpected path: ${request.url.path}');
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);

    final auth = _TestAuth(signedIn: true);
    addTearDown(auth.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.light,
          routes: {
            AppRoutes.main: (_) => const Scaffold(body: Text('Main shell')),
          },
          home: OrganizationInvitationPage(
            token: _token,
            repository: OrganizationRepository(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('conflicts with Manager'), findsOneWidget);
    final acceptButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Accept invitation'),
    );
    expect(acceptButton.onPressed, isNull);

    await tester.ensureVisible(find.text('Decline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(declined, isTrue);
  });

  testWidgets(
      'route generator strips invitation secret from RouteSettings.name',
      (tester) async {
    expect(isOrganizationInviteRoute(organizationInviteRouteName), isTrue);
    expect(isOrganizationInviteRoute('/org-invite/$_token'), isFalse);
  });

  testWidgets(
      'unavailable/expired/mismatched invitation fails closed without leaking org details',
      (tester) async {
    final client = _client(MockClient((request) async {
      return http.Response(
        jsonEncode({
          'code': '42501',
          'message': 'Invitation is unavailable.',
        }),
        403,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }));
    addTearDown(client.dispose);
    await _signIn(client, _actor);

    final auth = _TestAuth(signedIn: true);
    addTearDown(auth.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthViewModel>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.light,
          home: OrganizationInvitationPage(
            token: _token,
            repository: OrganizationRepository(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Invitation unavailable'), findsOneWidget);
    expect(find.textContaining('expired, been revoked'), findsOneWidget);
    expect(find.text('Accept invitation'), findsNothing);
  });
}
