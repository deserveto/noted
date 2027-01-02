import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/organization_repository.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/error_messages.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/note_card.dart';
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

/// Starts a note in a room. Throws when this person may not write there.
Future<void> createRoomNote(
  BuildContext context, {
  required String roomId,
  String? roomLabel,
  String? organizationId,
}) async {
  final editor = RoomNoteRepository(roomId);
  final uid = context.read<AuthViewModel>().user?.uid ?? '';
  await editor.refreshRole();
  if (!editor.canEdit) throw StateError('Room is read-only.');
  if (!context.mounted || !editor.sameAccount) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => AddEditNotePage(
      note: NoteModel.empty(uid).copyWith(category: 'General'),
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
      final version = (data.notes.length, data.notes.firstOrNull?.updatedAt);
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
        outcome =
            isMissingRpc(error) ? _TextSearch.unavailable : _TextSearch.failed;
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
    final label = widget.roomLabel ?? widget.roomName;
    try {
      id == null
          ? await createRoomNote(context,
              roomId: widget.roomId,
              roomLabel: label,
              organizationId: widget.organizationId)
          : await openRoomNote(context,
              editor: RoomNoteRepository(widget.roomId),
              noteId: id,
              roomLabel: label,
              organizationId: widget.organizationId);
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
    return NotedPage(
        title: 'Notes',
        actions: [
          if (_repository.canEdit)
            IconButton(
              tooltip: 'New room note',
              onPressed: _opening ? null : () => _open(null),
              icon: const ReferenceIcon('plus'),
            ),
        ],
        body: !_repository.sameAccount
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
                      child: NotedStatus.error(
                          'Couldn’t load notes in this room.',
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
                      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter,
                          AppSpacing.sm, AppSpacing.gutter, 40),
                      children: [
                        OrgBreadcrumb([
                          ...?widget.breadcrumb,
                          if (widget.roomName != null)
                            (
                              label: widget.roomName!,
                              onTap: () => Navigator.maybePop(context)
                            )
                          else if (widget.roomLabel != null)
                            (label: widget.roomLabel!, onTap: null),
                        ]),
                        if (!_repository.canEdit)
                          const NotedStatus.notice('View only'),
                        if (notes.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: NotedSearchField(
                                    controller: _search,
                                    label: 'Search room notes',
                                    onChanged: _setQuery),
                              ),
                              const SizedBox(width: 8),
                              NotedMenuButton<_RoomNoteSort>(
                                  tooltip: 'Sort room notes',
                                  icon: 'sort',
                                  options: [
                                    for (final (value, label) in const [
                                      (_RoomNoteSort.updated, 'Last edited'),
                                      (_RoomNoteSort.title, 'Title A to Z'),
                                      (_RoomNoteSort.created, 'Date created'),
                                    ])
                                      NotedOption(value, label,
                                          selected: value == _sort),
                                  ],
                                  onSelected: (v) => setState(() => _sort = v)),
                            ],
                          ),
                        ],
                        if (categories.length > 1) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              NotedChip('All categories',
                                  selected: selected == null,
                                  onTap: () =>
                                      setState(() => _category = null)),
                              for (final category in categories)
                                NotedChip(category,
                                    selected: selected == category,
                                    onTap: () =>
                                        setState(() => _category = category)),
                            ],
                          ),
                        ],
                        if (_textSearch == _TextSearch.failed) ...[
                          const SizedBox(height: 12),
                          NotedStatus.error(
                            'Couldn’t search inside notes. Showing title and category matches.',
                            onRetry: () => setState(_searchText),
                          ),
                        ],
                        if (_textSearch == _TextSearch.unavailable) ...[
                          const SizedBox(height: 12),
                          const NotedStatus.notice(
                              'Searching inside notes isn’t available yet. Showing title and category matches.'),
                        ],
                        const SizedBox(height: 16),
                        if (notes.isEmpty)
                          NotedStatus.empty('No room notes yet',
                              actionLabel:
                                  _repository.canEdit ? 'New room note' : null,
                              onAction: _opening || !_repository.canEdit
                                  ? null
                                  : () => _open(null))
                        else if (filtered.isEmpty &&
                            _textSearch == _TextSearch.running)
                          const Text('Searching inside notes…')
                        else if (filtered.isEmpty)
                          NotedStatus.empty('No matching notes',
                              actionLabel: 'Clear filters', onAction: () {
                            _search.clear();
                            _setQuery('');
                            setState(() => _category = null);
                          })
                        else
                          NotedSection(children: [
                            for (final note in filtered)
                              NoteRow(note,
                                  detail: [
                                    note.category,
                                    if (data.authors[note.userId] != null)
                                      'By ${data.authors[note.userId]}',
                                  ].join(' · '),
                                  onTap: _opening
                                      ? null
                                      : () => _open(note.noteId)),
                          ]),
                        if (_repository.canEdit)
                          TextButton(
                              onPressed: () async {
                                await Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                        builder: (_) => _ArchivedRoomNotesPage(
                                            repository: _repository)));
                                // One of them may have been restored.
                                if (mounted) setState(_refresh);
                              },
                              child: const Text('Archived notes')),
                      ],
                    ),
                  );
                },
              ));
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
    setState(() {
      _items = widget.repository.listArchived();
    });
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
  Widget build(BuildContext context) => NotedPage(
      title: 'Archived room notes',
      body: FutureBuilder<List<NoteModel>>(
        future: _items,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
                padding: const EdgeInsets.all(AppSpacing.gutter),
                child: NotedStatus.error('Couldn’t load archived notes.',
                    onRetry: _reload));
          }
          if (!snapshot.hasData) {
            return const NotedStatus.loading('Loading archived notes');
          }
          final notes = snapshot.data!;
          if (notes.isEmpty) {
            return const Padding(
                padding: EdgeInsets.all(AppSpacing.gutter),
                child: NotedStatus.empty('Nothing archived'));
          }
          return ListView(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
              children: [
                for (final note in notes)
                  NotedRow(
                      title: note.title.isEmpty ? 'Untitled' : note.title,
                      trailing: TextButton(
                          onPressed: () => _restore(note),
                          child: const Text('Restore')))
              ]);
        },
      ));
}
