import 'dart:async';
import 'dart:convert';

import '../models/note_model.dart';
import '../services/offline_note_store.dart';

/// Account-scoped refresh notification routed from local mutations or lifecycle
/// recovery into the single-owner Library synchronization session.
class LibraryRefreshSignal {
  const LibraryRefreshSignal({
    this.userId,
    this.localMutation = false,
    this.projectLocal = false,
    this.coveredByFlushSeq,
  });

  /// Target account, or `null` for an account-agnostic trigger (e.g. resume).
  final String? userId;

  /// True when a local write mutated notes or outbox state for [userId].
  final bool localMutation;

  /// True when durable local cache/outbox changed and should be projected to
  /// listeners immediately without waiting for active network reads.
  final bool projectLocal;

  /// When set, this signal only confirms that outbox replay completed through
  /// [coveredByFlushSeq]; an active or completed remote read that started at
  /// or after that sequence already observes the flushed state.
  final int? coveredByFlushSeq;

  bool appliesTo(String targetUserId) =>
      userId == null || userId == targetUserId;
}

typedef LibraryAuthSubscribe = StreamSubscription<dynamic> Function(
  void Function({required bool isInitialSession}) onAuthEvent,
);

typedef LibraryRealtimeAttach = Future<void> Function() Function(
  void Function() onRemoteChange,
  void Function() onSubscribed,
);

/// Single owner for Library refresh admission, single-flight coalescing,
/// trailing reconciliation, snapshot ordering, immediate offline projection,
/// revocation visibility, account isolation, and periodic recovery.
class LibrarySyncSession {
  LibrarySyncSession({
    required this.userId,
    required OfflineNoteStore offlineStore,
    required String? Function() currentUserId,
    required Future<void> Function(String userId) flushOutbox,
    required int Function(String userId) currentFlushSeq,
    required Future<List<NoteModel>> Function(String userId)
        fetchRemoteSnapshot,
    required bool Function(Object error) isTransientOfflineError,
    required bool Function(Object error) isOfflineSyncError,
    required Stream<LibraryRefreshSignal> localRefreshStream,
    required LibraryAuthSubscribe subscribeAuth,
    required LibraryRealtimeAttach attachRealtime,
    Duration pollInterval = const Duration(seconds: 30),
  })  : _offlineStore = offlineStore,
        _currentUserId = currentUserId,
        _flushOutbox = flushOutbox,
        _currentFlushSeq = currentFlushSeq,
        _fetchRemoteSnapshot = fetchRemoteSnapshot,
        _isTransientOfflineError = isTransientOfflineError,
        _isOfflineSyncError = isOfflineSyncError,
        _localRefreshStream = localRefreshStream,
        _subscribeAuth = subscribeAuth,
        _attachRealtime = attachRealtime,
        _pollInterval = pollInterval {
    _controller = StreamController<List<NoteModel>>(
      onListen: _onListen,
      onCancel: _onCancel,
    );
  }

  final String userId;
  final OfflineNoteStore _offlineStore;
  final String? Function() _currentUserId;
  final Future<void> Function(String userId) _flushOutbox;
  final int Function(String userId) _currentFlushSeq;
  final Future<List<NoteModel>> Function(String userId) _fetchRemoteSnapshot;
  final bool Function(Object error) _isTransientOfflineError;
  final bool Function(Object error) _isOfflineSyncError;
  final Stream<LibraryRefreshSignal> _localRefreshStream;
  final LibraryAuthSubscribe _subscribeAuth;
  final LibraryRealtimeAttach _attachRealtime;
  final Duration _pollInterval;

  late final StreamController<List<NoteModel>> _controller;
  StreamSubscription<LibraryRefreshSignal>? _localSub;
  StreamSubscription<dynamic>? _authSub;
  Timer? _pollTimer;
  Future<void> Function()? _detachRealtime;

  bool _disposed = false;
  bool _running = false;
  bool _scheduled = false;
  bool _pendingRefresh = false;
  bool _initialUserMatched = false;

  int _epoch = 0;
  int _mutationEpoch = 0;
  int _projectionSeq = 0;
  int _snapshotSeq = 0;

  int? _activeReadFlushSeq;
  int _lastCompletedFlushSeq = -1;

  bool _hasAuthoritativeSnapshot = false;
  Set<String> _lastAuthorizedIds = const {};
  List<NoteModel>? _lastPersistedNotes;
  int _lastPersistedStoreVersion = -1;
  List<NoteModel>? _lastEmittedNotes;
  bool _lastEventWasError = false;

  Stream<List<NoteModel>> get stream => _controller.stream;

