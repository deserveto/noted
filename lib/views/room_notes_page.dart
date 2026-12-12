import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/room_note_repository.dart';
import '../services/organization_realtime.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import 'add_edit_note_page.dart';

class RoomNotesPage extends StatefulWidget {
  const RoomNotesPage({super.key, required this.roomId});

  final String roomId;

  @override
  State<RoomNotesPage> createState() => _RoomNotesPageState();
}

class _RoomNotesPageState extends State<RoomNotesPage>
    with WidgetsBindingObserver {
  late final _repository = RoomNoteRepository(widget.roomId);
  late Future<List<NoteModel>> _notes;
  String? _category;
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
    unawaited(_realtime?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_refresh);
  }

  void _refresh() {
    final gen = ++_loadGen;
    _notes = _repository.list().then((value) {
      if (gen != _loadGen) throw StateError('Stale refresh');
      return value;
    });
    _notes.ignore();
  }

  Future<void> _open(String? id) async {
    if (_opening || !_repository.sameAccount) return;
    setState(() => _opening = true);
    final editor = RoomNoteRepository(widget.roomId);
    final uid = context.read<AuthViewModel>().user?.uid ?? '';
    try {
      final NoteModel? note;
      if (id == null) {
        await editor.refreshRole();
        if (!editor.canEdit) throw StateError('Room is read-only.');
        note = NoteModel.empty(uid).copyWith(category: 'General');
      } else {
        note = await editor.find(id);
        if (note == null) throw StateError('Note is unavailable.');
      }
      if (!mounted || !editor.sameAccount) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => AddEditNotePage(note: note, roomNotes: editor),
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
    return Scaffold(
      appBar: AppBar(title: const Text('Room notes')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: !_repository.sameAccount
              ? const Text('Sign in to view room notes.')
              : FutureBuilder<List<NoteModel>>(
                  future: _notes,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                          child: CircularProgressIndicator(
                              semanticsLabel: 'Loading room notes'));
                    }
                    if (snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.all(24),
                        child: InlineError('Couldn’t load notes in this room.',
                            onRetry: () => setState(_refresh)),
                      );
                    }
                    final notes = snapshot.data!;
                    final categories = notes
                        .map((note) => note.category)
                        .toSet()
                        .toList()
                      ..sort();
                    final selected =
                        categories.contains(_category) ? _category : null;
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
                        padding: const EdgeInsets.all(24),
                        children: [
                          if (_repository.canEdit)
                            ListTile(
                              leading: const ReferenceIcon('plus'),
                              title: const Text('New room note'),
                              onTap: _opening ? null : () => _open(null),
                            ),
                          if (categories.length > 1)
                            Wrap(
                              spacing: 8,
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
                          if (notes.isEmpty)
                            const Text('This room has no notes yet.'),
                          for (final note in notes)
                            if (selected == null || selected == note.category)
                              ListTile(
                                leading: const ReferenceIcon('notes'),
                                title: Text(note.title.trim().isEmpty
                                    ? 'Untitled'
                                    : note.title),
                                subtitle: Text(note.category),
                                onTap:
                                    _opening ? null : () => _open(note.noteId),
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
