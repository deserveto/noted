// Real repositories, offline store and merge code against an in-memory
// database; only HTTP and realtime are faked.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' show FlutterQuillLocalizations;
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
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/document_codec.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:noted/widgets/pending_changes_sheet.dart';

const uid = '11111111-1111-4111-8111-111111111111';
const store = OfflineNoteStore();

class Server {
  Server(this.row);
  NoteModel row;
  bool offline = false, loseNextAck = false, retrySafe = true;
  bool loseNextCopyAck = false;
  bool refuse = false, gatewayAfterApply = false;
  String refuseCode = '42501';
  final receipts = <String>{};
  Completer<void>? holdAck, holdRequest;
  Completer<void> reached = Completer<void>();
  final other = <Map<String, dynamic>>[];
  final categories = <String>[];

  void editByB(String content, {String? title}) => row =
      row.copyWith(content: content, title: title, revision: row.revision + 1);

  late final client = SupabaseClient('https://example.invalid', 'fake',
      httpClient: MockClient((r) async {
    http.Response ok(Object? body) => http.Response(jsonEncode(body), 200,
        request: r, headers: {'content-type': 'application/json'});
    if (offline) throw http.ClientException('offline');
    if (r.url.path.endsWith('/rpc/commit_note_revision')) {
      if (holdRequest != null) {
        if (!reached.isCompleted) reached.complete();
        await holdRequest!.future;
        if (offline) throw http.ClientException('offline');
      }
      final p = jsonDecode(r.body) as Map<String, dynamic>;
      final operationId = p['p_operation_id'] as String?;
      if (refuse) {
        return http.Response(
            jsonEncode({'code': refuseCode, 'message': 'denied'}), 403,
            request: r, headers: {'content-type': 'application/json'});
      }
      if (operationId != null && !retrySafe) {
        return http.Response(
            jsonEncode({'code': 'PGRST202', 'message': 'no such function'}),
            404,
            request: r,
            headers: {'content-type': 'application/json'});
      }
      if (operationId != null && receipts.contains(operationId)) {
        return ok({'committed': true, 'note': row.toMap()});
      }
      if (p['p_expected_revision'] != row.revision) {
        return ok({'committed': false, 'remote': row.toMap()});
      }
      categories.add(p['p_category'] as String);
      row = row.copyWith(
          title: p['p_title'] as String,
          content: p['p_content'] as String,
          revision: row.revision + 1);
      if (operationId != null) receipts.add(operationId);
      final body = {'committed': true, 'note': row.toMap()};
      if (loseNextAck) {
        loseNextAck = false;
        throw http.ClientException('Connection closed before full header');
      }
      if (gatewayAfterApply) {
        gatewayAfterApply = false;
        return http.Response('<html>timeout</html>', 524, request: r);
      }
      if (holdAck != null) {
        if (!reached.isCompleted) reached.complete();
        await holdAck!.future;
      }
      return ok(body);
    }
    if (r.url.path.endsWith('/notes') && r.method == 'GET') {
      return ok([row.toMap()]);
    }
    if (r.url.path.endsWith('/notes') && r.method == 'POST') {
      final b = jsonDecode(r.body);
      final copy = Map<String, dynamic>.from(b is List ? b.first : b);
      if (!other.any((stored) => stored['note_id'] == copy['note_id'])) {
        other.add(copy);
      }
      if (loseNextCopyAck) {
        loseNextCopyAck = false;
        throw http.ClientException('Connection reset');
      }
      return ok([]);
    }
    return ok([]);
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

class StreamRepo extends NoteRepository {
  StreamRepo({super.client});
  final updates = StreamController<NoteModel?>.broadcast();
  @override
  Stream<NoteModel?> watchNote(String noteId) => updates.stream;
}

class StreamRoom extends RoomNoteRepository {
  StreamRoom({super.client}) : super('room');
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
  SettingsModel get settings =>
      const SettingsModel(reduceMotion: true, presence: false);
}

String doc(String plain) => jsonEncode({
      'notedDocument': 1,
      'ops': [
        {'insert': plain}
      ]
    });
String text(String content) =>
    DocumentCodec.decode(content).toPlainText();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final start = NoteModel.empty(uid)
      .copyWith(noteId: 'n1', title: 'T', content: doc('Base\n'), revision: 1);

  Future<(Server, NoteRepository)> open() async {
    final s = Server(start);
    addTearDown(s.client.dispose);
    await s.signIn();
    return (s, NoteRepository(client: s.client));
  }

  test('an offline edit and a remote edit are each kept once', () async {
    final (s, repo) = await open();
    s.offline = true;
    await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    s.editByB(doc('Base\nB line\n'));
    s.offline = false;
    await repo.flushOfflineOutbox(uid);
    expect(text(s.row.content), 'Base\nB line\nA line\n');
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('an open note shows the merged text once its upload finishes', () async {
    final (s, repo) = await open();
    s.offline = true;
    await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    s.offline = false;
    final shown = <String>[];
    final watching =
        repo.watchNote('n1').listen((note) => shown.add(text(note!.content)));
    addTearDown(watching.cancel);
    await pumpEventQueue();
    s.editByB(doc('Base\nB line\n'));
    await repo.flushOfflineOutbox(uid);
    await pumpEventQueue();
    expect(shown.last, 'Base\nB line\nA line\n');
  });

  test('a replay whose response is lost is not applied twice', () async {
    final (s, repo) = await open();
    s.offline = true;
    await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    s.editByB(doc('Base\nB line\n'));
    s.offline = false;
    s.loseNextAck = true;
    await repo.flushOfflineOutbox(uid);
    expect(await store.loadOutbox(uid), hasLength(1));
    await repo.flushOfflineOutbox(uid);
    expect(text(s.row.content), 'Base\nB line\nA line\n');
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('an online save whose response is lost does not repeat later', () async {
    final (s, repo) = await open();
    s.loseNextAck = true;
    final queued = await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    expect(queued.isUnconfirmed, isTrue);
    s.editByB(doc('Base\nA line\nB line\n'));
    await repo.saveCollaborative(
        queued.copyWith(content: doc('Base\nA line\nmore\n')), queued);
    await repo.flushOfflineOutbox(uid);
    expect('A line'.allMatches(text(s.row.content)), hasLength(1));
    expect(text(s.row.content), allOf(contains('B line'), contains('more')));
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('typing through several replays keeps every line once', () async {
    final (s, repo) = await open();
    var typed = 'Base\n';
    var mine = start;
    Future<void> type(String line) async {
      typed += '$line\n';
      mine =
          await repo.saveCollaborative(mine.copyWith(content: doc(typed)), mine);
    }

    for (var round = 1; round <= 3; round++) {
      s.offline = true;
      await type('offline $round');
      s.offline = false;
      s.reached = Completer<void>();
      final hold = s.holdAck = Completer<void>();
      final flush = repo.flushOfflineOutbox(uid);
      await s.reached.future;
      await type('during replay $round');
      await type('still typing $round');
      s.holdAck = null;
      hold.complete();
      await flush;
      expect(text(s.row.content), typed);
      expect(await store.loadOutbox(uid), isEmpty);
    }
  }, timeout: const Timeout(Duration(seconds: 5)));

  test('typing after a conflict copy keeps the other person\'s note', () async {
    final (s, repo) = await open();
    s.offline = true;
    await repo.saveCollaborative(
        start.copyWith(title: 'A title', content: doc('Base\nA line\n')), start);
    s.editByB(doc('Base\nB line\n'), title: 'B title');
    s.offline = false;
    final shown = (await repo.watchNote('n1').first)!;
    await repo.flushOfflineOutbox(uid);
    expect(s.other.single['title'], 'A title (Offline conflict copy)');
    await repo.saveCollaborative(
        shown.copyWith(content: doc('Base\nA line\nx\n')), shown);
    await repo.flushOfflineOutbox(uid);
    expect(s.row.title, 'B title');
    expect(text(s.row.content), contains('B line'));
    expect(text(s.row.content), contains('x'));
  });

  test('a conflict copy holds everything typed during the replay', () async {
    final (s, repo) = await open();
    s.offline = true;
    final mine = await repo.saveCollaborative(
        start.copyWith(title: 'A title', content: doc('Base\nA line\n')), start);
    s.editByB(doc('Base\nB line\n'), title: 'B title');
    s.offline = false;
    final hold = s.holdRequest = Completer<void>();
    final flush = repo.flushOfflineOutbox(uid);
    await s.reached.future;
    await repo.saveCollaborative(
        mine.copyWith(content: doc('Base\nA line\nmore\n')), mine);
    s.holdRequest = null;
    hold.complete();
    await flush;
    expect(text(s.other.single['content'] as String), 'Base\nA line\nmore\n');
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('a new note keeps text typed while its first upload is unanswered',
      () async {
    final created = <Map<String, dynamic>>[];
    var loseAck = true;
    final s = Server(start);
    final client = SupabaseClient('https://example.invalid', 'fake',
        httpClient: MockClient((r) async {
      http.Response ok(Object? body, [int status = 200]) =>
          http.Response(jsonEncode(body), status,
              request: r, headers: {'content-type': 'application/json'});
      final body = jsonDecode(r.body);
      if (r.url.path.endsWith('/notes')) {
        if (created.isNotEmpty) {
          return ok({'code': '23505', 'message': 'duplicate'}, 409);
        }
        created.add(Map<String, dynamic>.from(body as Map));
        s.row = start.copyWith(
            noteId: body['note_id'] as String,
            content: body['content'] as String,
            revision: 0);
        if (loseAck) {
          loseAck = false;
          throw http.ClientException('Connection reset');
        }
        return ok(null, 201);
      }
      if (body['p_expected_revision'] != s.row.revision) {
        return ok({'committed': false, 'remote': s.row.toMap()});
      }
      s.row = s.row.copyWith(
          content: body['p_content'] as String, revision: s.row.revision + 1);
      return ok({'committed': true, 'note': s.row.toMap()});
    }));
    addTearDown(client.dispose);
    addTearDown(s.client.dispose);
    await s.signIn();
    await client.auth.setInitialSession(
        jsonEncode(s.client.auth.currentSession!.toJson()));
    final repo = NoteRepository(client: client);
    final draft = NoteModel.empty(uid).copyWith(content: doc('one\n'));
    final id = await repo.createNote(draft);
    final saved = draft.copyWith(noteId: id);
    await repo.saveCollaborative(
        saved.copyWith(content: doc('one\ntwo\n')), saved);
    await repo.flushOfflineOutbox(uid);
    expect(text(s.row.content), 'one\ntwo\n');
    expect(await store.loadOutbox(uid), isEmpty);
  });

  for (final code in ['42501', 'PGRST002']) {
    test('text typed before a refused resend ($code) survives Retry', () async {
      final (s, repo) = await open();
      s.loseNextAck = true;
      final first = await repo.saveCollaborative(
          start.copyWith(content: doc('Base\nA line\n')), start);
      final second = await repo.saveCollaborative(
          first.copyWith(content: doc('Base\nA line\nB line\n')), first);
      s
        ..refuse = true
        ..refuseCode = code;
      await repo
          .flushOfflineOutbox(uid)
          .catchError((Object _) {}, test: (e) => e is OfflineSyncException);
      await repo.saveCollaborative(
          second.copyWith(content: doc('Base\nA line\nB line\nC line\n')),
          second);
      await repo
          .flushOfflineOutbox(uid)
          .catchError((Object _) {}, test: (e) => e is OfflineSyncException);
      s.refuse = false;
      await repo.retryRejectedOutbox(uid);
      expect(text(s.row.content), 'Base\nA line\nB line\nC line\n');
      expect(await store.loadOutbox(uid), isEmpty);
    });
  }

  test('one note the server cannot take does not hold up the others', () async {
    final client = SupabaseClient('https://example.invalid', 'fake',
        httpClient: MockClient((r) async {
      final p = jsonDecode(r.body) as Map<String, dynamic>;
      if (p['p_note_id'] == 'bad') {
        return http.Response('<html></html>', 500, request: r);
      }
      return http.Response(
          jsonEncode({
            'committed': true,
            'note': start.copyWith(noteId: p['p_note_id'] as String).toMap()
          }),
          200,
          request: r,
          headers: {'content-type': 'application/json'});
    }));
    addTearDown(client.dispose);
    final s = Server(start);
    addTearDown(s.client.dispose);
    await s.signIn();
    await client.auth.setInitialSession(
        jsonEncode(s.client.auth.currentSession!.toJson()));
    for (final id in ['bad', 'good']) {
      final base = start.copyWith(noteId: id);
      await store.enqueue(
          uid,
          PendingNoteOperation(
              opId: 'op-$id',
              kind: PendingNoteOpKind.saveCollaborative,
              noteId: id,
              queuedAt: DateTime(2026),
              base: base,
              local: base.copyWith(content: doc('Base\nmore\n'))));
    }
    await NoteRepository(client: client).flushOfflineOutbox(uid);
    final left = await store.loadOutbox(uid);
    expect(left.map((op) => op.noteId), ['bad']);
    expect(left.single.rejected, isFalse);
  });

  test('a write refused for its content reopens with later typing', () async {
    final (s, repo) = await open();
    s
      ..refuse = true
      ..refuseCode = '22023';
    await store.enqueue(
        uid,
        PendingNoteOperation(
            opId: 'first-attempt',
            kind: PendingNoteOpKind.saveCollaborative,
            noteId: 'n1',
            queuedAt: DateTime(2026),
            base: start,
            local: start.copyWith(content: doc('Base\nA line\n'))));
    await expectLater(
        repo.flushOfflineOutbox(uid), throwsA(isA<OfflineSyncException>()));
    final parked = (await store.loadOutbox(uid)).single;
    s.refuse = false;
    await repo.saveCollaborative(
        parked.local!.copyWith(content: doc('Base\nA line\nB line\n')),
        parked.local!);
    await repo.flushOfflineOutbox(uid);
    expect(text(s.row.content), 'Base\nA line\nB line\n');
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('text typed after an unanswered conflict copy reaches a copy', () async {
    final (s, repo) = await open();
    s.offline = true;
    final mine = await repo.saveCollaborative(
        start.copyWith(title: 'A title', content: doc('Base\nA line\n')), start);
    s.editByB(doc('Base\nB line\n'), title: 'B title');
    s
      ..offline = false
      ..loseNextCopyAck = true;
    await repo.flushOfflineOutbox(uid);
    final hold = s.holdRequest = Completer<void>();
    s.reached = Completer<void>();
    final flush = repo.flushOfflineOutbox(uid);
    await s.reached.future;
    await repo.saveCollaborative(
        mine.copyWith(content: doc('Base\nA line\nmore\n')), mine);
    s.holdRequest = null;
    hold.complete();
    await flush;
    expect(s.other.map((copy) => text(copy['content'] as String)),
        contains('Base\nA line\nmore\n'));
    expect(await store.loadOutbox(uid), isEmpty);
  });

  test('a gateway timeout after the save was applied does not repeat it',
      () async {
    final (s, repo) = await open();
    s.gatewayAfterApply = true;
    final queued = await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    expect(queued.isUnconfirmed, isTrue);
    s.editByB(doc('Base\nA line\nB line\n'));
    await repo.saveCollaborative(
        queued.copyWith(content: doc('Base\nA line\nmore\n')), queued);
    await repo.flushOfflineOutbox(uid);
    expect('A line'.allMatches(text(s.row.content)), hasLength(1));
    expect(text(s.row.content), allOf(contains('B line'), contains('more')));
  });

  test('an edit stays with the account that made it', () async {
    final (s, repo) = await open();
    final hold = s.holdRequest = Completer<void>();
    final saving = repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    await s.reached.future;
    const other = '22222222-2222-4222-8222-222222222222';
    final session = s.client.auth.currentSession!.toJson();
    await s.client.auth.setInitialSession(jsonEncode({
      ...session,
      'user': {...session['user'] as Map, 'id': other}
    }));
    s.offline = true;
    hold.complete();
    await saving;
    expect(await store.loadOutbox(other), isEmpty);
    expect(await store.loadOutbox(uid), hasLength(1));
  });

  test('a quick category change survives an edit made elsewhere', () async {
    final (s, repo) = await open();
    s.editByB(doc('Base\nB line\n'));
    await repo.updateNote(start.copyWith(category: 'Work'), base: start);
    expect(s.categories.last, 'Work');
    expect(text(s.row.content), 'Base\nB line\n');
  });

  test('saving still works before the retry-safe migration is deployed',
      () async {
    final (s, repo) = await open();
    s.retrySafe = false;
    final saved = await repo.saveCollaborative(
        start.copyWith(content: doc('Base\nA line\n')), start);
    expect(saved.isUnconfirmed, isFalse);
    expect(text(s.row.content), 'Base\nA line\n');
  });

  Future<dynamic> pumpEditor(
      WidgetTester tester, Server s, StreamRepo repo) async {
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => _Auth()),
          ChangeNotifierProvider<NoteViewModel>(
              create: (_) => NoteViewModel(repo)),
          ChangeNotifierProvider<SettingsViewModel>(create: (_) => _Settings()),
        ],
        child: MaterialApp(
            theme: AppTheme.light,
            localizationsDelegates: const [FlutterQuillLocalizations.delegate],
            home: AddEditNotePage(note: start, repository: repo))));
    await tester.pump();
    return (tester
            .widgetList(find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == 'QuillEditor'))
            .first as dynamic)
        .controller;
  }

  Future<void> closeEditor(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  }

  testWidgets('a remote row arriving during a failed save keeps local text',
      (tester) async {
    final s = Server(start);
    await tester.runAsync(s.signIn);
    final repo = StreamRepo(client: s.client);
    final rich = await pumpEditor(tester, s, repo);
    s.holdRequest = Completer<void>();
    s.editByB(doc('Base\nB line\n'));
    rich.replaceText((rich.document.length as int) - 1, 0, 'A line', null);
    await tester.pump(const Duration(milliseconds: 700));
    expect(s.reached.isCompleted, isTrue);
    repo.updates.add(s.row);
    await tester.pump();
    s.offline = true;
    s.holdRequest!.complete();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 1));
    expect(rich.document.toPlainText(), contains('A line'));
    final queued = await store.loadOutbox(uid);
    expect(text(queued.last.local!.content), contains('A line'));
    s.offline = false;
    s.holdRequest = null;
    await tester.runAsync(() => repo.flushOfflineOutbox(uid));
    expect(text(s.row.content), allOf(contains('A line'), contains('B line')));
    await closeEditor(tester);
  });

  testWidgets('a refused save accepted on retry is not repeated',
      (tester) async {
    final s = Server(start)..refuse = true;
    await tester.runAsync(s.signIn);
    final repo = StreamRepo(client: s.client);
    final rich = await pumpEditor(tester, s, repo);
    rich.replaceText((rich.document.length as int) - 1, 0, ' first', null);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 100));
    expect((await store.loadOutbox(uid)).single.rejected, isTrue);
    // Someone retries from the pending list just as typing resumes.
    s.refuse = false;
    rich.replaceText((rich.document.length as int) - 1, 0, ' second', null);
    await tester.runAsync(() => repo.retryRejectedOutbox(uid));
    repo.updates.add(s.row);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(text(s.row.content).trim(), 'Base first second');
    await closeEditor(tester);
  });

  testWidgets('a second refusal keeps the text accepted in between once',
      (tester) async {
    final s = Server(start)..refuse = true;
    await tester.runAsync(s.signIn);
    final repo = StreamRepo(client: s.client);
    final rich = await pumpEditor(tester, s, repo);
    Future<void> type(String words) async {
      rich.replaceText((rich.document.length as int) - 1, 0, words, null);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 100));
    }

    await type(' first');
    s.refuse = false;
    await tester.runAsync(() => repo.retryRejectedOutbox(uid));
    s.refuse = true;
    await type(' second');
    s.refuse = false;
    await tester.runAsync(() => repo.retryRejectedOutbox(uid));
    expect(text(s.row.content).trim(), 'Base first second');
    await closeEditor(tester);
  });

  testWidgets('discarding pending changes brings the original text back',
      (tester) async {
    final s = Server(start)..offline = true;
    await tester.runAsync(s.signIn);
    final repo = StreamRepo(client: s.client);
    final rich = await pumpEditor(tester, s, repo);
    rich.replaceText((rich.document.length as int) - 1, 0, 'A line', null);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 100));
    expect(await store.loadOutbox(uid), hasLength(1));
    await tester.tap(find.textContaining('Waiting to sync').first);
    await tester.pumpAndSettle();
    expect(find.byType(PendingChangesSheet), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard').last);
    await tester.pumpAndSettle();
    expect(await store.loadOutbox(uid), isEmpty);
    expect(rich.document.toPlainText(), isNot(contains('A line')));
    await closeEditor(tester);
  });

  group('room notes', () {
    late NoteModel row;
    late Set<String> receipts;
    late bool loseNextAck, retrySafe, refuse;
    late SupabaseClient client;

    Map<String, dynamic> roomRow() => {
          'note_id': 'n1',
          'created_by': uid,
          'title': row.title,
          'content': row.content,
          'category': 'General',
          'color': 'blue',
          'attachments': <dynamic>[],
          'revision': row.revision,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        };

    setUp(() async {
      row = start.copyWith(category: 'General', color: 'blue');
      receipts = {};
      refuse = false;
      loseNextAck = false;
      retrySafe = true;
      client = SupabaseClient('https://example.invalid', 'fake',
          httpClient: MockClient((r) async {
        http.Response ok(Object? body, [int status = 200]) =>
            http.Response(jsonEncode(body), status,
                request: r, headers: {'content-type': 'application/json'});
        final p = jsonDecode(r.body) as Map<String, dynamic>;
        final once = r.url.path.endsWith('_once');
        if (once && !retrySafe) return ok({'code': 'PGRST202'}, 404);
        if (refuse) return ok({'code': '42501', 'message': 'denied'}, 403);
        final operation = p['p_operation_id'] as String?;
        if (receipts.contains(operation)) return ok({'note': roomRow()});
        if (p['p_expected_revision'] != row.revision) {
          return ok({'remote': roomRow()});
        }
        row = row.copyWith(
            title: p['p_draft']['title'] as String,
            content: p['p_draft']['content'] as String,
            revision: row.revision + 1);
        if (operation != null) receipts.add(operation);
        if (loseNextAck) {
          loseNextAck = false;
          throw http.ClientException('Connection reset');
        }
        return ok({'note': roomRow()});
      }));
      addTearDown(client.dispose);
      final signedIn = Server(start);
      addTearDown(signedIn.client.dispose);
      await signedIn.signIn();
      await client.auth.setInitialSession(
          jsonEncode(signedIn.client.auth.currentSession!.toJson()));
    });

    test('text from an unanswered save is not repeated', () async {
      final repo = RoomNoteRepository('room', client: client);
      final base = row;
      loseNextAck = true;
      await expectLater(
          repo.saveCollaborative(
              base.copyWith(content: doc('Base\nA line\n')), base),
          throwsA(isA<http.ClientException>()));
      row = row.copyWith(
          content: doc('Base\nA line\nB line\n'), revision: row.revision + 1);
      final saved = await repo.saveCollaborative(
          base.copyWith(content: doc('Base\nA line\nmore\n')), base);
      expect('A line'.allMatches(text(saved.content)), hasLength(1));
      expect(
          text(saved.content), allOf(contains('B line'), contains('more')));
    });

    test('a conflict after an unanswered save can still be resolved', () async {
      final repo = RoomNoteRepository('room', client: client);
      final base = row;
      loseNextAck = true;
      await expectLater(
          repo.saveCollaborative(
              base.copyWith(content: doc('Base\nA line\n')), base),
          throwsA(isA<http.ClientException>()));
      row = row.copyWith(
          title: 'Theirs',
          content: doc('Base\nA line\nB line\n'),
          revision: row.revision + 1);
      final mine = base.copyWith(
          title: 'Mine', content: doc('Base\nA line\nmore\n'));
      late NoteModel theirs;
      try {
        await repo.saveCollaborative(mine, base);
        fail('Both people changed the title');
      } on NoteConflictException catch (conflict) {
        theirs = conflict.currentNote;
      }
      final latest = await repo.saveCollaborative(
          theirs.copyWith(content: doc('Base\nA line\nB line\nnew\n')), theirs);
      expect(text(latest.content), 'Base\nA line\nB line\nnew\n');
      final kept = await repo.saveCollaborative(
          mine.copyWith(revision: latest.revision), latest);
      expect(text(kept.content), 'Base\nA line\nmore\n');
    });

    test('an unanswered save survives a refusal and a restart', () async {
      final repo = RoomNoteRepository('room', client: client);
      final base = row;
      loseNextAck = true;
      await expectLater(
          repo.saveCollaborative(
              base.copyWith(content: doc('Base\nA line\n')), base),
          throwsA(isA<http.ClientException>()));
      refuse = true;
      final more = base.copyWith(content: doc('Base\nA line\nmore\n'));
      await expectLater(repo.saveCollaborative(more, base),
          throwsA(isA<PostgrestException>()));
      final stored = jsonDecode(jsonEncode(repo.unansweredSave('n1', editorBase: base)!.toJson()));
      refuse = false;

      final reopened = RoomNoteRepository('room', client: client);
      reopened.resume(RoomNoteSave.fromJson(stored)!, editorBase: base);
      expect(text((await reopened.saveCollaborative(more, base)).content),
          'Base\nA line\nmore\n');
      expect(reopened.unansweredSave('n1', editorBase: base), isNull);
    });

    Future<dynamic> pumpRoom(WidgetTester tester, StreamRoom room) async {
      await tester.pumpWidget(MultiProvider(
          key: UniqueKey(),
          providers: [
            ChangeNotifierProvider<AuthViewModel>(create: (_) => _Auth()),
            ChangeNotifierProvider<SettingsViewModel>(
                create: (_) => _Settings()),
          ],
          child: MaterialApp(
              theme: AppTheme.light,
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate
              ],
              home: AddEditNotePage(
                  note: row, roomNotes: room, roomLabel: 'Studio / Design'))));
      await tester.pump();
      return (tester
              .widgetList(find.byWidgetPredicate(
                  (w) => w.runtimeType.toString() == 'QuillEditor'))
              .first as dynamic)
          .controller;
    }

    Future<void> type(WidgetTester tester, dynamic rich, String words) async {
      rich.replaceText((rich.document.length as int) - 1, 0, words, null);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('a draft restored after the app was killed repeats nothing',
        (tester) async {
      final opened = row;
      final rich =
          await pumpRoom(tester, StreamRoom(client: client));
      loseNextAck = true;
      await type(tester, rich, ' first');
      expect(text(row.content).trim(), 'Base first');
      refuse = true;
      await type(tester, rich, ' second');
      // Killed here: only what was stored on the device is left.
      await tester.pumpWidget(const SizedBox());
      refuse = false;
      expect(opened.revision, lessThan(row.revision));

      final reopened = await pumpRoom(tester, StreamRoom(client: client));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Restore'));
      await tester.pump(const Duration(milliseconds: 100));
      expect((reopened.document.toPlainText() as String).trim(),
          'Base first second');
      await tester.pump(const Duration(seconds: 1));
      expect(text(row.content).trim(), 'Base first second');
      await closeEditor(tester);
    });

    testWidgets('a refresh after an unanswered and a refused save is safe',
        (tester) async {
      final room = StreamRoom(client: client);
      final rich = await pumpRoom(tester, room);
      loseNextAck = true;
      await type(tester, rich, ' first');
      refuse = true;
      await type(tester, rich, ' second');
      room.updates.add(row);
      await tester.pump();
      expect((rich.document.toPlainText() as String).trim(),
          'Base first second');
      refuse = false;
      await type(tester, rich, ' third');
      await tester.pump(const Duration(seconds: 1));
      expect(text(row.content).trim(), 'Base first second third');
      await closeEditor(tester);
    });

    test('saving works before the retry-safe function is deployed', () async {
      retrySafe = false;
      final repo = RoomNoteRepository('room', client: client);
      final saved = await repo.saveCollaborative(
          row.copyWith(content: doc('Base\nA line\n')), row);
      expect(text(saved.content), 'Base\nA line\n');
    });
  });
}
