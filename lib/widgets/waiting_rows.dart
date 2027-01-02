import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/connection_model.dart';
import '../models/note_model.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/connection_viewmodel.dart';
import 'noted_ui.dart';

/// Someone asks to connect. Accept is one tap; the row itself shows who it is
/// and lets the person decline. On Home and on Teams.
class ConnectionRequestRow extends StatelessWidget {
  const ConnectionRequestRow(this.request, {super.key});
  final ConnectionModel request;

  Future<void> _answer(BuildContext context, bool accept) async {
    final vm = context.read<ConnectionViewModel>();
    final page = Navigator.of(context).context;
    final name = request.otherName(vm.user?.uid ?? '');
    final done = await (accept ? vm.accept(request) : vm.reject(request));
    if (!page.mounted) return;
    notedToast(
        page,
        !done
            ? vm.errorMessage ?? 'Couldn’t complete that action.'
            : accept
                ? 'You and $name are now connected'
                : 'Declined $name');
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ConnectionViewModel>();
    final uid = vm.user?.uid ?? '';
    final name = request.otherName(uid);
    return NotedRow(
        leading:
            NotedAvatar(name: name, uid: request.otherUserId(uid), size: 32),
        title: '$name wants to connect',
        trailing: NotedRowAction('Accept',
            semanticLabel: 'Accept $name',
            onPressed: vm.isLoading ? null : () => _answer(context, true)),
        onTap: vm.isLoading
            ? null
            : () async {
                final picked = await showNotedOptions<bool>(context,
                    title: name,
                    message: request.otherEmail(uid),
                    options: const [
                      NotedOption(true, 'Accept', icon: 'check'),
                      NotedOption(false, 'Decline', icon: 'x', danger: true),
                    ]);
                if (picked != null && context.mounted) {
                  await _answer(context, picked.value);
                }
              });
  }
}

/// A copy of a note that someone sent. Review opens it, with Accept and
/// Decline below it. On Home and on Notes.
class SharedNoteRow extends StatelessWidget {
  const SharedNoteRow(this.note, {super.key});
  final NoteModel note;

  @override
  Widget build(BuildContext context) {
    final from = note.ownerName.trim().isEmpty
        ? note.ownerEmail
        : note.ownerName.trim().split(' ').first;
    final title = note.title.trim().isEmpty ? 'a note' : note.title;
    return NotedRow(
        leading: NotedAvatar(name: note.ownerName, uid: note.userId, size: 32),
        title: '$from shared $title',
        trailing: NotedRowAction('Review',
            semanticLabel: 'Review $title',
            onPressed: () => openNote(context, note)),
        onTap: () => openNote(context, note));
  }
}
