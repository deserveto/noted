import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../models/workspace_model.dart';
import '../repositories/workspace_repository.dart';
import '../services/recently_deleted_page.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/waiting_rows.dart';
import 'ai_page.dart';
import 'workspaces_page.dart';

class NotesPage extends StatefulWidget {
  const NotesPage({super.key, this.onAsk});
  final void Function(String? prompt, Map<String, dynamic> scope)? onAsk;
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  bool _list = false, _initialized = false;
  String _defaultView = '', _defaultSort = '';
  int? _lastObservedSearchRevision;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = context.watch<SettingsViewModel>().settings;
    if (!_initialized || _defaultView != s.defaultView) {
      _list = s.defaultView == 'list';
      _defaultView = s.defaultView;
    }
    if (!_initialized || _defaultSort != s.defaultSort) {
      _defaultSort = s.defaultSort;
      final vm = context.read<NoteViewModel>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          vm.updateSort(_defaultSort == 'Title A–Z'
              ? NoteSort.title
              : _defaultSort == 'Date created'
                  ? NoteSort.dateCreated
                  : NoteSort.lastEdited);
        }
      });
    }
    _initialized = true;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _clear() {
    _debounce?.cancel();
    context.read<NoteViewModel>().clearFilters();
    setState(() {});
  }

  Future<void> _pickDateFilter() async {
    final picked =
        await showNotedCalendar(context, DateTime.now(), allowFilter: true);
    if (picked == null || !mounted) return;
    context
        .read<NoteViewModel>()
        .updateDateFilter(picked.date, edited: picked.edited);
  }

  void _ask() {
    final vm = context.read<NoteViewModel>(), q = _search.text.trim();
    _debounce?.cancel();
    vm.updateSearch(q);
    final Map<String, dynamic> scope;
    if (vm.filteredNotes.isEmpty) {
      // Nothing matches the current filters. Search everything rather than
      // sending an empty scope the model cannot use.
      scope = {'kind': 'all'};
    } else if (!vm.workspaceSelection.isAll) {
      scope = {
        'kind': 'notes',
        'ids': vm.filteredNotes.map((n) => n.noteId).toList()
      };
    } else if (vm.selectedCategory == 'All' &&
        vm.libraryFilter == LibraryFilter.all) {
      scope = {'kind': 'all'};
    } else if (q.isEmpty &&
        vm.selectedCategory == 'All' &&
        vm.libraryFilter == LibraryFilter.favorites) {
      scope = {'kind': 'fav'};
    } else if (q.isEmpty && vm.libraryFilter == LibraryFilter.all) {
      scope = {'kind': 'cat', 'cat': vm.selectedCategory};
    } else {
      scope = {
        'kind': 'notes',
        'ids': vm.filteredNotes.map((n) => n.noteId).toList()
      };
    }
    final prompt = q.isEmpty ? null : 'What do my notes say about $q?';
    if (widget.onAsk != null) {
      widget.onAsk!(prompt, scope);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => AiPage(initialPrompt: prompt, initialScope: scope)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NoteViewModel>(),
        theme = Theme.of(context),
        ai = context.watch<SettingsViewModel>().settings.aiEnabled;
    if (_lastObservedSearchRevision != vm.searchRevision) {
      _lastObservedSearchRevision = vm.searchRevision;
      if (_search.text != vm.searchQuery) {
        _debounce?.cancel();
        _search.value = TextEditingValue(
          text: vm.searchQuery,
          selection: TextSelection.collapsed(offset: vm.searchQuery.length),
        );
      }
    }
    final results = vm.filteredNotes;
    final chips = _activeChips(vm);
    if (vm.dateFilter != null) {
      chips.add((
        '${vm.dateFilterByEdited ? 'Edited' : 'Created'} ${DateFormat.MMMd().format(vm.dateFilter!)}',
        () => vm.updateDateFilter(null)
      ));
    }
    // The count says something only while it is a result.
    final searching = vm.searchQuery.trim().isNotEmpty || chips.isNotEmpty;
    final bottomPadding =
        AppSpacing.fabClearance + MediaQuery.paddingOf(context).bottom;
    return SafeArea(
        bottom: false,
        child: CustomScrollView(slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.gutter, 24, AppSpacing.gutter, 0),
            sliver: SliverToBoxAdapter(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  NotedHeading('Notes', actions: [
                    NotedMenuButton<Object>(
                        tooltip: 'View options',
                        options: [
                          for (final sort in NoteSort.values)
                            NotedOption(sort, _sortLabel(sort),
                                selected: sort == vm.sort),
                          NotedOption('view', _list ? 'Grid' : 'List',
                              icon: _list ? 'grid' : 'list', gap: true),
                          const NotedOption('date', 'Find by date',
                              icon: 'cal'),
                          const NotedOption('deleted', 'Recently deleted',
                              icon: 'trash'),
                        ],
                        onSelected: (choice) => switch (choice) {
                              final NoteSort sort => vm.updateSort(sort),
                              'view' => setState(() => _list = !_list),
                              'date' => _pickDateFilter(),
                              _ => openRecentlyDeleted(context),
                            }),
                  ]),
                  const SizedBox(height: 6),
                  NotedSearchField(
                      controller: _search,
                      label: 'Search notes',
                      action: IconButton(
                          tooltip: chips.isEmpty
                              ? 'Filters'
                              : 'Filters, ${chips.length} on',
                          onPressed: () => _filters(context),
                          icon: ReferenceIcon('sliders',
                              size: 19,
                              color: chips.isEmpty
                                  ? null
                                  : theme.colorScheme.primary)),
                      onChanged: (q) {
                        _debounce?.cancel();
                        if (q.isEmpty) {
                          vm.updateSearch('');
                          return;
                        }
                        _debounce = Timer(const Duration(milliseconds: 220),
                            () => vm.updateSearch(q));
                      }),
                  if (ai)
                    ValueListenableBuilder(
                        valueListenable: _search,
                        builder: (context, search, _) =>
                            search.text.trim().isEmpty
                                ? const SizedBox.shrink()
                                : TextButton(
                                    onPressed: _ask,
                                    style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8),
                                        alignment: Alignment.centerLeft),
                                    child: Row(children: [
                                      const ReferenceIcon('spark', size: 16),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Text(
                                              'Ask AI about “${search.text.trim()}”',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w500))),
                                      Text(
                                          results.isEmpty
                                              ? 'Search all'
                                              : pluralize(results.length,
                                                  'match', 'matches'),
                                          style: theme.textTheme.bodySmall)
                                    ]))),
                  if (chips.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final chip in chips)
                        NotedChip(chip.$1, selected: true, onRemove: chip.$2)
                    ])
                  ],
                  const SizedBox(height: 12),
                  Semantics(
                      liveRegion: true,
                      child: searching
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(pluralize(results.length, 'note'),
                                  style: theme.textTheme.bodySmall))
                          : const SizedBox.shrink()),
                  if (vm.errorMessage != null) ...[
                    NotedStatus.error(vm.errorMessage!, onRetry: vm.retry),
                    const SizedBox(height: 16)
                  ],
                  if (vm.pendingSharedNotes.isNotEmpty) ...[
                    NotedSection(children: [
                      for (final note in vm.pendingSharedNotes)
                        SharedNoteRow(note),
                    ]),
                    const SizedBox(height: 10),
                  ],
                  if (vm.isLoading && vm.notes.isEmpty)
                    const NoteSkeleton()
                  else if (results.isEmpty)
                    ListenableBuilder(
                        listenable: _search,
                        builder: (context, _) => _empty(context, vm)),
                ])),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.gutter, 0, AppSpacing.gutter, bottomPadding),
            sliver: SliverNotesMasonry(
                notes: results,
                onOpen: (n, card) => openNote(context, n, card: card),
                onLongPress: _cardMenu,
                list: _list),
          ),
        ]));
  }

  Widget _empty(BuildContext context, NoteViewModel vm) {
    if (vm.notes.isEmpty) {
      return NotedStatus.empty('No notes yet',
          actionLabel: 'New note', onAction: () => createNote(context));
    }
    if (_search.text.isNotEmpty) {
      return NotedStatus.empty('Nothing matches “${_search.text}”',
          message: vm.hasActiveFilters || vm.dateFilter != null
              ? 'Your filters may hide some notes.'
              : null,
          actionLabel: 'Clear search', onAction: () {
        _search.clear();
        vm.updateSearch('');
        setState(() {});
      });
    }
    final one = _activeChips(vm).length == 1 && vm.dateFilter == null;
    if (!vm.workspaceSelection.isAll &&
        vm.selectedCategory == 'All' &&
        vm.dateFilter == null) {
      final kind = switch (vm.libraryFilter) {
        LibraryFilter.favorites => 'favorites',
        LibraryFilter.live => 'live notes',
        _ => 'notes',
      };
      return NotedStatus.empty('No $kind in ${vm.workspaceSelectionLabel}',
          actionLabel: 'Show all workspaces',
          onAction: vm.resetWorkspaceSelection);
    }
    final (title, message) = !one
        ? ('No notes match your filters', null)
        : switch (vm.libraryFilter) {
            LibraryFilter.favorites => (
                'No favorites yet',
                'Hold a note to add it.'
              ),
            LibraryFilter.live => (
                'No live notes',
                'Share a note to edit it together.'
              ),
            _ => ('No notes in ${vm.selectedCategory}', null),
          };
    return NotedStatus.empty(title,
        message: message, actionLabel: 'Clear filters', onAction: _clear);
  }

  List<(String, VoidCallback)> _activeChips(NoteViewModel vm) => [
        if (vm.libraryFilter != LibraryFilter.all)
          (
            vm.libraryFilter == LibraryFilter.favorites ? 'Favorites' : 'Live',
            () => vm.updateLibraryFilter(LibraryFilter.all)
          ),
        if (vm.selectedCategory != 'All')
          (vm.selectedCategory, () => vm.updateCategory('All')),
        if (!vm.workspaceSelection.isAll)
          (vm.workspaceSelectionLabel, vm.resetWorkspaceSelection),
      ];

  Future<void> _cardMenu(NoteModel note) async {
    final vm = context.read<NoteViewModel>();
    final picked = await showNotedOptions<String>(context,
        title: note.title.isEmpty ? 'Untitled' : note.title,
        options: [
          NotedOption('favorite',
              note.isFavorite ? 'Remove from favorites' : 'Add to favorites',
              icon: 'star'),
          const NotedOption('move', 'Move to workspace', icon: 'layers'),
          // Only its owner can delete a note that others write in.
          if (!note.isLive || note.isOwner(vm.boundUserId ?? ''))
            const NotedOption('delete', 'Move to trash',
                icon: 'trash', danger: true),
        ]);
    final action = picked?.value;
    if (!mounted || action == null) return;
    if (action == 'favorite') {
      await vm.toggleFavorite(note);
      return;
    }
    if (action == 'move') {
      final workspace = await pickWorkspace(context, noteId: note.noteId);
      if (workspace == null || !mounted) return;
      try {
        await WorkspaceRepository().assign(note.noteId, workspace);
        final name = await WorkspaceRepository().nameFor(workspace);
        if (mounted) notedToast(context, 'Moved to ${name ?? 'workspace'}');
      } catch (_) {
        if (mounted) notedToast(context, 'Could not move note.');
      }
      return;
    }
    if (action == 'delete') {
      if (note.isLive) {
        final confirmed = await notedConfirm(context,
            title: 'Delete this shared note?',
            message:
                'It disappears for everyone in it. You can restore it for 30 days.',
            confirmLabel: 'Delete',
            destructive: true);
        if (!confirmed || !mounted) return;
      }
      try {
        await vm.deleteNote(note.noteId);
        if (!mounted) return;
        if (vm.errorMessage != null) {
          notedToast(context, 'Could not move note to trash.');
        } else {
          notedToast(context, 'Moved to trash',
              undo: () => vm.restoreNote(note.noteId));
        }
      } catch (_) {
        if (mounted) notedToast(context, 'Could not move note to trash.');
      }
    }
  }

  void _filters(BuildContext context) => showNotedSheet<void>(context,
      title: 'Filters',
      action: (_) => Consumer<NoteViewModel>(
          builder: (_, vm, __) => vm.hasActiveFilters
              ? TextButton(
                  onPressed: vm.clearFilters, child: const Text('Clear'))
              : const SizedBox.shrink()),
      builder: (sheetContext) => Consumer<NoteViewModel>(
          builder: (context, vm, _) =>
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<LibraryFilter>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                              value: LibraryFilter.all, label: Text('All')),
                          ButtonSegment(
                              value: LibraryFilter.favorites,
                              label: Text('Favorites')),
                          ButtonSegment(
                              value: LibraryFilter.live, label: Text('Live'))
                        ],
                        selected: {vm.libraryFilter},
                        onSelectionChanged: (value) =>
                            vm.updateLibraryFilter(value.first))),
                const SizedBox(height: 20),
                const NotedLabel('Category'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final category in ['All', ...vm.categories])
                    NotedChip(category,
                        selected: vm.selectedCategory == category,
                        onTap: () => vm.updateCategory(category))
                ]),
                const SizedBox(height: 20),
                const NotedLabel('Workspace'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  NotedChip('All workspaces',
                      selected: vm.workspaceSelection.isAll,
                      onTap: vm.resetWorkspaceSelection),
                  NotedChip('Default',
                      selected: vm.workspaceSelection.isDefault,
                      onTap: () => vm.updateWorkspaceSelection(
                          WorkspaceSelection.defaultWorkspace)),
                  for (final workspace in vm.workspaces)
                    NotedChip(workspace.name,
                        selected:
                            vm.workspaceSelection.workspaceId == workspace.id,
                        onTap: () => vm.updateWorkspaceSelection(
                            WorkspaceSelection.named(workspace.id))),
                ]),
                if (vm.workspaceStatus ==
                    WorkspaceLibraryStatus.unavailable) ...[
                  const SizedBox(height: 8),
                  NotedStatus.error(
                      vm.workspaceErrorMessage ?? 'Couldn’t load workspaces.',
                      onRetry: vm.retryWorkspaces)
                ] else if (vm.workspaceStatus ==
                    WorkspaceLibraryStatus.cached) ...[
                  const SizedBox(height: 8),
                  NotedStatus.notice(
                      vm.workspaceErrorMessage == null
                          ? 'Showing saved workspace data'
                          : 'Showing saved workspace data. ${vm.workspaceErrorMessage}',
                      actionLabel: 'Retry',
                      onAction: vm.retryWorkspaces)
                ],
                const SizedBox(height: 4),
                TextButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => const WorkspacesPage()));
                    },
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    child: const Text('Manage workspaces')),
              ])));

  static String _sortLabel(NoteSort sort) => switch (sort) {
        NoteSort.lastEdited => 'Last edited',
        NoteSort.dateCreated => 'Date created',
        NoteSort.title => 'Title A–Z'
      };
}
