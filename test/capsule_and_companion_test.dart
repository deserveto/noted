import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/utils/app_colors.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/widgets/capsule_nav.dart';
import 'package:noted/widgets/companion.dart';

import 'support/fonts.dart';

const _items = <CapsuleNavItem>[
  (label: 'Home', icon: 'home'),
  (label: 'Notes', icon: 'notes'),
  (label: 'AI', icon: 'spark'),
  (label: 'Teams', icon: 'people'),
];

void main() {
  setUpAll(loadNotedFonts);

  group('the floating tabs', () {
    Future<List<int>> pump(WidgetTester tester,
        {Size size = const Size(390, 844),
        double scale = 1,
        bool still = false,
        bool dark = false,
        VoidCallback? behind}) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      final chosen = <int>[];
      var index = 0;
      await tester.pumpWidget(MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: still),
              child: child!),
          home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                  extendBody: true,
                  body: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: behind,
                      child: const SizedBox.expand()),
                  bottomNavigationBar: CapsuleNav(
                      items: _items,
                      index: index,
                      onSelect: (i) => setState(() {
                            chosen.add(i);
                            index = i;
                          }))))));
      await tester.pumpAndSettle();
      return chosen;
    }

    double shown(WidgetTester tester, String label) => tester
        .getSize(find
            .ancestor(of: find.text(label), matching: find.byType(ClipRect))
            .first)
        .width;

    testWidgets('only the open tab shows its name, and it unfolds',
        (tester) async {
      final chosen = await pump(tester);
      expect(shown(tester, 'Home'), greaterThan(30));
      expect(shown(tester, 'Teams'), 0);
      await tester.tap(find.byTooltip('Teams'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final half = shown(tester, 'Teams');
      expect(half, greaterThan(0));
      await tester.pumpAndSettle();
      expect(shown(tester, 'Teams'), greaterThan(half));
      expect(shown(tester, 'Home'), 0);
      expect(chosen, [3]);
    });

    testWidgets('with reduced motion it changes at once', (tester) async {
      await pump(tester, still: true);
      await tester.tap(find.byTooltip('Notes'));
      await tester.pump();
      await tester.pump();
      expect(shown(tester, 'Home'), 0);
      expect(shown(tester, 'Notes'), greaterThan(30));
    });

    testWidgets('it floats, and what shows around it stays usable',
        (tester) async {
      var taps = 0;
      await pump(tester, behind: () => taps++);
      final bar = tester.getRect(find.byType(CapsuleNav));
      await tester.tapAt(bar.bottomLeft + const Offset(6, -40));
      expect(taps, 1);
      final tab = tester.getRect(find.byTooltip('Home'));
      expect(tab.left, greaterThan(CapsuleNav.margin));
      expect(tab.bottom, lessThan(844 - 24));
    });

    testWidgets('each tab says its name, place and state', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      expect(
          tester.getSemantics(find.bySemanticsLabel('Teams')),
          isSemantics(
              label: 'Teams',
              hint: 'Tab 4 of 4',
              isButton: true,
              hasTapAction: true,
              isSelected: false,
              hasSelectedState: true));
      expect(tester.getSemantics(find.bySemanticsLabel('Home')),
          isSemantics(isSelected: true, hasSelectedState: true));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    for (final (width, scale) in [(320.0, 2.0), (360.0, 1.0), (900.0, 1.3)]) {
      testWidgets('fits ${width}px at ${scale}x, whichever tab is open',
          (tester) async {
        await pump(tester, size: Size(width, 700), scale: scale);
        for (final item in _items) {
          await tester.tap(find.byTooltip(item.label));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final last = tester.getRect(find.byTooltip('Teams'));
          final first = tester.getRect(find.byTooltip('Home'));
          expect(last.right, lessThanOrEqualTo(width - CapsuleNav.margin));
          expect(first.left, greaterThanOrEqualTo(CapsuleNav.margin));
        }
      });
    }
  });

  group('the companion', () {
    Widget page(CompanionMood mood, {bool still = false}) => MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!),
        home: Center(child: Companion(mood: mood)));

    testWidgets('draws itself, then rests without using the processor',
        (tester) async {
      await tester.pumpWidget(page(CompanionMood.resting));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      // It blinks now and then, and rests again.
      await tester.pump(const Duration(seconds: 6));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('moves only while it reads', (tester) async {
      await tester.pumpWidget(page(CompanionMood.reading));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(page(CompanionMood.pleased));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    for (final mood in CompanionMood.values) {
      testWidgets('holds still with reduced motion when ${mood.name}',
          (tester) async {
        await tester.pumpWidget(page(mood, still: true));
        await tester.pump(const Duration(seconds: 10));
        expect(tester.hasRunningAnimations, isFalse);
        expect(find.byType(Companion), paints..path());
      });
    }

    testWidgets('says nothing to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(page(CompanionMood.resting, still: true));
      expect(
          find.descendant(
              of: find.byType(Companion), matching: find.byType(Semantics)),
          findsNothing);
      handle.dispose();
    });
  });

  for (final brightness in Brightness.values) {
    test('writing on an answer is readable in ${brightness.name}', () {
      final dark = brightness == Brightness.dark;
      final ink = (dark ? AppTheme.dark : AppTheme.light).colorScheme.onSurface;
      final paper = AppColors.noteColor(brightness, 'lav');
      final quiet =
          Color.alphaBlend(ink.withValues(alpha: dark ? .72 : .78), paper);
      for (final text in [ink, quiet]) {
        final a = text.computeLuminance() + .05;
        final b = paper.computeLuminance() + .05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
      }
    });
  }
}
