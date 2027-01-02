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
import '../widgets/empty_state.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';
import '../widgets/pending_share_actions.dart';
import '../widgets/reference_icon.dart';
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
    final countLabel = chips.isNotEmpty
        ? '${pluralize(results.length, 'note')} ${results.length == 1 ? 'matches' : 'match'}'
        : pluralize(results.length, 'note');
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
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Expanded(child: PageHeading(title: 'Your notes')),
                    IconButton(
                        tooltip: 'Filter by date',
                        onPressed: _pickDateFilter,
                        icon: const ReferenceIcon('cal')),
                    const RecentlyDeletedButton()
                  ]),
                  if (ai && _search.text.trim().isEmpty)
                    Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                            onPressed: _ask,
                            icon: const ReferenceIcon('spark', size: 15),
                            label: const Text('Ask AI'))),
                  const SizedBox(height: 20),
                  TextField(
                      controller: _search,
                      onChanged: (q) {
                        setState(() {});
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 220),
                            () => vm.updateSearch(q));
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                          labelText: 'Search notes',
                          prefixIcon: const Padding(
                              padding: EdgeInsets.all(14),
                              child: ReferenceIcon('search', size: 18)),
                          suffixIcon: _search.text.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    _search.clear();
                                    _debounce?.cancel();
                                    vm.updateSearch('');
                                    setState(() {});
                                  },
                                  icon: const ReferenceIcon('x', size: 16))
                              : null)),
                  if (ai && _search.text.trim().isNotEmpty)
                    TextButton(
                        onPressed: _ask,
                        style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            alignment: Alignment.centerLeft),
                        child: Row(children: [
                          const ReferenceIcon('spark', size: 16),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(
                                  'Ask AI about “${_search.text.trim()}”',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium
                                      ?.copyWith(fontWeight: FontWeight.w500))),
                          Text(
                              results.isEmpty
                                  ? 'Search all'
                                  : pluralize(
                                      results.length, 'match', 'matches'),
                              style: theme.textTheme.bodySmall)
                        ])),
                  const SizedBox(height: 12),
                  Row(children: [
                    OutlinedButton.icon(
                        onPressed: () => _filters(context),
                        icon: const ReferenceIcon('sliders', size: 16),
                        label: Text(vm.hasActiveFilters
                            ? 'Filters · ${chips.length}'
                            : 'Filters')),
                    const Spacer(),
                    IconButton(
                        tooltip: 'Sort: ${switch (vm.sort) {
                          NoteSort.lastEdited => 'Last edited',
                          NoteSort.dateCreated => 'Date created',
                          NoteSort.title => 'Title A–Z'
                        }}',
                        onPressed: () => _sort(context),
                        icon: const ReferenceIcon('sort', size: 18)),
                    IconButton(
                        tooltip: _list ? 'Grid view' : 'List view',
                        isSelected: _list,
                        onPressed: () => setState(() => _list = !_list),
                        icon: ReferenceIcon(_list ? 'grid' : 'list', size: 18))
                  ]),
                  if (chips.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final chip in chips)
                        InputChip(
                            label: Text(chip.$1),
                            onDeleted: chip.$2,
                            deleteButtonTooltipMessage:
                                'Remove ${chip.$1} filter')
                    ])
                  ],
                  const SizedBox(height: 8),
                  Semantics(
                      liveRegion: true,
                      child:
                          Text(countLabel, style: theme.textTheme.bodySmall)),
                  if (vm.errorMessage != null) ...[
                    InlineError(vm.errorMessage!, onRetry: vm.retry),
                    const SizedBox(height: 16)
                  ],
                  if (vm.pendingSharedNotes.isNotEmpty) ...[
                    SectionHeader(
                        'Shared with you · ${vm.pendingSharedNotes.length}'),
                    for (final note in vm.pendingSharedNotes)
                      _PendingCopy(note: note),
                    const SizedBox(height: 16),
                  ],
                  if (vm.isLoading && vm.notes.isEmpty)
                    const NoteSkeleton()
                  else if (results.isEmpty)
                    _empty(context, vm),
                ])),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.gutter, 0, AppSpacing.gutter, bottomPadding),
            sliver: SliverNotesMasonry(
                notes: results,
                onOpen: (n) => openNote(context, n),
                onFavorite: vm.toggleFavorite,
                onLongPress: _cardMenu,
                list: _list),
          ),
        ]));
  }

  Future<void> _newNote() async {
    await createNote(context);
  }

  Widget _empty(BuildContext context, NoteViewModel vm) {
    if (vm.notes.isEmpty) {
      return EmptyState(
          title: 'A blank page',
          message: 'Capture your first idea.',
          actionLabel: 'New note',
          onAction: _newNote);
    }
    if (!vm.workspaceSelection.isAll && vm.workspaceScopedCount == 0) {
      return EmptyState(
        title: 'No notes in ${vm.workspaceSelectionLabel}',
        message: vm.workspaceSelection.isNamed
            ? 'Assign a note to this workspace, or show every workspace.'
            : 'Notes assigned to another workspace stay out of Default.',
        actionLabel: 'Show all workspaces',
        onAction: vm.resetWorkspaceSelection,
      );
    }
    final extraFilters = _search.text.isNotEmpty ||
        vm.dateFilter != null ||
        vm.selectedCategory != 'All';
    if (!extraFilters && vm.libraryFilter == LibraryFilter.favorites) {
      return EmptyState(
          title: vm.workspaceSelection.isAll
              ? 'No favorites yet'
              : 'No favorites in ${vm.workspaceSelectionLabel}',
          message: vm.workspaceSelection.isAll
              ? 'Clear the Favorites filter, then tap the star on any note to keep it here.'
              : 'Try another workspace, or reset the workspace filter.',
          actionLabel:
              vm.workspaceSelection.isAll ? null : 'Show all workspaces',
          onAction:
              vm.workspaceSelection.isAll ? null : vm.resetWorkspaceSelection);
    }
    if (!extraFilters && vm.libraryFilter == LibraryFilter.live) {
      return EmptyState(
          title: vm.workspaceSelection.isAll
              ? 'No live notes'
              : 'No live notes in ${vm.workspaceSelectionLabel}',
          message: vm.workspaceSelection.isAll
              ? 'Open a note, tap Share, and invite people to edit with you.'
              : 'Try another workspace, or reset the workspace filter.',
          actionLabel:
              vm.workspaceSelection.isAll ? null : 'Show all workspaces',
          onAction:
              vm.workspaceSelection.isAll ? null : vm.resetWorkspaceSelection);
    }
    if (_search.text.isNotEmpty || vm.hasActiveFilters) {
      final hiding = [
        if (vm.libraryFilter == LibraryFilter.favorites) 'Favorites',
        if (vm.libraryFilter == LibraryFilter.live) 'Live',
        if (vm.selectedCategory != 'All') 'category “${vm.selectedCategory}”',
        if (!vm.workspaceSelection.isAll)
          'workspace “${vm.workspaceSelectionLabel}”',
        if (vm.dateFilter != null)
          'date ${DateFormat.MMMd().format(vm.dateFilter!)}',
      ];
      return EmptyState(
          title: _search.text.isNotEmpty
              ? 'Nothing matches “${_search.text}”'
              : 'No notes here',
          message: hiding.isEmpty
              ? 'Try another word.'
              : 'Filters hide results: ${hiding.join(', ')}.',
          actionLabel: _search.text.isEmpty ? 'Clear filters' : 'Clear search',
          onAction: _search.text.isEmpty
              ? _clear
              : () {
                  _search.clear();
                  context.read<NoteViewModel>().updateSearch('');
                  setState(() {});
                });
    }
    return EmptyState(
        title: 'No notes here',
        message: 'Try another search or clear the filters.',
        actionLabel: 'Clear filters',
        onAction: _clear);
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
    final action = await notedSheet<String>(context,
        label: 'Note actions',
        builder: (sheetContext) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const ReferenceIcon('star'),
                  title: Text(note.isFavorite
                      ? 'Remove from favorites'
                      : 'Add to favorites'),
                  onTap: () => Navigator.pop(sheetContext, 'favorite')),
              ListTile(
                  leading: const ReferenceIcon('layers'),
                  title: const Text('Move to workspace'),
                  onTap: () => Navigator.pop(sheetContext, 'move')),
              ListTile(
                  leading: const ReferenceIcon('trash'),
                  title: const Text('Move to trash'),
                  onTap: () => Navigator.pop(sheetContext, 'delete'))
            ])));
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
        if (mounted) {
          notedUndoSnackBar(context, 'Moved to trash',
              onUndo: () => vm.restoreNote(note.noteId));
        }
      } catch (_) {
        if (mounted) notedToast(context, 'Could not move note to trash.');
      }
    }
  }

  void _filters(BuildContext context) => notedSheet<void>(context,
      label: 'Filters',
      tall: true,
      builder: (sheetContext) => Consumer<NoteViewModel>(
          builder: (context, vm, _) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 24),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text('Filters',
                              style: Theme.of(context).textTheme.titleLarge)),
                      if (vm.hasActiveFilters)
                        TextButton(
                            onPressed: () {
                              vm.clearFilters();
                            },
                            child: const Text('Clear filters'))
                    ]),
                    const SizedBox(height: 16),
                    Text('Show', style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    SegmentedButton<LibraryFilter>(
                        segments: const [
                          ButtonSegment(
                              value: LibraryFilter.all, label: Text('All')),
                          ButtonSegment(
                              value: LibraryFilter.favorites,
                              label: Text('Favorites')),
                          ButtonSegment(
                              value: LibraryFilter.live, label: Text('Live'))
                        ],
                        selected: {
                          vm.libraryFilter
                        },
                        onSelectionChanged: (value) =>
                            vm.updateLibraryFilter(value.first)),
                    const SizedBox(height: 20),
                    Text('Category',
                        style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final category in ['All', ...vm.categories])
                        ChoiceChip(
                            label: Text(category),
                            selected: vm.selectedCategory == category,
                            onSelected: (_) => vm.updateCategory(category))
                    ]),
                    const SizedBox(height: 20),
                    Text('Workspace',
                        style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 4),
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('All workspaces'),
                        leading: const ReferenceIcon('layers', size: 18),
                        trailing: vm.workspaceSelection.isAll
                            ? const ReferenceIcon('check', size: 16)
                            : null,
                        onTap: vm.resetWorkspaceSelection),
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Default'),
                        leading: const ReferenceIcon('notes', size: 18),
                        trailing: vm.workspaceSelection.isDefault
                            ? const ReferenceIcon('check', size: 16)
                            : null,
                        onTap: () => vm.updateWorkspaceSelection(
                            WorkspaceSelection.defaultWorkspace)),
                    for (final workspace in vm.workspaces)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(workspace.name),
                          leading: const ReferenceIcon('layers', size: 18),
                          trailing:
                              vm.workspaceSelection.workspaceId == workspace.id
                                  ? const ReferenceIcon('check', size: 16)
                                  : null,
                          onTap: () => vm.updateWorkspaceSelection(
                              WorkspaceSelection.named(workspace.id))),
                    if (vm.workspaceStatus ==
                        WorkspaceLibraryStatus.unavailable) ...[
                      const SizedBox(height: 8),
                      InlineError(
                          vm.workspaceErrorMessage ??
                              'Couldn’t load workspaces.',
                          onRetry: vm.retryWorkspaces)
                    ] else if (vm.workspaceStatus ==
                        WorkspaceLibraryStatus.cached) ...[
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                            child: Text(
                                vm.workspaceErrorMessage == null
                                    ? 'Showing saved workspace data'
                                    : 'Showing saved workspace data. ${vm.workspaceErrorMessage}',
                                style: Theme.of(context).textTheme.bodySmall)),
                        TextButton(
                            onPressed: vm.retryWorkspaces,
                            child: const Text('Retry'))
                      ])
                    ],
                    const SizedBox(height: 8),
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const ReferenceIcon('layers', size: 18),
                        title: const Text('Manage workspaces'),
                        trailing: const ReferenceIcon('next', size: 16),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) => const WorkspacesPage()));
                        }),
                    const SizedBox(height: 16),
                    SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            child: const Text('Done')))
                  ]))));

  void _sort(BuildContext context) => notedSheet<void>(context,
      label: 'Sort notes',
      builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 24),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sort notes',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                RadioGroup<NoteSort>(
                  groupValue: context.read<NoteViewModel>().sort,
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    context.read<NoteViewModel>().updateSort(value);
                    Navigator.pop(context);
                  },
                  child: Column(children: [
                    for (final sort in NoteSort.values)
                      RadioListTile<NoteSort>(
                          value: sort,
                          title: Text(switch (sort) {
                            NoteSort.lastEdited => 'Last edited',
                            NoteSort.dateCreated => 'Date created',
                            NoteSort.title => 'Title A–Z'
                          })),
                  ]),
                ),
              ])));
}

class _PendingCopy extends StatelessWidget {
  const _PendingCopy({required this.note});
  final NoteModel note;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SurfacePanel(
          padding: const EdgeInsets.all(AppSpacing.md),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(note.title.isEmpty ? 'Untitled' : note.title,
                style: Theme.of(context).textTheme.titleMedium),
            Text(
                'From ${note.ownerName.isEmpty ? note.ownerEmail : note.ownerName}',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    onPressed: () => openNote(context, note),
                    child: const Text('Preview'))),
            const SizedBox(height: 8),
            PendingShareActions(noteId: note.noteId),
          ])));
}
