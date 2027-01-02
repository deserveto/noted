import 'package:flutter/material.dart';

import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../services/offline_note_store.dart';
import '../utils/app_tokens.dart';
import '../utils/error_messages.dart';
import 'noted_ui.dart';

/// Every durable write the server has not accepted yet, including rejected
/// deletes whose note is no longer in the library. Reached from the sync
/// banner, so recovery does not depend on opening the note first.
class PendingChangesSheet extends StatefulWidget {
  const PendingChangesSheet(
      {super.key,
      required this.uid,
      this.noteId,
      this.onCopied,
      this.onDiscarded});
  final String uid;

  /// Scopes the sheet to one note when opened from the editor status chip.
  final String? noteId;

  /// Lets the editor reconcile its open draft after a copy or discard.
  final ValueChanged<String>? onCopied;

  /// Receives the note as it was before the discarded changes, when known.
  /// `neverSaved` is true for a note that has no server copy to return to.
  final void Function(NoteModel? original, {required bool neverSaved})?
      onDiscarded;
  @override
  State<PendingChangesSheet> createState() => _PendingChangesSheetState();
}

class _PendingChangesSheetState extends State<PendingChangesSheet> {
  bool _busy = false;
  String? _error;
  Map<String, List<PendingNoteOperation>> _groups = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ops = await const OfflineNoteStore().loadOutbox(widget.uid);
      final groups = <String, List<PendingNoteOperation>>{};
      for (final op in ops) {
        if (widget.noteId != null && op.noteId != widget.noteId) continue;
        groups.putIfAbsent(op.noteId, () => []).add(op);
      }
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Couldn’t read pending changes. Try again.';
        });
      }
    }
  }

  Future<bool> _run(Future<void> Function() action, String failure) async {
    if (_busy) return false;
    var succeeded = false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      succeeded = true;
    } catch (error) {
      if (mounted) {
        setState(() => _error = friendlyError(error, fallback: failure));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return succeeded;
  }

  String _kind(PendingNoteOperation op) => switch (op.kind) {
        PendingNoteOpKind.create => 'New note',
        PendingNoteOpKind.saveCollaborative => 'Edits',
        PendingNoteOpKind.softDelete => 'Move to trash',
        PendingNoteOpKind.restore => 'Restore',
        PendingNoteOpKind.toggleFavorite => 'Favorite',
      };

  String _title(String noteId, List<PendingNoteOperation> ops) {
    for (final op in ops.reversed) {
      final title = op.local?.title.trim() ?? '';
      if (title.isNotEmpty) return title;
    }
    return 'Untitled note';
  }

  Future<void> _retry(String noteId) async {
    await _run(
        () => NoteRepository().retryRejectedOutbox(widget.uid, noteId: noteId),
        'Couldn’t retry these changes.');
  }

  Future<void> _copy(String noteId) async {
    const store = OfflineNoteStore();
    // The editor can queue more text while this sheet is open.
    final ops = await store.opsForNote(widget.uid, noteId);
    NoteModel? source;
    for (final op in ops.reversed) {
      if (op.local != null) {
        source = op.local;
        break;
      }
    }
    if (source == null) return;
    final title = source.title.trim();
    final copy = source.copyWith(
      noteId: '',
      userId: widget.uid,
      sourceOwnerId: '',
      sourceNoteId: '',
      title: title.isEmpty
          ? 'Untitled copy'
          : '${title.length > 980 ? title.substring(0, 980) : title} (copy)',
      isFavorite: false,
      clearDeletedAt: true,
    );
    String? newId;
    final saved = await _run(() async {
      newId = await NoteRepository().createNote(copy);
      for (final op in ops) {
        await store.removeOp(widget.uid, op.opId);
      }
    }, 'Couldn’t save a copy.');
    if (saved && mounted) notedToast(context, 'Saved as a copy');
    if (saved && newId != null) widget.onCopied?.call(newId!);
  }

  Future<void> _discard(String noteId) async {
    final neverSaved = (_groups[noteId] ?? const [])
        .any((op) => op.kind == PendingNoteOpKind.create);
    final confirmed = await notedConfirm(context,
        title: neverSaved ? 'Discard this new note?' : 'Discard these changes?',
        message: neverSaved
            ? 'This note was never uploaded. Discarding removes it from this device.'
            : 'The queued upload is removed. A queued deletion keeps the note in your library.',
        confirmLabel: neverSaved ? 'Discard note' : 'Discard',
        destructive: true);
    if (!confirmed || !mounted) return;
    NoteModel? original;
    for (final op
        in await const OfflineNoteStore().opsForNote(widget.uid, noteId)) {
      if (op.base case final base? when !base.isUnconfirmed) {
        original = base;
        break;
      }
    }
    final discarded = await _run(
        () => const OfflineNoteStore().removeOpsForNote(widget.uid, noteId),
        'Couldn’t discard these changes.');
    if (discarded && mounted) notedToast(context, 'Pending changes discarded');
    if (discarded) {
      widget.onDiscarded?.call(original, neverSaved: neverSaved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_error != null)
        Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.sheetGutter, 0, AppSpacing.gutter, 8),
            child: NotedStatus.error(_error!, onRetry: _load)),
      Expanded(
          child: _loading
              ? const NotedStatus.loading('Loading pending changes')
              : _groups.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      child: _error != null
                          ? NotedStatus.error(_error!, onRetry: _load)
                          : const NotedStatus.empty('Nothing waiting'))
                  : ListView(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      children: [
                          for (final entry in _groups.entries)
                            Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: NotedSection(
                                    boxed: true,
                                    padding:
                                        const EdgeInsets.all(AppSpacing.md),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(children: [
                                            Expanded(
                                                child: Text(
                                                    _title(
                                                        entry.key, entry.value),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme.titleSmall)),
                                            Text(
                                                entry.value.any(
                                                        (op) => op.rejected)
                                                    ? 'Needs attention'
                                                    : 'Waiting to sync',
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                        color: entry.value.any(
                                                                (op) =>
                                                                    op.rejected)
                                                            ? theme.colorScheme
                                                                .error
                                                            : theme.colorScheme
                                                                .onSurfaceVariant))
                                          ]),
                                          const SizedBox(height: 4),
                                          Text(
                                              entry.value
                                                  .map(_kind)
                                                  .toSet()
                                                  .join(' · '),
                                              style: theme.textTheme.bodySmall),
                                          if (entry.value.any((op) =>
                                              op.lastError != null)) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                                entry.value
                                                    .map((op) => op.lastError)
                                                    .whereType<String>()
                                                    .first,
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                        color: theme
                                                            .colorScheme.error))
                                          ],
                                          const SizedBox(height: 8),
                                          Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              children: [
                                                FilledButton(
                                                    onPressed: _busy
                                                        ? null
                                                        : () =>
                                                            _retry(entry.key),
                                                    child: const Text('Retry')),
                                                if (entry.value.any((op) =>
                                                    op.local != null &&
                                                    op.kind !=
                                                        PendingNoteOpKind
                                                            .softDelete &&
                                                    op.kind !=
                                                        PendingNoteOpKind
                                                            .restore))
                                                  OutlinedButton(
                                                      onPressed: _busy
                                                          ? null
                                                          : () =>
                                                              _copy(entry.key),
                                                      child: const Text(
                                                          'Save as copy')),
                                                TextButton(
                                                    onPressed: _busy
                                                        ? null
                                                        : () =>
                                                            _discard(entry.key),
                                                    style: TextButton.styleFrom(
                                                        foregroundColor: theme
                                                            .colorScheme.error),
                                                    child:
                                                        const Text('Discard'))
                                              ])
                                        ])))
                        ]))
    ]);
  }
}
