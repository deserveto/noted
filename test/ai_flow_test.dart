import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/workspace_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/ai_repository.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/ai_page.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/widgets/reference_icon.dart';
import 'package:noted/utils/app_theme.dart';

import 'support/close_frames.dart';

class TestAi extends Fake implements AiRepository {
  int ids = 0, stops = 0;
  Map<String, dynamic>? scope;
  final answer = Completer<Map<String, dynamic>>();
  @override
  String newId() => 'id${ids++}';
  @override
  Future<Map<String, dynamic>> ask(
      {required String prompt,
      required Map<String, dynamic> scope,
      required String chatId,
      required String requestId,
      String? selection,
      String? selectionNoteId,
      bool selectionOnly = false}) {
    this.scope = scope;
    return answer.future;
  }

  @override
  Future<void> stop(String requestId) async {
    stops++;
  }
}

class DelayedHistoryAi extends TestAi {
  final historyMessages = Completer<List<Map<String, dynamic>>>();
  (String, String)? renamed;

  @override
  Future<void> rename(String uid, String id, String title) async =>
      renamed = (id, title);

  @override
  Stream<List<Map<String, dynamic>>> history(String uid) => Stream.value([
        {'id': 'saved-chat', 'title': 'Saved chat'},
      ]);

  @override
  Future<List<Map<String, dynamic>>> messages(String uid, String chatId) =>
      historyMessages.future;
}

class DelayedStopAi extends TestAi {
  final cancellation = Completer<void>();
  final secondAnswer = Completer<Map<String, dynamic>>();
  int requests = 0;
  @override
  Future<Map<String, dynamic>> ask(
      {required String prompt,
      required Map<String, dynamic> scope,
      required String chatId,
      required String requestId,
      String? selection,
      String? selectionNoteId,
      bool selectionOnly = false}) {
    return requests++ == 0 ? answer.future : secondAnswer.future;
  }

  @override
  Future<void> stop(String requestId) => cancellation.future;
}

