import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/study_deck_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/ai_repository.dart';
import 'package:noted/repositories/study_deck_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/ai_page.dart';
import 'package:noted/views/study_decks_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userA = '11111111-1111-4111-8111-111111111111';
const _userB = '22222222-2222-4222-8222-222222222222';

Future<void> _authenticate(SupabaseClient client, String uid) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token-$uid',
      'refresh_token': 'test-refresh-$uid',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': uid,
        'app_metadata': {},
        'user_metadata': {},
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));

http.Response _jsonResponse(
  Object body,
  http.BaseRequest request, {
  int status = 200,
}) =>
    http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: {'content-type': 'application/json'},
    );

SupabaseClient _createClient(http.Client transport) => SupabaseClient(
      'https://example.invalid',
      'fake',
      httpClient: transport,
      postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

class _FakeDeckBackend {
  final List<Map<String, dynamic>> rows = [];
  final List<http.Request> requests = [];
  int getCount = 0;
  int postCount = 0;
  int patchCount = 0;
  int deleteCount = 0;
  int nextId = 1;
  bool failList = false;
  bool failSave = false;
  bool failRename = false;
  Completer<void>? renameGate;
  bool failDelete = false;
  DateTime clock = DateTime.utc(2026, 12, 1, 10, 0, 0);

  void seed(Map<String, dynamic> row) =>
      rows.add(Map<String, dynamic>.from(row));

  MockClient createTransport() => MockClient((request) async {
        requests.add(request);
        if (!request.url.path.contains('ai_flashcard_decks')) {
          return _jsonResponse([], request);
        }
        final method = request.method.toUpperCase();
        final query = request.url.queryParameters;

        if (method == 'GET') {
          getCount++;
          if (failList) {
            return _jsonResponse(
              {'message': 'load failed'},
              request,
              status: 500,
            );
          }
          final uidFilter = _eqParam(query['user_id']);
          final filtered = rows
              .where((row) => uidFilter == null || row['user_id'] == uidFilter)
              .toList()
            ..sort((a, b) {
              final byTime = (b['updated_at'] as String)
                  .compareTo(a['updated_at'] as String);
              return byTime != 0
                  ? byTime
                  : (b['id'] as String).compareTo(a['id'] as String);
            });
          return _jsonResponse(filtered, request);
        }

        if (method == 'POST') {
          postCount++;
          if (failSave) {
            return _jsonResponse(
              {'message': 'save failed'},
              request,
              status: 500,
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          clock = clock.add(const Duration(minutes: 1));
          final nowIso = clock.toUtc().toIso8601String();
          final created = <String, dynamic>{
            'id': 'deck-${nextId++}',
            'user_id': body['user_id'],
            'title': body['title'],
            'cards': body['cards'],
            if (body.containsKey('source_note_id'))
              'source_note_id': body['source_note_id'],
            'created_at': nowIso,
            'updated_at': nowIso,
          };
          rows.add(created);
          return _jsonResponse(created, request, status: 201);
        }

        if (method == 'PATCH') {
          patchCount++;
          await renameGate?.future;
          if (failRename) {
            return _jsonResponse(
              {'message': 'rename failed'},
              request,
              status: 500,
            );
          }
          final uidFilter = _eqParam(query['user_id']);
          final idFilter = _eqParam(query['id']);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final index = rows.indexWhere((row) =>
              row['id'] == idFilter &&
              (uidFilter == null || row['user_id'] == uidFilter));
          if (index < 0) {
            return _jsonResponse([], request);
          }
          final updated = <String, dynamic>{
            ...rows[index],
            ...body,
          };
          rows[index] = updated;
          return _jsonResponse(updated, request);
        }

        if (method == 'DELETE') {
          deleteCount++;
          if (failDelete) {
            return _jsonResponse(
              {'message': 'delete failed'},
              request,
              status: 500,
            );
          }
          final uidFilter = _eqParam(query['user_id']);
          final idFilter = _eqParam(query['id']);
          final removed = <Map<String, dynamic>>[];
          rows.removeWhere((row) {
            final matches = row['id'] == idFilter &&
                (uidFilter == null || row['user_id'] == uidFilter);
            if (matches) removed.add({'id': row['id']});
            return matches;
          });
          return _jsonResponse(removed, request);
        }

        return _jsonResponse([], request);
      });

  static String? _eqParam(String? raw) {
    if (raw == null || !raw.startsWith('eq.')) return null;
    return raw.substring(3);
  }
}

class _TestAiRepo extends Fake implements AiRepository {
  int _ids = 0;
  final answer = Completer<Map<String, dynamic>>();

  @override
  String newId() => 'id${_ids++}';

  @override
  Future<Map<String, dynamic>> ask({
    required String prompt,
    required Map<String, dynamic> scope,
    required String chatId,
    required String requestId,
    String? selection,
    String? selectionNoteId,
    bool selectionOnly = false,
  }) =>
      answer.future;

  @override
  Future<void> stop(String requestId) async {}
}

class _TestNotes extends ChangeNotifier implements NoteViewModel {
  @override
  List<NoteModel> get notes => [
        NoteModel.empty(_userA).copyWith(noteId: 'note-1', title: 'Biology'),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSettings extends ChangeNotifier implements SettingsViewModel {
  @override
  int get aiHistoryEpoch => 0;

  @override
  SettingsModel get settings =>
      const SettingsModel(aiHistory: false, reduceMotion: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestAuth extends ChangeNotifier implements AuthViewModel {
  _TestAuth(this._user);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('StudyDeckRepository', () {
    test(
        'saveFromBlocks preserves flashcard conversion, order, and single source',
        () async {
      final recordedRequests = <http.Request>[];
      final client = _createClient(MockClient((request) async {
        recordedRequests.add(request);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return _jsonResponse({
          'id': 'deck-1',
          'user_id': body['user_id'],
          'title': body['title'],
          'cards': body['cards'],
          if (body.containsKey('source_note_id'))
            'source_note_id': body['source_note_id'],
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
        }, request, status: 201);
      }));
      addTearDown(client.dispose);
      await _authenticate(client, _userA);

      final repo = StudyDeckRepository(client: client);
      final singleSourceDeck = await repo.saveFromBlocks(
        blocks: const [
          {'t': 'p', 'x': 'Summary'},
          {
            't': 'cards',
            'items': [
              {'q': ' First Q ', 'a': ' First A '},
              {'q': '', 'a': 'Missing question'},
              {'q': 'Second Q', 'a': 'Second A'},
            ],
          },
          {
            't': 'cards',
            'cards': [
              {'q': 'Third Q', 'a': 'Third A'},
            ],
          },
        ],
        sourceNoteIds: const {'note-1'},
      );

      expect(singleSourceDeck.id, 'deck-1');
      expect(singleSourceDeck.userId, _userA);
      expect(singleSourceDeck.title, 'Flashcards');
      expect(singleSourceDeck.sourceNoteId, 'note-1');
      expect(singleSourceDeck.cards, const [
        StudyFlashcard(question: 'First Q', answer: 'First A'),
        StudyFlashcard(question: 'Second Q', answer: 'Second A'),
        StudyFlashcard(question: 'Third Q', answer: 'Third A'),
      ]);

      final multiSourceDeck = await repo.saveFromBlocks(
        blocks: const [
          {
            't': 'cards',
            'items': [
              {'q': 'Q1', 'a': 'A1'},
            ],
          },
        ],
        sourceNoteIds: const {'note-1', 'note-2'},
      );
      expect(multiSourceDeck.sourceNoteId, isNull);
      final secondPayload =
          jsonDecode(recordedRequests[1].body) as Map<String, dynamic>;
      expect(secondPayload.containsKey('source_note_id'), isFalse);

      await expectLater(
        repo.saveFromBlocks(blocks: const [
          {'t': 'p', 'x': 'No cards'},
        ]),
        throwsArgumentError,
      );
      expect(recordedRequests, hasLength(2));
    });

    test('list scopes to current user, paginates, and preserves server order',
        () async {
      final queries = <Map<String, String>>[];
      final client = _createClient(MockClient((request) async {
        queries.add(request.url.queryParameters);
        final offset =
            int.tryParse(request.url.queryParameters['offset'] ?? '') ?? 0;
        if (offset == 0) {
          return _jsonResponse(
            List.generate(
              1000,
              (index) => {
                'id': 'deck-$index',
                'user_id': _userA,
                'title': 'Deck $index',
                'cards': [
                  {'q': 'Q$index', 'a': 'A$index'}
                ],
                'updated_at': '2026-12-01T10:00:00Z',
              },
            ),
            request,
          );
        }
        return _jsonResponse([
          {
            'id': 'deck-1000',
            'user_id': _userA,
            'title': 'Deck 1000',
            'cards': [
              {'q': 'Q1000', 'a': 'A1000'}
            ],
            'updated_at': '2026-12-01T09:00:00Z',
          },
        ], request);
      }));
      addTearDown(client.dispose);
      await _authenticate(client, _userA);

      final decks = await StudyDeckRepository(client: client).list();

      expect(decks, hasLength(1001));
      expect(decks.first.id, 'deck-0');
      expect(decks.last.id, 'deck-1000');
      expect(queries, hasLength(2));
      expect(queries.first['user_id'], 'eq.$_userA');
      expect(queries.first['order'],
          'updated_at.desc.nullslast,id.desc.nullslast');
    });

    test('rename and delete enforce user scoping and handle missing decks',
        () async {
      final backend = _FakeDeckBackend()
        ..seed({
          'id': 'deck-1',
          'user_id': _userA,
          'title': 'Original',
          'cards': [
            {'q': 'Q1', 'a': 'A1'}
          ],
          'created_at': '2026-12-01T09:00:00Z',
          'updated_at': '2026-12-01T09:00:00Z',
        });
      final client = _createClient(backend.createTransport());
      addTearDown(client.dispose);
      await _authenticate(client, _userA);

      final repo = StudyDeckRepository(
        client: client,
        now: () => DateTime.utc(2026, 12, 2, 12, 0, 0),
      );

      final renamed = await repo.rename('deck-1', '  Updated Title  ');
      expect(renamed.title, 'Updated Title');
      expect(renamed.updatedAt, DateTime.utc(2026, 12, 2, 12, 0, 0));
      expect(
          backend.requests.last.url.queryParameters['user_id'], 'eq.$_userA');
      expect(backend.requests.last.url.queryParameters['id'], 'eq.deck-1');

      await expectLater(repo.rename('deck-1', '   '), throwsArgumentError);
      await expectLater(repo.rename('deck-1', 'a' * 201), throwsArgumentError);

      await repo.delete('deck-1');
      expect(
          backend.requests.last.url.queryParameters['user_id'], 'eq.$_userA');
      expect(backend.requests.last.url.queryParameters['id'], 'eq.deck-1');

      await expectLater(repo.delete('deck-1'), throwsStateError);
    });

    test('save and rename count title length in Unicode code points', () async {
      final backend = _FakeDeckBackend();
      final client = _createClient(backend.createTransport());
      addTearDown(client.dispose);
      await _authenticate(client, _userA);

      final repo = StudyDeckRepository(client: client);
      const cards = [StudyFlashcard(question: 'Question?', answer: 'Answer.')];
      final title = '🎉' * StudyDeck.maxTitleLength;
      final saved = await repo.saveDeck(cards: cards, title: ' $title ');
      expect(saved.title, title);

      final accentedTitle = 'é' * (StudyDeck.maxTitleLength ~/ 2);
      final renamed = await repo.rename(saved.id, accentedTitle);
      expect(renamed.title, accentedTitle);

      final tooLong = '${accentedTitle}e';
      await expectLater(
          repo.saveDeck(cards: cards, title: tooLong), throwsArgumentError);
      await expectLater(repo.rename(saved.id, tooLong), throwsArgumentError);
      expect(backend.postCount, 1);
      expect(backend.patchCount, 1);
    });

    test('rejects unauthenticated access and mid-flight account switches',
        () async {
      final inFlight = Completer<void>();
      final client = _createClient(MockClient((request) async {
        await inFlight.future;
        return _jsonResponse([
          {
            'id': 'deck-a',
            'user_id': _userA,
            'title': 'User A deck',
            'cards': [
              {'q': 'Q', 'a': 'A'}
            ],
            'updated_at': '2026-12-01T10:00:00Z',
          }
        ], request);
      }));
      addTearDown(client.dispose);

      final repo = StudyDeckRepository(client: client);
      await expectLater(repo.list(), throwsStateError);

      await _authenticate(client, _userA);
      await expectLater(repo.list(userId: _userB), throwsStateError);

      final future = repo.list(userId: _userA);
      await _authenticate(client, _userB);
      inFlight.complete();

      await expectLater(future, throwsStateError);
    });
  });

  group('AiPage and StudyDecksPage flows', () {
    testWidgets('saving a deck in AiPage lets the user reopen it in order',
        (tester) async {
      final backend = _FakeDeckBackend();
      final client = _createClient(backend.createTransport());
      await _authenticate(client, _userA);

      final deckRepo = StudyDeckRepository(client: client);
      final aiRepo = _TestAiRepo();

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<NoteViewModel>(create: (_) => _TestNotes()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => _TestSettings()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: AiPage(
            repository: aiRepo,
            studyDeckRepository: deckRepo,
            initialNoteIds: const ['note-1'],
            initialPrompt: 'Make flashcards',
          ),
        ),
      ));
      await tester.pump();

      aiRepo.answer.complete({
        'blocks': [
          {
            't': 'cards',
            'items': [
              {'q': 'Cell powerhouse?', 'a': 'Mitochondria'},
              {'q': 'Genetic blueprint?', 'a': 'DNA'},
            ],
          }
        ],
        'sources': ['note-1'],
      });
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save to study decks'));
      await tester.tap(find.text('Save to study decks'));
      await tester.pumpAndSettle();
      expect(find.text('Saved to study decks'), findsOneWidget);
      expect(backend.postCount, 1);

      await tester.tap(find.byTooltip('Saved decks'));
      await tester.pumpAndSettle();

      expect(find.text('Saved decks'), findsOneWidget);
      expect(find.text('Flashcards'), findsOneWidget);
      expect(find.text('2 cards'), findsOneWidget);

      await tester.tap(find.text('Flashcards'));
      await tester.pumpAndSettle();

      expect(find.text('Cell powerhouse?'), findsOneWidget);
      await tester.tap(find.text('Tap to reveal'));
      await tester.pumpAndSettle();
      expect(find.text('Mitochondria'), findsOneWidget);

      await tester.tap(find.byTooltip('Next card'));
      await tester.pumpAndSettle();
      expect(find.text('Genetic blueprint?'), findsOneWidget);
    });

    testWidgets(
        'renaming and deleting preserve confirmations, order, and avoid extra reloads',
        (tester) async {
      final backend = _FakeDeckBackend()
        ..seed({
          'id': 'deck-new',
          'user_id': _userA,
          'title': 'Newer deck',
          'cards': [
            {'q': 'Q1', 'a': 'A1'}
          ],
          'created_at': '2026-12-01T11:00:00Z',
          'updated_at': '2026-12-01T11:00:00Z',
        })
        ..seed({
          'id': 'deck-old',
          'user_id': _userA,
          'title': 'Older deck',
          'cards': [
            {'q': 'Q2', 'a': 'A2'},
            {'q': 'Q3', 'a': 'A3'},
          ],
          'created_at': '2026-12-01T09:00:00Z',
          'updated_at': '2026-12-01T09:00:00Z',
        });
      final client = _createClient(backend.createTransport());
      await _authenticate(client, _userA);

      final repo = StudyDeckRepository(
        client: client,
        now: () => DateTime.utc(2026, 12, 2, 12, 0, 0),
      );

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: StudyDecksPage(repository: repo),
      ));
      await tester.pumpAndSettle();

      expect(backend.getCount, 1);
      expect(
        tester.getTopLeft(find.text('Newer deck')).dy,
        lessThan(tester.getTopLeft(find.text('Older deck')).dy),
      );

      // Cancel rename does not write.
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Rename deck'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(backend.patchCount, 0);

      // Confirm rename updates title, moves to top, and avoids a full reload.
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.enterText(find.byType(TextField), ('é' * 100) + 'x');
      await tester.pump();
      expect(find.text('201/200'), findsOneWidget);
      expect(find.text('Use up to 200 characters.'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'Biology review');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      final renameGate = backend.renameGate = Completer<void>();
      await tester.tap(save);
      await tester.pumpAndSettle();

      Finder deckMenu(String title) => find.descendant(
            of: find.widgetWithText(ListTile, title),
            matching: find.byType(PopupMenuButton<String>),
          );
      bool menuEnabled(String title) =>
          tester.widget<PopupMenuButton<String>>(deckMenu(title)).enabled;

      expect(menuEnabled('Newer deck'), isTrue);
      expect(menuEnabled('Older deck'), isFalse);
      expect(backend.patchCount, 1);

      renameGate.complete();
      await tester.pumpAndSettle();
      expect(menuEnabled('Biology review'), isTrue);
      expect(backend.patchCount, 1);
      expect(backend.getCount, 1);
      expect(find.text('Biology review'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Biology review')).dy,
        lessThan(tester.getTopLeft(find.text('Newer deck')).dy),
      );

      // Cancel delete keeps deck.
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete deck?'), findsOneWidget);
      expect(find.text('This permanently deletes the deck.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(backend.deleteCount, 0);
      expect(find.text('Biology review'), findsOneWidget);

      // Confirm delete removes deck without an extra reload.
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(backend.deleteCount, 1);
      expect(backend.getCount, 1);
      expect(find.text('Biology review'), findsNothing);
      expect(find.text('Newer deck'), findsOneWidget);
    });

    testWidgets('load, save, rename, and delete failures are surfaced safely',
        (tester) async {
      final backend = _FakeDeckBackend()
        ..failList = true
        ..failSave = true
        ..failRename = true
        ..failDelete = true
        ..seed({
          'id': 'deck-1',
          'user_id': _userA,
          'title': 'Chemistry',
          'cards': [
            {'q': 'H2O', 'a': 'Water'}
          ],
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
        });
      final client = _createClient(backend.createTransport());
      await _authenticate(client, _userA);
      final deckRepo = StudyDeckRepository(client: client);

      // Save failure in AiPage.
      final aiRepo = _TestAiRepo();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<NoteViewModel>(create: (_) => _TestNotes()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => _TestSettings()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: AiPage(
            repository: aiRepo,
            studyDeckRepository: deckRepo,
            initialNoteIds: const ['note-1'],
            initialPrompt: 'Make flashcards',
          ),
        ),
      ));
      await tester.pump();
      aiRepo.answer.complete({
        'blocks': [
          {
            't': 'cards',
            'items': [
              {'q': 'H2O', 'a': 'Water'}
            ],
          }
        ],
        'sources': <String>[],
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save to study decks'));
      await tester.tap(find.text('Save to study decks'));
      await tester.pumpAndSettle();
      expect(find.text('Could not save deck. Check your connection.'),
          findsOneWidget);

      // Load failure and retry in StudyDecksPage.
      await tester.tap(find.byTooltip('Saved decks'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not load decks. Check your connection and try again.'),
        findsOneWidget,
      );

      backend.failList = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Chemistry'), findsOneWidget);

      // Rename failure preserves list and shows toast.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Organic Chemistry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Could not rename deck.'), findsOneWidget);
      expect(find.text('Chemistry'), findsOneWidget);

      // Delete failure preserves list and shows toast.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Could not delete deck.'), findsOneWidget);
      expect(find.text('Chemistry'), findsOneWidget);
    });

    testWidgets(
        'switching accounts closes private decks and loads the new list',
        (tester) async {
      final backend = _FakeDeckBackend()
        ..seed({
          'id': 'deck-a',
          'user_id': _userA,
          'title': 'Alice deck',
          'cards': [
            {'q': 'Alice Q', 'a': 'Alice A'}
          ],
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
        })
        ..seed({
          'id': 'deck-b',
          'user_id': _userB,
          'title': 'Bob deck',
          'cards': [
            {'q': 'Bob Q', 'a': 'Bob A'}
          ],
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
        });
      final client = _createClient(backend.createTransport());
      await _authenticate(client, _userA);

      final auth = _TestAuth(
        UserModel(
          uid: _userA,
          name: 'Alice',
          email: 'alice@example.com',
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final repo = StudyDeckRepository(client: client);

      await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>.value(
        value: auth,
        child: MaterialApp(
          theme: AppTheme.light,
          home: StudyDecksPage(repository: repo),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Alice deck'), findsOneWidget);
      expect(find.text('Bob deck'), findsNothing);

      await tester.tap(find.text('Alice deck'));
      await tester.pumpAndSettle();
      expect(find.text('Alice Q'), findsOneWidget);
      await tester.tap(find.text('Tap to reveal'));
      await tester.pumpAndSettle();
      expect(find.text('Alice A'), findsOneWidget);

      // Switch to Bob.
      await _authenticate(client, _userB);
      auth.switchUser(
        UserModel(
          uid: _userB,
          name: 'Bob',
          email: 'bob@example.com',
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Alice deck'), findsNothing);
      expect(find.text('Alice A', skipOffstage: false), findsNothing);
      expect(find.text('Bob deck'), findsOneWidget);

      await tester.tap(find.text('Bob deck'));
      await tester.pumpAndSettle();
      expect(find.text('Bob Q'), findsOneWidget);

      // Sign out clears Bob's deck.
      await client.auth.signOut(scope: SignOutScope.local);
      auth.switchUser(null);
      await tester.pumpAndSettle();

      expect(find.text('Bob deck'), findsNothing);
      expect(find.text('Bob Q', skipOffstage: false), findsNothing);
      expect(
        find.text('Could not load decks. Check your connection and try again.'),
        findsOneWidget,
      );
    });
  });
}
