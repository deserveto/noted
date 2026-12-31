// The real editor, room repository and draft store against an in-memory room.
// "Killed" means the page is gone and only stored drafts remain.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations, QuillController, QuillEditor;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/room_draft_store.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/document_codec.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';

const uid = '11111111-1111-4111-8111-111111111111';

String doc(String plain) => jsonEncode({
      'notedDocument': 1,
      'ops': [
        {'insert': plain}
      ]
    });
String text(Object? content) =>
    DocumentCodec.decode(content as String).toPlainText().trim();

class _Room {
  final notes = <String, Map<String, dynamic>>{};
  final archived = <String>{};
  final receipts = <String>{};
  bool offline = false, loseNextAck = false, loseNextRequest = false;
  bool closed = false;

  Map<String, dynamic> put(String id, String title, String content,
          {int revision = 0, List<dynamic> attachments = const []}) =>
      notes[id] = {
        'note_id': id,
        'created_by': uid,
        'title': title,
        'content': content,
        'category': 'General',
        'color': 'blue',
        'attachments': attachments,
        'revision': revision,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
      };

  void editElsewhere(String id, {String? title, String? content}) => put(
      id, title ?? notes[id]!['title'] as String,
      content ?? notes[id]!['content'] as String,
      revision: (notes[id]!['revision'] as int) + 1,
      attachments: notes[id]!['attachments'] as List);

  late final client = SupabaseClient('https://example.invalid', 'fake',
      httpClient: MockClient((r) async {
    http.Response ok(Object? body, [int status = 200]) =>
        http.Response(jsonEncode(body), status,
            request: r, headers: {'content-type': 'application/json'});
    if (offline) throw http.ClientException('offline');
    final p = jsonDecode(r.body) as Map<String, dynamic>;
    final id = p['p_note_id'] as String;
    final draft = p['p_draft'] as Map<String, dynamic>;
    final operation = p['p_operation_id'] as String;
    if (loseNextRequest) {
      loseNextRequest = false;
      throw http.ClientException('Connection reset');
    }
    if (closed || archived.contains(id)) {
      return ok({'code': '42501', 'message': 'unavailable'}, 403);
    }
    if (receipts.contains(operation)) return ok({'note': notes[id]});
    if ((draft['title'] as String).length > 200) {
      return ok({'code': '22023', 'message': 'too long'}, 400);
    }
    final current = notes[id];
    if (current != null && p['p_expected_revision'] != current['revision']) {
      return ok({'remote': current});
    }
    put(id, draft['title'] as String, draft['content'] as String,
        revision: current == null ? 0 : (current['revision'] as int) + 1,
        attachments: draft['attachments'] as List);
    receipts.add(operation);
    if (loseNextAck) {
      loseNextAck = false;
      throw http.ClientException('Connection reset');
    }
    return ok({'note': notes[id]});
  }));

  Future<void> signIn() => client.auth.setInitialSession(jsonEncode({
        'access_token': 't',
        'refresh_token': 'r',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': uid,
          'app_metadata': {},
          'user_metadata': {},
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z'
        },
      }));
}

class _Repo extends RoomNoteRepository {
  _Repo({super.client}) : super('room');
  final updates = StreamController<NoteModel?>.broadcast();
  @override
  bool get canEdit => true;
  @override
  Stream<NoteModel?> watchNote(String noteId) => updates.stream;
}

class _AuthRepo extends Fake implements AuthRepository {}

class _Auth extends AuthViewModel {
  _Auth() : super(_AuthRepo());
  @override
  UserModel get user => UserModel(
      uid: uid, name: 'A', email: 'a@example.test', createdAt: DateTime(2026));
}

class _Settings extends SettingsViewModel {
  _Settings() : super(SettingsRepository());
  @override
  SettingsModel get settings => const SettingsModel(reduceMotion: true);
}

