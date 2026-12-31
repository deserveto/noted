import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/app.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/connection_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/editor_session.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/connection_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/viewmodels/theme_viewmodel.dart';
import 'package:noted/views/main_shell.dart';
import 'package:noted/views/note_link_page.dart';
import 'package:noted/views/organization_invitation_page.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/views/welcome_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthException;
import 'package:supabase_flutter/supabase_flutter.dart' as sb
    show AuthException;

import 'support/fonts.dart';

const markerKey = 'noted.password_recovery.v1';
const code = 'one-time-code';
final resetLink = Uri.parse('noted://app/auth-callback?code=$code');
final expiredLink = Uri.parse('noted://app/auth-callback?error=access_denied'
    '&error_code=otp_expired&error_description=Email+link+is+invalid');
final inviteToken = 'a' * 64;

final sheet = find.text('Set new password');
final keepButton = find.text('Keep current password');
final failedLink = find.text('This link didn’t work');

class _Storage extends GotrueAsyncStorage {
  final values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> removeItem({required String key}) async => values.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      values[key] = value;
}

/// The real repository and gotrue client over a fake server.
class _Backend {
  String uid = 'alice';
  int tokenStatus = 200;
  String? tokenErrorCode;
  bool offline = false;
  final passwords = <String>[];
  final recoverRequests = <String>[];

  late final client = SupabaseClient('https://example.invalid', 'anon',
      httpClient: MockClient(_respond),
      authOptions: AuthClientOptions(
          autoRefreshToken: false,
          authFlowType: AuthFlowType.pkce,
          pkceAsyncStorage: _Storage()));
  late final repository = _Repository(client);

  Map<String, dynamic> get _user => {
        'id': uid,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': '$uid@example.test',
        'app_metadata': <String, dynamic>{},
        'user_metadata': {'name': uid},
        'created_at': '2026-01-01T00:00:00Z',
      };

  Map<String, dynamic> get _session => {
        'access_token':
            'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1LTEiLCJleHAiOjE5OTk5OTk5OTl9.sig',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': _user,
      };

  Future<http.Response> _respond(http.Request request) async {
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status,
            headers: {'content-type': 'application/json'}, request: request);
    if (offline) throw http.ClientException('Failed host lookup');
    final path = request.url.path;
    if (path.endsWith('/recover')) {
      recoverRequests.add((jsonDecode(request.body) as Map)['email'] as String);
      return json({});
    }
    if (path.endsWith('/token')) {
      if (tokenStatus != 200) {
        return json(
            {'error_code': tokenErrorCode, 'msg': 'refused'}, tokenStatus);
      }
      return json(_session);
    }
    if (path.endsWith('/user')) {
      if (request.method == 'PUT') {
        passwords.add((jsonDecode(request.body) as Map)['password'] as String);
      }
      return json(_user);
    }
    if (path.endsWith('/profiles')) {
      final row = {
        'id': uid,
        'name': uid,
        'email': '$uid@example.test',
        'created_at': '2026-01-01T00:00:00Z'
      };
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return json(row);
    }
    return json(<Object>[]);
  }

  /// Restores a stored session, as supabase_flutter does at startup.
  Future<void> restoreSession() =>
      client.auth.setInitialSession(jsonEncode(_session));

  Future<void> requestReset() => repository.resetPassword('$uid@example.test');

  /// Mirrors how supabase_flutter handles an incoming auth link.
  Future<void> openLink([Uri? link]) async {
    try {
      await client.auth.getSessionFromUrl(link ?? resetLink);
    } on sb.AuthException catch (error, stack) {
      // ignore: invalid_use_of_internal_member
      client.auth.notifyException(error, stack);
    }
  }
}

class _Repository extends AuthRepository {
  _Repository(SupabaseClient client) : super(client: client);
  bool failProfile = false;

  @override
  Future<UserModel?> loadCurrentUser() async => failProfile
      ? throw StateError('Profile unavailable')
      : await super.loadCurrentUser();
}

Widget _app(AuthViewModel auth) => MultiProvider(providers: [
      ChangeNotifierProvider<AuthViewModel>.value(value: auth),
      ChangeNotifierProvider(
          create: (_) => SettingsViewModel(SettingsRepository())),
      ChangeNotifierProvider(create: (_) => ThemeViewModel()),
      ChangeNotifierProvider(
          create: (_) => ConnectionViewModel(ConnectionRepository())),
      ChangeNotifierProvider(create: (_) => NoteViewModel(NoteRepository())),
    ], child: const NotedApp());