  void _onListen() {
    _initialUserMatched = _currentUserId() == userId;

    // Emit durable local state immediately before awaiting network sync, then
    // schedule the first authoritative refresh.
    _projectLocalNow().whenComplete(() {
      if (!_disposed) requestRefresh();
    });

    _localSub = _localRefreshStream
        .where((signal) => signal.appliesTo(userId))
        .listen((signal) {
      requestRefresh(
        localMutation: signal.localMutation,
        projectLocal: signal.projectLocal,
        coveredByFlushSeq: signal.coveredByFlushSeq,
      );
    });

    _authSub = _subscribeAuth(({required bool isInitialSession}) {
      if (_disposed) return;
      if (_currentUserId() != userId) {
        _invalidateAndEmitEmpty();
        return;
      }
      if (isInitialSession && _initialUserMatched) {
        return;
      }
      _initialUserMatched = true;
      requestRefresh();
    });

    _pollTimer = Timer.periodic(_pollInterval, (_) => requestRefresh());

    _detachRealtime = _attachRealtime(
      () => requestRefresh(),
      () => requestRefresh(),
    );
  }

  Future<void> _onCancel() async {
    _disposed = true;
    _epoch++;
    _pendingRefresh = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _localSub?.cancel();
    _localSub = null;
    await _authSub?.cancel();
    _authSub = null;
    final detach = _detachRealtime;
    _detachRealtime = null;
    if (detach != null) {
      await detach();
    }
  }

  void requestRefresh({
    bool localMutation = false,
    bool projectLocal = false,
    int? coveredByFlushSeq,
  }) {
    if (_disposed) return;
    if (_currentUserId() != userId) {
      _invalidateAndEmitEmpty();
      return;
    }

    if (localMutation) {
      _mutationEpoch++;
    }

    if (projectLocal) {
      _projectLocalNow();
    }

    if (coveredByFlushSeq != null && !localMutation && !projectLocal) {
      final activeSeq = _activeReadFlushSeq;
      if (activeSeq != null && activeSeq >= coveredByFlushSeq) {
        return;
      }
      if (!_running &&
          !_scheduled &&
          _lastCompletedFlushSeq >= coveredByFlushSeq) {
        return;
      }
    }

    _pendingRefresh = true;
    if (!_running && !_scheduled) {
      _scheduled = true;
      scheduleMicrotask(_drainLoop);
    }
  }

  void _invalidateAndEmitEmpty() {
    _epoch++;
    _pendingRefresh = false;
    _activeReadFlushSeq = null;
    _lastPersistedNotes = null;
    _lastPersistedStoreVersion = -1;
    _lastEmittedNotes = const [];
    _lastEventWasError = false;
    if (!_controller.isClosed) {
      _controller.add(const []);
    }
  }

  Future<void> _projectLocalNow({int? expectedEpoch}) async {
    final projEpoch = expectedEpoch ?? _epoch;
    final projSeq = ++_projectionSeq;
    final startSnapshotSeq = _snapshotSeq;
    try {
      final cache = await _offlineStore.loadLibraryCache(userId);
      final cached = cache.notes;
      final outbox = await _offlineStore.loadOutbox(userId);
      if (_disposed ||
          projEpoch != _epoch ||
          projSeq != _projectionSeq ||
          startSnapshotSeq != _snapshotSeq ||
          _currentUserId() != userId ||
          _controller.isClosed) {
        return;
      }
      if (cached.isEmpty && outbox.isEmpty) return;

      final List<PendingNoteOperation> visibleOutbox;
      if (_hasAuthoritativeSnapshot) {
        final allowedIds = {
          ..._lastAuthorizedIds,
          for (final note in cached) note.noteId,
        };
        visibleOutbox = outbox
            .where((op) =>
                op.kind == PendingNoteOpKind.create ||
                allowedIds.contains(op.noteId))
            .toList();
      } else {
        visibleOutbox = outbox;
      }

      final projected = _offlineStore.applyOutboxOverlay(
        cached,
        visibleOutbox,
        hiddenDraftIds: cache.hiddenDraftIds,
      );
      if (_lastEmittedNotes != null &&
          !_lastEventWasError &&
          sameNoteSnapshot(_lastEmittedNotes!, projected)) {
        return;
      }
      _lastEmittedNotes = List<NoteModel>.unmodifiable(projected);
      _lastEventWasError = false;
      _controller.add(projected);
    } catch (_) {
      // Optimistic local projection is best-effort; authoritative fetch follows.
    }
  }

