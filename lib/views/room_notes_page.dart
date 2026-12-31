import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/organization_repository.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/app_colors.dart';
import '../utils/error_messages.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';
import 'add_edit_note_page.dart';

enum _RoomNoteSort { updated, title, created }

enum _TextSearch { idle, running, done, failed, unavailable }

typedef _RoomNotesData = ({
  List<NoteModel> notes,
  Map<String, String> authors,
});

/// Opens one room note in the editor. Throws when it is no longer available.
Future<void> openRoomNote(
  BuildContext context, {
  required RoomNoteRepository editor,
  required String noteId,
  String? roomLabel,
  String? organizationId,
}) async {
  final note = await editor.find(noteId);
  if (note == null) throw StateError('Note is unavailable.');
  if (!context.mounted || !editor.sameAccount) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => AddEditNotePage(
      note: note,
      roomNotes: editor,
      roomLabel: roomLabel,
      organizationId: organizationId,
    ),
  ));
}

class RoomNotesPage extends StatefulWidget {
  const RoomNotesPage({
    super.key,
    required this.roomId,
    this.organizationId,
    this.roomName,
    this.roomLabel,
    this.breadcrumb,
  });

  final String roomId;
  final String? organizationId;
  final String? roomName;
  final String? roomLabel;

  /// Ancestor breadcrumb segments (organization, channel) shown above the
  /// heading, each able to navigate back to that level. Falls back to a
  /// plain, non-interactive [roomLabel] when not provided.
  final List<OrgBreadcrumbSegment>? breadcrumb;

  @override
  State<RoomNotesPage> createState() => _RoomNotesPageState();
}

