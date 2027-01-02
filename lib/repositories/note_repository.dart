import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_model.dart';
import '../services/offline_note_store.dart';
import '../services/supabase_service.dart';
import '../utils/note_draft_reconciliation.dart';
import 'connection_failure.dart';
import 'library_sync.dart';
import 'note_editor_store.dart';
import 'paginated_query.dart';

export '../utils/note_draft_reconciliation.dart' show NoteConflictException;

class NoteRepository implements NoteEditorStore {
  NoteRepository({
    SupabaseClient? client,
    OfflineNoteStore? offlineStore,
    Duration libraryPollInterval = const Duration(seconds: 30),
  })  : _clientOverride = client,
        _offlineStore = offlineStore ?? const OfflineNoteStore(),
        _libraryPollInterval = libraryPollInterval;

  final SupabaseClient? _clientOverride;
  final OfflineNoteStore _offlineStore;
  final Duration _libraryPollInterval;
  static final StreamController<LibraryRefreshSignal> _localRefresh =
      StreamController<LibraryRefreshSignal>.broadcast();
  static final Map<String, Future<void>> _outboxFlushes = {};
  static final Map<String, Future<void>> _mutationChains = {};
  static final Map<String, int> _flushSeqs = {};

  int _flushSeqFor(String userId) => _flushSeqs[userId] ?? 0;

  void _notifyLocalRefresh({
    String? userId,
    bool localMutation = false,
    bool projectLocal = false,
    int? coveredByFlushSeq,
  }) {
    _localRefresh.add(LibraryRefreshSignal(
      userId: userId,
      localMutation: localMutation,
      projectLocal: projectLocal,
      coveredByFlushSeq: coveredByFlushSeq,
    ));
  }

