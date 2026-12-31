import 'dart:async';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_model.dart';
import '../models/organization_scope.dart';
import '../services/organization_realtime.dart';
import '../services/supabase_service.dart';
import '../utils/note_draft_reconciliation.dart';
import 'connection_failure.dart';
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
  String _draftId = _newId();
  ScopeRole? _role;

  String? get userId => _uid;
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

  /// The room's most recently edited notes, without their text.
  Future<List<NoteModel>> recent({int limit = 3}) async {
    _checkAccount();
    final rows = await _client
        .from('organization_room_notes')
        .select('note_id,created_by,title,category,color,created_at,updated_at')
        .eq('room_id', roomId)
        .order('updated_at', ascending: false)
        .order('note_id')
        .limit(limit);
    _checkAccount();
    return rows.map(_fromRow).toList();
  }

  /// IDs of the room's notes whose title, category or visible text contains
  /// [query]. [list] leaves the text out because a note can be 2 MB.
  Future<Set<String>> search(String query) async {
    _checkAccount();
    final ids = await _client.rpc<List<dynamic>>(
        'search_organization_room_notes',
        params: {'p_room_id': roomId, 'p_query': query});
    _checkAccount();
    return ids.cast<String>().toSet();
  }

  Future<List<NoteModel>> listArchived() async {
    await refreshRole();
    if (_role == null) throw StateError('Room is unavailable.');
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .rpc<List<Map<String, dynamic>>>(
                'list_archived_organization_room_notes',
                params: {'p_room_id': roomId})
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
  Stream<NoteModel?> watchNote(String noteId) {
    late final StreamController<NoteModel?> controller;
    Timer? timer;
    OrganizationRealtimeSubscription? realtime;
    var active = true;
    var inFlight = false;
    var queued = false;
    var generation = 0;

    Future<void> poll() async {
      if (!active || controller.isClosed) return;
      if (!sameAccount) {
        controller.add(null);
        active = false;
        timer?.cancel();
        unawaited(realtime?.dispose());
        await controller.close();
        return;
      }
      if (inFlight) {
        queued = true;
        return;
      }
      inFlight = true;
      final gen = ++generation;
      try {
        final note = await find(noteId);
        if (!active || controller.isClosed || gen != generation) return;
        controller.add(note);
        if (note == null) {
          active = false;
          timer?.cancel();
          unawaited(realtime?.dispose());
          await controller.close();
        }
      } catch (error, stack) {
        if (!active || controller.isClosed || gen != generation) return;
        controller.addError(error, stack);
      } finally {
        inFlight = false;
        if (queued && active && !controller.isClosed) {
          queued = false;
          unawaited(poll());
        }
      }
    }

    controller = StreamController<NoteModel?>(
      onListen: () {
        unawaited(poll());
        realtime = OrganizationRealtimeSubscription(
          channelName: 'room-note-$roomId-$noteId',
          client: _override,
          watches: [
            (
              table: 'organization_room_notes',
              filterColumn: 'room_id',
              filterValue: roomId,
            ),
            (
              table: 'organization_room_members',
              filterColumn: 'room_id',
              filterValue: roomId,
            ),
            if (_uid != null)
              (
                table: 'organization_members',
                filterColumn: 'user_id',
                filterValue: _uid,
              ),
          ],
          onInvalidate: () => unawaited(poll()),
        );
        timer = Timer.periodic(const Duration(seconds: 10), (_) {
          unawaited(poll());
        });
      },
      onCancel: () async {
        active = false;
        timer?.cancel();
        await realtime?.dispose();
      },
    );

    return controller.stream;
  }

  // A save that got no answer. It is resent with the same operation id before
  // anything newer, so the server applies it once.
  final _unanswered = <String, RoomNoteSave>{};

  // Text already on the server that the editor does not know was accepted. It
  // replaces the editor's base only while the editor still passes that base.
  final _accepted = <String, ({RoomNoteSave save, NoteModel current})>{};

  /// A save the editor has no answer for, so a stored draft can settle it after
  /// the app restarts. An empty [noteId] means the new note, which has no
  /// [editorBase]. An accepted save counts only while that base is still used.
  RoomNoteSave? unansweredSave(String noteId,
      {required NoteModel? editorBase}) {
    final id = noteId.isEmpty ? _draftId : noteId;
    final accepted = _accepted[id]?.save;
    return _unanswered[id] ??
        (accepted != null && _sameVersion(accepted.editorBase, editorBase)
            ? accepted
            : null);
  }

  /// Continues a save from an earlier session. The next save settles it first,
  /// and the server applies it at most once.
  void resume(RoomNoteSave save, {required NoteModel? editorBase}) {
    if (editorBase == null) _draftId = save.noteId;
    _unanswered[save.noteId] = save.withEditorBase(editorBase);
  }

  @override
  Future<String> createNote(NoteModel note) async =>
      (await _save(_draftId, note, null)).noteId;

  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async {
    if (local.noteId.isEmpty || local.noteId != base.noteId) {
      throw ArgumentError('A saved note and matching base are required.');
    }
    return _save(local.noteId, local, base);
  }

  Future<NoteModel> _save(String id, NoteModel local, NoteModel? base) async {
    final earlier = _unanswered[id];
    if (earlier != null) {
      try {
        final current = await _apply(earlier);
        _accepted[id] = (save: earlier, current: current);
      } catch (error) {
        if (base == null &&
            error is PostgrestException &&
            error.code == '42501') {
          // The new note was archived or removed meanwhile, so what the person
          // has written becomes a note of its own.
          _unanswered.remove(id);
          final fresh = _draftId = _newId();
          try {
            return await _save(fresh, local, null);
          } on PostgrestException catch (refusal) {
            if (refusal.code == '42501') {
              // The room itself is closed to them, so the first note may still
              // be there when access returns.
              _unanswered.remove(fresh);
              _unanswered[id] = earlier;
              _draftId = id;
            }
            rethrow;
          }
        }
        // Any other refusal, such as lost access, leaves it unknown whether
        // the first attempt was applied.
        if (error is! NoteConflictException && !isContentRefusal(error)) {
          rethrow;
        }
        // It was never applied, and the save below carries the same text. What
        // it was built on may still be newer than the editor's base.
        final knownBase = earlier.base, current = earlier.current;
        if (knownBase != null && current != null) {
          _accepted[id] = (
            save: RoomNoteSave(
              noteId: id,
              operationId: _newId(),
              local: knownBase,
              editorBase: earlier.editorBase,
              base: knownBase,
              current: current,
            ),
            current: current
          );
        }
      }
      _unanswered.remove(id);
    }
    var accepted = _accepted[id];
    if (accepted != null && !_sameVersion(accepted.save.editorBase, base)) {
      // The person has since chosen a version to continue from.
      _accepted.remove(id);
      accepted = null;
    }
    final save = RoomNoteSave(
      noteId: id,
      operationId: _newId(),
      local: local,
      editorBase: base,
      base: accepted?.save.local ?? base,
      current: accepted?.current,
    );
    _unanswered[id] = save;
    try {
      final saved = await _apply(save);
      _unanswered.remove(id);
      _accepted.remove(id);
      return saved;
    } catch (error) {
      if (!isConnectionFailure(error)) _unanswered.remove(id);
      rethrow;
    }
  }

  static bool _sameVersion(NoteModel? a, NoteModel? b) =>
      a?.revision == b?.revision &&
      a?.title == b?.title &&
      a?.content == b?.content;

  Future<NoteModel> _apply(RoomNoteSave save) async {
    final id = save.noteId;
    final base = save.base;
    var candidate = save.local;
    var expected = base?.revision;
    final current = save.current;
    if (base != null && current != null) {
      candidate =
          reconcileNoteDraft(base: base, local: save.local, remote: current);
      expected = current.revision;
    }
    for (var attempt = 0; attempt < 5; attempt++) {
      final response =
          await _commit(id, expected, candidate, save.operationId);
      final committed = response['note'];
      if (committed is Map<String, dynamic>) return _fromRow(committed);
      final remote = _fromRow(response['remote'] as Map<String, dynamic>);
      if (base == null) throw NoteConflictException(remote);
      candidate =
          reconcileNoteDraft(base: base, local: save.local, remote: remote);
      expected = remote.revision;
    }
    throw StateError('The note changed repeatedly. Try saving again.');
  }

  Future<Map<String, dynamic>> _commit(
      String id, int? revision, NoteModel note, String operationId) async {
    _checkAccount();
    final params = {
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
    };
    dynamic value;
    try {
      value = await _client.rpc('commit_organization_room_note_once',
          params: {...params, 'p_operation_id': operationId});
    } on PostgrestException catch (error) {
      // An older backend, or a schema cache that is reloading.
      if (error.code != 'PGRST202') rethrow;
      value =
          await _client.rpc('commit_organization_room_note', params: params);
    }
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

class RoomNoteSave {
  const RoomNoteSave({
    required this.noteId,
    required this.operationId,
    required this.local,
    this.editorBase,
    this.base,
    this.current,
  });

  static RoomNoteSave? fromJson(Object? json) {
    if (json is! Map) return null;
    NoteModel? note(String key) => json[key] is Map
        ? NoteModel.fromMap(Map<String, dynamic>.from(json[key] as Map))
        : null;
    final noteId = json['noteId'], operationId = json['operationId'];
    final local = note('local');
    if (noteId is! String || operationId is! String || local == null) {
      return null;
    }
    return RoomNoteSave(
      noteId: noteId,
      operationId: operationId,
      local: local,
      base: note('base'),
      current: note('current'),
    );
  }

  RoomNoteSave withEditorBase(NoteModel? editorBase) => RoomNoteSave(
        noteId: noteId,
        operationId: operationId,
        local: local,
        editorBase: editorBase,
        base: base,
        current: current,
      );

  Map<String, dynamic> toJson() => {
        'noteId': noteId,
        'operationId': operationId,
        'local': local.toMap(),
        if (base != null) 'base': base!.toMap(),
        if (current != null) 'current': current!.toMap(),
      };

  final String noteId;
  final String operationId;
  final NoteModel local;

  /// The version the editor compared with, which can be older than [base].
  final NoteModel? editorBase;
  final NoteModel? base;

  /// The server's note when it is already known to contain [base].
  final NoteModel? current;
}
