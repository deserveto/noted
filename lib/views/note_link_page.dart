import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../utils/app_routes.dart';
import '../utils/app_tokens.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import 'add_edit_note_page.dart';

class NoteLinkPage extends StatefulWidget {
  const NoteLinkPage({super.key, required this.noteId});
  final String noteId;

  /// Survives sign-in so a shared note opens after the account is chosen.
  static String? pendingNoteId;

  @override
  State<NoteLinkPage> createState() => _NoteLinkPageState();
}

class _NoteLinkPageState extends State<NoteLinkPage> {
  Stream<NoteModel?>? _stream;
  String? _uid;

  void _openWithAccount({required bool createAccount}) {
    NoteLinkPage.pendingNoteId = widget.noteId;
    Navigator.pushNamed(
        context, createAccount ? AppRoutes.signUp : AppRoutes.signIn,
        arguments: 'pendingLink');
  }

  Future<void> _useAnotherAccount() async {
    NoteLinkPage.pendingNoteId = widget.noteId;
    try {
      await context.read<AuthViewModel>().signOut();
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t sign out. Try again.');
    }
  }

  bool _offline(Object? error) {
    if (error is SocketException || error is HttpException) return true;
    final text = error?.toString().toLowerCase() ?? '';
    return text.contains('socketexception') ||
        text.contains('failed host lookup') ||
        text.contains('clientexception') ||
        text.contains('network is unreachable') ||
        text.contains('connection refused') ||
        text.contains('timeout');
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    if (auth.isInitializing) {
      return const Scaffold(body: NotedStatus.loading('Opening shared note'));
    }
    if (!auth.isAuthenticated) {
      return NotedPage(title: 'A note was shared with you', children: [
        Text(
            'Use the account that was invited, or create one with the same email address.',
            style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 24),
        NotedButton('Sign in',
            onPressed: () => _openWithAccount(createAccount: false)),
        const SizedBox(height: 8),
        NotedButton('Create account',
            kind: NotedButtonKind.secondary,
            onPressed: () => _openWithAccount(createAccount: true)),
      ]);
    }
    if (_uid != auth.user!.uid) {
      _uid = auth.user!.uid;
      _stream = NoteRepository().watchNote(widget.noteId);
    }
    return StreamBuilder<NoteModel?>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError ||
              (snapshot.connectionState == ConnectionState.active &&
                  snapshot.data == null)) {
            final offline = _offline(snapshot.error);
            return NotedPage(
                title: offline ? 'You’re offline' : 'This note isn’t available',
                children: [
                  Text(
                      offline
                          ? 'Reconnect to open this note. Nothing you saved is lost.'
                          : 'Sharing may have stopped, the note may have moved to Recently deleted, or this account may not have access.',
                      style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 24),
                  if (offline)
                    NotedButton('Retry',
                        onPressed: () => setState(() => _stream =
                            NoteRepository().watchNote(widget.noteId)))
                  else
                    NotedButton('Use another account',
                        onPressed: _useAnotherAccount),
                  const SizedBox(height: 8),
                  NotedButton('Back to Noted', kind: NotedButtonKind.secondary,
                      onPressed: () {
                    final navigator = Navigator.of(context);
                    if (navigator.canPop()) {
                      navigator.pop();
                    } else {
                      navigator.pushReplacementNamed(AppRoutes.main);
                    }
                  }),
                ]);
          }
          final note = snapshot.data;
          if (note == null) {
            return const Scaffold(
                body: NotedStatus.loading('Opening shared note'));
          }
          if (note.deletedAt != null) {
            return const NotedPage(
                title: 'Shared note',
                body: Padding(
                    padding: EdgeInsets.all(AppSpacing.gutter),
                    child:
                        Text('This note has been moved to Recently deleted.')));
          }
          return AddEditNotePage(key: ValueKey(note.noteId), note: note);
        });
  }
}