  Future<void> _drainLoop() async {
    _scheduled = false;
    if (_running || _disposed) return;
    _running = true;

    List<NoteModel>? deferredSnapshot;
    int? deferredStoreVersion;
    int? deferredMutationEpoch;
    int? deferredFlushSeq;
    Object? deferredSyncError;
    var deferredPasses = 0;
    var cycleEpoch = _epoch;

    try {
      while (_pendingRefresh && !_disposed) {
        cycleEpoch = _epoch;
        final cycleMutationEpoch = _mutationEpoch;
        _pendingRefresh = false;

        if (_currentUserId() != userId) {
          _invalidateAndEmitEmpty();
          break;
        }

        // Phase 1: Replay pending offline operations before remote reads.
        Object? syncError;
        try {
          await _flushOutbox(userId);
        } catch (err) {
          if (_isOfflineSyncError(err)) {
            syncError = err;
          } else {
            if (_disposed || cycleEpoch != _epoch) break;
            if (_currentUserId() != userId) {
              _invalidateAndEmitEmpty();
              break;
            }
            if (_isTransientOfflineError(err)) {
              await _projectLocalNow(expectedEpoch: cycleEpoch);
              break;
            }
            _lastEventWasError = true;
            if (!_controller.isClosed) _controller.addError(err);
            break;
          }
        }

        if (_disposed || cycleEpoch != _epoch) break;
        if (_currentUserId() != userId) {
          _invalidateAndEmitEmpty();
          break;
        }

        // If a local mutation arrived while outbox replay was running, replay
        // the newly queued op before issuing a remote snapshot fetch.
        if (cycleMutationEpoch != _mutationEpoch) {
          _pendingRefresh = true;
          continue;
        }

        // Non-mutation triggers that arrived before we issue the remote read
        // are already covered by the read about to start.
        if (_pendingRefresh) {
          _pendingRefresh = false;
        }

        final readStartStoreVersion = _offlineStore.libraryVersionFor(userId);
        final readStartFlushSeq = _currentFlushSeq(userId);
        _activeReadFlushSeq = readStartFlushSeq;

        // Phase 2: Authoritative remote read (single-flight per stream).
        List<NoteModel> sorted;
        try {
          sorted = await _fetchRemoteSnapshot(userId);
        } catch (err) {
          _activeReadFlushSeq = null;
          if (_disposed || cycleEpoch != _epoch) break;
          if (_currentUserId() != userId) {
            _invalidateAndEmitEmpty();
            break;
          }
          if (_isTransientOfflineError(err)) {
            if (deferredSnapshot != null &&
                deferredMutationEpoch == _mutationEpoch &&
                deferredStoreVersion ==
                    _offlineStore.libraryVersionFor(userId)) {
              await _publishAuthoritative(
                cycleEpoch: cycleEpoch,
                cycleMutationEpoch: deferredMutationEpoch!,
                readStartStoreVersion: deferredStoreVersion!,
                sorted: deferredSnapshot,
                syncError: deferredSyncError,
                completedFlushSeq: deferredFlushSeq ?? readStartFlushSeq,
              );
              deferredSnapshot = null;
              deferredSyncError = null;
            } else {
              await _projectLocalNow(expectedEpoch: cycleEpoch);
            }
            break;
          }
          _lastEventWasError = true;
          if (!_controller.isClosed) {
            _controller.addError(err);
          }
          break;
        } finally {
          _activeReadFlushSeq = null;
        }

        if (_disposed || cycleEpoch != _epoch) break;
        if (_currentUserId() != userId) {
          _invalidateAndEmitEmpty();
          break;
        }

        // Discard snapshots invalidated by a local write/outbox mutation while
        // the remote read was in flight so cache never regresses.
        if (cycleMutationEpoch != _mutationEpoch ||
            readStartStoreVersion != _offlineStore.libraryVersionFor(userId)) {
          deferredSnapshot = null;
          deferredSyncError = null;
          deferredPasses = 0;
          _pendingRefresh = true;
          continue;
        }

        // Coalesce burst cache writes: if a remote event arrived while this
        // read was active, run the trailing reconciliation pass before writing
        // cache (bounded to one deferred pass to prevent starvation).
        if (_pendingRefresh && deferredPasses < 1) {
          deferredSnapshot = sorted;
          deferredStoreVersion = readStartStoreVersion;
          deferredMutationEpoch = cycleMutationEpoch;
          deferredFlushSeq = readStartFlushSeq;
          deferredSyncError = syncError;
          deferredPasses++;
          continue;
        }

        deferredSnapshot = null;
        deferredSyncError = null;
        deferredPasses = 0;

        final published = await _publishAuthoritative(
          cycleEpoch: cycleEpoch,
          cycleMutationEpoch: cycleMutationEpoch,
          readStartStoreVersion: readStartStoreVersion,
          sorted: sorted,
          syncError: syncError,
          completedFlushSeq: readStartFlushSeq,
        );
        if (!published && !_disposed && cycleEpoch == _epoch) {
          _pendingRefresh = true;
          continue;
        }
      }
    } catch (error, stack) {
      if (!_disposed && cycleEpoch == _epoch && !_controller.isClosed) {
        if (_currentUserId() != userId) {
          _invalidateAndEmitEmpty();
        } else {
          _lastEventWasError = true;
          _controller.addError(error, stack);
        }
      }
    } finally {
      _running = false;
      _activeReadFlushSeq = null;
      if (_pendingRefresh && !_disposed && !_scheduled) {
        _scheduled = true;
        scheduleMicrotask(_drainLoop);
      }
    }
  }

