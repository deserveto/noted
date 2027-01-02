import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/notes_page.dart';
import 'package:noted/widgets/note_attachments.dart';
import 'package:noted/widgets/note_card.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart';

class _Repo extends Fake implements NoteRepository {
  final library = StreamController<List<NoteModel>>.broadcast();
  final deleted = <String>[];
  @override
  Stream<List<NoteModel>> watchNotes(String uid) => library.stream;
  @override
  Stream<List<NoteModel>> watchPendingSharedNotes(String uid) =>
      const Stream.empty();
  @override
  Future<void> deleteNote(String id) async => deleted.add(id);
}

class _AuthRepo extends Fake implements AuthRepository {}

class _Settings extends SettingsViewModel {
  _Settings() : super(SettingsRepository());
  @override
  SettingsModel get settings => const SettingsModel(reduceMotion: true);
}

/// Fresh instances every time, as a refresh from the server delivers them.
List<NoteModel> _library(int count, {String firstTitle = 'Note 0'}) => [
      for (var i = 0; i < count; i++)
        NoteModel.empty('me').copyWith(
            noteId: 'n$i',
            title: i == 0 ? firstTitle : 'Note $i',
            content: 'Words in note $i',
            attachments: [
              {'path': 'a/$i', 'type': 'image'}
            ],
            createdAt: DateTime(2026, 12, 1),
            updatedAt: DateTime(2026, 12, 20).subtract(Duration(minutes: i)))
    ];

void main() {
  setUpAll(loadNotedFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a refresh that changes nothing does not notify', () async {
    final repo = _Repo();
    final vm = NoteViewModel(repo)..bindUser('me');
    addTearDown(vm.dispose);
    repo.library.add(_library(50));
    await pumpEventQueue();
    final before = vm.notes;
    var notified = 0;
    vm.addListener(() => notified++);

    repo.library.add(_library(50));
    await pumpEventQueue();
    expect(notified, 0);

    repo.library.add(_library(50, firstTitle: 'Renamed'));
    await pumpEventQueue();
    expect(notified, 1);
    expect(vm.notes.first.title, 'Renamed');
    // Every other note keeps its instance, and with it its prepared text.
    expect(identical(vm.notes[1], before[1]), isTrue);

    repo.library.add(_library(49, firstTitle: 'Renamed'));
    await pumpEventQueue();
    expect(notified, 2);
    expect(vm.notes, hasLength(49));
  });

  test('an unchanged refresh still clears loading and errors', () async {
    final repo = _Repo();
    final vm = NoteViewModel(repo)..bindUser('me');
    addTearDown(vm.dispose);
    expect(vm.isLoading, isTrue);
    repo.library.add(const []);
    await pumpEventQueue();
    expect(vm.isLoading, isFalse);
    repo.library.addError(StateError('offline'));
    await pumpEventQueue();
    expect(vm.errorMessage, isNotNull);
    repo.library.add(const []);
    await pumpEventQueue();
    expect(vm.errorMessage, isNull);
  });

  Future<(_Repo, NoteViewModel)> pumpNotes(
      WidgetTester tester, List<NoteModel> notes) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    final vm = NoteViewModel(repo)..bindUser('me');
    addTearDown(vm.dispose);
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(
              create: (_) => AuthViewModel(_AuthRepo())),
          ChangeNotifierProvider<NoteViewModel>.value(value: vm),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => _Settings()),
        ],
        child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(body: NotesPage()))));
    repo.library.add(notes);
    await tester.pumpAndSettle();
    return (repo, vm);
  }

  int cards(WidgetTester tester) =>
      find.byType(NoteCard, skipOffstage: false).evaluate().length;

  testWidgets('400 notes build only the cards near the screen',
      (tester) async {
    await pumpNotes(tester, _library(400));
    expect(cards(tester), inInclusiveRange(4, 24));

    // The end is still reachable, in the grid and in the list.
    for (var view = 0; view < 2; view++) {
      await tester.scrollUntilVisible(find.text('Note 399'), 6000,
          scrollable: find.byType(Scrollable).first, maxScrolls: 200);
      expect(cards(tester), lessThan(40));
      expect(tester.takeException(), isNull);
      if (view == 0) {
        await tester.scrollUntilVisible(
            find.byTooltip('List view'), -6000,
            scrollable: find.byType(Scrollable).first, maxScrolls: 200);
        await tester.tap(find.byTooltip('List view'));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('deleting your own note asks nothing and offers Undo',
      (tester) async {
    final (repo, _) = await pumpNotes(tester, _library(4));
    await tester.longPress(find.text('Note 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    expect(repo.deleted, ['n1']);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('deleting a shared note asks first', (tester) async {
    final shared = [
      _library(1).first.copyWith(liveMemberIds: ['friend'])
    ];
    final (repo, _) = await pumpNotes(tester, shared);
    await tester.longPress(find.text('Note 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this shared note?'), findsOneWidget);
    expect(repo.deleted, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.deleted, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('relative times move on by themselves', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: RelativeTimeText(
            DateTime.now().subtract(const Duration(seconds: 5)),
            format: (time) => 'edited $time')));
    expect(find.text('edited Just now'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(tester.takeException(), isNull);
    // Leaving the screen stops the timer; a leak would fail the test.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a drawing is never lost without asking', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        enableDrag: false,
                        isScrollControlled: true,
                        builder: (_) => const DoodleSheet()),
                    child: const Text('Draw'))))));
    await tester.tap(find.text('Draw'));
    await tester.pumpAndSettle();
    final canvas = tester.getCenter(find.byType(AspectRatio).first);
    await tester.dragFrom(canvas, const Offset(40, 20));
    await tester.pump();

    // Tapping outside, and the system back button.
    for (final leave in [
      () => tester.tapAt(const Offset(20, 20)),
      () => tester.binding.handlePopRoute(),
    ]) {
      await leave();
      await tester.pumpAndSettle();
      expect(find.text('Discard this drawing?'), findsOneWidget);
      await tester.tap(find.text('Keep drawing'));
      await tester.pumpAndSettle();
      expect(find.byType(DoodleSheet), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Close doodle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(DoodleSheet), findsNothing);
  });
}
