import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/utils/app_routes.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/welcome_page.dart';

const _capture = 'A peaceful space for powerful thinking.';
const _find = 'Find the note you need.';
const _together = 'Think out loud, together.';
const _continue = 'Continue →';
const _signIn = 'Already have an account? Sign in';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('DM Sans')
      ..addFont(rootBundle.load('assets/fonts/DMSans.ttf'));
    await font.load();

    final logo = const AssetImage('docs/Logo.png')
        .resolve(const ImageConfiguration(devicePixelRatio: 1));
    final decoded = Completer<void>();
    final listener = ImageStreamListener(
      (image, _) {
        image.dispose();
        decoded.complete();
      },
      onError: decoded.completeError,
    );
    logo.addListener(listener);
    try {
      await decoded.future;
    } finally {
      logo.removeListener(listener);
    }
  });

  for (final width in [360.0, 390.0, 430.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('all tour pages fit at $width in ${brightness.name}',
          (tester) async {
        await _mount(tester, width: width, brightness: brightness);

        expect(find.text(_capture), findsOneWidget);
        expect(find.text('Neural networks, week 3'), findsOneWidget);
        expect(find.text('0:14'), findsWidgets);
        final size = width.toInt();
        final mode = brightness.name;
        await expectLater(find.byType(WelcomePage),
            matchesGoldenFile('goldens/welcome_${size}_$mode.png'));
        for (final (headline, page) in [
          (_find, 'find'),
          (_together, 'together')
        ]) {
          await tester.tap(find.text(_continue));
          await tester.pump();
          expect(find.text(headline), findsOneWidget);
          if (size == 390) {
            await expectLater(find.byType(WelcomePage),
                matchesGoldenFile('goldens/welcome_${page}_${size}_$mode.png'));
          }
          expect(tester.takeException(), isNull);
        }
        expect(find.text('Chart'), findsOneWidget);
        expect(find.text('Skip'), findsNothing);
        expect(find.text('Create an account').hitTestable(), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 700));
        expect(tester.binding.transientCallbackCount, 0);
      });
    }
  }

  testWidgets('Skip opens the last page, and both account actions navigate',
      (tester) async {
    await _mount(tester);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text(_together), findsOneWidget);

    await tester.tap(find.text('Create an account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('Signup destination'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));

    await tester.tap(find.text(_signIn, findRichText: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('Sign-in destination'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('swipes, the back button, and labeled dots navigate',
      (tester) async {
    await _mount(tester, reduced: false);

    await tester.drag(find.text(_capture), const Offset(-150, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 620));
    expect(find.text(_find), findsOneWidget);

    await tester.tap(find.byTooltip('Previous page'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 620));
    expect(find.text(_capture), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Together, page 3 of 3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 620));
    expect(find.text(_together), findsOneWidget);
    await tester.drag(find.text(_together), const Offset(150, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 620));
    expect(find.text(_find), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text can scroll with the app motion preference enabled',
      (tester) async {
    await _mount(tester,
        width: 360, textScale: 2, reduced: false, settingsReduced: true);

    for (final headline in [_find, _together]) {
      await tester.ensureVisible(find.text(_continue));
      await tester.pump();
      await tester.tap(find.text(_continue));
      await tester.pump();
      expect(find.text(headline), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Create an account'));
    await tester.pump();
    expect(find.text('Create an account').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tour animation can be paused across pages and played again',
      (tester) async {
    await _mount(tester, width: 360, reduced: false, textScale: 2);
    final pause = find.byTooltip('Pause tour animation');
    final play = find.byTooltip('Play tour animation');
    expect(pause.hitTestable(), findsOneWidget);

    await tester.tap(pause);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(play, findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text(_together), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.tap(play);
    await tester.pump();
    expect(pause, findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture timer keeps all digits on one line', (tester) async {
    await _mount(tester, width: 360, reduced: false);
    await tester.pump(const Duration(seconds: 1));

    const value = '0:00';
    final timer = tester.renderObject<RenderParagraph>(find.text(value));
    final boxes = timer.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: value.length),
    );
    expect(boxes, hasLength(1));
    expect(timer.size.width,
        closeTo(timer.getMaxIntrinsicWidth(double.infinity), .01));
  });

  testWidgets('animated scenes can complete their loops without layout errors',
      (tester) async {
    await _mount(tester, width: 360, reduced: false);

    for (final loopMs in [11000, 9800, 11000]) {
      for (var elapsed = 0; elapsed <= loopMs; elapsed += 100) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      final next = find.text(_continue);
      if (next.evaluate().isNotEmpty) {
        await tester.tap(next);
        await tester.pump();
      }
    }
  });
}

class _WelcomeSettings extends SettingsViewModel {
  _WelcomeSettings(this.settings) : super(SettingsRepository());

  @override
  final SettingsModel settings;
}

Future<void> _mount(
  WidgetTester tester, {
  double width = 390,
  Brightness brightness = Brightness.light,
  bool reduced = true,
  bool settingsReduced = false,
  double textScale = 1,
}) async {
  tester.view.physicalSize = Size(width, 844);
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
