import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/widgets/noted_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadNotedFonts);

  Future<BuildContext> pump(WidgetTester tester,
      {double scale = 1, Size size = const Size(390, 844)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: const Scaffold(body: Text('Page'))));
    return tester.element(find.text('Page'));
  }

  testWidgets('a toast over an open sheet can be seen, used, and times out',
      (tester) async {
    final page = await pump(tester);
    late BuildContext sheet;
    showNotedSheet<void>(page, title: 'Share', builder: (context) {
      sheet = context;
      return const SizedBox(height: 200);
    });
    await tester.pumpAndSettle();
    var undone = false;
    notedToast(sheet, 'Removed', undo: () => undone = true);
    await tester.pumpAndSettle();
    expect(find.text('Removed').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    expect(find.text('Removed'), findsNothing);

    // From the page behind the sheet, and two in a row: only the last stays.
    notedToast(page, 'First');
    notedToast(page, 'Second');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Second'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a toast sent as a sheet closes is an ordinary one',
      (tester) async {
    final page = await pump(tester);
    late BuildContext sheet;
    showNotedSheet<void>(page, title: 'Share', builder: (context) {
      sheet = context;
      return const SizedBox(height: 200);
    });
    await tester.pumpAndSettle();
    Navigator.pop(sheet);
    notedToast(page, 'Saved');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBar, 'Saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('every sheet has a title and a close button, and scrolls',
      (tester) async {
    final page = await pump(tester, scale: 2, size: const Size(320, 568));
    final result = showNotedOptions<int>(page, title: 'Choose one', options: [
      for (var i = 0; i < 12; i++) NotedOption(i, 'Option $i', detail: 'More'),
    ]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Choose one'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Option 11'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('an option can carry null, which is not the same as closing',
      (tester) async {
    final page = await pump(tester);
    final result = showNotedOptions<String?>(page, title: 'Assignee', options: [
      const NotedOption(null, 'Unassigned', selected: true),
      const NotedOption('a', 'Alex', enabled: false),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    expect(find.text('Assignee'), findsOneWidget);
    await tester.tap(find.text('Unassigned'));
    await tester.pumpAndSettle();
    final picked = await result;
    expect(picked, isNotNull);
    expect(picked!.value, isNull);
  });

  testWidgets('a locked sheet closes only through its own buttons',
      (tester) async {
    final page = await pump(tester);
    showNotedSheet<void>(page,
        title: 'Set new password',
        locked: true,
        builder: (_) => const PopScope(canPop: false, child: Text('Form')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsNothing);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Form'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Form'), findsOneWidget);
  });

  testWidgets('a picker field names itself and its choice, and changes it',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    var role = 'member';
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, setState) => NotedPickerField<String>(
                    label: 'Role',
                    value: role,
                    options: const [
                      NotedOption('member', 'Member'),
                      NotedOption('viewer', 'Viewer'),
                    ],
                    onChanged: (value) => setState(() => role = value))))));
    expect(
        tester.getSemantics(find.byType(InkWell).first),
        isSemantics(
            label: 'Role', value: 'Member', isButton: true, hasTapAction: true));
    await tester.tap(find.text('Member'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Viewer'));
    await tester.pumpAndSettle();
    expect(role, 'viewer');
    expect(find.text('Viewer'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the limit of a field shows only when it is near',
      (tester) async {
    await pump(tester);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: NotedField(
                controller: controller, label: 'Name', maxLength: 20))));
    await tester.enterText(find.byType(TextField), 'Short');
    await tester.pump();
    expect(find.text('5/20'), findsNothing);
    await tester.enterText(find.byType(TextField), 'a' * 19);
    await tester.pump();
    expect(find.text('19/20'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    test('every text colour is readable in ${dark ? 'dark' : 'light'}', () {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      final scheme = theme.colorScheme;
      final page = theme.scaffoldBackgroundColor;
      for (final (name, ink, paper) in [
        ('error message', scheme.onErrorContainer, scheme.errorContainer),
        ('notice', scheme.onSurface, scheme.surfaceContainerHighest),
        ('danger button', scheme.onError, scheme.error),
        ('primary button', page, scheme.onSurface),
        ('link on the page', scheme.primary, page),
        ('link on a panel', scheme.primary, scheme.surface),
        ('detail on the page', scheme.onSurfaceVariant, page),
        ('detail on a panel', scheme.onSurfaceVariant, scheme.surface),
        ('danger row', scheme.error, scheme.surface),
      ]) {
        final a = ink.computeLuminance() + .05;
        final b = paper.computeLuminance() + .05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5), reason: name);
      }
    });

    testWidgets('every part can be tapped and named in ${dark ? 'dark' : 'light'}',
        (tester) async {
      await pump(tester);
      await tester.pumpWidget(MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: Scaffold(
              body: ListView(children: [
            for (final kind in NotedButtonKind.values)
              NotedButton('Button', kind: kind, onPressed: () {}),
            NotedStatus.notice(
                'Connection interrupted. Your draft stays on this device.', actionLabel: 'Do', onAction: () {}),
            NotedStatus.error(
                'Couldn’t load your notes. Check your connection.', onRetry: () {}),
            NotedSection(title: 'Title', action: 'Action', onAction: () {},
                children: [
                  NotedRow(
                      title: 'Row', subtitle: 'More', value: 'On', onTap: () {}),
                  NotedRow(title: 'Delete', danger: true, onTap: () {}),
                ]),
            Wrap(children: [
              for (final tone in NotedTone.values) NotedChip('Tag', tone: tone),
              NotedChip('Filter', selected: true, onTap: () {}),
              NotedChip('Filter', onTap: () {}),
            ]),
          ]))));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    });
  }
}
