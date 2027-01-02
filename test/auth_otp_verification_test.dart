import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/views/verify_email_page.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthException;

class _FakeOtpAuthRepository extends AuthRepository {
  final _changes = StreamController<String?>.broadcast(sync: true);
  SignUpResult? nextSignUpResult;
  UserModel? nextVerifiedUser;
  Object? nextSignInError;
  Object? nextVerifyError;

  Completer<void>? resendGate;
  String? lastVerifyEmail;
  String? lastVerifyToken;
  String? lastVerifyName;
  String? lastResendEmail;

  @override
  Stream<String?> authUidChanges() => _changes.stream;

  @override
  Stream<bool> passwordRecoveryChanges() => const Stream<bool>.empty();

  @override
  Future<UserModel?> loadCurrentUser() async => null;

  @override
  Future<SignUpResult> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    return nextSignUpResult ??
        SignUpResult(
          email: email.trim().toLowerCase(),
          requiresEmailVerification: true,
        );
  }

  @override
  Future<UserModel> verifySignUpOtp({
    required String email,
    required String token,
    String? name,
  }) async {
    lastVerifyEmail = email;
    lastVerifyToken = token;
    lastVerifyName = name;
    if (nextVerifyError != null) throw nextVerifyError!;
    return nextVerifiedUser ??
        UserModel(
          uid: 'user-1',
          name: name ?? 'Tester',
          email: email,
          createdAt: DateTime.utc(2026),
        );
  }

  @override
  Future<void> resendSignUpOtp(String email) async {
    lastResendEmail = email;
    if (resendGate != null) {
      await resendGate!.future;
    }
  }

  @override
  Future<UserModel> signIn({
    required String email,
    required String password,
  }) async {
    if (nextSignInError != null) throw nextSignInError!;
    return UserModel(
      uid: 'user-1',
      name: 'Tester',
      email: email,
      createdAt: DateTime.utc(2026),
    );
  }

  Future<void> close() => _changes.close();
}

class _MemoryAsyncStorage extends GotrueAsyncStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> getItem({required String key}) async => _store[key];

  @override
  Future<void> removeItem({required String key}) async => _store.remove(key);

  @override
  Future<void> setItem({required String key, required String value}) async =>
      _store[key] = value;
}

