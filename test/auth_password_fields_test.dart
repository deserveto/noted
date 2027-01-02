import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/utils/app_colors.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/views/sign_up_page.dart';
import 'package:noted/views/verify_email_page.dart';
import 'package:noted/widgets/pen_line.dart';
import 'package:provider/provider.dart';

import 'support/fonts.dart';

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
  // Real glyph sizes, so the keyboard check measures the real layout.
  setUpAll(loadNotedFonts);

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

  testWidgets('SignUpPage checks its three fields and creates the account',
      (tester) async {
    final repo = _StubAuthRepository();
    addTearDown(repo.close);
    await mountPage(tester, const SignUpPage(), repo: repo);

    // The eye button replaces typing the password twice.
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(3));
    expect(find.byTooltip('Show password'), findsOneWidget);
    double progress() => tester.widget<PenLine>(find.byType(PenLine)).value;
    expect(progress(), 0);

    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(find.text('Tell us what to call you.'), findsOneWidget);
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    expect(repo.signUpCalls, 0);

    await tester.enterText(fields.at(0), 'Fikri');
    await tester.enterText(fields.at(1), 'fikri@notedapp.online');
    await tester.enterText(fields.at(2), 'short');
    await tester.pump();
    expect(progress(), closeTo(2 / 3, .001));
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(repo.signUpCalls, 0);

    await tester.enterText(fields.at(2), 'password123');
    await tester.pump();
    expect(progress(), 1);
    expect(find.text('Use at least 8 characters.'), findsNothing);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(repo.signUpCalls, 1);
    expect(find.byType(VerifyEmailPage), findsOneWidget);
  });

  testWidgets('the main button stays above the keyboard', (tester) async {
    final repo = _StubAuthRepository();
    addTearDown(repo.close);
    for (final (page, label) in [
      (const SignInPage(), 'Sign in'),
      (const SignUpPage(), 'Create account'),
    ]) {
      await mountPage(tester, page, repo: repo);
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, label);
      expect(tester.getBottomLeft(button).dy, lessThanOrEqualTo(844 - 310));
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('text stays readable on every note-coloured page', () {
    double ratio(Color a, Color b) {
      final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
      return x > y ? x / y : y / x;
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final scheme = theme.colorScheme;
      for (final key in ['blue', 'yellow', 'mint']) {
        final paper = AppColors.paperTint(theme.brightness, key);
        for (final ink in [
          scheme.onSurface,
          scheme.onSurfaceVariant,
          scheme.primary,
          scheme.error,
        ]) {
          expect(ratio(ink, paper), greaterThanOrEqualTo(4.5),
              reason: '$ink on $key ${theme.brightness.name}');
        }
      }
    }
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