  /// Serializes delete/restore server work per account so a later intent
  /// always executes after an earlier one, including in-flight replay.
  Future<T> _runSerialized<T>(String uid, Future<T> Function() action) {
    final key = uid.isEmpty ? '__anonymous__' : uid;
    final previous = _mutationChains[key] ?? Future<void>.value();
    final result = Completer<T>();
    late final Future<void> next;
    next = previous.then((_) async {
      try {
        result.complete(await action());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    }).whenComplete(() {
      if (identical(_mutationChains[key], next)) {
        _mutationChains.remove(key);
      }
    });
    _mutationChains[key] = next;
    return result.future;
  }

  /// Refreshes all active note streams after foreground/session recovery.
  void refresh() => _notifyLocalRefresh();

  SupabaseClient? get _maybeClient =>
      _clientOverride ?? SupabaseService.maybeClient;

  SupabaseClient get _client => _clientOverride ?? SupabaseService.client;

  static String newNoteId() => _randomId();

  static String _randomId([int length = 20]) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rng = Random.secure();
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)])
        .join();
  }

  Future<void> prepareAccount() async {
    final client = _maybeClient;
    if (client == null) return;
    await SupabaseService.invokeFunction(
      'account',
      const {'action': 'prepareAccount'},
      clientOverride: client,
    );
  }

  /// Flushes any durable offline operations queued while disconnected, replaying
  /// collaborative saves through OT merge so concurrent edits are never clobbered.
  Future<void> flushOfflineOutbox(String userId) {
    final active = _outboxFlushes[userId];
    if (active != null) return active;
    late final Future<void> pending;
    pending = _replayOfflineOutbox(userId).whenComplete(() {
      if (identical(_outboxFlushes[userId], pending)) {
        _outboxFlushes.remove(userId);
      }
    });
    _outboxFlushes[userId] = pending;
    return pending;
  }

  /// Manual recovery from a rejected note: requeue that note's writes, then
  /// attempt one flush. Other notes' rejected writes stay parked.
  Future<void> retryRejectedOutbox(String userId, {String? noteId}) async {
    await _offlineStore.retryRejected(userId, noteId: noteId);
    final active = _outboxFlushes[userId];
    if (active != null) {
      try {
        await active;
      } catch (_) {
        // The retry below starts a fresh pass after the failed one settles.
      }
    }
    await flushOfflineOutbox(userId);
  }

  String _pendingMessage(Object error) {
    if (error is NoteConflictException) {
      return 'This note changed on another device. Retry, keep your version as a copy, or discard this change.';
    }
    // StateError messages here are internal (e.g. "This note could not be
    // deleted"); keep them out of user-facing UI rather than relaying text.
    return 'The server could not accept this change. Retry, keep it as a copy, or discard it.';
  }

  Future<void> _replayOfflineOutbox(String userId) async {
    final client = _maybeClient;
    if (client == null ||
        userId.isEmpty ||
        client.auth.currentUser?.id != userId) {
      return;
    }

    if ((await _offlineStore.loadOutbox(userId)).isEmpty) return;

    final sent = <String>{};
    final heldNotes = <String>{};
    // A server that answers with an error for one note may accept the others.
    // Several in a row mean the server itself is in trouble.
    bool stopAfter(Object error, String noteId) {
      if (error is! PostgrestException) return true;
      heldNotes.add(noteId);
      return heldNotes.length >= 3;
    }

    var applied = 0;
    var rejected = 0;
    Object? rejectionCause;
    try {
      while (client.auth.currentUser?.id == userId) {
        // A rejected change waits for a person to retry, copy or discard it.
        final claim =
            await _offlineStore.claimNext(userId, sent, heldNotes: heldNotes);
        if (claim == null) break;
        final op = claim.op;
        sent.add(op.opId);
        try {
          switch (op.kind) {
            case PendingNoteOpKind.create:
              if (op.local != null) {
                try {
                  await client.from('notes').insert(
                        op.local!.toInsertRow(assignedNoteId: op.noteId),
                      );
                } on PostgrestException catch (error) {
                  if (error.code != '23505') rethrow;
                  // An earlier attempt committed before its response was lost.
                  // Only a write queued by an older version can carry edits
                  // that attempt did not include.
                  if (op.base != null) {
                    await _commitCollaborativeOnline(
                      client: client,
                      local: op.local!,
                      base: op.base!,
                      operationId: op.opId,
                    );
                  }
                }
              }
            case PendingNoteOpKind.saveCollaborative:
              if (op.local != null && op.base != null) {
                await _commitCollaborativeOnline(
                  client: client,
                  local: op.local!,
                  base: op.base!,
                  operationId: op.opId,
                );
              }
            case PendingNoteOpKind.softDelete:
              await _applyDeletionState(
                client: client,
                userId: userId,
                noteId: op.noteId,
                deletedAt: op.queuedAt,
              );
            case PendingNoteOpKind.restore:
              await _applyDeletionState(
                client: client,
                userId: userId,
                noteId: op.noteId,
                deletedAt: null,
              );
            case PendingNoteOpKind.toggleFavorite:
              if (op.local != null && op.favoriteValue != null) {
                await _applyFavoriteOnline(
                  client: client,
                  uid: userId,
                  note: op.local!,
                  targetFavorite: op.favoriteValue!,
                );
              }
          }
          await _offlineStore.removeOp(userId, op.opId);
          applied++;
        } catch (err) {
          if (isConnectionFailure(err)) {
            // Everything unsent stays queued for the next reconnect.
            if (stopAfter(err, op.noteId)) break;
            continue;
          }
          // A conflict is an answer: the server holds no attempt of this write.
          final reopened = err is NoteConflictException
              ? await _offlineStore.reopen(userId, op.opId)
              : null;
          final draft = reopened?.local;
          if (reopened != null &&
              draft != null &&
              draft.attachments.isEmpty &&
              !draft.content.contains('noted-media://') &&
              client.auth.currentUser?.id == userId) {
            // Preserve the user's offline draft as a recovery copy before clearing outbox.
            // Stable identity also makes recovery idempotent after response loss.
            final recoveryId = 'offline-${reopened.opId}';
            final baseTitle =
                draft.title.trim().isEmpty ? 'Untitled' : draft.title.trim();
            final recoveryTitle = '$baseTitle (Offline conflict copy)';
            final recoveryNote = draft.copyWith(
              noteId: recoveryId,
              userId: userId,
              title: recoveryTitle.length > 1000
                  ? recoveryTitle.substring(0, 1000)
                  : recoveryTitle,
              isFavorite: false,
              liveMemberIds: const [],
              liveRoles: const {},
              sharedWithUserIds: const [],
              pendingSharedWithUserIds: const [],
              sourceOwnerId: '',
              sourceNoteId: '',
              ownerName: '',
              ownerEmail: '',
              revision: 0,
              clearDeletedAt: true,
              updatedAt: DateTime.now(),
            );
            try {
              await client.from('notes').upsert(
                  recoveryNote.toInsertRow(assignedNoteId: recoveryId),
                  onConflict: 'note_id',
                  ignoreDuplicates: true);
              await _offlineStore.removeOp(userId, reopened.opId);
              applied++;
              continue;
            } catch (copyErr) {
              if (isConnectionFailure(copyErr)) {
                if (stopAfter(copyErr, op.noteId)) break;
                continue;
              }
            }
          }
          // Preserve the sole durable draft on every rejected write, including
          // failed recovery and media drafts that cannot be copied independently.
          rejectionCause = err;
          rejected++;
          await _offlineStore.markRejected(
            userId,
            reopened?.opId ?? op.opId,
            _pendingMessage(err),
            mayBeApplied:
                reopened == null && claim.resent && !isContentRefusal(err),
          );
        }
      }
    } finally {
      if (applied > 0) {
        _flushSeqs[userId] = (_flushSeqs[userId] ?? 0) + 1;
        // An open note still shows only this device's text. Reload it now, as
        // the upload may have merged in other people's edits.
        _notifyLocalRefresh(
          userId: userId,
          coveredByFlushSeq: _flushSeqFor(userId),
        );
      }
    }
    if (rejected > 0) throw OfflineSyncException(rejected, rejectionCause);
  }

  /// A replay after a lost response keeps the existing deletion timestamp.
  Future<void> _applyDeletionState({
    required SupabaseClient client,
    required String userId,
    required String noteId,
    required DateTime? deletedAt,
  }) async {
    final deleting = deletedAt != null;
    final update = client
        .from('notes')
        .update({'deleted_at': deletedAt?.toUtc().toIso8601String()})
        .eq('note_id', noteId)
        .eq('user_id', userId);
    final rows = await (deleting
            ? update.isFilter('deleted_at', null)
            : update.not('deleted_at', 'is', null))
        .select('note_id');
    if (rows.isNotEmpty) return;

    final read = client
        .from('notes')
        .select('note_id')
        .eq('note_id', noteId)
        .eq('user_id', userId);
    final alreadyApplied = await (deleting
        ? read.not('deleted_at', 'is', null)
        : read.isFilter('deleted_at', null));
    if (alreadyApplied.isNotEmpty) return;

    throw StateError(
      deleting
          ? 'This note could not be deleted. It may have been removed or you no longer have access.'
          : 'This note could not be restored. It may have been removed or you no longer have access.',
    );
  }

  /// The rows of the last library read, and whose they are.
  (String, Map<String, Map<String, dynamic>>) _knownRows = ('', const {});

  /// What [NoteModel.fromMap] reads, without the text.
  static const _columnsWithoutText = 'note_id,user_id,owner_name,owner_email,'
      'title,category,color,is_favorite,live_member_ids,live_roles,'
      'shared_with_user_ids,pending_shared_with_user_ids,source_owner_id,'
      'source_note_id,attachments,revision,deleted_at,created_at,updated_at';

  Future<List<NoteModel>> _fetchLibrarySnapshot(
    SupabaseClient client,
    String userId,
  ) async {
    // The library reloads every 30 seconds and after every save. Once the texts
    // are here, a reload asks for everything else and then only for the texts
    // of notes that changed.
    final known = _knownRows.$1 == userId
        ? _knownRows.$2
        : const <String, Map<String, dynamic>>{};
    final columns = known.isEmpty ? '*' : _columnsWithoutText;
    final results = await Future.wait<dynamic>([
      fetchAllPages((start, end) => client
          .from('notes')
          .select(columns)
          .eq('user_id', userId)
          .isFilter('deleted_at', null)
          .order('note_id')
          .range(start, end)),
      fetchAllPages((start, end) => client
          .from('notes')
          .select(columns)
          .contains('live_member_ids', [userId])
          .isFilter('deleted_at', null)
          .order('note_id')
          .range(start, end)),
      fetchAllPages((start, end) => client
          .from('user_favorites')
          .select('note_id')
          .eq('user_id', userId)
          .order('note_id')
          .range(start, end)),
    ]);

    final rows = {
      for (final raw in [
        ...results[0] as List<dynamic>,
        ...results[1] as List<dynamic>
      ])
        '${(raw as Map)['note_id']}': Map<String, dynamic>.from(raw)
    };
    final favRows = results[2] as List<dynamic>;

    final favSet = favRows
        .whereType<Map>()
        .map((r) => r['note_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();

    if (known.isNotEmpty) {
      final changed = <String>[];
      for (final MapEntry(key: id, value: row) in rows.entries) {
        final old = known[id];
        // Every write to a note moves both of these on the server.
        if (old != null &&
            old['revision'] == row['revision'] &&
            old['updated_at'] == row['updated_at']) {
          row['content'] = old['content'];
        } else {
          changed.add(id);
        }
      }
      for (final ids in changed.slices(100)) {
        final full =
            await client.from('notes').select().inFilter('note_id', ids);
        // Gone from this second read means gone from the library.
        ids.forEach(rows.remove);
        for (final row in full) {
          rows['${row['note_id']}'] = row;
        }
      }
    }
    _knownRows = (userId, rows);

    final merged = <String, NoteModel>{};
    for (final map in rows.values) {
      final note = NoteModel.fromMap(map);
      if (note.deletedAt != null) continue;
      merged[note.noteId] = note.userId == userId
          ? note
          : note.copyWith(isFavorite: favSet.contains(note.noteId));
    }

    return merged.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Stream<List<NoteModel>> watchNotes(String userId) {
    final client = _maybeClient;
    if (client == null || userId.isEmpty) {
      return Stream<List<NoteModel>>.value(const []);
    }

    late final LibrarySyncSession session;
    session = LibrarySyncSession(
      userId: userId,
      offlineStore: _offlineStore,
      currentUserId: () => client.auth.currentUser?.id,
      flushOutbox: flushOfflineOutbox,
      currentFlushSeq: _flushSeqFor,
      fetchRemoteSnapshot: (uid) => _fetchLibrarySnapshot(client, uid),
      isTransientOfflineError: isConnectionFailure,
      isOfflineSyncError: (err) => err is OfflineSyncException,
      localRefreshStream: _localRefresh.stream,
      pollInterval: _libraryPollInterval,
      subscribeAuth: (onAuthEvent) =>
          client.auth.onAuthStateChange.listen((authState) {
        onAuthEvent(
          isInitialSession: authState.event == AuthChangeEvent.initialSession,
        );
      }),
      attachRealtime: (onRemoteChange, onSubscribed) {
        final channel = client
            .channel('notes-library-$userId-${identityHashCode(session)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notes',
              callback: (_) => onRemoteChange(),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'user_favorites',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: userId,
              ),
              callback: (_) => onRemoteChange(),
            )
            .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onSubscribed();
        });
        return () => client.removeChannel(channel);
      },
    );
    return session.stream;
  }

  Future<void> addNote(NoteModel note) async {
    await createNote(note);
  }

  @override
  Future<String> createNote(NoteModel note) async {
    final assignedId = note.noteId.isNotEmpty ? note.noteId : _randomId();
    final now = DateTime.now();
    final savedNote = note.copyWith(
      noteId: assignedId,
      createdAt: note.createdAt,
      updatedAt: now,
      revision: 0,
    );

    try {
      await _client
          .from('notes')
          .insert(savedNote.toInsertRow(assignedNoteId: assignedId));
      _notifyLocalRefresh(
        userId: _maybeClient?.auth.currentUser?.id ?? savedNote.userId,
        localMutation: true,
      );
      return assignedId;
    } catch (err) {
      if (isConnectionFailure(err) && note.userId.isNotEmpty) {
        await _offlineStore.enqueue(
          note.userId,
          PendingNoteOperation(
            opId: _randomId(16),
            kind: PendingNoteOpKind.create,
            noteId: assignedId,
            queuedAt: now,
            local: savedNote,
            attempted: true,
          ),
        );
        _notifyLocalRefresh(
          userId: note.userId,
          localMutation: true,
          projectLocal: true,
        );
        return assignedId;
      }
      rethrow;
    }
  }

  /// Pass the unedited [base] so a change made elsewhere is merged. Without it
  /// the edit cannot be told apart from what was already stored.
  Future<void> updateNote(NoteModel note, {NoteModel? base}) async {
    await saveCollaborative(note, base ?? note);
  }

  Future<dynamic> _commitRevision(
    SupabaseClient client,
    Map<String, dynamic> params,
    String operationId,
  ) async {
    try {
      return await client.rpc('commit_note_revision',
          params: {...params, 'p_operation_id': operationId});
    } on PostgrestException catch (error) {
      // An older backend, or a schema cache that is reloading. The next save
      // tries again with the operation id.
      if (error.code != 'PGRST202') rethrow;
    }
    return client.rpc('commit_note_revision', params: params);
  }

  Future<NoteModel> _commitCollaborativeOnline({
    required SupabaseClient client,
    required NoteModel local,
    required NoteModel base,
    required String operationId,
  }) async {
    final currentUid = client.auth.currentUser?.id ?? local.userId;
    var candidate = local;
    var expectedRevision = base.revision;

    for (var attempt = 0; attempt < 5; attempt++) {
      final raw = await _commitRevision(
        client,
        {
          'p_note_id': local.noteId,
          'p_expected_revision': expectedRevision,
          'p_title': candidate.title,
          'p_content': candidate.content,
          'p_category': candidate.category,
          'p_color': candidate.color,
          'p_is_favorite': candidate.isFavorite,
          'p_attachments': candidate.attachments,
          'p_created_at': candidate.createdAt.toUtc().toIso8601String(),
        },
        operationId,
      );

      final response = raw is Map
          ? Map<String, dynamic>.from(raw)
          : throw StateError('Unexpected revision response.');

      if (response['committed'] == true && response['note'] is Map) {
        final committed = NoteModel.fromMap(
          Map<String, dynamic>.from(response['note'] as Map),
        );
        final isOwner = committed.userId == currentUid;
        return isOwner
            ? committed
            : committed.copyWith(isFavorite: local.isFavorite);
      }

      if (response['remote'] is! Map) {
        throw StateError('This note no longer exists.');
      }

      final remote = NoteModel.fromMap(
        Map<String, dynamic>.from(response['remote'] as Map),
      );
      if (remote.deletedAt != null) {
        throw StateError('This note was deleted.');
      }
      candidate = reconcileNoteDraft(base: base, local: local, remote: remote);
      if (remote.isOwner(currentUid) && local.isFavorite != base.isFavorite) {
        candidate = candidate.copyWith(isFavorite: local.isFavorite);
      }
      expectedRevision = remote.revision;
    }

    throw StateError(
      'High collaborative activity on this note. Please save again.',
    );
  }

  /// Rebases local document operations onto the latest committed document via
  /// atomic revision-checked CAS RPC (`commit_note_revision`). Concurrent
  /// metadata conflicts throw `NoteConflictException` for user review.
  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async {
    if (local.noteId != base.noteId || local.noteId.isEmpty) {
      throw ArgumentError('A saved note and matching base are required.');
    }

    final uid = _maybeClient?.auth.currentUser?.id ?? local.userId;
    final pending = await _offlineStore.loadOutbox(uid);
    if (pending.any((op) => op.noteId == local.noteId)) {
      final optimistic = local.copyWith(
        updatedAt: DateTime.now(),
        revision: NoteModel.unconfirmedRevision,
      );
      await _offlineStore.enqueue(
          uid,
          PendingNoteOperation(
            opId: _randomId(16),
            kind: PendingNoteOpKind.saveCollaborative,
            noteId: local.noteId,
            queuedAt: DateTime.now(),
            local: optimistic,
            base: base,
          ));
      _notifyLocalRefresh(
        userId: uid,
        localMutation: true,
        projectLocal: true,
      );
      return optimistic;
    }
    final operationId = _randomId(16);
    try {
      final saved = await _commitCollaborativeOnline(
        client: _client,
        local: local,
        base: base,
        operationId: operationId,
      );
      _notifyLocalRefresh(
        userId: uid,
        localMutation: true,
      );
      return saved;
    } catch (err) {
      // [uid] is the account that made this edit, even if another one has
      // signed in since.
      if (isConnectionFailure(err) && uid.isNotEmpty) {
        final optimistic = local.copyWith(
          updatedAt: DateTime.now(),
          revision: NoteModel.unconfirmedRevision,
        );
        await _offlineStore.enqueue(
          uid,
          PendingNoteOperation(
            opId: operationId,
            attempted: true,
            kind: PendingNoteOpKind.saveCollaborative,
            noteId: local.noteId,
            queuedAt: DateTime.now(),
            local: optimistic,
            base: base,
          ),
        );
        _notifyLocalRefresh(
          userId: uid,
          localMutation: true,
          projectLocal: true,
        );
        return optimistic;
      }
      rethrow;
    }
  }

  @override
  Future<void> deleteNote(String noteId) async {
    final uid = _maybeClient?.auth.currentUser?.id ?? '';
    if (uid.isEmpty || noteId.isEmpty) {
      throw StateError('Sign in to delete this note.');
    }
    return _runSerialized(uid, () async {
      NoteModel? snapshot = await _offlineStore.findSnapshot(uid, noteId);
      snapshot ??= await _fetchSnapshot(uid, noteId);
      final now = DateTime.now();
      final op = PendingNoteOperation(
        opId: _randomId(16),
        kind: PendingNoteOpKind.softDelete,
        noteId: noteId,
        queuedAt: now,
        local: snapshot,
      );
      await _offlineStore.enqueue(uid, op);

      final active = await _offlineStore.loadCachedNotes(uid);
      await _offlineStore.saveCachedNotes(
        uid,
        active.where((n) => n.noteId != noteId).toList(),
      );
      if (snapshot != null) {
        final trash = await _offlineStore.loadCachedTrash(uid);
        final stamped = snapshot.deletedAt == null
            ? snapshot.copyWith(deletedAt: now)
            : snapshot;
        final nextTrash = [
          for (final n in trash)
            if (n.noteId != noteId) n,
          stamped,
        ]..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
        await _offlineStore.saveCachedTrash(uid, nextTrash);
      }
      _notifyLocalRefresh(
        userId: uid,
        localMutation: true,
        projectLocal: true,
      );
      var flushed = false;
      try {
        flushed = await _flushCoveringOp(uid, op.opId);
      } catch (_) {
        _notifyLocalRefresh(
          userId: uid,
          localMutation: true,
          projectLocal: true,
        );
        rethrow;
      }
      if (flushed) {
        _notifyLocalRefresh(
          userId: uid,
          coveredByFlushSeq: _flushSeqFor(uid),
        );
      }
    });
  }

  @override
  Future<void> restoreNote(String noteId) async {
    final uid = _maybeClient?.auth.currentUser?.id ?? '';
    if (uid.isEmpty || noteId.isEmpty) {
      throw StateError('Sign in to restore this note.');
    }
    return _runSerialized(uid, () async {
      NoteModel? snapshot = await _offlineStore.findSnapshot(uid, noteId);
      snapshot ??= await _fetchSnapshot(uid, noteId);
      final now = DateTime.now();
      final op = PendingNoteOperation(
        opId: _randomId(16),
        kind: PendingNoteOpKind.restore,
        noteId: noteId,
        queuedAt: now,
        local: snapshot,
      );
      await _offlineStore.enqueue(uid, op);

      final trash = await _offlineStore.loadCachedTrash(uid);
      await _offlineStore.saveCachedTrash(
        uid,
        trash.where((n) => n.noteId != noteId).toList(),
      );
      if (snapshot != null) {
        final active = await _offlineStore.loadCachedNotes(uid);
        final restored =
            snapshot.copyWith(clearDeletedAt: true, updatedAt: now);
        final nextActive = [
          for (final n in active)
            if (n.noteId != noteId) n,
          restored,
        ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        await _offlineStore.saveCachedNotes(uid, nextActive);
      }
      _notifyLocalRefresh(
        userId: uid,
        localMutation: true,
        projectLocal: true,
      );
      var flushed = false;
      try {
        flushed = await _flushCoveringOp(uid, op.opId);
      } catch (_) {
        _notifyLocalRefresh(
          userId: uid,
          localMutation: true,
          projectLocal: true,
        );
        rethrow;
      }
      if (flushed) {
        _notifyLocalRefresh(
          userId: uid,
          coveredByFlushSeq: _flushSeqFor(uid),
        );
      }
    });
  }

  /// Best-effort server snapshot so a restore keeps enough information even
  /// when the active cache no longer contains the note (owner can read own
  /// trashed rows). Returns null offline or when unauthorized.
  Future<NoteModel?> _fetchSnapshot(String uid, String noteId) async {
    try {
      final note = await getNoteById(noteId);
      if (note != null && note.userId == uid) return note;
      return note;
    } catch (err) {
      if (isConnectionFailure(err)) return null;
      return null;
    }
  }

  /// Flushes until [opId] is gone (applied) or definitively rejected.
  /// A flush that ends with the op still queued and no error means the device
  /// is offline (transient break) or the call joined an in-flight replay that
  /// started before the op was enqueued; retry covers the latter, and the
  /// bounded loop keeps offline queueing prompt instead of hanging.
  Future<bool> _flushCoveringOp(String uid, String opId) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      await flushOfflineOutbox(uid);
      final remaining = await _offlineStore.loadOutbox(uid);
      if (!remaining.any((op) => op.opId == opId)) return true;
      if (attempt == 2) return false;
    }
    return false;
  }

  Future<void> permanentlyDeleteNote(String noteId) async {
    await SupabaseService.invokeFunction(
      'note-sharing',
      {
        'action': 'deleteNote',
        'noteId': noteId,
      },
      clientOverride: _clientOverride,
    );
    _notifyLocalRefresh(
      userId: _maybeClient?.auth.currentUser?.id,
      localMutation: true,
    );
  }

  Stream<List<NoteModel>> watchDeletedNotes(String userId) {
    final client = _maybeClient;
    if (client == null || userId.isEmpty) {
      return Stream<List<NoteModel>>.value(const []);
    }

    late final StreamController<List<NoteModel>> controller;
    RealtimeChannel? channel;
    StreamSubscription<LibraryRefreshSignal>? localSub;
    var generation = 0;

    Future<void> emitCachedIfAvailable(int request) async {
      final cached = await _offlineStore.loadCachedTrash(userId);
      final outbox = await _offlineStore.loadOutbox(userId);
      if (request == generation &&
          client.auth.currentUser?.id == userId &&
          (cached.isNotEmpty || outbox.isNotEmpty) &&
          !controller.isClosed) {
        controller.add(_offlineStore.applyTrashOverlay(cached, outbox));
      }
    }

    Future<void> refresh() async {
      final request = ++generation;
      try {
        if (client.auth.currentUser?.id != userId) {
          if (!controller.isClosed) controller.add(const []);
          return;
        }
        await emitCachedIfAvailable(request);
        try {
          await flushOfflineOutbox(userId);
        } catch (_) {
          // Trash still refreshes from the server; rejected ops stay queued.
        }
        if (request != generation) return;
        if (client.auth.currentUser?.id != userId) {
          if (!controller.isClosed) controller.add(const []);
          return;
        }
        final rows = await fetchAllPages((start, end) => client
            .from('notes')
            .select()
            .eq('user_id', userId)
            .not('deleted_at', 'is', null)
            .order('note_id')
            .range(start, end));

        if (request != generation || client.auth.currentUser?.id != userId) {
          return;
        }
        final list = rows
            .map((r) => NoteModel.fromMap(Map<String, dynamic>.from(r)))
            .where((n) => n.deletedAt != null)
            .toList()
          ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));

        await _offlineStore.saveCachedTrash(userId, list);
        final outbox = await _offlineStore.loadOutbox(userId);
        final overlaid = _offlineStore.applyTrashOverlay(list, outbox);

        if (request == generation &&
            !controller.isClosed &&
            client.auth.currentUser?.id == userId) {
          controller.add(overlaid);
        }
      } catch (err) {
        if (isConnectionFailure(err)) {
          await emitCachedIfAvailable(request);
          return;
        }
        if (request == generation &&
            client.auth.currentUser?.id == userId &&
            !controller.isClosed) {
          controller.addError(err);
        }
      }
    }

    controller = StreamController<List<NoteModel>>(
      onListen: () {
        refresh();
        localSub = _localRefresh.stream
            .where((signal) => signal.appliesTo(userId))
            .listen((_) => refresh());
        channel = client
            .channel('notes-trash-$userId-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notes',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: userId,
              ),
              callback: (_) => refresh(),
            )
            .subscribe();
      },
      onCancel: () async {
        generation++;
        await localSub?.cancel();
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  Future<NoteModel?> getNoteById(String noteId) async {
    final client = _maybeClient;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null || noteId.isEmpty) return null;

    final row =
        await client.from('notes').select().eq('note_id', noteId).maybeSingle();
    if (row == null || client.auth.currentUser?.id != uid) return null;
    final model = NoteModel.fromMap(Map<String, dynamic>.from(row));
    if (model.userId != uid &&
        !model.liveMemberIds.contains(uid) &&
        !model.pendingSharedWithUserIds.contains(uid)) {
      return null;
    }
    if (model.userId == uid) return model;
    final fav = await client
        .from('user_favorites')
        .select('note_id')
        .eq('user_id', uid)
        .eq('note_id', noteId)
        .maybeSingle();
    if (client.auth.currentUser?.id != uid) return null;
    return model.copyWith(isFavorite: fav != null);
  }

  @override
  Stream<NoteModel?> watchNote(String noteId) => _watchNote(noteId);

  /// Pending invitations require current server authorization, including media.
  Stream<NoteModel?> watchSharedPreview(String noteId) =>
      _watchNote(noteId, allowOffline: false);

  Stream<NoteModel?> _watchNote(String noteId, {bool allowOffline = true}) {
    final client = _maybeClient;
    final uid = client?.auth.currentUser?.id;
    if (client == null || noteId.isEmpty) {
      return Stream<NoteModel?>.value(null);
    }

    late final StreamController<NoteModel?> controller;
    RealtimeChannel? channel;
    StreamSubscription<LibraryRefreshSignal>? localSub;
    StreamSubscription<AuthState>? authSub;
    Timer? pollTimer;
    var generation = 0;

    Future<void> refresh() async {
      final request = ++generation;
      try {
        final activeUid = client.auth.currentUser?.id;
        if (activeUid == null || activeUid != uid) {
          if (!controller.isClosed) controller.add(null);
          return;
        }
        final queuedBefore = allowOffline
            ? await _offlineStore.opsForNote(uid!, noteId)
            : const <PendingNoteOperation>[];
        var note = await getNoteById(noteId);
        if (queuedBefore.isNotEmpty &&
            (await _offlineStore.opsForNote(uid!, noteId)).length <
                queuedBefore.length) {
          // The queue drained while this row was loading, so the row may
          // predate the upload and would briefly hide the person's text.
          note = await getNoteById(noteId);
        }
        if (request != generation || client.auth.currentUser?.id != uid) return;
        // Pending-share previews must never revive cached or queued content
        // after server authorization has been lost.
        if (!allowOffline) {
          if (!controller.isClosed) {
            controller.add(note?.deletedAt == null ? note : null);
          }
          return;
        }
        if (note == null || note.deletedAt != null) {
          final outbox = await _offlineStore.loadOutbox(uid!);
          final pendingCreate = outbox.where((op) =>
              op.noteId == noteId && op.kind == PendingNoteOpKind.create);
          final draft = pendingCreate.isEmpty ? null : pendingCreate.last.local;
          if (request == generation &&
              client.auth.currentUser?.id == uid &&
              !controller.isClosed) {
            controller.add(draft);
          }
          return;
        }
        final outbox = await _offlineStore.loadOutbox(uid!);
        final overlay = _offlineStore.applyOutboxOverlay([note], outbox);
        if (request == generation &&
            client.auth.currentUser?.id == uid &&
            !controller.isClosed) {
          controller.add(overlay.where((n) => n.noteId == noteId).firstOrNull);
        }
      } catch (err) {
        if (allowOffline && isConnectionFailure(err) && uid != null) {
          final cache = await _offlineStore.loadLibraryCache(uid);
          final outbox = await _offlineStore.loadOutbox(uid);
          final overlay = _offlineStore.applyOutboxOverlay(
            cache.notes,
            outbox,
            hiddenDraftIds: cache.hiddenDraftIds,
          );
          if (request == generation &&
              client.auth.currentUser?.id == uid &&
              !controller.isClosed) {
            final note = overlay.where((n) => n.noteId == noteId).firstOrNull;
            if (note == null) {
              controller.addError(err);
            } else {
              controller.add(note);
            }
          }
          return;
        }
        if (request == generation &&
            client.auth.currentUser?.id == uid &&
            !controller.isClosed) {
          controller.addError(err);
        }
      }
    }

    controller = StreamController<NoteModel?>(
      onListen: () {
        refresh();
        localSub = _localRefresh.stream
            .where((signal) => uid != null && signal.appliesTo(uid))
            .listen((_) => refresh());
        authSub = client.auth.onAuthStateChange.listen((_) => refresh());
        pollTimer =
            Timer.periodic(const Duration(seconds: 30), (_) => refresh());
        channel = client
            .channel('note-doc-$noteId-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notes',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'note_id',
                value: noteId,
              ),
              callback: (_) => refresh(),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'user_favorites',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'note_id',
                value: noteId,
              ),
              callback: (_) => refresh(),
            )
            .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) refresh();
        });
      },
      onCancel: () async {
        await localSub?.cancel();
        await authSub?.cancel();
        pollTimer?.cancel();
        generation++;
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  /// Who is in a note right now. Everyone who asks about the same note shares
  /// one connection: its cards on three tabs, and the open note.
  Stream<List<Map<String, dynamic>>> watchPresence(String noteId) {
    final client = _maybeClient;
    if (client == null || noteId.isEmpty) {
      return Stream<List<Map<String, dynamic>>>.value(const []);
    }
    final key = (client, client.auth.currentUser?.id, noteId);
    return Stream.multi((listener) {
      final shared = _presence[key] ??= _SharedPresence();
      shared.join(listener, () => _openPresence(client, noteId),
          onEmpty: () => _presence.remove(key));
    });
  }

  static final _presence =
      <(SupabaseClient, String?, String), _SharedPresence>{};

  Stream<List<Map<String, dynamic>>> _openPresence(
      SupabaseClient client, String noteId) {

    late final StreamController<List<Map<String, dynamic>>> controller;
    RealtimeChannel? channel;
    Timer? expiryTimer;
    var cached = <Map<String, dynamic>>[];

    void emitActive() {
      if (controller.isClosed) return;
      final now = DateTime.now();
      controller.add(
        cached.where((entry) {
          final exp = entry['expiresAt'];
          return exp is DateTime && exp.isAfter(now);
        }).toList(),
      );
    }

    Future<void> refresh() async {
      try {
        final rows =
            await client.from('note_presence').select().eq('note_id', noteId);
        cached = rows.map((raw) {
          final r = Map<String, dynamic>.from(raw);
          return <String, dynamic>{
            'userId': r['user_id']?.toString() ?? '',
            'name': r['name']?.toString() ?? '',
            'typing': r['typing'] == true,
            'expiresAt': DateTime.tryParse(r['expires_at']?.toString() ?? ''),
          };
        }).toList();
        emitActive();
      } catch (_) {
        cached = const [];
        emitActive();
      }
    }

    controller = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        refresh();
        expiryTimer = Timer.periodic(
          const Duration(seconds: 5),
          (_) => emitActive(),
        );
        channel = client
            .channel('note-presence-$noteId-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'note_presence',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'note_id',
                value: noteId,
              ),
              callback: (_) => refresh(),
            )
            .subscribe();
      },
      onCancel: () async {
        expiryTimer?.cancel();
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  Future<void> updatePresence(
    String noteId,
    String userId,
    String name, {
    bool typing = false,
  }) async {
    final client = _maybeClient;
    if (client == null || noteId.isEmpty || userId.isEmpty) return;
    await client.from('note_presence').upsert(
      {
        'note_id': noteId,
        'user_id': userId,
        'name': name,
        'typing': typing,
        'expires_at': DateTime.now()
            .add(const Duration(seconds: 45))
            .toUtc()
            .toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'note_id,user_id',
    );
  }

  Future<void> leavePresence(String noteId, String userId) async {
    final client = _maybeClient;
    if (client == null || noteId.isEmpty || userId.isEmpty) return;
    await client
        .from('note_presence')
        .delete()
        .eq('note_id', noteId)
        .eq('user_id', userId);
  }

  Future<void> _applyFavoriteOnline({
    required SupabaseClient client,
    required String uid,
    required NoteModel note,
    required bool targetFavorite,
  }) async {
    if (note.userId == uid) {
      await client
          .from('notes')
          .update({'is_favorite': targetFavorite}).eq('note_id', note.noteId);
    } else {
      if (!targetFavorite) {
        await client
            .from('user_favorites')
            .delete()
            .eq('user_id', uid)
            .eq('note_id', note.noteId);
      } else {
        await client.from('user_favorites').upsert(
          {
            'user_id': uid,
            'note_id': note.noteId,
          },
          onConflict: 'user_id,note_id',
        );
      }
    }
  }

  Future<void> toggleFavorite(NoteModel note) async {
    final uid = _maybeClient?.auth.currentUser?.id;
    if (uid == null) throw StateError('Sign in to favorite a note.');
    final target = !note.isFavorite;

    try {
      await _applyFavoriteOnline(
        client: _client,
        uid: uid,
        note: note,
        targetFavorite: target,
      );
      _notifyLocalRefresh(
        userId: uid,
        localMutation: true,
      );
    } catch (err) {
      if (isConnectionFailure(err)) {
        await _offlineStore.enqueue(
          uid,
          PendingNoteOperation(
            opId: _randomId(16),
            kind: PendingNoteOpKind.toggleFavorite,
            noteId: note.noteId,
            queuedAt: DateTime.now(),
            local: note,
            favoriteValue: target,
          ),
        );
        _notifyLocalRefresh(
          userId: uid,
          localMutation: true,
          projectLocal: true,
        );
        return;
      }
      rethrow;
    }
  }

  Future<void> shareNote({
    required NoteModel note,
    required String targetUserId,
    String? ownerName,
    String? ownerEmail,
  }) async {
    await SupabaseService.invokeFunction(
      'note-sharing',
      {
        'action': 'queueNoteCopy',
        'noteId': note.noteId,
        'targetUserId': targetUserId,
      },
      clientOverride: _clientOverride,
    );
    _notifyLocalRefresh(
      userId: _maybeClient?.auth.currentUser?.id,
      localMutation: true,
    );
  }

  Future<void> setLiveRole(
    String noteId,
    String targetUserId,
    String? role,
  ) async {
    await SupabaseService.invokeFunction(
      'note-sharing',
      {
        'action': 'setLiveRole',
        'noteId': noteId,
        'targetUserId': targetUserId,
        'role': role ?? 'none',
      },
      clientOverride: _clientOverride,
    );
    _notifyLocalRefresh(
      userId: _maybeClient?.auth.currentUser?.id,
      localMutation: true,
    );
  }

  Stream<List<NoteModel>> watchPendingSharedNotes(String userId) {
    final client = _maybeClient;
    if (client == null || userId.isEmpty) {
      return Stream<List<NoteModel>>.value(const []);
    }

    late final StreamController<List<NoteModel>> controller;
    RealtimeChannel? channel;
    StreamSubscription<LibraryRefreshSignal>? localSub;
    var generation = 0;

    Future<void> refresh() async {
      final request = ++generation;
      try {
        if (client.auth.currentUser?.id != userId) {
          if (!controller.isClosed) controller.add(const []);
          return;
        }
        final rows = await fetchAllPages((start, end) => client
            .from('notes')
            .select()
            .contains('pending_shared_with_user_ids', [userId])
            .isFilter('deleted_at', null)
            .order('note_id')
            .range(start, end));

        if (request != generation || client.auth.currentUser?.id != userId) {
          return;
        }
        final notes = rows
            .map((r) => NoteModel.fromMap(Map<String, dynamic>.from(r)))
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

        await _offlineStore.saveCachedPendingShares(userId, notes);
        if (request == generation &&
            client.auth.currentUser?.id == userId &&
            !controller.isClosed) {
          controller.add(notes);
        }
      } catch (err) {
        if (isConnectionFailure(err)) {
          final cached = await _offlineStore.loadCachedPendingShares(userId);
          if (request == generation &&
              client.auth.currentUser?.id == userId &&
              !controller.isClosed) {
            controller.add(cached);
          }
          return;
        }
        if (request == generation &&
            client.auth.currentUser?.id == userId &&
            !controller.isClosed) {
          controller.addError(err);
        }
      }
    }

    controller = StreamController<List<NoteModel>>(
      onListen: () {
        refresh();
        localSub = _localRefresh.stream
            .where((signal) => signal.appliesTo(userId))
            .listen((_) => refresh());
        channel = client
            .channel('notes-pending-$userId-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notes',
              callback: (_) => refresh(),
            )
            .subscribe();
      },
      onCancel: () async {
        generation++;
        await localSub?.cancel();
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  Future<void> acceptShare(
    String noteId,
    String userId, {
    String ownerName = '',
    String ownerEmail = '',
  }) async {
    await SupabaseService.invokeFunction(
      'note-sharing',
      {
        'action': 'acceptNoteCopy',
        'noteId': noteId,
      },
      clientOverride: _clientOverride,
    );
    _notifyLocalRefresh(
      userId: userId,
      localMutation: true,
    );
  }

  Future<void> declineShare(String noteId, String userId) async {
    await _client.rpc(
      'decline_note_share',
      params: {'p_note_id': noteId},
    );
    _notifyLocalRefresh(
      userId: userId,
      localMutation: true,
    );
  }
}

class OfflineSyncException implements Exception {
  const OfflineSyncException(this.pendingCount, [this.cause]);
  final int pendingCount;
  final Object? cause;

  @override
  String toString() =>
      '$pendingCount offline change(s) need review. Your drafts are kept on this device; restore access or resolve the conflict before syncing again.';
}

/// One presence connection with any number of listeners. It opens for the
/// first and closes after the last.
class _SharedPresence {
  final _listeners = <MultiStreamController<List<Map<String, dynamic>>>>{};
  StreamSubscription<List<Map<String, dynamic>>>? _source;
  List<Map<String, dynamic>>? _last;

  void join(MultiStreamController<List<Map<String, dynamic>>> listener,
      Stream<List<Map<String, dynamic>>> Function() open,
      {required void Function() onEmpty}) {
    _listeners.add(listener);
    listener.onCancel = () async {
      _listeners.remove(listener);
      if (_listeners.isNotEmpty) return;
      onEmpty();
      await _source?.cancel();
    };
    final last = _last;
    if (last != null) listener.add(last);
    _source ??= open().listen((people) {
      // It is checked every few seconds. Only a change is worth a redraw.
      if (const DeepCollectionEquality().equals(people, _last)) return;
      _last = people;
      for (final listener in _listeners.toList()) {
        listener.add(people);
      }
    });
  }
}
