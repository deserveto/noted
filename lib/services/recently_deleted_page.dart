import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../utils/app_routes.dart';
import '../utils/error_messages.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

class RecentlyDeletedPage extends StatelessWidget {
  const RecentlyDeletedPage({super.key, this.repository});

  final NoteRepository? repository;

  @override
  Widget build(BuildContext context) {
    final uid = context.watch<AuthViewModel>().user?.uid;
    if (uid == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Recently deleted')),
        body: Center(
          child: Padding(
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
          ),
        ),
      );
    }

    final repo = repository ?? NoteRepository();

    return Scaffold(
      appBar: AppBar(title: const Text('Recently deleted')),
      body: StreamBuilder<List<NoteModel>>(
        stream: repo.watchDeletedNotes(uid),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: InlineError(
                friendlyError(snapshot.error!,
                    fallback: "Couldn't load recently deleted notes."),
                onRetry: () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => RecentlyDeletedPage(repository: repo),
                  ),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
                child: CircularProgressIndicator(
                    semanticsLabel: 'Loading deleted notes'));
          }
          final notes = snapshot.data!;
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                'Deleted notes stay here for 30 days, then they are '
                'permanently deleted.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: notes.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: EmptyState(
                          title: 'Nothing in trash',
                          message:
                              'Notes you delete show up here for 30 days '
                              'before they are gone for good.',
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(20),
                      itemCount: notes.length,
                      separatorBuilder: (_, index) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final note = notes[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                              note.title.isEmpty ? 'Untitled note' : note.title),
                          subtitle: Text(
                            '${note.category} · Deleted ${relativeTime(note.deletedAt!)}',
                          ),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Deleted note actions',
                            icon: const ReferenceIcon('more'),
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                  value: 'restore', child: Text('Restore')),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete permanently'),
                              ),
                            ],
                            onSelected: (action) =>
                                _handleAction(context, repo, note, action),
                          ),
                        );
                      },
                    ),
            ),
          ]);
        },
      ),
    );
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
          notedToast(
              context, friendlyError(error, fallback: "Couldn't restore note."));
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
