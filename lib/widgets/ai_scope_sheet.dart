import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../utils/app_tokens.dart';
import '../viewmodels/note_viewmodel.dart';
import 'note_card.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

/// Lets the person choose what Noted AI reads: everything, a group of notes,
/// or up to [aiScopeLimit] single ones. Returns the new scope.
Future<Map<String, dynamic>?> showAiScope(
        BuildContext context, Map<String, dynamic> scope) =>
    showNotedSheet<Map<String, dynamic>>(context,
        title: 'Choose notes', tall: true, builder: (_) => _AiScope(scope));

const aiScopeLimit = 5;

class _AiScope extends StatefulWidget {
  const _AiScope(this.scope);
  final Map<String, dynamic> scope;

  @override
  State<_AiScope> createState() => _AiScopeState();
}

class _AiScopeState extends State<_AiScope> {
  final _search = TextEditingController();
  late final _chosen = {
    if (widget.scope['kind'] == 'notes')
      ...(widget.scope['ids'] as List? ?? const []).whereType<String>()
  };

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(String id) => setState(() {
        if (!_chosen.remove(id) && _chosen.length < aiScopeLimit) {
          _chosen.add(id);
        }
      });

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NoteViewModel>();
    final theme = Theme.of(context);
    final scope = widget.scope;
    final query = _search.text.trim().toLowerCase();
    final notes = [
      for (final note in vm.notes)
        if (query.isEmpty || note.title.toLowerCase().contains(query)) note
    ];
    final groups = <(String, Map<String, dynamic>)>[
      ('All notes', const {'kind': 'all'}),
      if (vm.notes.any((note) => note.isFavorite))
        ('Favorites', const {'kind': 'fav'}),
      for (final workspace in vm.workspaces)
        (workspace.name, {'kind': 'workspace', 'id': workspace.id}),
      for (final category in {for (final note in vm.notes) note.category})
        if (category.isNotEmpty) (category, {'kind': 'cat', 'cat': category}),
    ];
    final full = _chosen.length >= aiScopeLimit;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: AppSpacing.sheet,
          child: NotedSearchField(
              controller: _search,
              label: 'Search notes',
              onChanged: (_) => setState(() {}))),
      // A tap on a group chooses it. Single notes are collected below.
      if (query.isEmpty)
        SizedBox(
            height: 60,
            child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: AppSpacing.sheet,
                itemCount: groups.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final (label, value) = groups[i];
                  return Center(
                      child: NotedChip(label,
                          selected: _chosen.isEmpty &&
                              value.entries.every(
                                  (entry) => scope[entry.key] == entry.value),
                          onTap: () => Navigator.pop(context, value)));
                })),
      Expanded(
          child: notes.isEmpty
              ? const NotedStatus.empty('No notes found')
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 12),
                  itemCount: notes.length,
                  itemBuilder: (context, i) => _row(theme, notes[i], full))),
      if (_chosen.isNotEmpty)
        Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.sheetGutter, 8, AppSpacing.sheetGutter, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (full)
                Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                        liveRegion: true,
                        child: Text('That is the most for one question.',
                            style: theme.textTheme.bodySmall))),
              NotedButton('Use ${pluralize(_chosen.length, 'note')}',
                  onPressed: () => Navigator.pop(
                      context, {'kind': 'notes', 'ids': _chosen.toList()})),
            ])),
    ]);
  }

  Widget _row(ThemeData theme, NoteModel note, bool full) {
    final on = _chosen.contains(note.noteId);
    final ink = theme.colorScheme;
    return NotedRow(
        key: ValueKey(note.noteId),
        leading: NoteDot(note.color),
        title: note.title.trim().isEmpty ? 'Untitled' : note.title,
        selected: on,
        enabled: on || !full,
        trailing: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? ink.primary : null,
                border: Border.all(
                    width: 1.6, color: on ? ink.primary : ink.outline)),
            child: on
                ? ReferenceIcon('check', size: 14, color: ink.onPrimary)
                : null),
        onTap: on || !full ? () => _toggle(note.noteId) : null);
  }
}
