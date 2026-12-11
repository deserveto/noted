import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/views/sign_up_page.dart';
import 'package:noted/views/verify_email_page.dart';
import 'package:provider/provider.dart';

class _StubAuthRepository extends AuthRepository {
  final _changes = StreamController<String?>.broadcast(sync: true);
  int signUpCalls = 0;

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
    signUpCalls++;
    return SignUpResult(
      email: email.trim().toLowerCase(),
      requiresEmailVerification: true,
    );
  }

  Future<void> close() => _changes.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountPage(
    WidgetTester tester,
    Widget page, {
    required _StubAuthRepository repo,
    double width = 390,
    Brightness brightness = Brightness.light,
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
          home: page,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('SignInPage toggles password visibility with eye button',
      (tester) async {
    final repo = _StubAuthRepository();
    addTearDown(repo.close);
    await mountPage(tester, const SignInPage(), repo: repo);

    expect(find.byType(TextFormField), findsNWidgets(2));

    EditableText editable() =>
        tester.widgetList<EditableText>(find.byType(EditableText)).elementAt(1);

    expect(editable().obscureText, isTrue);
    expect(find.byTooltip('Show password'), findsOneWidget);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();

    expect(editable().obscureText, isFalse);
    expect(find.byTooltip('Hide password'), findsOneWidget);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();

    expect(editable().obscureText, isTrue);
  });

  testWidgets(
      'SignUpPage validates confirm password and toggles both password fields independently',
      (tester) async {
    final repo = _StubAuthRepository();
    addTearDown(repo.close);
    await mountPage(tester, const SignUpPage(), repo: repo);

    final showButtons = find.byTooltip('Show password');
    expect(showButtons, findsNWidgets(2));

    await tester.tap(showButtons.first);
    await tester.pump();

    final editables =
        tester.widgetList<EditableText>(find.byType(EditableText)).toList();
    expect(editables[2].obscureText, isFalse);
    expect(editables[3].obscureText, isTrue);
    expect(find.byTooltip('Hide password'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsOneWidget);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Fikri');
    await tester.enterText(fields.at(1), 'fikri@notedapp.online');
    await tester.enterText(fields.at(2), 'password123');
    await tester.pump();

    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(find.text('Confirm your password.'), findsOneWidget);
    expect(repo.signUpCalls, 0);

    await tester.enterText(fields.at(3), 'different123');
    await tester.pump();
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(find.text('Passwords do not match.'), findsOneWidget);
    expect(repo.signUpCalls, 0);

    // Fixing the primary password after a mismatch clears the confirm error immediately.
    await tester.enterText(fields.at(2), 'different123');
    await tester.pump();
    expect(find.text('Passwords do not match.'), findsNothing);

    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'password123');
    await tester.pump();
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(repo.signUpCalls, 1);
    expect(find.byType(VerifyEmailPage), findsOneWidget);
  });

  for (final width in [360.0, 390.0, 430.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
          'SignInPage and SignUpPage fit at ${width.toInt()}px in ${brightness.name}',
          (tester) async {
        final repo = _StubAuthRepository();
        addTearDown(repo.close);

        await mountPage(
          tester,
          const SignInPage(),
          repo: repo,
          width: width,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);

        await mountPage(
          tester,
          const SignUpPage(),
          repo: repo,
          width: width,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
