import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/utils/app_colors.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/note_preview.dart';
import 'package:noted/widgets/note_card.dart';
import 'package:noted/widgets/note_photo.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/widgets/organization_ui.dart';

import 'support/fonts.dart';

NoteModel _note(String content,
        {String title = 'Plan',
        bool favorite = false,
        List<Map<String, dynamic>> attachments = const []}) =>
    NoteModel.empty('me').copyWith(
        noteId: 'note',
        title: title,
        content: content,
        category: 'Work',
        color: 'yellow',
        isFavorite: favorite,
        attachments: attachments);

String _document(List<Map<String, dynamic>> ops) =>
    '{"notedDocument":1,${jsonEncode({'ops': ops}).substring(1)}';

void main() {
  setUpAll(loadNotedFonts);

  group('what a card shows of a note', () {
    test('a checklist, with what is still open first', () {
      final preview = NotePreview.of(_note(_document([
        {'insert': 'Before launch'},
        {
          'insert': '\n',
          'attributes': {'header': 2}
        },
        {'insert': 'Agree on scope'},
        {
          'insert': '\n',
          'attributes': {'list': 'checked'}
        },
        {'insert': 'Pick a '},
        {
          'insert': 'date',
          'attributes': {'bold': true}
        },
        {
          'insert': '\n',
          'attributes': {'list': 'unchecked'}
        },
      ])));
      expect(preview.todos, [
        (text: 'Pick a date', done: false),
        (text: 'Agree on scope', done: true)
      ]);
      // Headings are only worth showing when there is nothing else.
      expect(preview.text, 'Before launch');
    });

    test('its first photo and first words, without headings', () {
      final preview = NotePreview.of(_note(_document([
        {'insert': 'Tone'},
        {
          'insert': '\n',
          'attributes': {'header': 1}
        },
        {
          'insert': {'image': 'storage://first'}
        },
        {'insert': '\nPlain words first.\n'},
        {
          'insert': {'image': 'storage://second'}
        },
        {'insert': '\n'},
      ])));
      expect(preview.photo, 'storage://first');
      expect(preview.text, 'Plain words first.');
      expect(preview.voice, isFalse);
    });

    test('an old Markdown note reads without its signs', () {
      final preview = NotePreview.of(_note(
          '# Title\n- [ ] Call **Ana**\n- [x] Book\n> Keep it small\n1. One'));
      expect(preview.todos.map((todo) => todo.text), ['Call Ana', 'Book']);
      expect(preview.text, 'Keep it small\nOne');
    });

    test('a broken document still gives a preview', () {
      expect(
          NotePreview.of(_note('{"notedDocument":1,broken')).text, isNotEmpty);
      expect(NotePreview.of(_note('')).text, isEmpty);
    });

    Future<void> pump(WidgetTester tester, NoteModel note) =>
        tester.pumpWidget(MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
                body: Center(
                    child: SizedBox(
                        width: 170,
                        child: NoteCard(note: note, onTap: (_) {}))))));

    testWidgets('a voice memo and a star, and nothing for other notes',
        (tester) async {
      await pump(tester, _note('Words'));
      Finder star() => find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == 'ReferenceIcon');
      expect(star(), findsNothing);
      expect(find.byType(CardPhoto), findsNothing);
      await pump(
          tester,
          _note('Words', favorite: true, attachments: [
            {'type': 'audio', 'url': 'a'}
          ]));
      expect(star(), findsOneWidget);
      expect(find.text('Words'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a photo that cannot load keeps the card in shape',
        (tester) async {
      await pump(
          tester,
          _note('Words', attachments: [
            {'type': 'image', 'url': 'missing'}
          ]));
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byType(CardPhoto));
      expect(size.width / size.height, closeTo(1.6, .01));
      expect(tester.takeException(), isNull);
    });
  });

  test('times and due dates are short enough for the end of a line', () {
    final now = DateTime(2027, 1, 6, 12);
    expect(shortTime(now, now: now), 'Now');
    expect(shortTime(DateTime(2027, 1, 6, 11, 48), now: now), '12 min');
    expect(shortTime(DateTime(2027, 1, 5, 9), now: now), '1 d');
    expect(shortTime(DateTime(2027, 1, 2, 9), now: now), 'Sat');
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime day(int offset) =>
        DateTime(today.year, today.month, today.day + offset);
    expect(dueShort(day(0)), 'Today');
    expect(dueShort(day(1)), 'Tomorrow');
    expect(dueShort(day(-1)), 'Yesterday');
    expect(dueShort(day(-4)), '4 d late');
    expect(dueShort(day(3)).length, 3);
  });

  double contrast(Color a, Color b) {
    final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
    return x > y ? x / y : y / x;
  }

  for (final brightness in Brightness.values) {
    test('text stays readable on every note colour in ${brightness.name}', () {
      final dark = brightness == Brightness.dark;
      final scheme = (dark ? AppTheme.dark : AppTheme.light).colorScheme;
      for (final key in AppColors.colorKeys) {
        final page = AppColors.paperTint(brightness, key);
        final card = AppColors.noteColor(brightness, key);
        Color on(Color paper, double alpha) =>
            Color.alphaBlend(scheme.onSurface.withValues(alpha: alpha), paper);
        for (final (ink, paper) in [
          (on(card, .76), card), // a finished item
          (on(card, dark ? .72 : .78), card), // the time
          (on(page, .74), page), // the line below the title
          (scheme.onSurfaceVariant, page), // the placeholder and quotes
        ]) {
          expect(contrast(ink, paper), greaterThanOrEqualTo(4.5),
              reason: '$key $ink on $paper');
        }
        // A dot has to stand out from the page around it.
        expect(
            contrast(AppColors.noteDot(key),
                dark ? AppColors.darkBackground : AppColors.background),
            greaterThanOrEqualTo(1.4),
            reason: key);
      }
    });
  }

  testWidgets('a page shows its title once, and in the bar after scrolling',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: NotedPage(title: 'Writing', children: [
          for (var i = 0; i < 40; i++) NotedRow(title: 'Row $i'),
        ])));
    expect(find.text('Writing'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('Writing')),
        findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('Writing')),
        findsOneWidget);
  });

  testWidgets('a question sits near the thumb and fits a small phone',
      (tester) async {
    tester.view
      ..physicalSize = const Size(320, 500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? answer;
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () async => answer = await notedConfirm(context,
                    title: 'Delete this shared note?',
                    message: 'It disappears for everyone in it.',
                    confirmLabel: 'Delete',
                    destructive: true),
                child: const Text('Ask')))));
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(SingleChildScrollView).last);
    expect(card.bottom, greaterThan(460));
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answer, isFalse);
  });
}
