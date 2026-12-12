import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_model.dart';
import '../models/organization_scope.dart';
import '../services/supabase_service.dart';
import '../utils/note_draft_reconciliation.dart';
import 'note_editor_store.dart';
import 'paginated_query.dart';

class RoomNoteRepository implements NoteEditorStore {
  RoomNoteRepository(this.roomId, {SupabaseClient? client})
      : _override = client,
        _uid = (client ?? SupabaseService.maybeClient)?.auth.currentUser?.id;

  final String roomId;
  final SupabaseClient? _override;
  SupabaseClient get _client => _override ?? SupabaseService.client;
  final String? _uid;
  late final String _draftId = _newId();
  ScopeRole? _role;

  bool get sameAccount => _uid != null && _client.auth.currentUser?.id == _uid;
  bool get canEdit =>
      sameAccount && (_role == ScopeRole.member || _role == ScopeRole.manager);
  bool canArchive(NoteModel note) =>
      canEdit && (_role == ScopeRole.manager || note.userId == _uid);

  Future<void> refreshRole() async {
    _checkAccount();
    final value = await _client
        .rpc('organization_room_content_role', params: {'p_room_id': roomId});
    _checkAccount();
    _role = value == null ? null : ScopeRole.values.byName(value as String);
  }

  Future<List<NoteModel>> list() async {
    await refreshRole();
    if (_role == null) throw StateError('Room is unavailable.');
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organization_room_notes')
            .select(
                'note_id,created_by,title,category,color,created_at,updated_at')
            .eq('room_id', roomId)
            .order('updated_at', ascending: false)
            .order('note_id')
            .range(start, end));
    _checkAccount();
    return rows.map(_fromRow).toList();
  }

  Future<NoteModel?> find(String noteId) async {
    await refreshRole();
    if (_role == null) return null;
    final row = await _client
        .from('organization_room_notes')
        .select()
        .eq('room_id', roomId)
        .eq('note_id', noteId)
        .maybeSingle();
    _checkAccount();
    return row == null ? null : _fromRow(row);
  }

  @override
  Stream<NoteModel?> watchNote(String noteId) async* {
    while (sameAccount) {
      try {
        final note = await find(noteId);
        yield note;
        if (note == null) return;
      } catch (error, stack) {
        yield* Stream.error(error, stack);
      }
      await Future<void>.delayed(const Duration(seconds: 10));
    }
    yield null;
  }

  @override
  Future<String> createNote(NoteModel note) async {
    final response = await _commit(_draftId, null, note);
    final remote = response['remote'];
    if (remote is Map<String, dynamic>) {
      throw NoteConflictException(_fromRow(remote));
    }
    return _fromRow(response['note'] as Map<String, dynamic>).noteId;
  }

  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async {
    if (local.noteId.isEmpty || local.noteId != base.noteId) {
      throw ArgumentError('A saved note and matching base are required.');
    }
    var candidate = local;
    var expected = base.revision;
    for (var attempt = 0; attempt < 5; attempt++) {
      final response = await _commit(local.noteId, expected, candidate);
      final committed = response['note'];
      if (committed is Map<String, dynamic>) return _fromRow(committed);
      final remote = _fromRow(response['remote'] as Map<String, dynamic>);
      candidate = reconcileNoteDraft(base: base, local: local, remote: remote);
      expected = remote.revision;
    }
    throw StateError('The note changed repeatedly. Try saving again.');
  }

  Future<Map<String, dynamic>> _commit(
      String id, int? revision, NoteModel note) async {
    _checkAccount();
    final value = await _client.rpc('commit_organization_room_note', params: {
      'p_room_id': roomId,
      'p_note_id': id,
      'p_expected_revision': revision,
      'p_draft': {
        'title': note.title,
        'category': note.category,
        'content': note.content,
        'color': note.color,
        'attachments': note.attachments,
      },
    });
    _checkAccount();
    return value as Map<String, dynamic>;
  }

  @override
  Future<void> deleteNote(String noteId) => _archive(noteId, true);

  @override
  Future<void> restoreNote(String noteId) => _archive(noteId, false);

  Future<void> _archive(String id, bool archived) async {
    _checkAccount();
    await _client.rpc('set_organization_room_note_archived', params: {
      'p_room_id': roomId,
      'p_note_id': id,
      'p_archived': archived,
    });
    _checkAccount();
  }

  void _checkAccount() {
    if (!sameAccount) throw StateError('The active account changed.');
  }

  NoteModel _fromRow(Map<String, dynamic> row) =>
      NoteModel.fromMap({...row, 'user_id': row['created_by']});

  static String _newId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-${value.substring(12, 16)}-'
        '${value.substring(16, 20)}-${value.substring(20)}';
  }
}