class AiNotes extends ChangeNotifier implements NoteViewModel {
  @override
  bool get hasActiveFilters => false;
  @override
  void clearFilters() {}
  @override
  bool matchesActiveFilters(NoteModel note) => true;
  @override
  String? workspaceNameFor(String noteId) => null;
  @override
  DateTime? get dateFilter => null;
  @override
  void updateDateFilter(DateTime? value, {bool edited = false}) {}
  @override
  int workspaceNoteCount(String workspaceId) => 0;
  @override
  List<PersonalWorkspace> get workspaces => const [];
  @override
  List<NoteModel> get notes =>
      [NoteModel.empty('user').copyWith(noteId: 'one', title: 'Project ideas')];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class AiSettings extends ChangeNotifier implements SettingsViewModel {
  AiSettings({this.history = false});
  final bool history;
  int _epoch = 0;
  @override
  int get aiHistoryEpoch => _epoch;
  @override
  void invalidateAiHistory() {
    _epoch++;
    notifyListeners();
  }

  @override
  SettingsModel get settings =>
      SettingsModel(aiHistory: history, reduceMotion: true);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class AiAuth extends ChangeNotifier implements AuthViewModel {
  AiAuth(this._user);
  UserModel? _user;
  @override
  UserModel? get user => _user;
  void switchUser(UserModel? next) {
    _user = next;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget harness(TestAi repo, {AiSettings? preferences}) => MultiProvider(
        providers: [
          ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => preferences ?? AiSettings())
        ],
        child: MaterialApp(
            theme: AppTheme.light,
            home: AiPage(
                repository: repo,
                initialNoteIds: const ['one'],
                initialPrompt: 'Summarize this note')));
void main() {
  for (final dark in [false, true]) {
    testWidgets(
        'notes are chosen behind the plus and taken away again in '
        '${dark ? 'dark' : 'light'} mode', (tester) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      final repo = TestAi();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => AiSettings()),
        ],
        child: MaterialApp(theme: theme, home: AiPage(repository: repo)),
      ));
      // Everything is the default, and the field says so.
      expect(find.text('Ask all your notes'), findsOneWidget);
      await tester.tap(find.byTooltip('Choose notes. Now: All notes'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'nothing like it');
      await tester.pumpAndSettle();
      expect(find.text('No notes found'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'IDEAS');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Project ideas').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use 1 note'));
      await tester.pumpAndSettle();
      expect(find.text('Ask about this'), findsOneWidget);

      final color =
          tester.widget<Text>(find.text('Project ideas')).style!.color ??
              theme.colorScheme.onSurface;
      final bg = theme.colorScheme.surfaceContainerHighest;
      final contrast =
          (color.computeLuminance() + .05) / (bg.computeLuminance() + .05);
      expect(contrast > 1 ? contrast : 1 / contrast, greaterThanOrEqualTo(4.5));

      // The question goes out about that note only.
      await tester.enterText(find.byType(TextField).first, 'What is next?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      expect(repo.scope, {
        'kind': 'notes',
        'ids': ['one']
      });
      repo.answer.complete({
        'blocks': [
          {'t': 'p', 'x': 'Answer'}
        ],
        'sources': <String>[],
      });
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Remove Project ideas'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Choose notes. Now: All notes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('older question and answer blocks render as a readable list',
      (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => AiSettings()),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: AiPage(
            repository: repo,
            compact: true,
            initialNoteIds: const ['one'],
            initialPrompt: 'Summarize this note',
            onInsert: (_) {}),
      ),
    ));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {
          't': 'cards',
          'items': [
            {'q': 'Who owns the launch?', 'a': 'Priya'}
          ]
        }
      ],
      'sources': <String>[]
    });
    await tester.pumpAndSettle();
    expect(find.text('Who owns the launch?'), findsOneWidget);
    expect(find.text('Priya'), findsOneWidget);
    expect(find.textContaining('deck'), findsNothing);
  });
  testWidgets(
      'selected text offers inline editing with a before and after preview',
      (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => AiSettings()),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: AiPage(
            repository: repo,
            compact: true,
            initialNoteIds: const ['one'],
            selection: 'Original text',
            selectionNoteId: 'one',
            onInlineEdit: (_, __) => true),
      ),
    ));
    await tester.tap(find.text('Rewrite'));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Improved text'}
      ],
      'sources': <String>[]
    });
    await tester.pumpAndSettle();
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('Original text'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Improved text'), findsOneWidget);
    expect(find.text('Replace'), findsOneWidget);
    expect(find.text('Insert below'), findsOneWidget);
    expect(find.byTooltip('Copy'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('More about this answer'));
    await tester.tap(find.byTooltip('More about this answer'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
  });
  testWidgets('AI landing presents business actions without study tools',
      (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => AiSettings()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: AiPage(repository: repo)),
    ));
    expect(find.text('Ask your notes'), findsOneWidget);
    expect(find.text('Ask Noted'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'This note'), findsNothing);
    expect(find.text('Summarize'), findsOneWidget);
    expect(find.text('Action items'), findsOneWidget);
    expect(find.text('Decisions'), findsOneWidget);
    expect(find.text('Risks and open questions'), findsOneWidget);
    expect(find.text('Status update'), findsOneWidget);
    expect(find.textContaining('flashcard', findRichText: true), findsNothing);
    expect(find.textContaining('Study', findRichText: true), findsNothing);
    expect(find.byTooltip('Saved decks'), findsNothing);
  });
  testWidgets('an answer is text with one short line of actions',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = TestAi();
    await tester.pumpWidget(harness(repo));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Answer'}
      ],
      'sources': <String>[],
    });
    await tester.pumpAndSettle();
    final copy = tester.getRect(find.byTooltip('Copy'));
    final more = tester.getRect(find.byTooltip('More about this answer'));
    expect(copy.center.dy, closeTo(more.center.dy, 2));
    expect(copy.size.shortestSide, greaterThanOrEqualTo(44));
    // Feedback and trying again wait in the menu.
    expect(find.text('Helpful'), findsNothing);
    await tester.tap(find.byTooltip('More about this answer'));
    await tester.pumpAndSettle();
    for (final choice in ['Try again', 'Helpful', 'Not helpful']) {
      expect(find.text(choice), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets('compact AI keeps conversation space above the keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final repo = TestAi();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => AiSettings()),
      ],
      child: MaterialApp(
          theme: AppTheme.light,
          home: Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showNotedSheet<void>(context,
                          title: 'AI',
                          tall: true,
                          builder: (_) => AiPage(
                              compact: true,
                              repository: repo,
                              initialNoteIds: const ['one'])),
                      child: const Text('Open'),
                    ),
                  ))),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final iconBeforeKeyboard = tester.getRect(find.descendant(
        of: find.byTooltip('Send'), matching: find.byType(ReferenceIcon)));
    expect(iconBeforeKeyboard.center.dx, greaterThan(340));
    final paintedIcon = tester.getRect(find.descendant(
        of: find.byTooltip('Send'),
        matching: find.descendant(
            of: find.byType(ReferenceIcon),
            matching: find.byType(CustomPaint))));
    // Test the painted icon, not only the accessible button bounds.
    expect(paintedIcon.center.dx, greaterThan(340));
    await tester.tap(find.text('Summarize this note'));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'A useful response'}
      ],
      'sources': <String>[],
    });
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final conversation = find
        .descendant(of: find.byType(AiPage), matching: find.byType(ListView))
        .first;
    expect(tester.getSize(conversation).height, greaterThan(150));
    final send = tester.getRect(find.byTooltip('Send'));
    expect(send.right, greaterThan(340));
    final sendIcon = tester.getRect(find.descendant(
        of: find.byTooltip('Send'), matching: find.byType(ReferenceIcon)));
    expect(sendIcon.center.dx, greaterThan(340));
    expect(send.bottom, lessThanOrEqualTo(544));
    expect(tester.takeException(), isNull);
  });
  testWidgets('late cancellation cannot discard a subsequent answer',
      (tester) async {
    final repo = DelayedStopAi();
    await tester.pumpWidget(harness(repo));
    await tester.pump();
    await tester.tap(find.byTooltip('Stop generating'));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'First answer'}
      ],
      'sources': []
    });
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Second question');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    repo.cancellation.complete();
    await tester.pump();
    repo.secondAnswer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Second answer'}
      ],
      'sources': []
    });
    await tester.pumpAndSettle();
    expect(find.text('Second answer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('AI sends the selected scope and displays only returned sources',
      (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(harness(repo));
    await tester.pump();
    expect(repo.scope, {
      'kind': 'notes',
      'ids': ['one']
    });
    expect(find.byTooltip('Stop generating'), findsOneWidget);
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'A response from the provider.'}
      ],
      'sources': ['one'],
      'intent': 'summary',
      'messageId': 'message'
    });
    await tester.pumpAndSettle();
    expect(find.text('A response from the provider.'), findsOneWidget);
    expect(find.text('Project ideas'), findsWidgets);
    expect(find.bySemanticsLabel('Source: Project ideas'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Stop aborts the request and discards a late response',
      (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(harness(repo));
    await tester.pump();
    await tester.tap(find.byTooltip('Stop generating'));
    await tester.pump();
    expect(repo.stops, 1);
    expect(find.text('Stopped. Nothing was written.'), findsOneWidget);
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Late response'}
      ],
      'sources': []
    });
    await tester.pumpAndSettle();
    expect(find.text('Late response'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'clearing history also removes the active conversation from memory',
      (tester) async {
    final repo = TestAi(), settings = AiSettings(history: true);
    await tester.pumpWidget(harness(repo, preferences: settings));
    await tester.pump();
    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Saved conversation'}
      ],
      'sources': [],
      'intent': 'summary',
      'messageId': 'message'
    });
    await tester.pumpAndSettle();
    expect(find.text('Saved conversation'), findsOneWidget);
    settings.invalidateAiHistory();
    await tester.pumpAndSettle();
    expect(find.text('Saved conversation'), findsNothing);
    expect(find.text('Summarize this note'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('dismissing History discards a chat still loading',
      (tester) async {
    final repo = DelayedHistoryAi();
    final user = UserModel(
      uid: 'account',
      name: 'User',
      email: 'test@example.com',
      createdAt: DateTime.utc(2026, 1, 1),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>(create: (_) => AiAuth(user)),
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(
            create: (_) => AiSettings(history: true)),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: AiPage(repository: repo, initialPrompt: 'Current prompt'),
      ),
    ));
    repo.answer.complete({'blocks': [], 'sources': []});
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Chat history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved chat'));
    await tester.pump();
    await tester.tapAt(const Offset(400, 20));
    repo.historyMessages.complete([
      {'role': 'user', 'text': 'Saved prompt'},
    ]);
    await tester.pumpAndSettle();

    expect(find.text('Current prompt'), findsOneWidget);
    expect(find.text('Saved prompt'), findsNothing);
    expect(find.text('Chat history'), findsNothing);
  });

  testWidgets('renaming a chat closes its dialog cleanly', (tester) async {
    final repo = DelayedHistoryAi();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>(
            create: (_) => AiAuth(UserModel(
                uid: 'account',
                name: 'User',
                email: 'test@example.com',
                createdAt: DateTime.utc(2026, 1, 1)))),
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(
            create: (_) => AiSettings(history: true)),
      ],
      child: MaterialApp(theme: AppTheme.light, home: AiPage(repository: repo)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Chat history'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename chat'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Saved chat'), 'Release plan');
    await tester.tap(find.text('Save'));
    await pumpWhileClosing(tester);
    expect(repo.renamed, ('saved-chat', 'Release plan'));
    expect(find.text('Chat name'), findsNothing);
  });

  testWidgets('AI prompt field does not autofocus on open', (tester) async {
    final repo = TestAi();
    await tester.pumpWidget(harness(repo));
    final textField = tester.widget<TextField>(find.byType(TextField).last);
    expect(textField.autofocus, isFalse);
  });
  testWidgets(
      'account replacement during an active request clears state and discards late answer',
      (tester) async {
    final repo = TestAi();
    final auth = AiAuth(UserModel(
      uid: 'user-a',
      name: 'Alice',
      email: 'alice@example.com',
      createdAt: DateTime(2026),
    ));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<NoteViewModel>(create: (_) => AiNotes()),
        ChangeNotifierProvider<SettingsViewModel>(
            create: (_) => AiSettings(history: true)),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: AiPage(
          repository: repo,
          initialNoteIds: const ['one'],
          initialPrompt: 'Summarize this note',
        ),
      ),
    ));
    await tester.pump();
    expect(find.byTooltip('Stop generating'), findsOneWidget);

    auth.switchUser(UserModel(
      uid: 'user-b',
      name: 'Bob',
      email: 'bob@example.com',
      createdAt: DateTime(2026),
    ));
    await tester.pumpAndSettle();

    expect(repo.stops, 1);
    expect(find.text('Summarize this note'), findsNothing);
    expect(find.textContaining('reads only the notes you choose.'),
        findsOneWidget);

    repo.answer.complete({
      'blocks': [
        {'t': 'p', 'x': 'Stale answer for user A'},
      ],
      'sources': <String>[],
    });
    await tester.pumpAndSettle();

    expect(find.text('Stale answer for user A'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
