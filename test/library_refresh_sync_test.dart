import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _uidA = '11111111-1111-4111-8111-111111111111';
const _uidB = '22222222-2222-4222-8222-222222222222';

class _FakeRealtimeChannel extends RealtimeChannel {
  _FakeRealtimeChannel(this.channelName, RealtimeClient socket)
      : super(channelName, socket);

  final String channelName;

  final Map<String, List<void Function(PostgresChangePayload)>> _pgCallbacks =
      {};
  final List<void Function(RealtimeSubscribeStatus, Object?)> _subCallbacks =
      [];

  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload payload) callback,
  }) {
    final key = table ?? '*';
    _pgCallbacks.putIfAbsent(key, () => []).add(callback);
    return this;
  }

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus, Object?)? callback,
    Duration? timeout,
  ]) {
    if (callback != null) _subCallbacks.add(callback);
    return this;
  }

  @override
  Future<String> unsubscribe([Duration? timeout]) async => 'ok';

  void emitSubscribed() {
    for (final cb in List.of(_subCallbacks)) {
      cb(RealtimeSubscribeStatus.subscribed, null);
    }
  }

  void emitChange(String table) {
    final payload = PostgresChangePayload(
      schema: 'public',
      table: table,
      commitTimestamp: DateTime.now().toUtc(),
      eventType: PostgresChangeEvent.update,
      newRecord: const {},
      oldRecord: const {},
      errors: null,
    );
    for (final cb in List.of(_pgCallbacks[table] ?? const [])) {
      cb(payload);
    }
  }
}

class _FakeSupabaseClient extends SupabaseClient {
  _FakeSupabaseClient(http.Client transport)
      : super(
          'https://example.invalid',
          'fake',
          httpClient: transport,
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        );

  final List<_FakeRealtimeChannel> channels = [];

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final ch = _FakeRealtimeChannel(name, realtime);
    channels.add(ch);
    return ch;
  }

  _FakeRealtimeChannel libraryChannelFor(String uid) =>
      channels.lastWhere((c) => c.channelName.contains('notes-library-$uid-'));
}

class _RecordingOfflineStore extends OfflineNoteStore {
  _RecordingOfflineStore();

  final List<List<String>> savedActiveNoteIds = [];
  int saveCachedNotesCalls = 0;
  StateError? cacheWriteError;
  StateError? nextOutboxReadError;

  void resetCounts() {
    saveCachedNotesCalls = 0;
    savedActiveNoteIds.clear();
  }

  @override
  Future<void> saveCachedNotes(
    String uid,
    List<NoteModel> notes, {
    Set<String>? hiddenDraftIds,
  }) async {
    saveCachedNotesCalls++;
    savedActiveNoteIds.add(notes.map((n) => n.noteId).toList());
    final error = cacheWriteError;
    if (error != null) throw error;
    await super.saveCachedNotes(uid, notes, hiddenDraftIds: hiddenDraftIds);
  }

  @override
  Future<List<PendingNoteOperation>> loadOutbox(String uid) async {
    final error = nextOutboxReadError;
    nextOutboxReadError = null;
    if (error != null) throw error;
    return super.loadOutbox(uid);
  }
}

class _SyncTestServer {
  _SyncTestServer(this.notes);

  final Map<String, NoteModel> notes;
  bool offline = false;
  bool denyRpc = false;

  /// Optional per-cycle hook invoked when an owned-notes GET arrives.
  Future<void> Function(int ownedReadIndex)? onOwnedGetBeforeSnapshot;

  /// Optional hook invoked AFTER owned rows are snapshotted, before response
  /// returns (models an in-flight response carrying pre-mutation state).
  Future<void> Function(int ownedReadIndex)? onOwnedGetAfterSnapshot;

  int getQueries = 0;
  int ownedReads = 0;
  int inFlightReads = 0;
  int maxConcurrentReads = 0;

  void resetMetrics() {
    getQueries = 0;
    ownedReads = 0;
    maxConcurrentReads = 0;
  }

