import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RoomNoteDraft {
  const RoomNoteDraft({
    required this.userId,
    required this.roomId,
    required this.noteId,
    required this.title,
    required this.content,
    required this.category,
    required this.color,
    required this.baseRevision,
    required this.savedAt,
    this.organizationId,
    this.base,
    this.unanswered,
  });

  factory RoomNoteDraft.fromJson(Map<String, dynamic> json) => RoomNoteDraft(
        userId: json['userId'] as String? ?? '',
        organizationId: json['organizationId'] as String?,
        roomId: json['roomId'] as String? ?? '',
        noteId: json['noteId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        content: json['content'] as String? ?? '',
        category: json['category'] as String? ?? 'General',
        color: json['color'] as String? ?? 'blue',
        baseRevision: json['baseRevision'] as int? ?? 0,
        savedAt: DateTime.tryParse(json['savedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        base: switch (json['base']) {
          {
            'title': final String title,
            'content': final String content,
            'category': final String category,
            'color': final String color,
          } =>
            (title: title, content: content, category: category, color: color),
          _ => null,
        },
        unanswered: switch (json['unanswered']) {
          final Map<String, dynamic> save => save,
          _ => null,
        },
      );

  final String userId;
  final String? organizationId;
  final String roomId;
  final String noteId;
  final String title;
  final String content;
  final String category;
  final String color;
  final int baseRevision;
  final DateTime savedAt;

  /// The note as it was when these edits began, so a restore can tell the
  /// person's changes from what others changed since. Older drafts lack it.
  final ({String title, String content, String category, String color})? base;

  /// A save that had no answer when the draft was stored. It has to be settled
  /// before the draft is merged, or its text could appear twice.
  final Map<String, dynamic>? unanswered;

  bool isExpiredAt(DateTime now, Duration ttl) =>
      now.toUtc().difference(savedAt.toUtc()) > ttl;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        if (organizationId != null) 'organizationId': organizationId,
        'roomId': roomId,
        'noteId': noteId,
        'title': title,
        'content': content,
        'category': category,
        'color': color,
        'baseRevision': baseRevision,
        'savedAt': savedAt.toUtc().toIso8601String(),
        if (base case final base?)
          'base': {
            'title': base.title,
            'content': base.content,
            'category': base.category,
            'color': base.color,
          },
        if (unanswered != null) 'unanswered': unanswered,
      };
}

/// Strictly isolated per-account, per-room local draft store for room notes.
///
/// Never shares keys, queues, or replay pipelines with [OfflineNoteStore].
/// Drafts expire automatically after [ttl], are only surfaced after server
/// authorization confirms current room access, and are purged on revocation,
/// logout, or account deletion.
class RoomDraftStore {
  const RoomDraftStore();

  static const Duration ttl = Duration(hours: 24);
  static const String _keyPrefix = 'noted.room_drafts.v1.';
  static const String _indexPrefix = 'noted.room_drafts.index.';
  static final Map<String, Future<void>> _mutations = {};
  static DateTime Function() _clock = DateTime.now;

  static void setClockForTesting(DateTime Function()? clock) {
    _clock = clock ?? DateTime.now;
  }

  static String _indexKey(String uid) => '$_indexPrefix$uid';

  static String _entryKey(String uid, String roomId, String noteId) {
    final safeNoteId = noteId.trim().isEmpty ? '_new' : noteId.trim();
    return '$_keyPrefix$uid.$roomId.$safeNoteId';
  }

  static Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } on MissingPluginException {
      return null;
    }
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

  Future<void> saveDraft(RoomNoteDraft draft) {
    if (draft.userId.isEmpty || draft.roomId.isEmpty) {
      return Future<void>.value();
    }
    return _mutate(draft.userId, () async {
      final prefs = await _prefs();
      if (prefs == null) return;
      final key = _entryKey(draft.userId, draft.roomId, draft.noteId);
      final encoded = jsonEncode(draft.toJson());
      await prefs.setString(key, encoded);
      final idxKey = _indexKey(draft.userId);
      final keys = (prefs.getStringList(idxKey) ?? const <String>[]).toSet()
        ..add(key);
      await prefs.setStringList(idxKey, keys.toList()..sort());
    });
  }

  Future<RoomNoteDraft?> loadDraft({
    required String uid,
    required String roomId,
    required String noteId,
  }) async {
    if (uid.isEmpty || roomId.isEmpty) return null;
    final prefs = await _prefs();
    if (prefs == null) return null;
    final key = _entryKey(uid, roomId, noteId);
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await clearDraft(uid: uid, roomId: roomId, noteId: noteId);
        return null;
      }
      final draft = RoomNoteDraft.fromJson(Map<String, dynamic>.from(decoded));
      final matchesScope = draft.userId == uid &&
          draft.roomId == roomId &&
          draft.noteId == noteId.trim();
      if (!matchesScope || draft.isExpiredAt(_clock(), ttl)) {
        await clearDraft(uid: uid, roomId: roomId, noteId: noteId);
        return null;
      }
      return draft;
    } catch (_) {
      await clearDraft(uid: uid, roomId: roomId, noteId: noteId);
      return null;
    }
  }

  Future<void> clearDraft({
    required String uid,
    required String roomId,
    required String noteId,
  }) {
    if (uid.isEmpty || roomId.isEmpty) return Future<void>.value();
    return _mutate(uid, () async {
      final prefs = await _prefs();
      if (prefs == null) return;
      final key = _entryKey(uid, roomId, noteId);
      await prefs.remove(key);
      final idxKey = _indexKey(uid);
      final existing = prefs.getStringList(idxKey);
      if (existing != null) {
        final next = existing.where((k) => k != key).toList();
        if (next.isEmpty) {
          await prefs.remove(idxKey);
        } else {
          await prefs.setStringList(idxKey, next);
        }
      }
    });
  }

  Future<void> clearRoom({required String uid, required String roomId}) {
    if (uid.isEmpty || roomId.isEmpty) return Future<void>.value();
    return _mutate(uid, () async {
      final prefs = await _prefs();
      if (prefs == null) return;
      final prefix = '$_keyPrefix$uid.$roomId.';
      final idxKey = _indexKey(uid);
      final keys = (prefs.getStringList(idxKey) ?? const <String>[]).toSet();
      final matching = {
        ...keys.where((k) => k.startsWith(prefix)),
        ...prefs.getKeys().where((k) => k.startsWith(prefix)),
      };
      for (final k in matching) {
        await prefs.remove(k);
        keys.remove(k);
      }
      if (keys.isEmpty) {
        await prefs.remove(idxKey);
      } else {
        await prefs.setStringList(idxKey, keys.toList()..sort());
      }
    });
  }

  Future<void> clearUser(String uid) {
    if (uid.isEmpty) return Future<void>.value();
    return _mutate(uid, () async {
      final prefs = await _prefs();
      if (prefs == null) return;
      final idxKey = _indexKey(uid);
      final prefix = '$_keyPrefix$uid.';
      final matching = {
        ...(prefs.getStringList(idxKey) ?? const <String>[]),
        ...prefs.getKeys().where((k) => k.startsWith(prefix)),
      };
      for (final k in matching) {
        await prefs.remove(k);
      }
      await prefs.remove(idxKey);
    });
  }

  Future<void> clearAll() async {
    final prefs = await _prefs();
    if (prefs == null) return;
    final keys = prefs
        .getKeys()
        .where((k) => k.startsWith(_keyPrefix) || k.startsWith(_indexPrefix))
        .toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
  }
}
