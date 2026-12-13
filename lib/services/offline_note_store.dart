import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/note_model.dart';

enum PendingNoteOpKind {
  create,
  saveCollaborative,
  softDelete,
  restore,
  toggleFavorite,
}

/// A queued write is either still waiting for the server or was rejected and
/// needs a person to choose retry, copy or discard.
enum PendingNoteOpState { queued, rejected }

class PendingNoteOperation {
  const PendingNoteOperation({
    required this.opId,
    required this.kind,
    required this.noteId,
    required this.queuedAt,
    this.local,
    this.base,
    this.favoriteValue,
    this.state = PendingNoteOpState.queued,
    this.lastError,
  });

  final String opId;
  final PendingNoteOpKind kind;
  final String noteId;
  final DateTime queuedAt;
  final NoteModel? local;
  final NoteModel? base;
  final bool? favoriteValue;
  final PendingNoteOpState state;

  /// Friendly text for the person, never a raw exception. Set when rejected.
  final String? lastError;

  bool get rejected => state == PendingNoteOpState.rejected;

  PendingNoteOperation copyWith({
    PendingNoteOpState? state,
    String? lastError,
    bool clearError = false,
  }) {
    return PendingNoteOperation(
      opId: opId,
      kind: kind,
      noteId: noteId,
      queuedAt: queuedAt,
      local: local,
      base: base,
      favoriteValue: favoriteValue,
      state: state ?? this.state,
      lastError: clearError ? null : lastError ?? this.lastError,
    );
  }

  factory PendingNoteOperation.fromJson(Map<String, dynamic> json) {
    return PendingNoteOperation(
      opId: json['opId'] as String? ?? '',
      kind: PendingNoteOpKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => PendingNoteOpKind.saveCollaborative,
      ),
      noteId: json['noteId'] as String? ?? '',
      queuedAt: DateTime.tryParse(json['queuedAt'] as String? ?? '') ??
          DateTime.now(),
      local: json['local'] is Map
          ? NoteModel.fromMap(Map<String, dynamic>.from(json['local'] as Map))
          : null,
      base: json['base'] is Map
          ? NoteModel.fromMap(Map<String, dynamic>.from(json['base'] as Map))
          : null,
      favoriteValue: json['favoriteValue'] as bool?,
      state: PendingNoteOpState.values.firstWhere(
        (s) => s.name == json['state'],
        orElse: () => PendingNoteOpState.queued,
      ),
      lastError: json['lastError'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'opId': opId,
      'kind': kind.name,
      'noteId': noteId,
      'queuedAt': queuedAt.toUtc().toIso8601String(),
      if (local != null) 'local': local!.toMap(),
      if (base != null) 'base': base!.toMap(),
      if (favoriteValue != null) 'favoriteValue': favoriteValue,
      if (state != PendingNoteOpState.queued) 'state': state.name,
      if (lastError != null) 'lastError': lastError,
    };
  }
}

/// Per-account local read cache and durable offline pending-write outbox.
/// Isolates cached notes and pending mutations strictly by `userId`.
class OfflineNoteStore {
  const OfflineNoteStore();

  // Shared across repository/store instances: the editor and library use the
  // same per-account preference value.
  static final Map<String, Future<void>> _mutations = {};
  static final Map<String, int> _libraryVersions = {};

  /// Queued, not yet uploaded writes per account. Updated whenever the outbox
  /// is read or written, so the UI can say when changes are waiting to sync.
  static final pendingWrites = ValueNotifier<Map<String, int>>(const {});

  /// Outbox state per note id and account, so the editor can say "Waiting to
  /// sync" or "Needs attention" without guessing from a transient error.
  static final pendingNotes =
      ValueNotifier<Map<String, Map<String, PendingNoteOpState>>>(const {});

  /// Rejected writes per account, for an honest banner count.
  static final rejectedWrites = ValueNotifier<Map<String, int>>(const {});

  static PendingNoteOpState? statusFor(String uid, String noteId) =>
      pendingNotes.value[uid]?[noteId];

  static void _publishPending(String uid, int count) {
    final current = pendingWrites.value;
    if ((current[uid] ?? 0) == count) return;
    final next = Map<String, int>.of(current);
    if (count == 0) {
      next.remove(uid);
    } else {
      next[uid] = count;
    }
    pendingWrites.value = Map.unmodifiable(next);
  }