class _RoomNotesPageState extends State<RoomNotesPage>
    with WidgetsBindingObserver {
  late final _repository = RoomNoteRepository(widget.roomId);
  final _search = TextEditingController();
  late Future<_RoomNotesData> _notes;
  String? _category;
  String _query = '';
  _TextSearch _textSearch = _TextSearch.idle;
  Set<String> _textMatches = const {};
  Timer? _searchDebounce;
  int _searchGen = 0;
  Object? _notesVersion;
  _RoomNoteSort _sort = _RoomNoteSort.updated;
  bool _opening = false;
  Timer? _refreshTimer;
  OrganizationRealtimeSubscription? _realtime;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _realtime = OrganizationRealtimeSubscription(
      channelName: 'room-notes-${widget.roomId}',
      watches: [
        (
          table: 'organization_room_notes',
          filterColumn: 'room_id',
          filterValue: widget.roomId,
        ),
        (
          table: 'organization_room_members',
          filterColumn: 'room_id',
          filterValue: widget.roomId,
        ),
      ],
      onInvalidate: () {
        if (mounted &&
            !_opening &&
            _repository.sameAccount &&
            ModalRoute.of(context)?.isCurrent == true) {
          setState(_refresh);
        }
      },
    );
    _refreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!_opening &&
          _repository.sameAccount &&
          ModalRoute.of(context)?.isCurrent == true) {
        setState(_refresh);
      }
    });
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _searchDebounce?.cancel();
    _search.dispose();
    unawaited(_realtime?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_refresh);
  }

  void _refresh() {
    final gen = ++_loadGen;
    _notes = _load().then((value) {
      if (gen != _loadGen) throw StateError('Stale refresh');
      return value;
    });
    // The app bar is outside the FutureBuilder and depends on the loaded role.
    _notes.then<void>((data) {
      if (!mounted) return;
      final version =
          (data.notes.length, data.notes.firstOrNull?.updatedAt);
      final changed = version != _notesVersion;
      setState(() => _notesVersion = version);
      if (changed && _query.trim().isNotEmpty) {
        _searchText(delay: Duration.zero, keepMatches: true);
      }
    }, onError: (Object _) {
      if (mounted && gen == _loadGen) setState(() {});
    });
  }

  void _setQuery(String value) {
    final changed = value.trim() != _query.trim();
    setState(() {
      _query = value;
      if (changed) _searchText();
    });
  }

  /// Titles and categories are matched on the device as you type. The text of
  /// the notes is only on the server, so its matches follow after a pause.
  void _searchText({
    Duration delay = const Duration(milliseconds: 300),
    bool keepMatches = false,
  }) {
    _searchDebounce?.cancel();
    final gen = ++_searchGen;
    final query = _query.trim();
    if (!keepMatches) {
      _textMatches = const {};
      _textSearch = query.isEmpty ? _TextSearch.idle : _TextSearch.running;
    }
    if (query.isEmpty) return;
    _searchDebounce = Timer(delay, () async {
      var matches = const <String>{};
      _TextSearch outcome;
      try {
        matches = await _repository.search(query);
        outcome = _TextSearch.done;
      } catch (error) {
        outcome = isMissingRpc(error)
            ? _TextSearch.unavailable
            : _TextSearch.failed;
      }
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _textMatches = matches;
        _textSearch = outcome;
      });
    });
  }

  Future<_RoomNotesData> _load() async {
    final notes = await _repository.list();
    var authors = const <String, String>{};
    final orgId = widget.organizationId;
    if (orgId != null && notes.any((n) => n.userId.isNotEmpty)) {
      try {
        final members = await OrganizationRepository().members(orgId);
        authors = {for (final m in members) m.userId: m.name};
      } catch (_) {
        authors = const <String, String>{};
      }
    }
    return (notes: notes, authors: authors);
  }

  Future<void> _open(String? id) async {
    if (_opening || !_repository.sameAccount) return;
    setState(() => _opening = true);
    final editor = RoomNoteRepository(widget.roomId);
    final uid = context.read<AuthViewModel>().user?.uid ?? '';
    try {
      if (id != null) {
        await openRoomNote(
          context,
          editor: editor,
          noteId: id,
          roomLabel: widget.roomLabel ?? widget.roomName,
          organizationId: widget.organizationId,
        );
        return;
      }
      await editor.refreshRole();
      if (!editor.canEdit) throw StateError('Room is read-only.');
      final note = NoteModel.empty(uid).copyWith(category: 'General');
      if (!mounted || !editor.sameAccount) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => AddEditNotePage(
          note: note,
          roomNotes: editor,
          roomLabel: widget.roomLabel ?? widget.roomName,
          organizationId: widget.organizationId,
        ),
      ));
    } catch (_) {
      if (mounted) notedToast(context, 'This room note is unavailable.');
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _refresh();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel>();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Room notes'),
        actions: [
          if (_repository.canEdit)
            IconButton(
              tooltip: 'New room note',
              onPressed: _opening ? null : () => _open(null),
              icon: const ReferenceIcon('plus'),
            ),
          if (_repository.canEdit)
            PopupMenuButton<String>(
                tooltip: 'Room note actions',
                icon: const ReferenceIcon('more'),
                onSelected: (value) {
                  if (value == 'archived') {
                    Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                            builder: (_) => _ArchivedRoomNotesPage(
                                repository: _repository)));
                  }
                },
                itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'archived', child: Text('Archived notes'))
                    ]),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: !_repository.sameAccount
              ? const Padding(
                  padding: EdgeInsets.all(AppSpacing.gutter),
                  child: Text('Sign in to view room notes.'),
                )
              : FutureBuilder<_RoomNotesData>(
                  future: _notes,
                  builder: (context, snapshot) {
                    final previous = snapshot.data;
                    if (previous == null &&
                        snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(AppSpacing.gutter),
                        child: NoteSkeleton(),
                      );
                    }
                    if (previous == null && snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        child: InlineError('Couldn’t load notes in this room.',
                            onRetry: () => setState(_refresh)),
                      );
                    }
                    final data = previous!;
                    final notes = data.notes;
                    final categories = notes
                        .map((note) => note.category)
                        .toSet()
                        .toList()
                      ..sort();
                    final selected =
                        categories.contains(_category) ? _category : null;
                    final q = _query.trim().toLowerCase();
                    final filtered = notes.where((note) {
                      if (selected != null && note.category != selected) {
                        return false;
                      }
                      if (q.isEmpty) return true;
                      return note.title.toLowerCase().contains(q) ||
                          note.category.toLowerCase().contains(q) ||
                          _textMatches.contains(note.noteId);
                    }).toList();
                    filtered.sort((a, b) => switch (_sort) {
                          _RoomNoteSort.updated =>
                            b.updatedAt.compareTo(a.updatedAt),
                          _RoomNoteSort.created =>
                            b.createdAt.compareTo(a.createdAt),
                          _RoomNoteSort.title => a.title
                              .toLowerCase()
                              .compareTo(b.title.toLowerCase()),
                        });

                    return RefreshIndicator(
                      onRefresh: () async {
                        setState(_refresh);
                        try {
                          await _notes;
                        } catch (_) {
                          // The builder presents the load error.
                        }
                      },
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        children: [
                          if (widget.breadcrumb != null &&
                              widget.breadcrumb!.isNotEmpty)
                            OrgBreadcrumb(widget.breadcrumb!)
                          else if (widget.roomLabel != null &&
                              widget.roomLabel!.trim().isNotEmpty)
                            OrgBreadcrumb(
                                [(label: widget.roomLabel!, onTap: null)]),
                          PageHeading(
                            title: widget.roomName ?? 'Room notes',
                            metadata: pluralize(notes.length, 'note'),
                          ),
                          if (!_repository.canEdit) ...[
                            const SizedBox(height: 12),
                            const OrgNoticeBanner(
                              icon: 'eye',
                              message:
                                  'View-only access. You can read notes in this room.',
                            ),
                          ],
                          if (_repository.canEdit) ...[
                            const SizedBox(height: 16),
                            OrgSectionCard(
                              children: [
                                OrgNavTile(
                                  leading: const ReferenceIcon('plus'),
                                  title: 'New room note',
                                  subtitle: 'Shared with everyone in this room',
                                  onTap: _opening ? null : () => _open(null),
                                ),
                              ],
                            ),
                          ],
                          if (notes.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _search,
                                    onChanged: _setQuery,
                                    decoration: InputDecoration(
                                      labelText: 'Search room notes',
                                      prefixIcon: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: _textSearch ==
                                                _TextSearch.running
                                            ? const SizedBox.square(
                                                dimension: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  semanticsLabel:
                                                      'Searching inside notes',
                                                ),
                                              )
                                            : const ReferenceIcon('search',
                                                size: 18),
                                      ),
                                      suffixIcon: _query.isNotEmpty
                                          ? IconButton(
                                              tooltip: 'Clear search',
                                              onPressed: () {
                                                _search.clear();
                                                _setQuery('');
                                              },
                                              icon: const ReferenceIcon('x',
                                                  size: 16),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                PopupMenuButton<_RoomNoteSort>(
                                  tooltip: 'Sort room notes',
                                  initialValue: _sort,
                                  onSelected: (v) => setState(() => _sort = v),
                                  icon: const ReferenceIcon('sort'),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: _RoomNoteSort.updated,
                                      child: Text('Last edited'),
                                    ),
                                    PopupMenuItem(
                                      value: _RoomNoteSort.title,
                                      child: Text('Title A to Z'),
                                    ),
                                    PopupMenuItem(
                                      value: _RoomNoteSort.created,
                                      child: Text('Date created'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                          if (categories.length > 1) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilterChip(
                                    label: const Text('All categories'),
                                    selected: selected == null,
                                    onSelected: (_) =>
                                        setState(() => _category = null)),
                                for (final category in categories)
                                  FilterChip(
                                      label: Text(category),
                                      selected: selected == category,
                                      onSelected: (_) =>
                                          setState(() => _category = category)),
                              ],
                            ),
                          ],
                          if (_textSearch == _TextSearch.failed) ...[
                            const SizedBox(height: 12),
                            InlineError(
                              'Couldn’t search inside notes. Showing title and category matches.',
                              onRetry: () => setState(_searchText),
                            ),
                          ],
                          if (_textSearch == _TextSearch.unavailable) ...[
                            const SizedBox(height: 12),
                            const OrgNoticeBanner(
                              icon: 'search',
                              message:
                                  'Searching inside notes isn’t available yet. Showing title and category matches.',
                            ),
                          ],
                          const SizedBox(height: 16),
                          if (notes.isEmpty)
                            EmptyState(
                              title: 'No room notes yet',
                              message: _repository.canEdit
                                  ? 'Create a shared note to collaborate with your room.'
                                  : 'Notes shared in this room will appear here.',
                              actionLabel:
                                  _repository.canEdit ? 'New room note' : null,
                              onAction: _opening || !_repository.canEdit
                                  ? null
                                  : () => _open(null),
                            )
                          else if (filtered.isEmpty &&
                              _textSearch == _TextSearch.running)
                            const Text('Searching inside notes…')
                          else if (filtered.isEmpty)
                            EmptyState(
                              title: 'No matching notes',
                              message:
                                  'Try a different search or category filter.',
                              actionLabel: 'Clear filters',
                              onAction: () {
                                _search.clear();
                                _setQuery('');
                                setState(() => _category = null);
                              },
                            )
                          else
                            for (final note in filtered)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Material(
                                  color: AppColors.noteColor(
                                      theme.brightness, note.color),
                                  borderRadius: AppRadii.noteAll,
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: _opening
                                        ? null
                                        : () => _open(note.noteId),
                                    child: Padding(
                                      padding: const EdgeInsets.all(AppSpacing.lg),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  note.category.toUpperCase(),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme.labelMedium
                                                      ?.copyWith(
                                                    letterSpacing: 0.88,
                                                    color: theme
                                                        .colorScheme.onSurface
                                                        .withValues(
                                                            alpha: 0.78),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                relativeTime(note.updatedAt),
                                                style: theme
                                                    .textTheme.bodySmall
                                                    ?.copyWith(
                                                  color: theme
                                                      .colorScheme.onSurface
                                                      .withValues(alpha: 0.78),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            note.title.trim().isEmpty
                                                ? 'Untitled'
                                                : note.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleMedium,
                                          ),
                                          if (data.authors[note.userId] !=
                                              null) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              'By ${data.authors[note.userId]}',
                                              style: theme
                                                  .textTheme.bodySmall
                                                  ?.copyWith(
                                                color: theme
                                                    .colorScheme.onSurface
                                                    .withValues(alpha: 0.75),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _ArchivedRoomNotesPage extends StatefulWidget {
  const _ArchivedRoomNotesPage({required this.repository});
  final RoomNoteRepository repository;
  @override
  State<_ArchivedRoomNotesPage> createState() => _ArchivedRoomNotesPageState();
}

class _ArchivedRoomNotesPageState extends State<_ArchivedRoomNotesPage> {
  late Future<List<NoteModel>> _items = widget.repository.listArchived();

  void _reload() {
    setState(() => _items = widget.repository.listArchived());
  }

  Future<void> _restore(NoteModel note) async {
    try {
      await widget.repository.restoreNote(note.noteId);
      if (mounted) {
        notedToast(context, 'Note restored');
        _reload();
      }
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t restore this note.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Archived room notes')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: FutureBuilder<List<NoteModel>>(
              future: _items,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Padding(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      child: InlineError('Couldn’t load archived notes.',
                          onRetry: _reload));
                }
                if (!snapshot.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(
                          semanticsLabel: 'Loading archived notes'));
                }
                final notes = snapshot.data!;
                if (notes.isEmpty) {
                  return const Padding(
                      padding: EdgeInsets.all(AppSpacing.gutter),
                      child: EmptyState(
                          title: 'Nothing archived',
                          message:
                              'Notes archived from this room appear here.'));
                }
                return ListView(
                    padding: const EdgeInsets.all(AppSpacing.gutter),
                    children: [
                      for (final note in notes)
                        OrgNavTile(
                            title: note.title.isEmpty ? 'Untitled' : note.title,
                            subtitle: 'Archived',
                            leading: const ReferenceIcon('notes'),
                            trailing: TextButton(
                                onPressed: () => _restore(note),
                                child: const Text('Restore')))
                    ]);
              },
            ),
          ),
        ),
      );
}