  Future<bool> _publishAuthoritative({
    required int cycleEpoch,
    required int cycleMutationEpoch,
    required int readStartStoreVersion,
    required List<NoteModel> sorted,
    required Object? syncError,
    required int completedFlushSeq,
  }) async {
    final outbox = await _offlineStore.loadOutbox(userId);
    if (_disposed ||
        cycleEpoch != _epoch ||
        _currentUserId() != userId ||
        cycleMutationEpoch != _mutationEpoch ||
        readStartStoreVersion != _offlineStore.libraryVersionFor(userId)) {
      return false;
    }

    final shouldWriteCache = _lastPersistedNotes == null ||
        _lastPersistedStoreVersion != readStartStoreVersion ||
        !sameNoteSnapshot(_lastPersistedNotes!, sorted);

    final authorizedIds = {for (final note in sorted) note.noteId};
    final visibleOutbox = <PendingNoteOperation>[];
    final hiddenDraftIds = <String>{};
    for (final op in outbox) {
      if (op.kind == PendingNoteOpKind.create ||
          authorizedIds.contains(op.noteId)) {
        visibleOutbox.add(op);
      } else {
        hiddenDraftIds.add(op.noteId);
      }
    }
    if (shouldWriteCache) {
      final expectedPostWriteVersion = readStartStoreVersion + 1;
      await _offlineStore.saveCachedNotes(
        userId,
        sorted,
        hiddenDraftIds: hiddenDraftIds,
      );
      if (_disposed || cycleEpoch != _epoch || _currentUserId() != userId) {
        return false;
      }
      if (cycleMutationEpoch != _mutationEpoch ||
          _offlineStore.libraryVersionFor(userId) != expectedPostWriteVersion) {
        _lastPersistedNotes = null;
        _lastPersistedStoreVersion = -1;
        return false;
      }
      _lastPersistedNotes = List<NoteModel>.unmodifiable(sorted);
      _lastPersistedStoreVersion = expectedPostWriteVersion;
    }

    _hasAuthoritativeSnapshot = true;
    _lastAuthorizedIds = authorizedIds;
    if (completedFlushSeq > _lastCompletedFlushSeq) {
      _lastCompletedFlushSeq = completedFlushSeq;
    }

    final overlaid = _offlineStore.applyOutboxOverlay(sorted, visibleOutbox);

    _snapshotSeq++;
    final shouldEmit = _lastEmittedNotes == null ||
        _lastEventWasError ||
        syncError != null ||
        !sameNoteSnapshot(_lastEmittedNotes!, overlaid);

    if (!_controller.isClosed) {
      if (shouldEmit) {
        _lastEmittedNotes = List<NoteModel>.unmodifiable(overlaid);
        _lastEventWasError = syncError != null;
        _controller.add(overlaid);
      }
      if (syncError != null) {
        _lastEventWasError = true;
        _controller.addError(syncError);
      }
    }
    return true;
  }
}

/// Deep structural equality for ordered Library note snapshots.
bool sameNoteSnapshot(List<NoteModel> a, List<NoteModel> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_sameNote(a[i], b[i])) return false;
  }
  return true;
}

bool _sameNote(NoteModel a, NoteModel b) {
  if (identical(a, b)) return true;
  return a.noteId == b.noteId &&
      a.userId == b.userId &&
      a.ownerName == b.ownerName &&
      a.ownerEmail == b.ownerEmail &&
      a.title == b.title &&
      a.content == b.content &&
      a.category == b.category &&
      a.color == b.color &&
      a.isFavorite == b.isFavorite &&
      a.revision == b.revision &&
      a.sourceOwnerId == b.sourceOwnerId &&
      a.sourceNoteId == b.sourceNoteId &&
      a.createdAt == b.createdAt &&
      a.updatedAt == b.updatedAt &&
      a.deletedAt == b.deletedAt &&
      _sameStringList(a.liveMemberIds, b.liveMemberIds) &&
      _sameStringMap(a.liveRoles, b.liveRoles) &&
      _sameStringList(a.sharedWithUserIds, b.sharedWithUserIds) &&
      _sameStringList(a.pendingSharedWithUserIds, b.pendingSharedWithUserIds) &&
      _sameAttachments(a.attachments, b.attachments);
}

bool _sameStringList(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameStringMap(Map<String, String> a, Map<String, String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

bool _sameAttachments(
  List<Map<String, dynamic>> a,
  List<Map<String, dynamic>> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  if (a.isEmpty) return true;
  return jsonEncode(a) == jsonEncode(b);
}