extension on WidgetTester {
  // The shell animates without end while loading, so pumpAndSettle never ends.
  Future<void> settle([int milliseconds = 1500]) async {
    for (var i = 0; i < milliseconds ~/ 50; i++) {
      await pump(const Duration(milliseconds: 50));
    }
  }

  Future<AuthViewModel> open(_Backend backend) async {
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 844);
    addTearDown(view.reset);
    final auth = AuthViewModel(backend.repository);
    await auth.initialize();
    await pumpWidget(_app(auth));
    addTearDown(auth.dispose);
    return auth;
  }

  Future<void> close() async {
    await pumpWidget(const SizedBox());
    await pump(const Duration(minutes: 2));
  }

  NavigatorState get navigator => state<NavigatorState>(find.byType(Navigator));
}

Future<String?> _marker() async =>
    (await SharedPreferences.getInstance()).getString(markerKey);

void main() {
  setUpAll(loadNotedFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EditorSession.active = 0;
    EditorSession.onIdle = null;
    OrganizationInvitationPage.pendingToken = null;
    NoteLinkPage.pendingNoteId = null;
  });

  testWidgets('a reset link asks for a password after a slow profile load',
      (tester) async {
    final backend = _Backend();
    final auth = await tester.open(backend);
    await tester.settle(200);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();

    expect(auth.isAuthenticated, isTrue);
    expect(sheet, findsWidgets);
    expect(keepButton, findsOneWidget);
    await tester.close();
  });

  testWidgets('a reset link exchanged before the app listens still asks',
      (tester) async {
    final backend = _Backend();
    await backend.requestReset();
    await backend.openLink();
    await tester.open(backend);
    await tester.settle();

    expect(keepButton, findsOneWidget);
    expect(find.byType(MainShell, skipOffstage: false), findsOneWidget);
    await tester.close();
  });

  testWidgets('a reset link for the account already signed in asks',
      (tester) async {
    final backend = _Backend();
    await backend.restoreSession();
    await tester.open(backend);
    await tester.settle();
    expect(keepButton, findsNothing);

    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(keepButton, findsOneWidget);
    await tester.close();
  });

  testWidgets('a reset link for another account asks after the switch',
      (tester) async {
    final backend = _Backend();
    await backend.restoreSession();
    final auth = await tester.open(backend);
    await tester.settle();

    backend.uid = 'bob';
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(auth.user?.uid, 'bob');
    expect(keepButton, findsOneWidget);
    expect(await _marker(), 'bob');
    await tester.close();
  });

  testWidgets('a failed profile load still lets the password be changed',
      (tester) async {
    final backend = _Backend();
    backend.repository.failProfile = true;
    final auth = await tester.open(backend);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(auth.isAuthenticated, isFalse);
    expect(keepButton, findsOneWidget);
    await tester.close();
  });

  testWidgets('saving a password finishes recovery', (tester) async {
    final backend = _Backend();
    final auth = await tester.open(backend);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(await _marker(), 'alice');

    final fields = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(TextFormField));
    await tester.enterText(fields.at(0), 'Correct-horse-9');
    await tester.enterText(fields.at(1), 'Correct-horse-9');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Set new password'));
    await tester.settle();

    expect(backend.passwords, ['Correct-horse-9']);
    expect(auth.isPasswordRecovery, isFalse);
    expect(keepButton, findsNothing);
    expect(await _marker(), isNull);
    await tester.close();
  });

  testWidgets('a stray tap, drag or Back does not end recovery',
      (tester) async {
    final backend = _Backend();
    final auth = await tester.open(backend);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();

    await tester.tapAt(const Offset(195, 20));
    await tester.settle(500);
    await tester.drag(find.byType(BottomSheet), const Offset(0, 600));
    await tester.settle(500);
    await tester.binding.handlePopRoute();
    await tester.settle(500);
    expect(keepButton, findsOneWidget);
    expect(auth.isPasswordRecovery, isTrue);

    await tester.tap(keepButton);
    await tester.settle();
    expect(keepButton, findsNothing);
    expect(auth.isPasswordRecovery, isFalse);
    expect(auth.isAuthenticated, isTrue);
    expect(backend.passwords, isEmpty);
    expect(await _marker(), isNull);
    await tester.close();
  });

  testWidgets('the prompt returns after a restart, for that account only',
      (tester) async {
    SharedPreferences.setMockInitialValues({markerKey: 'alice'});
    final alice = _Backend();
    await alice.restoreSession();
    await tester.open(alice);
    await tester.settle();
    expect(keepButton, findsOneWidget);
    await tester.close();

    SharedPreferences.setMockInitialValues({markerKey: 'alice'});
    final bob = _Backend()..uid = 'bob';
    await bob.restoreSession();
    await tester.open(bob);
    await tester.settle();
    expect(keepButton, findsNothing);
    expect(await _marker(), isNull);
    await tester.close();
  });

  testWidgets('signing out ends recovery', (tester) async {
    final backend = _Backend();
    final auth = await tester.open(backend);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(keepButton, findsOneWidget);

    await auth.signOut();
    await tester.settle();
    expect(keepButton, findsNothing);
    expect(find.byType(WelcomePage), findsOneWidget);
    expect(await _marker(), isNull);
    await tester.close();
  });

  testWidgets('a pending invitation opens after recovery', (tester) async {
    final backend = _Backend();
    await tester.open(backend);
    OrganizationInvitationPage.pendingToken = inviteToken;
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(keepButton, findsOneWidget);
    expect(find.byType(OrganizationInvitationPage), findsNothing);

    await tester.tap(keepButton);
    await tester.settle();
    expect(find.byType(OrganizationInvitationPage), findsOneWidget);
    await tester.close();
  });

  testWidgets('a link opened during recovery waits for it to finish',
      (tester) async {
    final backend = _Backend();
    await tester.open(backend);
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();

    await tester.binding.handlePushRoute('noted://app/notes/note-1');
    await tester.settle();
    expect(keepButton.hitTestable(), findsOneWidget);
    expect(find.byType(NoteLinkPage), findsNothing);

    await tester.tap(keepButton);
    await tester.settle();
    expect(find.byType(NoteLinkPage), findsOneWidget);
    await tester.close();
  });

  testWidgets('recovery waits for an open editor after an account switch',
      (tester) async {
    final backend = _Backend();
    await backend.restoreSession();
    await tester.open(backend);
    await tester.settle();
    tester.navigator
        .push(MaterialPageRoute<void>(builder: (_) => const _FakeEditor()));
    await tester.settle();

    backend.uid = 'bob';
    await backend.requestReset();
    unawaited(backend.openLink());
    await tester.settle();
    expect(find.byType(_FakeEditor), findsOneWidget);
    expect(keepButton, findsNothing);

    tester.navigator.pop();
    await tester.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(_FakeEditor), findsNothing);
    expect(keepButton, findsOneWidget);
    await tester.close();
  });

  testWidgets('a normal sign-in returns to the first screen', (tester) async {
    final backend = _Backend();
    final auth = await tester.open(backend);
    await tester.settle(200);
    tester.navigator.pushNamed('/sign-in');
    await tester.settle(500);
    expect(find.byType(SignInPage), findsOneWidget);

    unawaited(auth.signIn(email: 'alice@example.test', password: 'password'));
    await tester.settle();
    expect(find.byType(SignInPage), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(tester.navigator.canPop(), isFalse);
    expect(keepButton, findsNothing);
    expect(await _marker(), isNull);
    await tester.close();
  });

  testWidgets('a note link that launched the app stays open once signed in',
      (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue = '/notes/note-1';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final backend = _Backend();
    await backend.restoreSession();
    await tester.open(backend);
    await tester.settle();
    expect(find.byType(NoteLinkPage), findsOneWidget);
    await tester.close();
  });

  group('auth callback route', () {
    testWidgets('is handled without a second screen or a logged code',
        (tester) async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
      final backend = _Backend();
      await backend.restoreSession();
      await tester.open(backend);
      await tester.settle();
      await tester.binding.handlePushRoute('/auth-callback?code=$code');
      await tester.settle(500);
      debugPrint = original;

      expect(tester.takeException(), isNull);
      expect(tester.navigator.canPop(), isFalse);
      expect(logs.join('\n'), isNot(contains(code)));
      await tester.close();
    });

    testWidgets('can launch the app', (tester) async {
      tester.platformDispatcher.defaultRouteNameTestValue =
          '/auth-callback?code=$code';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await tester.open(_Backend());
      await tester.settle(500);
      expect(tester.takeException(), isNull);
      expect(tester.navigator.canPop(), isFalse);
      expect(find.byType(WelcomePage), findsOneWidget);
      await tester.close();
    });
  });

  group('a link that fails', () {
    testWidgets('explains itself and can send a new one', (tester) async {
      final backend = _Backend();
      final auth = await tester.open(backend);
      await tester.settle(200);
      await backend.openLink(expiredLink);
      await tester.settle();
      expect(failedLink, findsOneWidget);
      expect(find.textContaining('may have expired'), findsOneWidget);
      expect(find.textContaining('Email link is invalid'), findsNothing);

      await tester.enterText(
          find.descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(TextFormField)),
          'alice@example.test');
      await tester.tap(find.text('Send reset link'));
      await tester.settle();
      expect(backend.recoverRequests, ['alice@example.test']);
      expect(failedLink, findsNothing);
      expect(auth.linkFailure, isNull);
      await tester.close();
    });

    testWidgets('is reported when it failed before the app listened',
        (tester) async {
      final backend = _Backend();
      await backend.openLink(expiredLink);
      await tester.open(backend);
      await tester.settle();
      expect(failedLink, findsOneWidget);
      await tester.close();
    });

    testWidgets('says so when it was requested on another device',
        (tester) async {
      final backend = _Backend();
      await tester.open(backend);
      await backend.openLink();
      await tester.settle();
      expect(find.textContaining('requested on another device'), findsOneWidget);
      await tester.close();
    });

    testWidgets('keeps a signed-in account and fills in its email',
        (tester) async {
      final backend = _Backend();
      await backend.restoreSession();
      final auth = await tester.open(backend);
      await tester.settle();
      await backend.requestReset();
      backend
        ..tokenStatus = 404
        ..tokenErrorCode = 'flow_state_not_found';
      await backend.openLink();
      await tester.settle();
      expect(failedLink, findsOneWidget);
      expect(find.text('alice@example.test'), findsOneWidget);
      expect(auth.isAuthenticated, isTrue);
      await tester.close();
    });

    testWidgets('gives way to a newer link that works', (tester) async {
      final backend = _Backend();
      await backend.restoreSession();
      await tester.open(backend);
      await tester.settle();
      await backend.openLink(expiredLink);
      await tester.settle();
      expect(failedLink, findsOneWidget);

      await backend.requestReset();
      unawaited(backend.openLink());
      await tester.settle();
      expect(failedLink, findsNothing);
      expect(keepButton, findsOneWidget);
      await tester.close();
    });
  });

  testWidgets('an offline token refresh shows nothing', (tester) async {
    final backend = _Backend();
    await backend.restoreSession();
    final auth = await tester.open(backend);
    await tester.settle();
    // ignore: invalid_use_of_internal_member
    backend.client.auth.notifyException(
        AuthRetryableFetchException(message: 'Failed host lookup'));
    // ignore: invalid_use_of_internal_member
    backend.client.auth.notifyException(StateError('refresh failed'));
    await tester.settle();
    expect(auth.linkFailure, isNull);
    expect(failedLink, findsNothing);
    expect(auth.isAuthenticated, isTrue);
    await tester.close();
  });

  testWidgets('a link that cannot reach the server says so when signed out',
      (tester) async {
    final backend = _Backend();
    await tester.open(backend);
    await backend.requestReset();
    backend.offline = true;
    await backend.openLink();
    await tester.settle();
    expect(find.textContaining('couldn’t reach the server'), findsOneWidget);
    await tester.close();
  });
}

class _FakeEditor extends StatefulWidget {
  const _FakeEditor();
  @override
  State<_FakeEditor> createState() => _FakeEditorState();
}

class _FakeEditorState extends State<_FakeEditor> {
  @override
  void initState() {
    super.initState();
    EditorSession.active++;
  }

  @override
  void dispose() {
    EditorSession.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Draft'));
}