void main() {
  late _Room room;
  late _Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    room = _Room();
    addTearDown(room.client.dispose);
    await room.signIn();
  });

  NoteModel noteOf(String id) {
    final row = room.notes[id]!;
    return NoteModel.empty(uid).copyWith(
        noteId: id,
        title: row['title'] as String,
        content: row['content'] as String,
        category: 'General',
        color: 'blue',
        attachments: [
          for (final item in row['attachments'] as List)
            Map<String, dynamic>.from(item as Map)
        ],
        createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
        revision: row['revision'] as int);
  }

  Future<QuillController> open(WidgetTester tester, NoteModel note) async {
    repo = _Repo(client: room.client);
    await tester.pumpWidget(MultiProvider(
        key: UniqueKey(),
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => _Auth()),
          ChangeNotifierProvider<SettingsViewModel>(create: (_) => _Settings()),
        ],
        child: MaterialApp(
            theme: AppTheme.light,
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: AddEditNotePage(
                note: note, roomNotes: repo, roomLabel: 'Studio / Design'))));
    // Long enough for a title focus and a stray draft write to do damage.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return tester.widget<QuillEditor>(find.byType(QuillEditor)).controller;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> type(
      WidgetTester tester, QuillController rich, String words) async {
    rich.replaceText(rich.document.length - 1, 0, words, null);
    await settle(tester);
  }

  Future<void> kill(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  String shown(QuillController rich) => rich.document.toPlainText().trim();
  // Each visit to "New room note" starts from a different creation time.
  var visits = 0;
  NoteModel blank() => NoteModel.empty(uid).copyWith(
      category: 'General', createdAt: DateTime(2026, 1, ++visits));

  test('a stored save keeps the creation date the server compares', () {
    for (final date in [
      DateTime.utc(2026, 1, 1, 8, 30, 15, 123, 456),
      DateTime.utc(2026, 1, 1, 8, 30, 15, 123, 456).toLocal(),
    ]) {
      final save = RoomNoteSave(
          noteId: 'n1',
          operationId: 'operation',
          local: blank().copyWith(createdAt: date));
      final stored =
          RoomNoteSave.fromJson(jsonDecode(jsonEncode(save.toJson())))!;
      expect(stored.local.createdAt, date);
    }
  });

  testWidgets('a new note draft is offered again and saved once',
      (tester) async {
    room.loseNextAck = true;
    var rich = await open(tester, blank());
    rich.replaceText(0, 0, 'one', null);
    await tester.pump(const Duration(milliseconds: 700));
    room.offline = true;
    await type(tester, rich, ' two');
    await kill(tester);
    expect(room.notes, hasLength(1));

    room.offline = false;
    rich = await open(tester, blank());
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(shown(rich), 'one two');
    expect(room.notes, hasLength(1));
    expect(text(room.notes.values.single['content']), 'one two');
    expect(
        await const RoomDraftStore()
            .loadDraft(uid: uid, roomId: 'room', noteId: ''),
        isNull);
    await kill(tester);
  });

  testWidgets('restoring a new note keeps the attachment it was saved with',
      (tester) async {
    const attachment = {
      'type': 'audio',
      'path': 'room/x/a.m4a',
      'url': 'noted-media://room-media/room/x/a.m4a',
    };
    room.loseNextAck = true;
    var rich = await open(tester, blank().copyWith(attachments: [attachment]));
    rich.replaceText(0, 0, 'one', null);
    await tester.pump(const Duration(milliseconds: 700));
    room.offline = true;
    await type(tester, rich, ' two');
    await kill(tester);
    room.offline = false;
    rich = await open(tester, blank());
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(room.notes.values.single['attachments'], [attachment]);
    expect(text(room.notes.values.single['content']), 'one two');
    await kill(tester);
  });

  testWidgets('restored text stays on screen while offline, then saves',
      (tester) async {
    room.put('n1', 'Plan', doc('Base\n'));
    room.loseNextAck = true;
    var rich = await open(tester, noteOf('n1'));
    await type(tester, rich, ' first');
    room.offline = true;
    await type(tester, rich, ' second');
    await kill(tester);
    rich = await open(tester, noteOf('n1'));
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(shown(rich), 'Base first second');
    room.offline = false;
    await type(tester, rich, ' third');
    await settle(tester);
    expect(text(room.notes['n1']!['content']), 'Base first second third');
    await kill(tester);
  });

  testWidgets('a restored conflict survives the next refresh', (tester) async {
    room.put('n1', 'Plan', doc('Base\n'));
    room.loseNextAck = true;
    var rich = await open(tester, noteOf('n1'));
    await type(tester, rich, ' first');
    room.offline = true;
    await tester.enterText(find.byType(TextField).first, 'My plan');
    await type(tester, rich, ' second');
    await kill(tester);
    room.editElsewhere('n1', title: 'Their plan');
    room.offline = false;

    rich = await open(tester, noteOf('n1'));
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(find.text('Review'), findsOneWidget);
    repo.updates.add(noteOf('n1'));
    await settle(tester);
    expect(shown(rich), 'Base first second');
    expect(find.text('My plan'), findsOneWidget);
    expect(room.notes['n1']!['title'], 'Their plan');
    await kill(tester);
  });

  testWidgets('text settled before a refused save is not repeated on restore',
      (tester) async {
    room.put('n1', 'Plan', doc('Base\n'));
    room.loseNextAck = true;
    var rich = await open(tester, noteOf('n1'));
    await type(tester, rich, ' first');
    await tester.enterText(find.byType(TextField).first, 'x' * 201);
    await type(tester, rich, ' second');
    await kill(tester);
    rich = await open(tester, noteOf('n1'));
    await tester.tap(find.text('Restore'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'Short');
    await settle(tester);
    expect(shown(rich), 'Base first second');
    expect(text(room.notes['n1']!['content']), 'Base first second');
    await kill(tester);
  });

  testWidgets('a new note archived before restore becomes a new note',
      (tester) async {
    room.loseNextAck = true;
    var rich = await open(tester, blank());
    rich.replaceText(0, 0, 'one', null);
    await tester.pump(const Duration(milliseconds: 700));
    room.offline = true;
    await type(tester, rich, ' two');
    await kill(tester);
    final first = room.notes.keys.single;
    room
      ..offline = false
      ..archived.add(first);
    rich = await open(tester, blank());
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(shown(rich), 'one two');
    expect(room.notes, hasLength(2));
    expect(
        text(room.notes.entries
            .firstWhere((entry) => entry.key != first)
            .value['content']),
        'one two');
    await kill(tester);
  });

  testWidgets('Keep mine resolves a conflict on a new note', (tester) async {
    room.loseNextAck = true;
    final rich = await open(tester, blank());
    rich.replaceText(0, 0, 'one', null);
    await tester.pump(const Duration(milliseconds: 700));
    room.editElsewhere(room.notes.keys.single, title: 'Theirs');
    await tester.enterText(find.byType(TextField).first, 'Mine');
    await type(tester, rich, ' two');
    await tester.tap(find.text('Review'));
    await settle(tester);
    await tester.tap(find.text('Keep mine'));
    await settle(tester);
    expect(find.text('Review'), findsNothing);
    expect(room.notes, hasLength(1));
    expect(room.notes.values.single['title'], 'Mine');
    expect(text(room.notes.values.single['content']), 'one two');
    await kill(tester);
  });

  testWidgets('restoring keeps an attachment a teammate added', (tester) async {
    room.put('n1', 'Plan', doc('Base\n'));
    var rich = await open(tester, noteOf('n1'));
    room.offline = true;
    await tester.enterText(find.byType(TextField).first, 'x' * 201);
    await type(tester, rich, ' first');
    await kill(tester);
    room.offline = false;
    const added = {'type': 'audio', 'path': 'theirs.m4a'};
    room.put('n1', 'Plan', doc('Base\n'), revision: 1, attachments: [added]);
    rich = await open(tester, noteOf('n1'));
    await tester.tap(find.text('Restore'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'Short');
    await settle(tester);
    expect(room.notes['n1']!['attachments'], [added]);
    expect(text(room.notes['n1']!['content']), 'Base first');
    await kill(tester);
  });

  test('an accepted save is forgotten once another version is chosen',
      () async {
    room.put('n1', 'Plan', doc('Base\n'));
    final repo = _Repo(client: room.client);
    final base = noteOf('n1');
    room.loseNextAck = true;
    final first = base.copyWith(content: doc('Base first\n'));
    await expectLater(repo.saveCollaborative(first, base), throwsA(anything));
    await expectLater(
        repo.saveCollaborative(first.copyWith(title: 'x' * 201), base),
        throwsA(isA<PostgrestException>()));
    expect(repo.unansweredSave('n1', editorBase: base), isNotNull);
    room.editElsewhere('n1', title: 'Theirs');
    expect(repo.unansweredSave('n1', editorBase: noteOf('n1')), isNull);
  });

  test('a refused second save still builds on the accepted first one',
      () async {
    room.put('n1', 'Plan', doc('Base\n'));
    final repo = _Repo(client: room.client);
    final base = noteOf('n1');
    room.loseNextAck = true;
    await expectLater(
        repo.saveCollaborative(
            base.copyWith(content: doc('Base first\n')), base),
        throwsA(anything));
    final second = base.copyWith(
        title: 'x' * 201, content: doc('Base first second\n'));
    await expectLater(repo.saveCollaborative(second, base),
        throwsA(isA<PostgrestException>()));
    room.loseNextRequest = true;
    await expectLater(repo.saveCollaborative(second, base),
        throwsA(isA<http.ClientException>()));
    final restarted = _Repo(client: room.client)
      ..resume(
          RoomNoteSave.fromJson(jsonDecode(jsonEncode(
              repo.unansweredSave('n1', editorBase: base)!.toJson())))!,
          editorBase: base);
    await restarted.saveCollaborative(
        base.copyWith(content: doc('Base first second third\n')), base);
    expect(text(room.notes['n1']!['content']), 'Base first second third');
  });

  test('a pause in room access does not split a new note', () async {
    final repo = _Repo(client: room.client);
    final note = blank().copyWith(content: doc('one\n'));
    room.loseNextAck = true;
    await expectLater(repo.createNote(note), throwsA(anything));
    room.closed = true;
    final more = note.copyWith(content: doc('one two\n'));
    await expectLater(
        repo.createNote(more), throwsA(isA<PostgrestException>()));
    room.closed = false;
    await repo.createNote(more);
    expect(room.notes, hasLength(1));
    expect(text(room.notes.values.single['content']), 'one two');
  });

  testWidgets('typing while a new note is created leaves no stale draft',
      (tester) async {
    final rich = await open(tester, blank());
    rich.replaceText(0, 0, 'one', null);
    await tester.pump(const Duration(milliseconds: 650));
    await type(tester, rich, ' two');
    await settle(tester);
    expect(text(room.notes.values.single['content']), 'one two');
    expect(
        await const RoomDraftStore()
            .loadDraft(uid: uid, roomId: 'room', noteId: ''),
        isNull);
    await kill(tester);
  });
}