  static void _publishStatus(String uid, List<PendingNoteOperation> operations) {
    final next = <String, PendingNoteOpState>{};
    var rejected = 0;
    for (final op in operations) {
      if (op.noteId.isEmpty) continue;
      final current = next[op.noteId];
      if (op.rejected || current == null) {
        next[op.noteId] = op.state;
      }
      if (op.rejected) rejected++;
    }
    final all = Map<String, Map<String, PendingNoteOpState>>.of(
        pendingNotes.value);
    if (next.isEmpty) {
      all.remove(uid);
    } else {
      all[uid] = Map.unmodifiable(next);
    }
    pendingNotes.value = Map.unmodifiable(all);
    final counts = Map<String, int>.of(rejectedWrites.value);
    if (rejected == 0) {
      counts.remove(uid);
    } else {
      counts[uid] = rejected;
    }
    rejectedWrites.value = Map.unmodifiable(counts);
  }

  /// Monotonic per-account revision incremented synchronously whenever active
  /// notes cache, outbox, or account state is queued for mutation.
  int libraryVersionFor(String uid) => _libraryVersions[uid] ?? 0;

  void _bumpLibraryVersion(String uid) {
    if (uid.isEmpty) return;
    _libraryVersions[uid] = (_libraryVersions[uid] ?? 0) + 1;
  }