  Map<String, dynamic> _row(NoteModel n) => {
        'note_id': n.noteId,
        'user_id': n.userId,
        'owner_name': n.ownerName,
        'owner_email': n.ownerEmail,
        'title': n.title,
        'content': n.content,
        'category': n.category,
        'color': n.color,
        'is_favorite': n.isFavorite,
        'live_member_ids': n.liveMemberIds,
        'live_roles': n.liveRoles,
        'shared_with_user_ids': n.sharedWithUserIds,
        'pending_shared_with_user_ids': n.pendingSharedWithUserIds,
        'attachments': n.attachments,
        'revision': n.revision,
        'deleted_at': n.deletedAt?.toUtc().toIso8601String(),
        'created_at': n.createdAt.toUtc().toIso8601String(),
        'updated_at': n.updatedAt.toUtc().toIso8601String(),
      };

  Future<http.Response> handle(http.BaseRequest req) async {
    final r = req as http.Request;
    final path = r.url.path;
    final url = r.url.toString();

    if (offline) throw const SocketException('offline');

    if (r.method == 'GET') {
      getQueries++;
      inFlightReads++;
      if (inFlightReads > maxConcurrentReads) {
        maxConcurrentReads = inFlightReads;
      }
      try {
        if (path.contains('user_favorites')) {
          return http.Response('[]', 200,
              request: r, headers: {'content-type': 'application/json'});
        }
        if (path.contains('/notes')) {
          if (r.url.queryParameters.containsKey('live_member_ids') ||
              r.url.queryParameters
                  .containsKey('pending_shared_with_user_ids')) {
            return http.Response('[]', 200,
                request: r, headers: {'content-type': 'application/json'});
          }
          final readIndex = ++ownedReads;
          if (onOwnedGetBeforeSnapshot != null) {
            await onOwnedGetBeforeSnapshot!(readIndex);
          }
          final userFilter = r.url.queryParameters['user_id'] ?? '';
          final requestedUid =
              userFilter.startsWith('eq.') ? userFilter.substring(3) : null;
          final offset =
              int.tryParse(r.url.queryParameters['offset'] ?? '') ?? 0;
          final limit =
              int.tryParse(r.url.queryParameters['limit'] ?? '') ?? 1000;
          final isTrash = url.contains('deleted_at') &&
              (url.contains('not.is') || url.contains('not%2Eis'));
          final matching = notes.values
              .where((n) => requestedUid == null || n.userId == requestedUid)
              .where((n) => isTrash ? n.deletedAt != null : n.deletedAt == null)
              .toList()
            ..sort((a, b) => a.noteId.compareTo(b.noteId));
          final body =
              jsonEncode(matching.skip(offset).take(limit).map(_row).toList());
          if (onOwnedGetAfterSnapshot != null) {
            await onOwnedGetAfterSnapshot!(readIndex);
          }
          return http.Response(body, 200,
              request: r, headers: {'content-type': 'application/json'});
        }
      } finally {
        inFlightReads--;
      }
    }

    if (r.method == 'PATCH' && path.contains('/notes')) {
      final noteIdEq = r.url.queryParameters['note_id'] ?? '';
      final id = noteIdEq.startsWith('eq.') ? noteIdEq.substring(3) : '';
      final body = r.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(r.body) as Map<String, dynamic>;
      if (id.isNotEmpty && notes.containsKey(id)) {
        final current = notes[id]!;
        final rawDeleted = body['deleted_at'];
        notes[id] = rawDeleted == null
            ? current.copyWith(clearDeletedAt: true)
            : current.copyWith(deletedAt: DateTime.parse(rawDeleted as String));
        return http.Response(
          jsonEncode([
            {'note_id': id}
          ]),
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      }
    }

    if (path.contains('/rpc/') && denyRpc) {
      return http.Response(
        jsonEncode({'message': 'permission denied', 'code': '42501'}),
        403,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    }

    return http.Response('[]', 200,
        request: r, headers: {'content-type': 'application/json'});
  }
}

NoteModel _note(String id, String title, {String uid = _uidA}) =>
    NoteModel.empty(uid).copyWith(
      noteId: id,
      title: title,
      createdAt: DateTime.utc(2026, 6, 1),
      updatedAt: DateTime.utc(2026, 6, 1),
    );

Future<void> _auth(SupabaseClient client, String uid) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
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

Future<void> _waitUntilIdle(_SyncTestServer server) async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (server.inFlightReads == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (server.inFlightReads == 0) return;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('burst during an active read coalesces and reconciles latest event',
      () async {
    final server = _SyncTestServer({'n1': _note('n1', 'v0')});
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);

    expect(emissions.last.single.title, 'v0');
    server.resetMetrics();
    store.resetCounts();
    emissions.clear();

    final read1Entered = Completer<void>();
    final releaseRead1 = Completer<void>();
    server.onOwnedGetAfterSnapshot = (readIndex) async {
      if (readIndex == 1) {
        if (!read1Entered.isCompleted) read1Entered.complete();
        await releaseRead1.future;
      }
    };

    final ch = client.libraryChannelFor(_uidA);
    server.notes['n1'] = server.notes['n1']!.copyWith(title: 'v1');
    ch.emitChange('notes');
    await read1Entered.future;

    // Fire 5 more events while read #1 is still in flight after snapshotting v1.
    for (var v = 2; v <= 6; v++) {
      server.notes['n1'] = server.notes['n1']!.copyWith(title: 'v$v');
      ch.emitChange(v.isOdd ? 'notes' : 'user_favorites');
    }
    repo.refresh();
    await Future<void>.delayed(Duration.zero);

    // No second cycle may overlap read #1.
    expect(server.getQueries, 3);
    expect(server.maxConcurrentReads, lessThanOrEqualTo(3));

    releaseRead1.complete();
    await _waitUntilIdle(server);

    expect(server.getQueries, 6,
        reason: 'active read + one coalesced trailing reconciliation pass');
    expect(server.maxConcurrentReads, lessThanOrEqualTo(3));
    expect(store.saveCachedNotesCalls, 1,
        reason: 'burst writes cache once with reconciled snapshot');
    expect(emissions, hasLength(1));
    expect(emissions.single.single.title, 'v6');
    expect((await store.loadCachedNotes(_uidA)).single.title, 'v6');
  });

  test('same-turn trigger burst collapses into one remote cycle', () async {
    final server = _SyncTestServer({'n1': _note('n1', 'v0')});
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);

    server.resetMetrics();
    store.resetCounts();

    final ch = client.libraryChannelFor(_uidA);
    server.notes['n1'] = server.notes['n1']!.copyWith(title: 'v1');
    ch.emitSubscribed();
    ch.emitChange('notes');
    ch.emitChange('user_favorites');
    repo.refresh();

    await _waitUntilIdle(server);

    expect(server.getQueries, 3);
    expect(server.maxConcurrentReads, lessThanOrEqualTo(3));
    expect(store.saveCachedNotesCalls, 1);
    expect(emissions.last.single.title, 'v1');
  });