Map<String, dynamic> _authUserJson(String id, String email, String name) => {
      'id': id,
      'email': email,
      'app_metadata': {},
      'user_metadata': {'name': name},
      'aud': 'authenticated',
      'created_at': '2026-12-11T00:00:00Z',
      'identities': [
        {'id': id, 'user_id': id, 'provider': 'email'}
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AuthRepository OTP flow', () {
    test('signUp returns requiresEmailVerification when session is absent',
        () async {
      final client = SupabaseClient(
        'https://example.invalid',
        'fake-anon-key',
        authOptions: AuthClientOptions(
          pkceAsyncStorage: _MemoryAsyncStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/signup')) {
            return http.Response(
              jsonEncode(
                _authUserJson(
                  '11111111-1111-4111-8111-111111111111',
                  'newuser@notedapp.online',
                  'New User',
                ),
              ),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200, request: request);
        }),
      );
      addTearDown(client.dispose);

      final repo = AuthRepository(client: client);
      final result = await repo.signUp(
        name: 'New User',
        email: 'NewUser@NotedApp.online ',
        password: 'password123',
      );

      expect(result.requiresEmailVerification, isTrue);
      expect(result.user, isNull);
      expect(result.email, 'newuser@notedapp.online');
    });

    test('verifySignUpOtp sends signup verify request and loads profile',
        () async {
      String? capturedType;
      String? capturedToken;
      String? capturedEmail;

      final client = SupabaseClient(
        'https://example.invalid',
        'fake-anon-key',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/verify')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            capturedType = body['type'] as String?;
            capturedToken = body['token'] as String?;
            capturedEmail = body['email'] as String?;
            return http.Response(
              jsonEncode({
                'access_token': 'token-123',
                'refresh_token': 'refresh-123',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': _authUserJson(
                  '11111111-1111-4111-8111-111111111111',
                  'newuser@notedapp.online',
                  'New User',
                ),
              }),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.contains('/rest/v1/profiles')) {
            if (request.method == 'GET') {
              return http.Response(
                'null',
                200,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              '{}',
              201,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200, request: request);
        }),
      );
      addTearDown(client.dispose);

      final repo = AuthRepository(client: client);
      final user = await repo.verifySignUpOtp(
        email: 'NewUser@notedapp.online',
        token: '482910',
        name: 'New User',
      );

      expect(capturedType, 'signup');
      expect(capturedToken, '482910');
      expect(capturedEmail, 'newuser@notedapp.online');
      expect(user.uid, '11111111-1111-4111-8111-111111111111');
      expect(user.name, 'New User');
    });

    test('resendSignUpOtp sends signup resend request', () async {
      String? capturedType;
      String? capturedEmail;

      final client = SupabaseClient(
        'https://example.invalid',
        'fake-anon-key',
        authOptions: AuthClientOptions(
          pkceAsyncStorage: _MemoryAsyncStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/resend')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            capturedType = body['type'] as String?;
            capturedEmail = body['email'] as String?;
            return http.Response(
              '{}',
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200, request: request);
        }),
      );
      addTearDown(client.dispose);

      final repo = AuthRepository(client: client);
      await repo.resendSignUpOtp('NewUser@notedapp.online');

      expect(capturedType, 'signup');
      expect(capturedEmail, 'newuser@notedapp.online');
    });

    test('signIn throws EmailNotConfirmedException on email_not_confirmed',
        () async {
      final client = SupabaseClient(
        'https://example.invalid',
        'fake-anon-key',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/token')) {
            return http.Response(
              jsonEncode({
                'code': 400,
                'error_code': 'email_not_confirmed',
                'msg': 'Email not confirmed',
              }),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200, request: request);
        }),
      );
      addTearDown(client.dispose);

      final repo = AuthRepository(client: client);
      await expectLater(
        repo.signIn(email: 'user@notedapp.online', password: 'password123'),
        throwsA(isA<EmailNotConfirmedException>()),
      );
    });
  });

  group('AuthViewModel OTP state', () {
    test('tracks verificationRequired, verifySignUpOtp, and unconfirmed signIn',
        () async {
      final repo = _FakeOtpAuthRepository();
      final vm = AuthViewModel(repo);
      await vm.initialize();

      final status = await vm.signUp(
        name: 'Fikri',
        email: 'fikri@notedapp.online',
        password: 'password123',
      );
      expect(status, SignUpStatus.verificationRequired);
      expect(vm.pendingVerificationEmail, 'fikri@notedapp.online');
      expect(vm.isAuthenticated, isFalse);

      final verified = await vm.verifySignUpOtp(
        email: 'fikri@notedapp.online',
        token: '482910',
        name: 'Fikri',
      );
      expect(verified, isTrue);
      expect(vm.isAuthenticated, isTrue);
      expect(vm.pendingVerificationEmail, isNull);

      await vm.signOut();
      repo.nextSignInError = const EmailNotConfirmedException(
        'Verify your email with the 6-digit code before signing in.',
      );
      final signedIn = await vm.signIn(
        email: 'Fikri@notedapp.online',
        password: 'password123',
      );
      expect(signedIn, isFalse);
      expect(vm.needsEmailVerification, isTrue);
      expect(vm.pendingVerificationEmail, 'fikri@notedapp.online');

      vm.dispose();
      await repo.close();
    });
  });

  group('VerifyEmailPage widget', () {
    Future<void> mountVerifyPage(
      WidgetTester tester, {
      required _FakeOtpAuthRepository repo,
      double width = 390,
      Brightness brightness = Brightness.light,
      bool allowImmediateResend = false,
    }) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = AuthViewModel(repo);
      await vm.initialize();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode:
                brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: VerifyEmailPage(
                  email: 'fikri@notedapp.online',
                  name: 'Fikri',
                  allowImmediateResend: allowImmediateResend,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('validates 6 digits, submits OTP, and excludes box semantics',
        (tester) async {
      final repo = _FakeOtpAuthRepository();
      addTearDown(repo.close);
      await mountVerifyPage(tester, repo: repo);

      expect(find.text('Check your email'), findsOneWidget);
      expect(
        find.text('Enter the 6-digit code sent to fikri@notedapp.online.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Verify email'));
      await tester.pump();
      expect(
          find.text('Enter all 6 digits from your email.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('verify_email_otp_input')),
        '482910',
      );
      await tester.pump();

      // Decorative digit boxes must not expose duplicate semantics nodes.
      expect(find.bySemanticsLabel('4'), findsNothing);

      // The sixth digit submits by itself; no tap is needed.
      await tester.pumpAndSettle();

      expect(repo.lastVerifyEmail, 'fikri@notedapp.online');
      expect(repo.lastVerifyToken, '482910');
      expect(repo.lastVerifyName, 'Fikri');

      expect(find.textContaining('Resend code in '), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(find.text('Resend code'), findsOneWidget);

      repo.resendGate = Completer<void>();
      await tester.tap(find.text('Resend code'));
      await tester.pump();
      expect(repo.lastResendEmail, 'fikri@notedapp.online');
      // Resending must not flip the primary button to "Verifying…".
      expect(find.text('Sending code…'), findsOneWidget);
      expect(find.text('Verify email'), findsOneWidget);
      expect(find.text('Verifying…'), findsNothing);
      repo.resendGate!.complete();
      await tester.pump();
    });

    testWidgets(
        'SignInPage offers verification entry for unconfirmed email with immediate resend',
        (tester) async {
      final repo = _FakeOtpAuthRepository()
        ..nextSignInError = const EmailNotConfirmedException(
          'Verify your email with the 6-digit code before signing in.',
        );
      addTearDown(repo.close);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = AuthViewModel(repo);
      await vm.initialize();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const SignInPage(),
          ),
        ),
      );
      await tester.pump();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'fikri@notedapp.online');
      await tester.enterText(fields.at(1), 'password123');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      expect(find.text('Enter 6-digit verification code'), findsOneWidget);
      await tester.tap(find.text('Enter 6-digit verification code'));
      await tester.pumpAndSettle();

      expect(find.byType(VerifyEmailPage), findsOneWidget);
      expect(find.text('Resend code'), findsOneWidget);
      expect(repo.lastResendEmail, isNull);
    });

    for (final width in [360.0, 390.0, 430.0]) {
      for (final brightness in Brightness.values) {
        testWidgets(
            'renders cleanly at ${width.toInt()}px in ${brightness.name}',
            (tester) async {
          final repo = _FakeOtpAuthRepository();
          addTearDown(repo.close);
          await mountVerifyPage(
            tester,
            repo: repo,
            width: width,
            brightness: brightness,
          );
          await tester.enterText(
            find.byKey(const ValueKey('verify_email_otp_input')),
            '123456',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