  Future<void> _mutate(String uid, Future<void> Function() action) {
    final previous = _mutations[uid] ?? Future<void>.value();
    final result = Completer<void>();
    late final Future<void> next;
    next = previous.then((_) async {
      try {
        await action();
        result.complete();
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    }).whenComplete(() {
      if (identical(_mutations[uid], next)) _mutations.remove(uid);
    });
    _mutations[uid] = next;
    return result.future;
  }

  String _notesKey(String uid) => 'noted.cache.notes.$uid';
  String _pendingSharesKey(String uid) => 'noted.cache.pending.$uid';
  String _outboxKey(String uid) => 'noted.outbox.notes.$uid';
  String _trashKey(String uid) => 'noted.cache.trash.$uid';

  ({List<dynamic> notes, Set<String> hiddenDraftIds}) _decodeLibraryCache(
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) return (notes: [], hiddenDraftIds: {});
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return (notes: decoded, hiddenDraftIds: {});
      final cache = decoded as Map<String, dynamic>;
      return (
        notes: cache['notes'] as List,
        hiddenDraftIds:
            (cache['hiddenDraftIds'] as List).whereType<String>().toSet(),
      );
    } catch (_) {
      return (notes: [], hiddenDraftIds: {});
    }
  }

  Future<({List<NoteModel> notes, Set<String> hiddenDraftIds})>
      loadLibraryCache(
    String uid,
  ) async {
    if (uid.isEmpty) {
      return (notes: const <NoteModel>[], hiddenDraftIds: const <String>{});
    }
    final prefs = await SharedPreferences.getInstance();
    final cache = _decodeLibraryCache(prefs.getString(_notesKey(uid)));
    try {
      final notes = cache.notes
          .whereType<Map>()
          .map((e) => NoteModel.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      return (notes: notes, hiddenDraftIds: cache.hiddenDraftIds);
    } catch (_) {
      return (notes: const <NoteModel>[], hiddenDraftIds: cache.hiddenDraftIds);
    }
  }

  Future<List<NoteModel>> loadCachedNotes(String uid) async =>
      (await loadLibraryCache(uid)).notes;

  Future<void> saveCachedNotes(
    String uid,
    List<NoteModel> notes, {
    Set<String>? hiddenDraftIds,
  }) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () async {
      final prefs = await SharedPreferences.getInstance();
      final key = _notesKey(uid);
      final previous = prefs.getString(key);
      final hidden =
          hiddenDraftIds ?? _decodeLibraryCache(previous).hiddenDraftIds;
      final encoded = jsonEncode({
        'notes': notes.map((n) => n.toMap()).toList(),
        'hiddenDraftIds': hidden.toList()..sort(),
      });
      if (!await prefs.setString(key, encoded)) {
        throw StateError('Could not save the Library cache.');
      }
    });
  }

  Future<List<NoteModel>> loadCachedPendingShares(String uid) async {
    if (uid.isEmpty) return const [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingSharesKey(uid));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => NoteModel.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCachedPendingShares(String uid, List<NoteModel> notes) {
    if (uid.isEmpty) return Future<void>.value();
    return _mutate(uid, () => _writeCachedPendingShares(uid, notes));
  }

  Future<void> _writeCachedPendingShares(
      String uid, List<NoteModel> notes) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(notes.map((n) => n.toMap()).toList());
    final key = _pendingSharesKey(uid);
    if (prefs.getString(key) == encoded) return;
    await prefs.setString(key, encoded);
  }

  Future<List<NoteModel>> loadCachedTrash(String uid) async {
    if (uid.isEmpty) return const [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_trashKey(uid));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => NoteModel.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCachedTrash(String uid, List<NoteModel> notes) {
    if (uid.isEmpty) return Future<void>.value();
    return _mutate(uid, () => _writeCachedTrash(uid, notes));
  }

  Future<void> _writeCachedTrash(String uid, List<NoteModel> notes) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(notes.map((n) => n.toMap()).toList());
    final key = _trashKey(uid);
    if (prefs.getString(key) == encoded) return;
    await prefs.setString(key, encoded);
  }

  Future<List<PendingNoteOperation>> loadOutbox(String uid) async {
    if (uid.isEmpty) return const [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_outboxKey(uid));
    if (raw == null || raw.isEmpty) {
      _publishPending(uid, 0);
      return const [];
    }
    try {
      final list = jsonDecode(raw) as List;
      final operations = list
          .whereType<Map>()
          .map((e) =>
              PendingNoteOperation.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      _publishPending(uid, operations.length);
      _publishStatus(uid, operations);
      return operations;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveOutbox(
    String uid,
    List<PendingNoteOperation> operations,
  ) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () => _writeOutbox(uid, operations));
  }

  Future<void> _writeOutbox(
    String uid,
    List<PendingNoteOperation> operations,
  ) async {
    if (uid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (operations.isEmpty) {
      await prefs.remove(_outboxKey(uid));
      _publishPending(uid, 0);
      _publishStatus(uid, const []);
      return;
    }
    await prefs.setString(
      _outboxKey(uid),
      jsonEncode(operations.map((op) => op.toJson()).toList()),
    );
    _publishPending(uid, operations.length);
    _publishStatus(uid, operations);
  }

  Future<void> enqueue(String uid, PendingNoteOperation op) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () => _enqueue(uid, op));
  }

  Future<void> _enqueue(String uid, PendingNoteOperation op) async {
    if (uid.isEmpty) return;
    final current = List<PendingNoteOperation>.from(await loadOutbox(uid));
    if (op.kind == PendingNoteOpKind.saveCollaborative) {
      // Coalesce consecutive unsent edits on the same note while preserving the earliest `base` snapshot!
      final existingIdx = current.lastIndexWhere(
        (e) =>
            e.noteId == op.noteId &&
            (e.kind == PendingNoteOpKind.saveCollaborative ||
                e.kind == PendingNoteOpKind.create),
      );
      if (existingIdx != -1) {
        final prev = current[existingIdx];
        if (prev.kind == PendingNoteOpKind.create && op.local != null) {
          current[existingIdx] = PendingNoteOperation(
            opId: op.opId,
            kind: PendingNoteOpKind.create,
            noteId: op.noteId,
            queuedAt: op.queuedAt,
            local: op.local!.copyWith(noteId: op.noteId),
            base: prev.base ?? prev.local,
            state: prev.state,
            lastError: prev.lastError,
          );
          await _writeOutbox(uid, current);
          return;
        } else if (prev.kind == PendingNoteOpKind.saveCollaborative) {
          current[existingIdx] = PendingNoteOperation(
            opId: op.opId,
            kind: PendingNoteOpKind.saveCollaborative,
            noteId: op.noteId,
            queuedAt: op.queuedAt,
            local: op.local,
            base: prev.base ?? op.base,
            state: prev.state,
            lastError: prev.lastError,
          );
          await _writeOutbox(uid, current);
          return;
        }
      }
    }
    current.add(op);
    await _writeOutbox(uid, current);
  }

  Future<void> removeOp(String uid, String opId) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () => _removeOp(uid, opId));
  }

  Future<void> _removeOp(String uid, String opId) async {
    if (uid.isEmpty) return;
    final current = await loadOutbox(uid);
    await _writeOutbox(
      uid,
      current.where((e) => e.opId != opId).toList(),
    );
  }

  /// Parks a rejected write with friendly text. Auto replay skips it until a
  /// person asks to retry, so one rejected change cannot retry forever.
  Future<void> markRejected(String uid, String opId, String message) {
    if (uid.isEmpty) return Future<void>.value();
    return _mutate(uid, () async {
      final current = await loadOutbox(uid);
      await _writeOutbox(uid, [
        for (final op in current)
          if (op.opId == opId && !op.rejected)
            op.copyWith(state: PendingNoteOpState.rejected, lastError: message)
          else
            op
      ]);
    });
  }

  Future<void> retryRejected(String uid, {String? noteId}) {
    if (uid.isEmpty) return Future<void>.value();
    return _mutate(uid, () async {
      final current = await loadOutbox(uid);
      final matches = current.any((op) =>
          op.rejected && (noteId == null || op.noteId == noteId));
      if (!matches) return;
      await _writeOutbox(uid, [
        for (final op in current)
          if (op.rejected && (noteId == null || op.noteId == noteId))
            op.copyWith(state: PendingNoteOpState.queued, clearError: true)
          else
            op
      ]);
    });
  }

  Future<List<PendingNoteOperation>> opsForNote(
      String uid, String noteId) async {
    final outbox = await loadOutbox(uid);
    return outbox.where((op) => op.noteId == noteId).toList();
  }

  Future<void> removeOpsForNote(String uid, String noteId) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () async {
      final current = await loadOutbox(uid);
      await _writeOutbox(
        uid,
        current.where((op) => op.noteId != noteId).toList(),
      );
    });
  }

  /// Overlays queued local mutations onto `notes` so offline changes survive restarts.
  List<NoteModel> applyOutboxOverlay(
    List<NoteModel> notes,
    List<PendingNoteOperation> outbox, {
    Set<String> hiddenDraftIds = const {},
  }) {
    if (outbox.isEmpty && hiddenDraftIds.isEmpty) return notes;
    final byId = <String, NoteModel>{
      for (final n in notes)
        if (!hiddenDraftIds.contains(n.noteId)) n.noteId: n,
    };

    for (final op in outbox) {
      if (op.kind != PendingNoteOpKind.create &&
          hiddenDraftIds.contains(op.noteId)) {
        continue;
      }
      switch (op.kind) {
        case PendingNoteOpKind.create:
          if (op.local != null && op.noteId.isNotEmpty) {
            byId[op.noteId] = op.local!.copyWith(noteId: op.noteId);
          }
        case PendingNoteOpKind.saveCollaborative:
          if (op.local != null && op.noteId.isNotEmpty) {
            final prev = byId[op.noteId];
            byId[op.noteId] = (prev ?? op.local!).copyWith(
              title: op.local!.title,
              content: op.local!.content,
              category: op.local!.category,
              color: op.local!.color,
              isFavorite: op.local!.isFavorite,
              attachments: op.local!.attachments,
              createdAt: op.local!.createdAt,
              updatedAt: op.local!.updatedAt,
            );
          }
        case PendingNoteOpKind.softDelete:
          byId.remove(op.noteId);
        case PendingNoteOpKind.restore:
          if (op.local != null) {
            byId[op.noteId] = op.local!.copyWith(clearDeletedAt: true);
          }
        case PendingNoteOpKind.toggleFavorite:
          final prev = byId[op.noteId];
          if (prev != null && op.favoriteValue != null) {
            byId[op.noteId] = prev.copyWith(isFavorite: op.favoriteValue);
          }
      }
    }

    final result = byId.values.where((n) => n.deletedAt == null).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  /// Overlays queued delete/restore intents onto cached trash rows.
  /// A queued softDelete with a snapshot appears in trash; a queued restore
  /// removes the note from trash. Ops without a snapshot cannot invent rows.
  List<NoteModel> applyTrashOverlay(
    List<NoteModel> trash,
    List<PendingNoteOperation> outbox,
  ) {
    if (outbox.isEmpty) return trash;
    final byId = <String, NoteModel>{
      for (final n in trash) n.noteId: n,
    };
    for (final op in outbox) {
      switch (op.kind) {
        case PendingNoteOpKind.softDelete:
          if (op.local != null && op.noteId.isNotEmpty) {
            final stamped = op.local!.deletedAt == null
                ? op.local!.copyWith(deletedAt: op.queuedAt)
                : op.local!;
            byId[op.noteId] = stamped;
          }
        case PendingNoteOpKind.restore:
          byId.remove(op.noteId);
        case PendingNoteOpKind.create:
        case PendingNoteOpKind.saveCollaborative:
        case PendingNoteOpKind.toggleFavorite:
          break;
      }
    }
    final result = byId.values.where((n) => n.deletedAt != null).toList()
      ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return result;
  }

  /// Finds the most recent durable snapshot for [noteId] across active cache,
  /// trash cache and queued operation payloads (newest op first).
  Future<NoteModel?> findSnapshot(
    String uid,
    String noteId,
  ) async {
    if (uid.isEmpty || noteId.isEmpty) return null;
    final outbox = await loadOutbox(uid);
    for (var i = outbox.length - 1; i >= 0; i--) {
      final local = outbox[i].local;
      if (outbox[i].noteId == noteId && local != null) return local;
    }
    final active = await loadCachedNotes(uid);
    for (final n in active) {
      if (n.noteId == noteId) return n;
    }
    final trash = await loadCachedTrash(uid);
    for (final n in trash) {
      if (n.noteId == noteId) return n;
    }
    return null;
  }

  Future<void> clearUser(String uid) {
    if (uid.isEmpty) return Future<void>.value();
    _bumpLibraryVersion(uid);
    return _mutate(uid, () => _clearUser(uid));
  }

  Future<void> _clearUser(String uid) async {
    if (uid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_notesKey(uid));
    await prefs.remove(_pendingSharesKey(uid));
    await prefs.remove(_outboxKey(uid));
    await prefs.remove(_trashKey(uid));
    _publishPending(uid, 0);
    _publishStatus(uid, const []);
  }
}