  test('offline fallback preserves deferred snapshot when trailing read fails',
      () async {
    final server = _SyncTestServer({'n1': _note('n1', 'v0')});
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final gotV1 = Completer<void>();
    final sub = repo.watchNotes(_uidA).listen((notes) {
      emissions.add(notes);
      if (notes.isNotEmpty &&
          notes.single.title == 'v1' &&
          !gotV1.isCompleted) {
        gotV1.complete();
      }
    });
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);

    final read1Entered = Completer<void>();
    final releaseRead1 = Completer<void>();
    server.onOwnedGetAfterSnapshot = (readIndex) async {
      if (readIndex == 1) {
        if (!read1Entered.isCompleted) read1Entered.complete();
        await releaseRead1.future;
      }
    };

    server.resetMetrics();
    final ch = client.libraryChannelFor(_uidA);
    server.notes['n1'] = server.notes['n1']!.copyWith(title: 'v1');
    ch.emitChange('notes');
    await read1Entered.future;
    // Wait for the sibling live/favorites queries of read #1 to enter before
    // dropping connectivity for the trailing reconciliation pass.
    for (var i = 0; i < 20 && server.getQueries < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(server.getQueries, 3);

    // A second event arrives during read #1, then connectivity drops before #2.
    ch.emitChange('notes');
    server.offline = true;
    releaseRead1.complete();
    // PostgREST client retries transient SocketExceptions before surfacing.
    await gotV1.future.timeout(const Duration(seconds: 10));

    expect(emissions.last.single.title, 'v1');
    expect((await store.loadCachedNotes(_uidA)).single.title, 'v1');
  });

