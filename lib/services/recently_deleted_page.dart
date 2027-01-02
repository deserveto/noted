import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../utils/app_routes.dart';
import '../utils/app_tokens.dart';
import '../utils/error_messages.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

/// The Recently deleted entry in the Notes header, with a live count.
class RecentlyDeletedButton extends StatefulWidget {
  const RecentlyDeletedButton({super.key});
  @override
  State<RecentlyDeletedButton> createState() => _RecentlyDeletedButtonState();
}

class _RecentlyDeletedButtonState extends State<RecentlyDeletedButton> {
  Stream<int>? _count;
  String? _uid;

  @override
  Widget build(BuildContext context) {
    AuthViewModel? auth;
    try {
      auth = Provider.of<AuthViewModel?>(context);
    } catch (_) {
      auth = null;
    }
    final uid = auth?.user?.uid ?? '';
    if (_uid != uid) {
      _uid = uid;
      _count = uid.isEmpty
          ? Stream<int>.value(0)
          : NoteRepository()
              .watchDeletedNotes(uid)
              .map((notes) => notes.length);
    }
    return StreamBuilder<int>(
        stream: _count,
        builder: (context, snapshot) {
          final count = snapshot.data ?? 0;
          return IconButton(
              tooltip: count == 0
                  ? 'Recently deleted'
                  : 'Recently deleted, ${count == 1 ? '1 note' : '$count notes'}',
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => const RecentlyDeletedPage())),
              icon: const ReferenceIcon('trash'));
        });
  }
}

class RecentlyDeletedPage extends StatefulWidget {
  const RecentlyDeletedPage({super.key, this.repository});

  final NoteRepository? repository;

  @override
  State<RecentlyDeletedPage> createState() => _RecentlyDeletedPageState();
}

class _RecentlyDeletedPageState extends State<RecentlyDeletedPage> {
  final _search = TextEditingController();
  String _query = '';
  bool _emptying = false;
  Stream<List<NoteModel>>? _stream;
  String? _streamUid;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  int _daysLeft(DateTime? deletedAt) {
    if (deletedAt == null) return 30;
    final elapsed = DateTime.now().difference(deletedAt).inDays;
    return (30 - elapsed).clamp(0, 30);
  }

  Future<void> _emptyTrash(NoteRepository repo, List<NoteModel> notes) async {
    final confirmed = await notedConfirm(
      context,
      title: 'Empty Recently deleted?',
      message:
          '${notes.length == 1 ? '1 note' : '${notes.length} notes'} and their live collaboration data are removed permanently. This cannot be undone.',
      confirmLabel: 'Empty trash',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _emptying = true);
    var removed = 0;
    try {
      for (final note in notes) {
        await repo.permanentlyDeleteNote(note.noteId);
        removed++;
      }
      if (mounted) notedToast(context, 'Recently deleted emptied');
    } catch (error) {
      if (mounted) {
        notedToast(
            context,
            removed == 0
                ? friendlyError(error, fallback: 'Couldn’t empty trash.')
                : 'Removed $removed. Couldn’t remove the rest.');
      }
    } finally {
      if (mounted) setState(() => _emptying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = context.watch<AuthViewModel>().user?.uid;
    if (uid == null) {
      return NotedPage(
          title: 'Recently deleted',
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                'Sign in to view recently deleted notes.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pushNamed(AppRoutes.signIn),
                child: const Text('Sign in'),
              ),
            ]),
          ));
    }

    final repo = widget.repository ?? NoteRepository();
    if (_streamUid != uid) {
      _streamUid = uid;
      _stream = repo.watchDeletedNotes(uid);
    }

    return NotedPage(
        title: 'Recently deleted',
        body: StreamBuilder<List<NoteModel>>(
          stream: _stream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: NotedStatus.error(
                  friendlyError(snapshot.error!,
                      fallback: "Couldn't load recently deleted notes."),
                  onRetry: () => setState(() => _streamUid = null),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const NotedStatus.loading('Loading deleted notes');
            }
            final notes = snapshot.data!;
            final query = _query.trim().toLowerCase();
            final filtered = query.isEmpty
                ? notes
                : notes
                    .where((n) =>
                        n.title.toLowerCase().contains(query) ||
                        n.plainText.toLowerCase().contains(query) ||
                        n.category.toLowerCase().contains(query))
                    .toList();
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Text(
                      'Notes are permanently deleted after 30 days.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                  if (notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Column(children: [
                        NotedSearchField(
                            controller: _search,
                            label: 'Search recently deleted',
                            onChanged: (value) =>
                                setState(() => _query = value)),
                        Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _emptying
                                  ? null
                                  : () => _emptyTrash(repo, filtered),
                              style: TextButton.styleFrom(
                                  foregroundColor:
                                      Theme.of(context).colorScheme.error),
                              child: Text(_emptying
                                  ? 'Emptying…'
                                  : query.isEmpty
                                      ? 'Empty trash'
                                      : 'Empty shown (${filtered.length})'),
                            )),
                      ]),
                    ),
                  Expanded(
                    child: notes.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: NotedStatus.empty('Nothing in trash'),
                            ),
                          )
                        : filtered.isEmpty
                            ? Center(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.all(AppSpacing.gutter),
                                  child: NotedStatus.empty(
                                      'Nothing matches “${_query.trim()}”',
                                      actionLabel: 'Clear search',
                                      onAction: () {
                                    _search.clear();
                                    setState(() => _query = '');
                                  }),
                                ),
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 8),
                                itemCount: filtered.length,
                                separatorBuilder: (_, index) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final note = filtered[index];
                                  final days = _daysLeft(note.deletedAt);
                                  return NotedRow(
                                      title: note.title.isEmpty
                                          ? 'Untitled note'
                                          : note.title,
                                      subtitle: days == 0
                                          ? 'Deletes today'
                                          : '${pluralize(days, 'day')} left',
                                      trailing: NotedMenuButton<String>(
                                          tooltip: 'Deleted note actions',
                                          options: const [
                                            NotedOption('restore', 'Restore'),
                                            NotedOption(
                                                'delete', 'Delete permanently',
                                                danger: true),
                                          ],
                                          onSelected: (action) => _handleAction(
                                              context, repo, note, action)));
                                },
                              ),
                  ),
                ]);
          },
        ));
  }

  Future<void> _handleAction(
    BuildContext context,
    NoteRepository repo,
    NoteModel note,
    String action,
  ) async {
    if (action == 'restore') {
      try {
        await repo.restoreNote(note.noteId);
        if (context.mounted) notedToast(context, 'Note restored');
      } catch (error) {
        if (context.mounted) {
          notedToast(context,
              friendlyError(error, fallback: "Couldn't restore note."));
        }
      }
      return;
    }
    final confirmed = await notedConfirm(
      context,
      title: 'Delete this note permanently?',
      message: "This can't be undone. The note and its live collaboration "
          'data will be removed.',
      confirmLabel: 'Delete permanently',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await repo.permanentlyDeleteNote(note.noteId);
      if (context.mounted) notedToast(context, 'Note permanently deleted');
    } catch (error) {
      if (context.mounted) {
        notedToast(
            context, friendlyError(error, fallback: "Couldn't delete note."));
      }
    }
  }
}
