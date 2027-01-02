import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/utils/app_routes.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/welcome_page.dart';

import 'support/fonts.dart';

const _headline = 'Write it down.\nWork on it together.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotedFonts);

  for (final width in [360.0, 390.0, 430.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('welcome fits at $width in ${brightness.name}',
          (tester) async {
        await _mount(tester, width: width, brightness: brightness);
        await tester.pump();

        expect(find.text(_headline), findsOneWidget);
        expect(find.bySemanticsLabel('Noted'), findsOneWidget);
        expect(find.text('Create account').hitTestable(), findsOneWidget);
        expect(find.text('Sign in').hitTestable(), findsOneWidget);
        // Example cards are decoration, so screen readers skip them.
        expect(find.bySemanticsLabel('Launch plan'), findsNothing);
        expect(tester.binding.transientCallbackCount, 0);
        await expectLater(
            find.byType(WelcomePage),
            matchesGoldenFile(
                'goldens/welcome_${width.toInt()}_${brightness.name}.png'));
      });
    }
  }

  testWidgets('both account actions navigate', (tester) async {
    await _mount(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Signup destination'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sign-in destination'), findsOneWidget);
  });

  testWidgets('the intro plays once, stops, and never blocks the buttons',
      (tester) async {
    await _mount(tester, reduced: false);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    expect(find.text('Create account').hitTestable(), findsOneWidget);

    for (var elapsed = 0; elapsed < 2500; elapsed += 100) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('the app setting for reduced motion skips the intro',
      (tester) async {
    await _mount(tester, reduced: false, settingsReduced: true);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
  });

  for (final (name, width, height, scale) in [
    ('a short phone', 360.0, 568.0, 1.0),
    ('200% text', 360.0, 740.0, 2.0),
    ('landscape', 844.0, 390.0, 1.0),
    ('a tablet', 820.0, 1180.0, 1.0),
  ]) {
    testWidgets('welcome works on $name', (tester) async {
      await _mount(tester, width: width, height: height, textScale: scale);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Sign in'));
      await tester.pump();
      expect(find.text('Sign in').hitTestable(), findsOneWidget);
    });
  }
}

class _WelcomeSettings extends SettingsViewModel {
  _WelcomeSettings(this.settings) : super(SettingsRepository());

  @override
  final SettingsModel settings;
}

Future<void> _mount(
  WidgetTester tester, {
  double width = 390,
  double height = 844,
  Brightness brightness = Brightness.light,
  bool reduced = true,
  bool settingsReduced = false,
  double textScale = 1,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsViewModel>(
      create: (_) =>
          _WelcomeSettings(SettingsModel(reduceMotion: settingsReduced)),
      child: MaterialApp(
        theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: const WelcomePage(),
        routes: {
          AppRoutes.signUp: (_) =>
              const Scaffold(body: Text('Signup destination')),
          AppRoutes.signIn: (_) =>
              const Scaffold(body: Text('Sign-in destination')),
        },
      ),
    ),
  );
}