  test('in-flight pre-delete read never overwrites local delete cache or UI',
      () async {
    final server = _SyncTestServer({
      'n1': _note('n1', 'First'),
      'n2': _note('n2', 'Second'),
    });
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    await store.saveCachedNotes(_uidA, [
      server.notes['n1']!,
      server.notes['n2']!,
    ]);
    store.resetCounts();

    final read1Snapshotted = Completer<void>();
    final releaseRead1 = Completer<void>();
    server.onOwnedGetAfterSnapshot = (readIndex) async {
      if (readIndex == 1) {
        if (!read1Snapshotted.isCompleted) read1Snapshotted.complete();
        await releaseRead1.future;
      }
    };

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    addTearDown(sub.cancel);

    await read1Snapshotted.future;
    expect(emissions.last.map((n) => n.noteId), containsAll(['n1', 'n2']));

    // Delete n1 AFTER read #1 already captured pre-delete [n1, n2].
    await repo.deleteNote('n1');
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // Immediate local projection removes n1 while read #1 is still blocked.
    expect(emissions.last.map((n) => n.noteId), ['n2']);
    expect((await store.loadCachedNotes(_uidA)).map((n) => n.noteId), ['n2']);

    final emissionsBeforeUnblock = emissions.length;
    store.resetCounts();
    releaseRead1.complete();
    await _waitUntilIdle(server);

    // Neither stream nor cache ever regresses back to containing n1.
    for (final list in emissions.skip(emissionsBeforeUnblock)) {
      expect(list.map((n) => n.noteId), isNot(contains('n1')));
    }
    for (final savedIds in store.savedActiveNoteIds) {
      expect(savedIds, isNot(contains('n1')));
    }
    expect((await store.loadCachedNotes(_uidA)).map((n) => n.noteId), ['n2']);
  });

