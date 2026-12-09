import 'dart:collection';

import 'package:collection/collection.dart';

import '../models/note_model.dart';
import 'collaborative_document.dart';

const _attachmentEquality = DeepCollectionEquality();

/// Rebase a draft onto the latest note, keeping its revision and favorite.
/// Conflicting changes leave both input versions available for recovery.
NoteModel reconcileNoteDraft({
  required NoteModel base,
  required NoteModel local,
  required NoteModel remote,
}) {
  T choose<T>(T original, T draft, T current, {bool Function(T, T)? equals}) {
    bool same(T a, T b) => equals?.call(a, b) ?? a == b;
    if (same(draft, original)) return current;
    if (same(current, original) || same(current, draft)) return draft;
    throw NoteConflictException(remote);
  }

  final String content;
  try {
    content = mergeContent(
      base: base.content,
      local: local.content,
      remote: remote.content,
    );
  } catch (_) {
    throw NoteConflictException(remote);
  }

  final original = _indexAttachments(base.attachments);
  final draft = _indexAttachments(local.attachments);
  final current = _indexAttachments(remote.attachments);
  final attachments = <Map<String, dynamic>>[];
  for (final id in [
    ...current.keys,
    ...draft.keys.where((id) => !current.containsKey(id)),
  ]) {
    final item = choose(original[id], draft[id], current[id],
        equals: _attachmentEquality.equals);
    if (item != null) attachments.add(item);
  }

  return remote.copyWith(
    title: choose(base.title, local.title, remote.title),
    content: content,
    category: choose(base.category, local.category, remote.category),
    color: choose(base.color, local.color, remote.color),
    createdAt: choose(base.createdAt, local.createdAt, remote.createdAt),
    attachments: attachments,
  );
}

Map<Object, Map<String, dynamic>> _indexAttachments(
    List<Map<String, dynamic>> attachments) {
  final indexed = LinkedHashMap<Object, Map<String, dynamic>>(
    equals: _attachmentEquality.equals,
    hashCode: _attachmentEquality.hash,
  );
  for (final item in attachments) {
    final reference = item['path'] ?? item['url'];
    indexed[reference?.toString() ?? item] = item;
  }
  return indexed;
}

class NoteConflictException implements Exception {
  const NoteConflictException(this.currentNote);
  final NoteModel currentNote;
  @override
  String toString() =>
      'This note changed on another device. Review the latest version before saving your draft.';
}
