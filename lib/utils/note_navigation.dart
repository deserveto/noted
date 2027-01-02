import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../views/add_edit_note_page.dart';
import '../widgets/card_page_route.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';
import '../views/shared_note_preview_page.dart';
import 'app_colors.dart';

/// Opens [note]. With the context of its [card], the card grows into the page
/// and shrinks back into place on the way out.
void openNote(BuildContext context, NoteModel note, {BuildContext? card}) {
  // Keep the route read-only for its entire lifetime, including account changes.
  // Activity may also dispose the caller's sheet context after pushing.
  final pending = note.pendingSharedWithUserIds
      .contains(context.read<AuthViewModel>().user?.uid);
  final settings = RouteSettings(name: '/notes/${note.noteId}');
  final look = card?.widget;
  Navigator.of(context).push(!pending && card != null && look is NoteCard
      ? CardPageRoute<void>(
          settings: settings,
          card: card,
          picture: look.picture(),
          paper: AppColors.paperTint(Theme.of(context).brightness, note.color),
          builder: (_) => AddEditNotePage(note: note))
      : MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => pending
              ? SharedNotePreviewPage(noteId: note.noteId)
              : AddEditNotePage(note: note)));
}

Future<String?> createNote(BuildContext context, {DateTime? date}) async {
  final user = context.read<AuthViewModel>().user;
  if (user == null) return null;
  final s = context.read<SettingsViewModel>().settings;
  final vm = context.read<NoteViewModel>();
  final navigator = Navigator.of(context);
  final now = DateTime.now();
  final created = date == null ||
          (date.year == now.year &&
              date.month == now.month &&
              date.day == now.day)
      ? now
      : DateTime(date.year, date.month, date.day, 12);
  final note =
      NoteModel.empty(user.uid, ownerName: user.name, ownerEmail: user.email)
          .copyWith(
              category: s.defaultCat,
              color: s.defaultColor == 'auto'
                  ? AppColors.colorKeys[vm.totalNotes % 6]
                  : s.defaultColor,
              createdAt: created);
  final id = await navigator.push<String>(MaterialPageRoute<String>(
      settings: const RouteSettings(name: '/notes/new'),
      builder: (_) => AddEditNotePage(note: note)));
  if (id == null || id.isEmpty) return id;
  // A note saved under an active filter can otherwise disappear right away.
  NoteModel? saved;
  try {
    saved = await NoteRepository().getNoteById(id);
  } catch (_) {}
  if (saved == null) {
    for (final candidate in vm.notes) {
      if (candidate.noteId == id) {
        saved = candidate;
        break;
      }
    }
  }
  if (saved != null && !vm.matchesActiveFilters(saved)) {
    final note = saved;
    if (!navigator.mounted) return id;
    notedToast(navigator.context, 'The new note is hidden by your filters.',
        actionLabel: 'Show note', onAction: () {
      vm
        ..clearFilters()
        ..updateSearch('');
      navigator.push(
          MaterialPageRoute<void>(builder: (_) => AddEditNotePage(note: note)));
    });
  }
  return id;
}