  test('delete and undo with Realtime echoes preserve visibility and ordering',
      () async {
    final server = _SyncTestServer({
      'n1': _note('n1', 'Target'),
      'n2': _note('n2', 'Keeper'),
    });
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);

    server.resetMetrics();
    final ch = client.libraryChannelFor(_uidA);

    await repo.deleteNote('n1');
    ch.emitChange('notes');
    await _waitUntilIdle(server);
    expect(emissions.last.map((n) => n.noteId), ['n2']);
    expect((await store.loadCachedNotes(_uidA)).map((n) => n.noteId), ['n2']);

    await repo.restoreNote('n1');
    ch.emitChange('notes');
    await _waitUntilIdle(server);
    expect(emissions.last.map((n) => n.noteId), containsAll(['n1', 'n2']));
    expect((await store.loadCachedNotes(_uidA)).map((n) => n.noteId),
        containsAll(['n1', 'n2']));
    expect(server.maxConcurrentReads, lessThanOrEqualTo(3));
  });

  test('revoked draft stays hidden on later offline projection while kept',
      () async {
    final server = _SyncTestServer({'n2': _note('n2', 'Authorized')})
      ..denyRpc = true;
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final revokedBase = _note('n1', 'Revoked');
    await store.enqueue(
      _uidA,
      PendingNoteOperation(
        opId: 'revoked-op',
        kind: PendingNoteOpKind.saveCollaborative,
        noteId: 'n1',
        queuedAt: DateTime.utc(2026),
        local: revokedBase.copyWith(title: 'Revoked local edit'),
        base: revokedBase,
      ),
    );

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final errors = <Object>[];
    final sub = repo.watchNotes(_uidA).listen(
          emissions.add,
          onError: errors.add,
        );
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);

    // Authoritative pass hid n1, emitted n2, surfaced OfflineSyncException,
    // and retained the rejected draft in outbox.
    expect(emissions.last.map((n) => n.noteId), ['n2']);
    expect(errors.whereType<OfflineSyncException>(), isNotEmpty);
    expect((await store.loadOutbox(_uidA)).map((o) => o.noteId), ['n1']);

    // Now go offline and create a new note locally: n3 must appear immediately,
    // while revoked n1 must NOT reappear from the retained outbox op.
    server.offline = true;
    await repo.createNote(_note('n3', 'Offline New'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(emissions.last.map((n) => n.noteId), containsAll(['n2', 'n3']));
    expect(emissions.last.map((n) => n.noteId), isNot(contains('n1')));
    expect((await store.loadOutbox(_uidA)).map((o) => o.noteId),
        containsAll(['n1', 'n3']));
  });

  test(
      'revoked draft stays hidden after restarting offline until access returns',
      () async {
    final server = _SyncTestServer({})..denyRpc = true;
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    const store = OfflineNoteStore();
    final source = _note('n1', 'Remote title');
    final draft = source.copyWith(title: 'Local edit');
    final op = PendingNoteOperation(
      opId: 'pending-edit',
      kind: PendingNoteOpKind.saveCollaborative,
      noteId: source.noteId,
      queuedAt: DateTime.utc(2026),
      local: draft,
      base: source,
    );
    await store.enqueue(_uidA, op);
    await store.enqueue(_uidB, op);

    final online = NoteRepository(client: client);
    final authoritative = online.watchNotes(_uidA).take(2).toList();
    expect((await authoritative).map((notes) => notes.map((n) => n.title)), [
      ['Local edit'],
      [],
    ]);
    expect((await store.loadOutbox(_uidA)).single.local!.title, 'Local edit');
    expect((await store.loadLibraryCache(_uidA)).hiddenDraftIds, {'n1'});

    server.offline = true;
    final restarted = NoteRepository(client: client);
    expect(await restarted.watchNotes(_uidA).first, isEmpty);
    await _auth(client, _uidB);
    expect(
        (await restarted.watchNotes(_uidB).first).single.title, 'Local edit');

    await _auth(client, _uidA);
    server.offline = false;
    server.notes['n1'] = source;
    final restored = await restarted.watchNotes(_uidA).take(2).toList();
    expect(restored.last.single.title, 'Local edit');
    expect((await store.loadLibraryCache(_uidA)).hiddenDraftIds, isEmpty);
    server.offline = true;
    expect(
        (await NoteRepository(client: client).watchNotes(_uidA).first)
            .single
            .title,
        'Local edit');
  });

  for (final failWrite in [true, false]) {
    test(
        'reports an error if publication cannot ${failWrite ? 'save notes' : 'read the outbox'}',
        () async {
      final server = _SyncTestServer({'n1': _note('n1', 'Remote')});
      final store = _RecordingOfflineStore();
      final failure = StateError('local storage failed');
      if (failWrite) {
        store.cacheWriteError = failure;
      } else {
        server.onOwnedGetAfterSnapshot = (read) async {
          if (read == 1) store.nextOutboxReadError = failure;
        };
      }
      final client = _FakeSupabaseClient(MockClient(server.handle));
      addTearDown(client.dispose);
      await _auth(client, _uidA);

      final repo = NoteRepository(client: client, offlineStore: store);
      final reported = Completer<Object>();
      final recovered = Completer<List<NoteModel>>();
      final sub = repo.watchNotes(_uidA).listen(
            recovered.complete,
            onError: reported.complete,
          );
      addTearDown(sub.cancel);
      expect(await reported.future.timeout(const Duration(seconds: 5)),
          same(failure));

      store.cacheWriteError = null;
      repo.refresh();
      expect(
          (await recovered.future.timeout(const Duration(seconds: 5)))
              .single
              .title,
          'Remote');
    });
  }

  test('account switch cancels in-flight writes and isolates refresh signals',
      () async {
    final server = _SyncTestServer({
      'a1': _note('a1', 'Account A Note', uid: _uidA),
      'b1': _note('b1', 'Account B Note', uid: _uidB),
    });
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final readAEntered = Completer<void>();
    final releaseReadA = Completer<void>();
    server.onOwnedGetAfterSnapshot = (readIndex) async {
      if (readIndex == 1) {
        if (!readAEntered.isCompleted) readAEntered.complete();
        await releaseReadA.future;
      }
    };

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissionsA = <List<NoteModel>>[];
    final subA = repo.watchNotes(_uidA).listen(emissionsA.add);
    addTearDown(subA.cancel);

    await readAEntered.future;

    // Switch authenticated account from A to B while A's read is still active.
    await _auth(client, _uidB);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(emissionsA, isNotEmpty);
    expect(emissionsA.last, isEmpty,
        reason: 'Account A stream must clear immediately on account switch');

    // Complete A's in-flight read: it must neither emit nor write A's cache.
    releaseReadA.complete();
    await _waitUntilIdle(server);

    expect(emissionsA.last, isEmpty);
    expect(await store.loadCachedNotes(_uidA), isEmpty);

    // Account B stream only observes Account B notes.
    final emissionsB = <List<NoteModel>>[];
    final subB = repo.watchNotes(_uidB).listen(emissionsB.add);
    addTearDown(subB.cancel);
    await _waitUntilIdle(server);

    expect(emissionsB.last.map((n) => n.noteId), ['b1']);
    expect((await store.loadCachedNotes(_uidB)).map((n) => n.noteId), ['b1']);
    expect(await store.loadCachedNotes(_uidA), isEmpty);
  });

  test('periodic recovery picks up missed events and skips unchanged writes',
      () async {
    final server = _SyncTestServer({'n1': _note('n1', 'v1')});
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(
      client: client,
      offlineStore: store,
      libraryPollInterval: const Duration(milliseconds: 45),
    );
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    await _waitUntilIdle(server);

    expect(emissions.last.single.title, 'v1');
    server.resetMetrics();
    store.resetCounts();
    emissions.clear();

    // Wait for at least one periodic tick with unchanged server data.
    await Future<void>.delayed(const Duration(milliseconds: 70));
    await _waitUntilIdle(server);

    expect(server.getQueries, greaterThanOrEqualTo(3),
        reason: 'periodic recovery timer must keep polling');
    expect(store.saveCachedNotesCalls, 0,
        reason: 'unchanged periodic snapshot must skip cache write');
    expect(emissions, isEmpty,
        reason: 'unchanged periodic snapshot must skip duplicate emission');

    // Mutate server silently without any Realtime event (missed event).
    server.notes['n1'] = server.notes['n1']!.copyWith(title: 'v2-missed');
    await Future<void>.delayed(const Duration(milliseconds: 70));
    await _waitUntilIdle(server);

    expect(emissions, hasLength(1));
    expect(emissions.single.single.title, 'v2-missed');
    expect(store.saveCachedNotesCalls, 1);
    expect((await store.loadCachedNotes(_uidA)).single.title, 'v2-missed');

    // Cancelling stops periodic polling cleanly.
    await sub.cancel();
    await _waitUntilIdle(server);
    server.resetMetrics();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(server.getQueries, 0);
  });

  test('multi-page burst (>1000 notes) coalesces without dropping pages',
      () async {
    final notes = {
      for (var i = 0; i < 1005; i++)
        'n${i.toString().padLeft(4, '0')}':
            _note('n${i.toString().padLeft(4, '0')}', 'Note $i'),
    };
    final server = _SyncTestServer(notes);
    final store = _RecordingOfflineStore();
    final client = _FakeSupabaseClient(MockClient(server.handle));
    addTearDown(client.dispose);
    await _auth(client, _uidA);

    final repo = NoteRepository(client: client, offlineStore: store);
    final emissions = <List<NoteModel>>[];
    final sub = repo.watchNotes(_uidA).listen(emissions.add);
    addTearDown(sub.cancel);
    await _waitUntilIdle(server);
    // The idle check observes the HTTP reads, not the stream microtask that
    // delivers the first page under parallel test load.
    for (var i = 0; i < 200 && emissions.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(emissions, isNotEmpty);
    expect(emissions.last, hasLength(1005));
    server.resetMetrics();
    store.resetCounts();

    final read1Entered = Completer<void>();
    final releaseRead1 = Completer<void>();
    final read2Page2Done = Completer<void>();
    server.onOwnedGetBeforeSnapshot = (readIndex) async {
      if (readIndex == 1) {
        if (!read1Entered.isCompleted) read1Entered.complete();
        await releaseRead1.future;
      }
    };
    server.onOwnedGetAfterSnapshot = (readIndex) async {
      if (readIndex == 4 && !read2Page2Done.isCompleted) {
        read2Page2Done.complete();
      }
    };

    final ch = client.libraryChannelFor(_uidA);
    server.notes['n0000'] = server.notes['n0000']!.copyWith(title: 'Edited 0');
    ch.emitChange('notes');
    await read1Entered.future;

    // 4 more triggers while multi-page read #1 is active.
    ch.emitChange('user_favorites');
    ch.emitChange('notes');
    repo.refresh();
    server.notes['n1004'] =
        server.notes['n1004']!.copyWith(title: 'Edited 1004');
    ch.emitChange('notes');

    releaseRead1.complete();
    await read2Page2Done.future.timeout(const Duration(seconds: 5));
    await _waitUntilIdle(server);

    // 2 cycles * (2 owned pages + 1 live + 1 fav) = 8 GETs.
    expect(server.getQueries, 8);
    expect(server.maxConcurrentReads, lessThanOrEqualTo(3));
    expect(store.saveCachedNotesCalls, 1);
    expect(emissions.last, hasLength(1005));
    expect(
      emissions.last.firstWhere((n) => n.noteId == 'n1004').title,
      'Edited 1004',
    );
  });
}
