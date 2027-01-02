import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../models/note_model.dart';
import '../repositories/connection_failure.dart';
import '../repositories/note_repository.dart';
import '../repositories/note_editor_store.dart';
import '../repositories/room_note_repository.dart';
import '../repositories/workspace_repository.dart';
import '../services/attachment_service.dart';
import '../services/collaboration_service.dart';
import '../services/editor_session.dart';
import '../services/media_url_resolver.dart';
import '../services/offline_note_store.dart';
import '../services/room_draft_store.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/markdown_formatter.dart';
import '../utils/document_codec.dart';
import '../utils/inline_ai_edit.dart';
import '../utils/note_draft_reconciliation.dart';
import '../utils/note_image_document.dart';
import '../utils/note_text_style.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/rich_formatting_toolbar.dart';
import '../widgets/rich_note_embed.dart';
import '../widgets/note_attachments.dart';
import '../widgets/note_photo.dart';
import '../widgets/note_share_sheet.dart';
import '../widgets/note_card.dart' show LiveAvatarStack;
import '../widgets/pending_changes_sheet.dart';
import '../widgets/live_metadata.dart';
import '../repositories/profile_repository.dart';
import '../widgets/noted_ui.dart'
    show notedConfirm, notedSheet, notedToast, notedUndoSnackBar, relativeTime;
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/inline_ai_popup.dart';
import '../widgets/text_controller_scope.dart';
import 'ai_page.dart';
import 'workspaces_page.dart';

typedef NoteImagePicker = Future<XFile?> Function();

class AddEditNotePage extends StatefulWidget {
  const AddEditNotePage(
      {this.note,
      this.initialDate,
      this.repository,
      this.roomNotes,
      this.roomLabel,
      this.organizationId,
      this.attachmentService,
      this.pickImage,
      super.key});
  final NoteModel? note;
  final DateTime? initialDate;
  final NoteRepository? repository;
  final RoomNoteRepository? roomNotes;
  final String? roomLabel;
  final String? organizationId;
  final AttachmentService? attachmentService;
  final NoteImagePicker? pickImage;
  @override
  State<AddEditNotePage> createState() => _AddEditNotePageState();
}

/// What a failed attachment upload needs to retry without re-picking or
/// re-recording: the bytes are already in memory, only the network call failed.
/// Photos keep theirs in [PhotoUpload].
class _PendingAttachmentUpload {
  _PendingAttachmentUpload({
    required this.type,
    required this.bytes,
    required this.name,
    required this.mime,
    this.duration,
  });
  final String type;
  final Uint8List bytes;
  final String name;
  final String mime;
  final int? duration;
}

class _AddEditNotePageState extends State<AddEditNotePage>
    with WidgetsBindingObserver {
  late final NoteRepository _repository;
  late final NoteEditorStore _editorStore;
  bool get _isRoom => widget.roomNotes != null;
  // Autofocus the title only for a genuinely new, unsaved note so returning
  // to an existing one never steals focus or opens the keyboard unasked.
  late final bool _isNewNote = (widget.note?.noteId ?? '').isEmpty;
  late final AttachmentService _attachments;
  late final NoteImagePicker _pickImage;
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _titleFocus = FocusNode();
  final _bodyFocus = FocusNode();
  final _rich = quill.QuillController.basic();
  final _editorKey = GlobalKey<quill.EditorState>();
  final _richScroll = ScrollController();
  String _richBaseline = '';
  String? _documentError;
  StreamSubscription<NoteModel?>? _subscription;
  Timer? _debounce;
  Timer? _roomDraftTimer;
  Timer? _presenceTimer;
  NoteModel? _note;
  NoteModel? _baseNote;
  NoteModel? _pendingRemote;
  NoteModel? _conflict;

  /// A refused save, waiting in Pending changes. Once it leaves the queue the
  /// server has its text, so later edits must be compared with it.
  NoteModel? _parkedNote;

  NoteModel get _mergeBase {
    final parked = _parkedNote;
    return parked != null &&
            OfflineNoteStore.statusFor(_uid, parked.noteId) == null
        ? parked.copyWith(revision: NoteModel.unconfirmedRevision)
        : _baseNote!;
  }

  String _titleText = '';

  /// A room save got no answer, so the server may or may not hold its text.
  bool _roomSaveUnanswered = false;
  RoomNoteDraft? _recoveredDraft;
  bool _checkedRecoveredDraft = false;
  bool _foreground = true;
  bool _presenceEnabled = true;
  bool _loadingText = false;
  bool _dirty = false;
  bool _saving = false;
  bool _deleting = false;
  bool _uploading = false;
  DocumentInsertionAnchor? _imageInsertionAnchor;

  /// The photo being uploaded, or waiting for a retry. Its preview sits in the
  /// open document but is never saved.
  final _photo = ValueNotifier<PhotoUpload?>(null);
  final _localPhotos = <String, Uint8List>{};
  bool _placingPhoto = false;
  DocumentImageAnchor? _dragged;
  Offset? _dragPoint;
  final _dropLineY = ValueNotifier<double?>(null);
  EdgeDraggingAutoScroller? _dragScroller;
  bool get _photoUploading => _photo.value?.failed == false;
  _PendingAttachmentUpload? _pendingAttachmentUpload;
  quill.DefaultStyles? _quillStylesCache;
  double? _quillStylesTextSize;
  Brightness? _quillStylesBrightness;
  bool _focusMode = false;
  bool _format = false;
  bool _canPop = false;
  String? _error;
  String? _workspaceLabel;
  Future<bool>? _saveFuture;
  int _editVersion = 0;
  String _presenceUserId = '';

  String get _uid => context.read<AuthViewModel>().user?.uid ?? '';
  bool _accessUnavailable = false;
  bool _roomPollFailed = false;
  bool get _editable =>
      !_deleting &&
      !_accessUnavailable &&
      (widget.roomNotes?.canEdit ?? (_note?.canEdit(_uid) ?? false));
  @override
  void initState() {
    super.initState();
    EditorSession.active++;
    WidgetsBinding.instance.addObserver(this);
    _repository = widget.repository ?? NoteRepository();
    _editorStore = widget.roomNotes ?? _repository;
    _attachments = widget.attachmentService ??
        AttachmentService(roomId: widget.roomNotes?.roomId);
    _pickImage = widget.pickImage ?? _pickImageFromGallery;
    _titleText = _title.text;
    _title.addListener(_titleChanged);
    _body.addListener(_changed);
    _rich.addListener(_richChanged);
    _titleFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _bodyFocus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final presence = context.watch<SettingsViewModel>().settings.presence;
    if (presence != _presenceEnabled) {
      _presenceEnabled = presence;
      if (!presence) {
        _leavePresence();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sendPresence();
        });
      }
    }
    if (_note != null) return;
    final user = context.read<AuthViewModel>().user;
    final settings = context.read<SettingsViewModel>().settings;
    _note = widget.note ??
        NoteModel.empty(user?.uid ?? '',
                ownerName: user?.name ?? '', ownerEmail: user?.email ?? '')
            .copyWith(
                category: settings.defaultCat,
                color: settings.defaultColor == 'auto'
                    ? const [
                        'blue',
                        'pink',
                        'mint',
                        'yellow',
                        'peach',
                        'lav'
                      ][context.read<NoteViewModel>().notes.length % 6]
                    : settings.defaultColor,
                createdAt: widget.initialDate);
    _baseNote = _note;
    if (!_isRoom) {
      _workspaceLabel =
          context.read<NoteViewModel>().workspaceNameFor(_note!.noteId);
    }
    _presenceUserId = user?.uid ?? '';
    _loadText(_note!);
    if (_note!.noteId.isNotEmpty) _listen();
    if (!_isRoom) unawaited(_refreshPendingStatus());
    if (_isRoom && !_checkedRecoveredDraft) {
      _checkedRecoveredDraft = true;
      unawaited(_checkRecoveredRoomDraft());
    }
  }

  Future<void> _refreshPendingStatus() async {
    final uid = _uid;
    if (uid.isEmpty) return;
    await const OfflineNoteStore().loadOutbox(uid);
  }

  void _loadText(NoteModel note) {
    _loadingText = true;
    final sameDocument = _richBaseline.isNotEmpty &&
        _documentError == null &&
        _body.text == note.content;
    final wasIgnoringFocus = _rich.ignoreFocusOnTextChange;
    _rich.ignoreFocusOnTextChange = true;
    if (_title.text != note.title) _title.text = note.title;
    _body.text = note.content;
    try {
      if (sameDocument) return;
      final photoAt = NoteImageDocument.localPhotoIndex(_rich.document);
      NoteImageDocument.removeLocalPhotos(_rich);
      final previous = _rich.document.toDelta();
      final selection = _rich.selection;
      final document = DocumentCodec.decode(note.content);
      final change = previous.diff(document.toDelta());
      _rich.document = document;
      _rich.updateSelection(
          TextSelection(
              baseOffset: change
                  .transformPosition(selection.baseOffset)
                  .clamp(0, document.length - 1),
              extentOffset: change
                  .transformPosition(selection.extentOffset)
                  .clamp(0, document.length - 1)),
          quill.ChangeSource.remote);
      if (photoAt != null) {
        NoteImageDocument.insertLocalPhoto(
            _rich, change.transformPosition(photoAt, force: false));
      }
      _richBaseline = DocumentCodec.encode(_rich.document);
      _documentError = null;
    } catch (error) {
      _documentError =
          "This note's content couldn't load safely. Close and reopen the note, or contact support if this keeps happening.";
    } finally {
      _rich.ignoreFocusOnTextChange = wasIgnoringFocus;
      _loadingText = false;
    }
  }

  void _richChanged() {
    _imageInsertionAnchor?.update(_rich.document);
    _photo.value?.replacing?.update(_rich.document);
    _dragged?.update(_rich.document);
    if (_loadingText || _documentError != null) return;
    final photo = _photo.value;
    if (photo != null &&
        photo.replacing == null &&
        !_placingPhoto &&
        NoteImageDocument.localPhotoIndex(_rich.document) == null) {
      // Deleted from the text like any other photo.
      _dropPhoto();
    }
    final encoded = DocumentCodec.encode(_rich.document);
    if (encoded == _richBaseline) return;
    _richBaseline = encoded;
    _body.text = encoded;
  }

  /// Restores the editor to a previously encoded document snapshot, used to
  /// undo an inline AI replace/insert.
  void _restoreDocument(String encoded) {
    final wasIgnoringFocus = _rich.ignoreFocusOnTextChange;
    _rich.ignoreFocusOnTextChange = true;
    _placingPhoto = true;
    try {
      final photoAt = NoteImageDocument.localPhotoIndex(_rich.document);
      _rich.document = DocumentCodec.decode(encoded);
      if (photoAt != null) NoteImageDocument.insertLocalPhoto(_rich, photoAt);
    } finally {
      _placingPhoto = false;
      _rich.ignoreFocusOnTextChange = wasIgnoringFocus;
    }
    _richChanged();
    _save();
  }

  int _insertionOffset() {
    final maximum = (_rich.document.length - 1).clamp(0, _rich.document.length);
    final selection = _rich.selection;
    if (selection.isValid) {
      return selection.extentOffset.clamp(0, maximum);
    }
    return maximum;
  }

  /// Moves the photo at [index] to its own line before [line]. The note's
  /// Undo and the message's Undo both take it back.
  void _movePhoto(int index, int line) {
    if (!_editable) return;
    final reference = NoteImageDocument.imageAt(_rich.document, index);
    final undo = NoteImageDocument.moveToLine(_rich, from: index, line: line);
    if (reference == null || undo == null) return;
    notedUndoSnackBar(context, 'Image moved', onUndo: () {
      if (!mounted || !_editable) return;
      // Undoing a move must not bring back an image removed since.
      if (NoteImageDocument.indexOf(_rich.document, reference) == null) return;
      undo.apply(_rich);
    });
  }

  /// Puts an image from the list under the note into the text, where it can
  /// be moved like any other.
  void _placeAttachment(Map<String, dynamic> attachment) {
    final reference = NoteImageDocument.attachmentReference(attachment);
    if (!_editable || reference == null) return;
    final before = _rich.document.toDelta();
    _rich.document.history.lastRecorded = 0;
    NoteImageDocument.insertImage(_rich, _rich.document.length - 1, reference);
    final undo = DocumentUndo(before: before, after: _rich.document.toDelta());
    notedUndoSnackBar(context, 'Image placed in the text', onUndo: () {
      if (mounted && _editable) undo.apply(_rich);
    });
  }

  void _photoDragStarted(String reference, int index) {
    _dragged = DocumentImageAnchor(
        document: _rich.document, reference: reference, index: index);
    final editor = _editorKey.currentContext;
    final scrollable = editor == null ? null : Scrollable.maybeOf(editor);
    _dragScroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(scrollable,
            velocityScalar: 30, onScrollViewScrolled: _trackDrag);
  }

  void _dragMoved(Offset point) {
    _dragPoint = point;
    _trackDrag();
  }

  void _trackDrag() {
    final point = _dragPoint;
    if (point == null || !mounted) return;
    final y = _dropSpot(point)?.y;
    if (y != null && y != _dropLineY.value) HapticFeedback.selectionClick();
    _dropLineY.value = y;
    _dragScroller?.startAutoScrollIfNecessary(
        Rect.fromCenter(center: point, width: 1, height: 120));
  }

  void _dragEnded() {
    _dragScroller?.stopAutoScroll();
    _dragPoint = null;
    _dropLineY.value = null;
  }

  void _photoDropped(Offset point) {
    final line = _dropSpot(point)?.line;
    final dragged = _dragged;
    _dragEnded();
    _dragged = null;
    if (line != null && dragged != null) _movePhoto(dragged.index, line);
  }

  /// The gap between lines nearest to [point], or null where a drop would
  /// change nothing.
  ({int line, double y})? _dropSpot(Offset point) {
    final editor = _editorKey.currentState?.renderEditor;
    final dragged = _dragged;
    if (editor == null || dragged == null || !dragged.isValid || !_editable) {
      return null;
    }
    final position = editor.getPositionForOffset(point);
    final outer = editor.childAtPosition(position);
    final RenderBox block = outer;
    // A list or quote holds its lines one level deeper.
    final RenderBox row = block is quill.RenderEditableContainerBox
        ? block.childAtPosition(outer.globalToLocalPosition(position))
        : block;
    final below = row.globalToLocal(point).dy > row.size.height / 2;
    final text = _rich.document.toPlainText();
    final lineIndex = '\n'
        .allMatches(text.substring(0, position.offset.clamp(0, text.length)))
        .length;
    final line = NoteImageDocument.dropLine(
        _rich.document, dragged.index, below ? lineIndex + 1 : lineIndex);
    if (line == null) return null;
    final edge = row.localToGlobal(Offset(0, below ? row.size.height : 0));
    return (line: line, y: editor.globalToLocal(edge).dy);
  }

  List<Map<String, dynamic>> _visibleAttachments(NoteModel note) {
    final inline = NoteImageDocument.images(_rich.document)
        .map((image) => NoteImageDocument.canonicalReference(image.reference))
        .toSet();
    return note.attachments.where((attachment) {
      final type = attachment['type'];
      if (type != 'image' && type != 'doodle') return true;
      final reference = NoteImageDocument.attachmentReference(attachment);
      return reference == null ||
          !inline.contains(NoteImageDocument.canonicalReference(reference));
    }).toList();
  }

  bool _mergeRemote(NoteModel remote, {NoteModel? original}) {
    final base = original ?? _mergeBase;
    final local = _note!.copyWith(title: _title.text, content: _body.text);
    try {
      final merged =
          reconcileNoteDraft(base: base, local: local, remote: remote);
      setState(() {
        _baseNote = remote;
        _parkedNote = null;
        _note = merged;
        _loadText(merged);
        _dirty = true;
        _conflict = null;
        _error = null;
      });
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 200), _save);
      return true;
    } catch (_) {
      setState(() {
        _conflict = remote;
        _error =
            'Both people changed the same note details. Your draft is preserved for review.';
      });
      return false;
    }
  }

  Future<void> _toggleFavorite() async {
    if (_note!.noteId.isEmpty) {
      _changeNote(_note!.copyWith(isFavorite: !_note!.isFavorite));
      return;
    }
    final before = _note!;
    setState(() {
      _note = before.copyWith(isFavorite: !before.isFavorite);
      _baseNote = _baseNote!.copyWith(isFavorite: !before.isFavorite);
    });
    try {
      await _repository.toggleFavorite(before);
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = _note!.copyWith(isFavorite: before.isFavorite);
          _baseNote = _baseNote!.copyWith(isFavorite: before.isFavorite);
          _error = 'Could not update favorite.';
        });
      }
    }
  }

  void _listen() {
    _subscription?.cancel();
    _subscription = _editorStore.watchNote(_note!.noteId).listen((remote) {
      if (!mounted) return;
      final recovering = _roomPollFailed;
      _roomPollFailed = false;
      if (remote == null || (_isRoom && !widget.roomNotes!.sameAccount)) {
        setState(() {
          _accessUnavailable = true;
          _recoveredDraft = null;
          if (_isRoom) {
            _dropRoomDraft();
            MediaUrlResolver.clearRoomMedia(widget.roomNotes!.roomId);
          }
          _error =
              'This note is no longer available. Your unsaved text is still here.';
        });
        if (_isRoom) {
          unawaited(_clearRoomDraft(noteId: _note?.noteId));
        }
        return;
      }
      if (recovering) {
        setState(() => _accessUnavailable = false);
        if (_dirty && !_saving && _conflict == null) {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 650), _save);
        }
      }
      _accessUnavailable = false;
      if (_isRoom && remote.revision < _baseNote!.revision) return;
      if (_roomSaveUnanswered && _dirty) {
        // This row may already hold the unanswered save. Merging it against
        // the old base would repeat that text, so settle the save first.
        if (!_saving && _conflict == null) {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 650), _save);
        }
        return;
      }
      if (remote.deletedAt != null) {
        setState(() => _error =
            'This note was moved to trash. Your unsaved text is still here.');
        return;
      }
      if (_saving) {
        _pendingRemote = remote;
        return;
      }
      if (!_dirty) {
        setState(() {
          _note = remote;
          _baseNote = remote;
          _parkedNote = null;
          _loadText(remote);
        });
      } else if (!remote.isUnconfirmed &&
          remote.revision != _baseNote!.revision) {
        _mergeRemote(remote);
      } else {
        setState(() {
          _note = _note!.copyWith(
              liveMemberIds: remote.liveMemberIds,
              liveRoles: remote.liveRoles,
              isFavorite: remote.isFavorite);
          _baseNote = _baseNote!.copyWith(
              liveMemberIds: remote.liveMemberIds,
              liveRoles: remote.liveRoles,
              isFavorite: remote.isFavorite);
        });
      }
    }, onError: (Object e) {
      if (mounted) {
        setState(() {
          if (_isRoom) {
            _roomPollFailed = true;
          } else {
            _error = 'Sync unavailable.';
          }
        });
      }
    });
    if (_isRoom) return;
    _presenceTimer?.cancel();
    _sendPresence();
    _presenceTimer =
        Timer.periodic(const Duration(seconds: 20), (_) => _sendPresence());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      if (_isRoom && _note?.noteId.isNotEmpty == true) _listen();
      _sendPresence();
    } else {
      if (_isRoom && _dirty && _editable && widget.roomNotes!.sameAccount) {
        unawaited(_persistRoomDraftNow());
      }
      _leavePresence();
    }
  }

  String _roomDraftNoteId([String? explicit]) =>
      (explicit ?? _note?.noteId ?? '').trim();

  Future<void> _persistRoomDraftNow() async {
    final room = widget.roomNotes;
    if (room == null ||
        !_dirty ||
        !_editable ||
        _accessUnavailable ||
        !room.sameAccount ||
        _uid.isEmpty ||
        _note == null) {
      return;
    }
    // An empty new note must not replace a draft that can still be restored.
    if (_note!.noteId.isEmpty &&
        _title.text.trim().isEmpty &&
        _rich.document.isEmpty()) {
      return;
    }
    await const RoomDraftStore().saveDraft(
      RoomNoteDraft(
        userId: _uid,
        organizationId: widget.organizationId,
        roomId: room.roomId,
        noteId: _roomDraftNoteId(),
        title: _title.text,
        content: _body.text,
        category: _note!.category,
        color: _note!.color,
        baseRevision: _baseNote?.revision ?? _note!.revision,
        base: _baseNote == null
            ? null
            : (
                title: _baseNote!.title,
                content: _baseNote!.content,
                category: _baseNote!.category,
                color: _baseNote!.color,
              ),
        unanswered: room
            .unansweredSave(_note!.noteId,
                editorBase: _note!.noteId.isEmpty ? null : _baseNote)
            ?.toJson(),
        savedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _clearRoomDraft({String? noteId}) async {
    final room = widget.roomNotes;
    if (room == null || _uid.isEmpty) return;
    await const RoomDraftStore().clearDraft(
      uid: _uid,
      roomId: room.roomId,
      noteId: _roomDraftNoteId(noteId),
    );
  }

  Future<void> _checkRecoveredRoomDraft() async {
    final room = widget.roomNotes;
    final current = _note;
    if (room == null ||
        current == null ||
        !room.sameAccount ||
        !room.canEdit ||
        _uid.isEmpty ||
        _accessUnavailable) {
      return;
    }
    final draft = await const RoomDraftStore().loadDraft(
      uid: _uid,
      roomId: room.roomId,
      noteId: _roomDraftNoteId(current.noteId),
    );
    if (!mounted ||
        draft == null ||
        _dirty ||
        _accessUnavailable ||
        !room.sameAccount) {
      return;
    }
    final differs = draft.title != current.title ||
        draft.content != current.content ||
        draft.category != current.category ||
        draft.color != current.color;
    if (!differs) {
      await _clearRoomDraft(noteId: current.noteId);
      return;
    }
    setState(() => _recoveredDraft = draft);
  }

  void _restoreRecoveredDraft() {
    final draft = _recoveredDraft;
    final current = _note;
    if (draft == null || current == null || !_editable) return;
    final unanswered = RoomNoteSave.fromJson(draft.unanswered);
    final local = current.copyWith(
      title: draft.title,
      content: draft.content,
      category: draft.category,
      color: draft.color,
      attachments: unanswered?.local.attachments,
      // Reopening a new note starts from a later time, which is not an edit.
      createdAt: unanswered?.local.createdAt,
    );
    final original = switch (draft.base) {
      final base? => current.copyWith(
          title: base.title,
          content: base.content,
          category: base.category,
          color: base.color,
          // Both sides must predate the same attachments, or one added by
          // someone else since then would look removed here.
          attachments: unanswered?.base?.attachments,
          revision: draft.baseRevision,
        ),
      null => null,
    };
    _editVersion++;
    setState(() {
      _recoveredDraft = null;
      _note = local;
      _loadText(local);
      _dirty = true;
      _error = null;
    });
    if (unanswered != null && (original != null || current.noteId.isEmpty)) {
      // The text is back on screen. The next save settles the earlier one
      // before it compares anything with the server.
      final isNew = current.noteId.isEmpty;
      widget.roomNotes!.resume(unanswered, editorBase: isNew ? null : original);
      if (!isNew) _baseNote = original;
      _roomSaveUnanswered = true;
    } else if (current.noteId.isNotEmpty &&
        draft.baseRevision != current.revision) {
      if (original == null) {
        // Without the original text, others' edits cannot be told apart from
        // this draft's, so ask instead of replacing them.
        setState(() {
          _conflict = current;
          _error =
              'This note changed elsewhere. Review both versions before saving.';
        });
      } else {
        _baseNote = original;
        _mergeRemote(current);
      }
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), _save);
  }

  Future<void> _discardRecoveredDraft() async {
    final draft = _recoveredDraft;
    setState(() => _recoveredDraft = null);
    if (draft != null) {
      await _clearRoomDraft(noteId: draft.noteId);
    }
  }

  void _dropRoomDraft() {
    _debounce?.cancel();
    final blank = NoteModel.empty('').copyWith(noteId: _note!.noteId);
    _note = blank;
    _baseNote = blank;
    _pendingRemote = null;
    _conflict = null;
    _dirty = false;
    _loadText(blank);
  }

  void _leavePresence() {
    if (_isRoom) return;
    if (_note == null || _note!.noteId.isEmpty || _presenceUserId.isEmpty) {
      return;
    }
    _repository
        .leavePresence(_note!.noteId, _presenceUserId)
        .catchError((Object _) {});
  }

  void _sendPresence() {
    if (!mounted ||
        !_foreground ||
        _note == null ||
        !_note!.isLive ||
        !context.read<SettingsViewModel>().settings.presence) {
      return;
    }
    final user = context.read<AuthViewModel>().user;
    if (user != null) {
      _repository
          .updatePresence(_note!.noteId, user.uid, user.name,
              typing: (_titleFocus.hasFocus || _bodyFocus.hasFocus) && _dirty)
          .catchError((Object _) {});
    }
  }

  /// The controller also reports cursor moves, such as the first focus.
  void _titleChanged() {
    if (_title.text == _titleText) return;
    _titleText = _title.text;
    _changed();
  }

  void _changed() {
    if (_loadingText || !mounted || !_editable) return;
    _editVersion++;
    setState(() {
      _dirty = true;
      _recoveredDraft = null;
      if (_conflict == null) _error = null;
    });
    if (_isRoom) {
      _roomDraftTimer?.cancel();
      _roomDraftTimer = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(_persistRoomDraftNow()),
      );
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 650), _save);
  }

  void _changeNote(NoteModel note) {
    setState(() => _note = note);
    _changed();
  }

  Future<bool> _save({bool forceCreate = false}) {
    if (_saveFuture != null) return _saveFuture!;
    final future = _performSave(forceCreate: forceCreate);
    _saveFuture = future;
    future.whenComplete(() => _saveFuture = null);
    return future;
  }

  Future<bool> _performSave({bool forceCreate = false}) async {
    _debounce?.cancel();
    if (!_dirty && (!forceCreate || _note!.noteId.isNotEmpty)) return true;
    if (_conflict != null || !_editable || (_isRoom && _roomPollFailed)) {
      return false;
    }
    final snapshot = _note!.copyWith(title: _title.text, content: _body.text);
    final version = _editVersion;
    if (!forceCreate &&
        snapshot.noteId.isEmpty &&
        snapshot.title.trim().isEmpty &&
        snapshot.plainText.trim().isEmpty &&
        snapshot.attachments.isEmpty) {
      return true;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      NoteModel saved;
      // Older versions parked a refused new note under a temporary id. Until it
      // leaves the queue there is no row to update.
      final parkedDraft = snapshot.noteId.startsWith('local-') &&
          OfflineNoteStore.statusFor(_uid, snapshot.noteId) != null;
      if (snapshot.noteId.isEmpty || parkedDraft) {
        final creating = _editorStore.createNote(snapshot.copyWith(noteId: ''));
        if (_isRoom) unawaited(_persistRoomDraftNow());
        final id = await creating;
        if (parkedDraft) {
          await const OfflineNoteStore()
              .removeOpsForNote(_uid, snapshot.noteId);
        }
        saved = snapshot.copyWith(noteId: id, updatedAt: DateTime.now());
      } else {
        // While a refused save is parked the queue supplies the base itself.
        // After it leaves, its text is what this edit builds on.
        final saving = _editorStore.saveCollaborative(
            snapshot,
            _parkedNote?.copyWith(revision: NoteModel.unconfirmedRevision) ??
                _baseNote!);
        if (_isRoom) unawaited(_persistRoomDraftNow());
        saved = await saving;
      }
      if (!mounted) return true;
      if (_isRoom && (_accessUnavailable || !widget.roomNotes!.sameAccount)) {
        setState(() => _saving = false);
        return false;
      }
      setState(() => _saving = false);
      _roomSaveUnanswered = false;
      if (_editVersion == version) {
        if (_isRoom) {
          _roomDraftTimer?.cancel();
          unawaited(_clearRoomDraft(noteId: saved.noteId));
        }
        setState(() {
          _note = saved;
          _baseNote = saved;
          _parkedNote = null;
          _dirty = false;
          _loadText(saved);
        });
      } else {
        // More typing may arrive while the transaction is awaiting the server.
        // Rebase those later operations on the actual committed result.
        _mergeRemote(saved, original: snapshot);
      }
      if (_isRoom && snapshot.noteId.isEmpty) {
        // The note has an id now, so later text is stored under that instead.
        unawaited(_persistRoomDraftNow());
        unawaited(_clearRoomDraft(noteId: ''));
      }
      if (snapshot.noteId.isEmpty) _listen();
      final pending = _pendingRemote;
      _pendingRemote = null;
      // A queued save is not on the server yet, so that row lacks its text.
      // The next refresh after the upload brings both together.
      if (pending != null &&
          !_baseNote!.isUnconfirmed &&
          pending.revision > _baseNote!.revision) {
        _mergeRemote(pending);
      }
      if (_dirty && _conflict == null) {
        _debounce = Timer(const Duration(milliseconds: 100), _save);
      }
      return !_dirty;
    } on NoteConflictException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          if (_isRoom &&
              (_accessUnavailable || !widget.roomNotes!.sameAccount)) {
            return;
          }
          _conflict = e.currentNote;
          _error =
              'This note changed elsewhere. Review both versions before saving.';
        });
      }
      return false;
    } catch (e) {
      if (!mounted) return false;
      if (_isRoom) {
        // Only an accepted save or the person's choice settles this. A refusal
        // says nothing about an earlier save that got no answer.
        _roomSaveUnanswered = _roomSaveUnanswered || isConnectionFailure(e);
        unawaited(_persistRoomDraftNow());
      }
      final base = _baseNote == null ? null : _mergeBase;
      if (!_isRoom && base != null && _uid.isNotEmpty) {
        // A permanent rejection becomes a parked change, so the status chip
        // offers the same Retry / Save as copy / Discard path as offline edits.
        final id = snapshot.noteId.isNotEmpty
            ? snapshot.noteId
            : NoteRepository.newNoteId();
        final local = snapshot.copyWith(noteId: id);
        final opId = 'rejected-${DateTime.now().microsecondsSinceEpoch}';
        try {
          await const OfflineNoteStore().enqueue(
              _uid,
              PendingNoteOperation(
                  opId: opId,
                  kind: snapshot.noteId.isEmpty
                      ? PendingNoteOpKind.create
                      : PendingNoteOpKind.saveCollaborative,
                  noteId: id,
                  queuedAt: DateTime.now(),
                  local: local,
                  base: snapshot.noteId.isEmpty ? null : base,
                  state: PendingNoteOpState.rejected,
                  lastError: e is StateError && e.message.isNotEmpty
                      ? e.message
                      : 'The server could not accept this change. Retry, keep it as a copy, or discard it.'));
          setState(() {
            _saving = false;
            _dirty = false;
            _note = local;
            if (snapshot.noteId.isEmpty) {
              _baseNote = local;
            } else {
              _parkedNote = local;
            }
            _error = null;
          });
          if (snapshot.noteId.isEmpty) _listen();
          return false;
        } catch (_) {
          // Fall through to the plain error when the local queue fails too.
        }
      }
      setState(() {
        _saving = false;
        _error = 'Could not save.';
      });
      return false;
    }
  }

  Future<void> _back() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final saved = await _save();
    if (!mounted) return;
    if (_uploading || _photo.value != null) {
      final photo = _photo.value != null;
      final leave = await notedConfirm(context,
          title: photo
              ? 'Leave without this image?'
              : 'Leave while this upload is running?',
          message: photo
              ? 'It is not uploaded yet, so it will not be in the note.'
              : 'The attachment will not be in the note.',
          confirmLabel: 'Leave',
          destructive: true);
      if (!leave || !mounted) return;
      _dropPhoto();
      setState(() => _uploading = false);
    }
    if (!saved) {
      final durable = _conflict == null &&
          OfflineNoteStore.statusFor(_uid, _note?.noteId ?? '') != null;
      if (durable) {
        // The change is parked on this device and will be offered for retry.
        setState(() => _canPop = true);
        Navigator.pop(context, _note?.noteId);
        return;
      }
      // Never dismiss an error or a newer in-flight edit by navigating away.
      final discard = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('Your changes are not saved'),
                content: const Text(
                    'Stay in this note to retry saving or review conflicting changes. Leaving now discards your unsaved changes.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Discard changes')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Keep writing'))
                ],
              ));
      if (discard != true || !mounted) return;
      if (_isRoom) {
        _roomDraftTimer?.cancel();
        unawaited(_clearRoomDraft());
      }
    }
    setState(() => _canPop = true);
    Navigator.pop(context, _note?.noteId);
  }

  @override
  void dispose() {
    EditorSession.leave();
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _roomDraftTimer?.cancel();
    _presenceTimer?.cancel();
    _subscription?.cancel();
    if (!_isRoom && _note?.isLive == true) {
      _repository
          .leavePresence(_note!.noteId, _presenceUserId)
          .catchError((Object _) {});
    }
    _dragScroller?.stopAutoScroll();
    _photo.dispose();
    _dropLineY.dispose();
    _rich.dispose();
    _richScroll.dispose();
    _title.dispose();
    _body.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  /// Rebuilds the Quill block styles only when text size or brightness
  /// actually change, instead of reconstructing them on every keystroke.
  quill.DefaultStyles _quillCustomStyles(
      BuildContext context, double textSize) {
    final brightness = Theme.of(context).brightness;
    final cached = _quillStylesCache;
    if (cached != null &&
        _quillStylesTextSize == textSize &&
        _quillStylesBrightness == brightness) {
      return cached;
    }
    final scheme = Theme.of(context).colorScheme;
    // h1/h2 sizes and negative tracking follow h3's existing -0.01 * size
    // ratio so the editor's block scale stays consistent with itself.
    final styles = quill.DefaultStyles(
      h1: quill.DefaultTextBlockStyle(
          TextStyle(
              fontFamily: 'DM Sans',
              fontSize: 28,
              fontWeight: FontWeight.w600,
              letterSpacing: -.28,
              color: scheme.onSurface),
          const quill.HorizontalSpacing(0, 0),
          const quill.VerticalSpacing(6, 10),
          const quill.VerticalSpacing(0, 0),
          null),
      h2: quill.DefaultTextBlockStyle(
          TextStyle(
              fontFamily: 'DM Sans',
              fontSize: 23,
              fontWeight: FontWeight.w600,
              letterSpacing: -.23,
              color: scheme.onSurface),
          const quill.HorizontalSpacing(0, 0),
          const quill.VerticalSpacing(4, 9),
          const quill.VerticalSpacing(0, 0),
          null),
      h3: quill.DefaultTextBlockStyle(
          TextStyle(
              fontFamily: 'DM Sans',
              fontSize: 19,
              fontWeight: FontWeight.w600,
              letterSpacing: -.19,
              color: scheme.onSurface),
          const quill.HorizontalSpacing(0, 0),
          const quill.VerticalSpacing(0, 9),
          const quill.VerticalSpacing(0, 0),
          null),
      quote: quill.DefaultTextBlockStyle(
          TextStyle(
              fontFamily: 'DM Sans',
              fontSize: 17,
              height: 1.7,
              color: scheme.onSurfaceVariant),
          const quill.HorizontalSpacing(14, 0),
          const quill.VerticalSpacing(0, 9),
          const quill.VerticalSpacing(0, 0),
          BoxDecoration(
              border:
                  Border(left: BorderSide(color: scheme.primary, width: 3)))),
      paragraph: quill.DefaultTextBlockStyle(
          TextStyle(
              fontFamily: 'DM Sans',
              fontSize: textSize,
              height: 1.7,
              color: scheme.onSurface),
          const quill.HorizontalSpacing(0, 0),
          const quill.VerticalSpacing(0, 9),
          const quill.VerticalSpacing(0, 0),
          null),
    );
    _quillStylesCache = styles;
    _quillStylesTextSize = textSize;
    _quillStylesBrightness = brightness;
    return styles;
  }

  Widget _statusTitle(BuildContext context, NoteModel note, bool viewOnly) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final uid = _uid;
    return ValueListenableBuilder<Map<String, Map<String, PendingNoteOpState>>>(
        valueListenable: OfflineNoteStore.pendingNotes,
        builder: (context, pendingByAccount, _) {
          final pending = pendingByAccount[uid]?[note.noteId];
          final rejected = pending == PendingNoteOpState.rejected;
          final queued = pending == PendingNoteOpState.queued;
          final error = _conflict != null;
          final label = error
              ? 'Conflict'
              : _isRoom && _roomPollFailed
                  ? (_dirty ? 'Offline draft' : 'Offline')
                  : viewOnly
                      ? (_isRoom ? 'Read-only' : 'View only')
                      : _saving
                          ? 'Saving…'
                          : _dirty
                              ? 'Unsaved'
                              : rejected
                                  ? 'Needs attention'
                                  : queued
                                      ? 'Waiting to sync'
                                      : note.noteId.isEmpty
                                          ? 'Draft'
                                          : note.isLive
                                              ? 'Synced'
                                              : 'Saved';
          final icon = error || _roomPollFailed || _saving || _dirty
              ? 'clock'
              : viewOnly
                  ? 'eye'
                  : rejected || queued
                      ? 'clock'
                      : note.noteId.isEmpty
                          ? 'doc'
                          : 'check';
          return Semantics(
              liveRegion: true,
              button: rejected || queued,
              excludeSemantics: true,
              label:
                  rejected || queued ? '$label. Open pending changes.' : label,
              child: InkWell(
                  borderRadius: AppRadii.controlAll,
                  onTap:
                      rejected || queued ? () => _showPendingChanges() : null,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            ReferenceIcon(icon,
                                size: 14,
                                color: error || rejected
                                    ? scheme.error
                                    : scheme.primary),
                            const SizedBox(width: 5),
                            Flexible(
                                child: Text(label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: error || rejected
                                            ? scheme.error
                                            : scheme.onSurfaceVariant)))
                          ])))));
        });
  }

  Future<void> _showPendingChanges() async {
    final uid = _uid;
    final note = _note;
    if (uid.isEmpty || note == null) return;
    final noteId = note.noteId;
    await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => SafeArea(
            child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.7,
                child: PendingChangesSheet(
                    uid: uid,
                    noteId: noteId,
                    onCopied: (newId) {
                      if (!mounted) return;
                      final saved = note.copyWith(
                          noteId: newId,
                          title: _title.text,
                          content: _body.text);
                      setState(() {
                        _note = saved;
                        _baseNote = saved;
                        _dirty = false;
                        _conflict = null;
                        _error = null;
                        _loadText(saved);
                      });
                      _listen();
                    },
                    onDiscarded: (original, {required neverSaved}) {
                      if (!mounted) return;
                      if (neverSaved) {
                        Navigator.pop(context);
                        return;
                      }
                      final base = original ?? _baseNote;
                      if (base != null) {
                        _debounce?.cancel();
                        setState(() {
                          _note = base;
                          _baseNote = base;
                          _parkedNote = null;
                          _dirty = false;
                          _conflict = null;
                          _error = null;
                          _loadText(base);
                        });
                        _listen();
                      }
                    }))));
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.roomNotes;
    if (room != null) {
      context.watch<AuthViewModel>();
      if (_accessUnavailable || !room.sameAccount) {
        return PopScope(
            canPop: true,
            child: Scaffold(
              appBar: AppBar(title: const Text('Room note')),
              body: const Center(
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.gutter),
                  child: Text('This room note is unavailable.'),
                ),
              ),
            ));
      }
    }
    final note = _note!;
    final roomMediaPrefix = room == null
        ? null
        : MediaUrlResolver.canonicalUri(
            MediaUrlResolver.roomMediaBucket, '${room.roomId}/${note.noteId}/');
    final settings = context.watch<SettingsViewModel>().settings;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final writing = _titleFocus.hasFocus || _bodyFocus.hasFocus;
    final viewOnly = !_editable;
    _rich.readOnly = !_editable;
    return PopScope(
        canPop: _canPop,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            leading: IconButton(
                tooltip: _isRoom ? 'Back to room' : 'Back to notes',
                onPressed: _back,
                icon: const ReferenceIcon('back')),
            titleSpacing: 0,
            title: _statusTitle(context, note, viewOnly),
            // Keep the same set of actions whether or not the editor has
            // focus: swapping them for a single "Done" button made the
            // header jump in width every time the body gained focus (E-05).
            actions: [
              if (note.isLive)
                IconButton(
                    tooltip: 'Collaborators',
                    onPressed: note.isOwner(_uid) ? _share : _members,
                    icon: LiveAvatarStack(note: note, size: 26)),
              // The formatting toolbar has its own while it is open.
              if (_editable && !_format)
                ListenableBuilder(
                    listenable: _rich,
                    builder: (context, _) => IconButton(
                        tooltip: 'Undo',
                        onPressed: _rich.hasUndo ? _rich.undo : null,
                        icon: const ReferenceIcon('undo', size: 20))),
              if (writing)
                IconButton(
                    tooltip: 'Done',
                    onPressed: () {
                      _titleFocus.unfocus();
                      _bodyFocus.unfocus();
                      FocusScope.of(context).unfocus();
                      _save();
                    },
                    icon: const ReferenceIcon('check', size: 20)),
              PopupMenuButton<String>(
                  tooltip: 'More actions',
                  icon: const ReferenceIcon('more'),
                  onSelected: _menu,
                  itemBuilder: (_) => [
                        PopupMenuItem(
                            value: 'focus',
                            child: Text(
                                _focusMode ? 'Exit focus mode' : 'Focus mode')),
                        if (!_isRoom)
                          PopupMenuItem(
                              value: 'favorite',
                              child: Text(note.isFavorite
                                  ? 'Remove from favorites'
                                  : 'Add to favorites')),
                        if (!_isRoom)
                          PopupMenuItem(
                              value: 'share',
                              enabled: note.isOwner(_uid),
                              child: const Text('Share')),
                        if (!_isRoom)
                          const PopupMenuItem(
                              value: 'duplicate', child: Text('Duplicate')),
                        if (!_isRoom && _editable)
                          const PopupMenuItem(
                              value: 'date', child: Text('Edit date')),
                        const PopupMenuItem(
                            value: 'copy', child: Text('Copy text')),
                        if (room?.canArchive(note) ?? note.isOwner(_uid))
                          const PopupMenuItem(
                              value: 'delete', child: Text('Delete note'))
                      ]),
            ],
          ),
          body: SafeArea(
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 700),
                      child: Column(children: [
                        if (_isRoom && _roomPollFailed)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                            child: OrgNoticeBanner(
                              icon: 'clock',
                              message:
                                  'Connection interrupted. Your draft stays on this device until connection returns.',
                              action: TextButton(
                                onPressed: _listen,
                                child: const Text('Retry'),
                              ),
                            ),
                          ),
                        if (_isRoom && _recoveredDraft != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                            child: OrgNoticeBanner(
                              icon: 'history',
                              message:
                                  'Recovered an unsaved draft from ${relativeTime(_recoveredDraft!.savedAt)}.',
                              action: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: _discardRecoveredDraft,
                                    child: const Text('Discard'),
                                  ),
                                  TextButton(
                                    onPressed: _restoreRecoveredDraft,
                                    child: const Text('Restore'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (viewOnly && !_isRoom)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 4, 16, 6),
                            child: OrgNoticeBanner(
                              icon: 'eye',
                              message:
                                  'View only. Edits are not saved. Ask the owner for edit access.',
                            ),
                          ),
                        if (_error != null &&
                            (!_isRoom || !_roomPollFailed || _conflict != null))
                          Material(
                              color: scheme.errorContainer,
                              child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  child: Row(children: [
                                    Expanded(
                                        child: Text(_error!,
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                    color: scheme
                                                        .onErrorContainer))),
                                    TextButton(
                                        onPressed: _conflict != null
                                            ? _reviewConflict
                                            : _photo.value?.failed == true
                                                ? _retryPhoto
                                                : _pendingAttachmentUpload !=
                                                        null
                                                    ? _retryAttachmentUpload
                                                    : _save,
                                        child: Text(_conflict != null
                                            ? 'Review'
                                            : 'Retry'))
                                  ]))),
                        if (_uploading) const LinearProgressIndicator(),
                        Expanded(
                            child: _photoDropArea(SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(
                                    AppSpacing.gutter,
                                    4,
                                    AppSpacing.gutter,
                                    28),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (_isRoom && !_focusMode)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 10),
                                          child: Row(
                                            children: [
                                              ReferenceIcon(
                                                'layers',
                                                size: 14,
                                                color: scheme.primary,
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  widget.roomLabel == null ||
                                                          widget.roomLabel!
                                                              .trim()
                                                              .isEmpty
                                                      ? 'Shared room note'
                                                      : 'Room · ${widget.roomLabel}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: textTheme.labelSmall
                                                      ?.copyWith(
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ),
                                              if (!_editable &&
                                                  !_roomPollFailed)
                                                const Padding(
                                                  padding:
                                                      EdgeInsets.only(left: 8),
                                                  child:
                                                      OrgRolePill('Read-only'),
                                                ),
                                            ],
                                          ),
                                        ),
                                      if (!_focusMode)
                                        SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.center,
                                                spacing: 8,
                                                children: [
                                                  ActionChip(
                                                      backgroundColor: scheme
                                                          .surfaceContainerHighest,
                                                      side: BorderSide.none,
                                                      shape:
                                                          RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          8)),
                                                      avatar: CircleAvatar(
                                                          radius: 5,
                                                          backgroundColor:
                                                              _noteColor(
                                                                  note.color)),
                                                      label: Text(note.category,
                                                          style: TextStyle(
                                                              color: scheme
                                                                  .onSurface)),
                                                      onPressed: _editable
                                                          ? _category
                                                          : null),
                                                  // Always rendered (disabled
                                                  // until the note has an id) so
                                                  // it doesn't pop into the row
                                                  // mid-typing once autosave
                                                  // assigns one (E-05).
                                                  if (!_isRoom)
                                                    ActionChip(
                                                        tooltip: note
                                                                .noteId.isEmpty
                                                            ? 'Save the note to choose a workspace'
                                                            : null,
                                                        label: Text(_workspaceLabel ??
                                                            context
                                                                .watch<
                                                                    NoteViewModel>()
                                                                .workspaceNameFor(
                                                                    note
                                                                        .noteId) ??
                                                            'Default'),
                                                        onPressed:
                                                            note.noteId.isEmpty
                                                                ? null
                                                                : () async {
                                                                    final workspace = await pickWorkspace(
                                                                        context,
                                                                        noteId:
                                                                            note.noteId);
                                                                    if (workspace ==
                                                                        null) {
                                                                      return;
                                                                    }
                                                                    try {
                                                                      await WorkspaceRepository().assign(
                                                                          note.noteId,
                                                                          workspace);
                                                                      final name =
                                                                          await WorkspaceRepository()
                                                                              .nameFor(workspace);
                                                                      if (context
                                                                          .mounted) {
                                                                        setState(() =>
                                                                            _workspaceLabel =
                                                                                name ?? 'Default');
                                                                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                                                            content:
                                                                                Text('Workspace updated')));
                                                                      }
                                                                    } catch (_) {
                                                                      if (context
                                                                          .mounted) {
                                                                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                                                            content:
                                                                                Text('Could not update workspace.')));
                                                                      }
                                                                    }
                                                                  }),
                                                  Padding(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 2),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            ReferenceIcon('cal',
                                                                size: 14,
                                                                color: scheme
                                                                    .onSurfaceVariant),
                                                            const SizedBox(
                                                                width: 4),
                                                            Text(
                                                                DateFormat(
                                                                        'MMM d, yyyy')
                                                                    .format(note
                                                                        .createdAt),
                                                                style: textTheme
                                                                    .labelSmall
                                                                    ?.copyWith(
                                                                        color: scheme
                                                                            .onSurfaceVariant))
                                                          ])),
                                                  if (settings.wordCount)
                                                    ValueListenableBuilder<
                                                        TextEditingValue>(
                                                      valueListenable: _body,
                                                      builder:
                                                          (context, value, _) {
                                                        final words =
                                                            MarkdownFormatter
                                                                    .toPlainText(
                                                                        value
                                                                            .text)
                                                                .trim()
                                                                .split(RegExp(
                                                                    r'\s+'))
                                                                .where((w) => w
                                                                    .isNotEmpty)
                                                                .length;
                                                        return Text(
                                                            '$words words',
                                                            style: textTheme
                                                                .bodySmall
                                                                ?.copyWith(
                                                                    color: scheme
                                                                        .onSurfaceVariant));
                                                      },
                                                    ),
                                                  if (note.isLive)
                                                    LiveMetadata(note: note),
                                                ])),
                                      const SizedBox(height: 10),
                                      Semantics(
                                          label: 'Note title',
                                          textField: true,
                                          child: TextField(
                                              controller: _title,
                                              focusNode: _titleFocus,
                                              readOnly: !_editable,
                                              autofocus:
                                                  _isNewNote && _editable,
                                              autocorrect: settings.spellcheck,
                                              enableSuggestions:
                                                  settings.spellcheck,
                                              maxLines: null,
                                              textInputAction:
                                                  TextInputAction.next,
                                              onSubmitted: (_) =>
                                                  _bodyFocus.requestFocus(),
                                              style: textTheme.headlineMedium
                                                  ?.copyWith(
                                                      letterSpacing: -.75,
                                                      height: 1.2),
                                              decoration: InputDecoration(
                                                  hintText: 'Untitled',
                                                  // Same style as typed text,
                                                  // muted, so the hint reads
                                                  // as a title, not a label
                                                  // (T-05).
                                                  hintStyle: textTheme
                                                      .headlineMedium
                                                      ?.copyWith(
                                                          letterSpacing: -.75,
                                                          height: 1.2,
                                                          color: scheme
                                                              .onSurfaceVariant),
                                                  border: InputBorder.none,
                                                  enabledBorder:
                                                      InputBorder.none,
                                                  focusedBorder:
                                                      InputBorder.none,
                                                  filled: false,
                                                  contentPadding:
                                                      EdgeInsets.zero))),
                                      const SizedBox(height: 20),
                                      if (_documentError != null)
                                        Text(_documentError!,
                                            style:
                                                TextStyle(color: scheme.error))
                                      else
                                        Semantics(
                                          label: 'Note content',
                                          multiline: true,
                                          textField: true,
                                          child: _withDropLine(
                                              quill.QuillEditor.basic(
                                            controller: _rich,
                                            focusNode: _bodyFocus,
                                            scrollController: _richScroll,
                                            config: quill.QuillEditorConfig(
                                              editorKey: _editorKey,
                                              embedBuilders: [
                                                RichNoteEmbed(
                                                  requiredMediaPrefix:
                                                      roomMediaPrefix,
                                                  upload: _photo,
                                                  localPhotos: _localPhotos,
                                                  onAction: _inlineImageAction,
                                                  onDragStarted: _editable
                                                      ? _photoDragStarted
                                                      : null,
                                                ),
                                                LocalPhotoEmbed(
                                                    upload: _photo,
                                                    onTap: _failedPhotoAction),
                                              ],
                                              unknownEmbedBuilder:
                                                  RichNoteEmbed(
                                                      requiredMediaPrefix:
                                                          roomMediaPrefix),
                                              scrollable: false,
                                              autoFocus: false,
                                              placeholder: 'Start writing…',
                                              padding: EdgeInsets.zero,
                                              expands: false,
                                              minHeight: 220,
                                              enableInteractiveSelection: true,
                                              enableSelectionToolbar: true,
                                              // Keep Quill’s line-aware toggle and read-only state.
                                              // ignore: experimental_member_use
                                              customLeadingBlockBuilder:
                                                  (line, leading) {
                                                if (leading.attribute !=
                                                        quill.Attribute
                                                            .checked &&
                                                    leading.attribute !=
                                                        quill.Attribute
                                                            .unchecked) {
                                                  return null;
                                                }
                                                return Checkbox(
                                                  value: leading.value,
                                                  onChanged: leading.enabled ==
                                                          true
                                                      ? (checked) =>
                                                          leading.onCheckboxTap(
                                                              checked!)
                                                      : null,
                                                );
                                              },
                                              customStyleBuilder: noteTextStyle,
                                              customStyles: _quillCustomStyles(
                                                  context, settings.textSize),
                                            ),
                                          )),
                                        ),
                                      for (final attachment
                                          in _visibleAttachments(note))
                                        if (roomMediaPrefix == null ||
                                            ((attachment['url'] as String?)
                                                    ?.startsWith(
                                                        roomMediaPrefix) ??
                                                false))
                                          NoteAttachment(
                                              key: ValueKey(NoteImageDocument
                                                  .attachmentKey(attachment)),
                                              attachment: attachment,
                                              onRemove: _editable
                                                  ? () {
                                                      final key =
                                                          NoteImageDocument
                                                              .attachmentKey(
                                                                  attachment);
                                                      final removedAt = note
                                                          .attachments
                                                          .indexWhere((item) =>
                                                              NoteImageDocument
                                                                  .attachmentKey(
                                                                      item) ==
                                                              key);
                                                      if (removedAt == -1) {
                                                        return;
                                                      }
                                                      final items = [
                                                        ...note.attachments
                                                      ]..removeAt(removedAt);
                                                      _changeNote(note.copyWith(
                                                          attachments: items));
                                                      notedUndoSnackBar(context,
                                                          'Attachment removed',
                                                          onUndo: () {
                                                        final restored = [
                                                          ..._note!.attachments
                                                        ]..insert(
                                                            removedAt.clamp(
                                                                0,
                                                                _note!
                                                                    .attachments
                                                                    .length),
                                                            attachment);
                                                        _changeNote(_note!
                                                            .copyWith(
                                                                attachments:
                                                                    restored));
                                                      });
                                                    }
                                                  : null,
                                              onMove: _editable &&
                                                      (attachment['type'] ==
                                                              'image' ||
                                                          attachment['type'] ==
                                                              'doodle')
                                                  ? () => _placeAttachment(
                                                      attachment)
                                                  : null),
                                      if (note.isLive)
                                        StreamBuilder<
                                                List<Map<String, dynamic>>>(
                                            stream: _repository
                                                .watchPresence(note.noteId),
                                            builder: (context, snapshot) {
                                              final people =
                                                  (snapshot.data ?? [])
                                                      .where((p) =>
                                                          p['userId'] != _uid)
                                                      .toList();
                                              if (people.isEmpty) {
                                                return const SizedBox.shrink();
                                              }
                                              return Text(
                                                  people
                                                      .map((p) =>
                                                          '${p['name']}${p['typing'] == true ? ' is typing…' : ' is here'}')
                                                      .join(' · '),
                                                  style: textTheme.bodySmall
                                                      ?.copyWith(
                                                          color:
                                                              scheme.primary));
                                            }),
                                    ])))),
                        if (!_focusMode)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (_editable)
                                      Expanded(
                                          child: _format
                                              ? RichFormattingToolbar(
                                                  controller: _rich,
                                                  focusNode: _bodyFocus,
                                                  onClose: () => setState(
                                                      () => _format = false))
                                              : Container(
                                                  decoration: BoxDecoration(
                                                      color: scheme.surface,
                                                      border: Border.all(
                                                          color: Theme.of(
                                                                  context)
                                                              .dividerColor),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              AppRadii.pill)),
                                                  child: Row(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .spaceEvenly,
                                                      children: [
                                                        _attachTool(
                                                            'Record audio',
                                                            'mic',
                                                            () => _attach(
                                                                'audio')),
                                                        _attachTool(
                                                            'Add image',
                                                            'image',
                                                            () => _attach(
                                                                'image')),
                                                        _attachTool(
                                                            'Doodle',
                                                            'pen',
                                                            () => _attach(
                                                                'doodle')),
                                                        _tool('Checklist',
                                                            'todo', _checklist),
                                                        _tool('Formatting',
                                                            'type', () {
                                                          _bodyFocus
                                                              .requestFocus();
                                                          setState(() =>
                                                              _format = true);
                                                        }),
                                                      ]))),
                                    if (!_editable) const Spacer(),
                                    if (settings.aiEnabled &&
                                        !_isRoom &&
                                        _editable &&
                                        !_format) ...[
                                      const SizedBox(width: 8),
                                      IconButton.filled(
                                          tooltip: 'Ask Noted AI',
                                          onPressed: _ai,
                                          style: IconButton.styleFrom(
                                              backgroundColor: scheme.onSurface,
                                              foregroundColor: Theme.of(context)
                                                  .scaffoldBackgroundColor,
                                              minimumSize: const Size(48, 48),
                                              shape: const CircleBorder()),
                                          icon: const ReferenceIcon('spark'))
                                    ],
                                  ])),
                      ])))),
        ));
  }

  Widget _photoDropArea(Widget child) => DragTarget<DraggedPhoto>(
      onMove: (details) => _dragMoved(details.offset),
      onLeave: (_) => _dragEnded(),
      onAcceptWithDetails: (details) => _photoDropped(details.offset),
      builder: (_, __, ___) => child);

  /// Draws where a dragged photo will land.
  Widget _withDropLine(Widget editor) => Stack(children: [
        editor,
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder(
              valueListenable: _dropLineY,
              builder: (context, y, _) => y == null
                  ? const SizedBox.shrink()
                  : Stack(clipBehavior: Clip.none, children: [
                      Positioned(
                        key: const ValueKey('photo-drop-line'),
                        left: 0,
                        right: 0,
                        top: y - 2,
                        height: 4,
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.pill))),
                      )
                    ]),
            ),
          ),
        ),
      ]);

  /// An upload holds back other attachments, never writing or formatting.
  Widget _attachTool(String label, String icon, VoidCallback action) =>
      _tool(label, icon, action, enabled: !_uploading && !_photoUploading);

  Widget _tool(String label, String icon, VoidCallback action,
          {bool enabled = true}) =>
      IconButton(
          tooltip: label,
          onPressed: enabled ? action : null,
          icon: ReferenceIcon(icon, size: 20));
  Color _noteColor(String key) => AppColors.noteColorFor(
      Theme.of(context).brightness,
      const ['blue', 'pink', 'mint', 'yellow', 'peach', 'lav']
          .indexOf(key)
          .clamp(0, 5));
  void _checklist() {
    _rich.formatSelection(quill.Attribute.unchecked);
    _bodyFocus.requestFocus();
  }

  Future<void> _category() async {
    final vm = context.read<NoteViewModel>();
    final categories = {
      // Personal category names stay out of shared room notes.
      if (!_isRoom) ...vm.categories,
      if (_note!.category.trim().isNotEmpty) _note!.category,
    }.toList()
      ..sort();
    var selectedColor = _note!.color;
    var selectedCategory = _note!.category;
    String? error;

    void pickCategory(StateSetter setSheet, String value) {
      final normalized = vm.canonicalCategory(value);
      if (normalized.isEmpty || normalized.toLowerCase() == 'all') {
        setSheet(() => error = 'Choose a name other than All.');
        return;
      }
      if (!categories.any((c) => c.toLowerCase() == normalized.toLowerCase())) {
        categories.add(normalized);
        categories.sort();
      }
      setSheet(() {
        selectedCategory = normalized;
        error = null;
      });
      _changeNote(_note!.copyWith(category: normalized));
    }

    Future<void> renameCategory(String from, StateSetter setSheet) async {
      final next = await showDialog<String>(
          context: context,
          builder: (_) => TextControllerScope(
              text: from,
              builder: (dialogContext, edit) => AlertDialog(
                      title: const Text('Rename category'),
                      content: TextField(
                          controller: edit,
                          autofocus: true,
                          maxLength: 60,
                          decoration: const InputDecoration(
                              labelText: 'Category name')),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Cancel')),
                        FilledButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, edit.text.trim()),
                            child: const Text('Save'))
                      ])));
      if (next == null || next.isEmpty || !mounted) return;
      final wasSelected = selectedCategory == from;
      await vm.renameCategory(from, next);
      if (!mounted) return;
      final canonical = vm.canonicalCategory(next);
      setSheet(() {
        final index = categories.indexOf(from);
        if (index >= 0) categories[index] = canonical;
        categories.sort();
        if (wasSelected) selectedCategory = canonical;
      });
      if (wasSelected) {
        _changeNote(_note!.copyWith(category: canonical));
      }
    }

    Future<void> mergeCategory(String from, StateSetter setSheet) async {
      final targets = categories
          .where((c) => c != from && c.toLowerCase() != 'all')
          .toList();
      if (targets.isEmpty) {
        notedToast(context, 'Add another category first.');
        return;
      }
      final target = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (sheetContext) => SafeArea(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(title: Text('Merge “$from” into')),
                for (final target in targets)
                  ListTile(
                      title: Text(target),
                      onTap: () => Navigator.pop(sheetContext, target))
              ])));
      if (target == null || !mounted) return;
      final wasSelected = selectedCategory == from;
      await vm.renameCategory(from, target);
      if (!mounted) return;
      setSheet(() {
        categories.remove(from);
        if (wasSelected) selectedCategory = target;
      });
      if (wasSelected) {
        _changeNote(_note!.copyWith(category: target));
      }
    }

    Future<void> deleteCategory(String name, StateSetter setSheet) async {
      final confirmed = await notedConfirm(context,
          title: 'Delete “$name”?',
          message:
              'Notes in this category move to Personal. No notes are deleted.',
          confirmLabel: 'Delete category',
          destructive: true);
      if (!confirmed || !mounted) return;
      final wasSelected = selectedCategory == name;
      await vm.deleteCategory(name);
      if (!mounted) return;
      setSheet(() {
        categories.remove(name);
        if (wasSelected) selectedCategory = 'Personal';
      });
      if (wasSelected) {
        _changeNote(_note!.copyWith(category: 'Personal'));
      }
    }

    await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => TextControllerScope(
            builder: (_, controller) => StatefulBuilder(
                builder: (ctx, setSheet) => SafeArea(
                    child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                            AppSpacing.sheetGutter,
                            0,
                            AppSpacing.sheetGutter,
                            MediaQuery.viewInsetsOf(ctx).bottom + 20),
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Expanded(
                                    child: Text('Category & color',
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .titleLarge)),
                                TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('Done'))
                              ]),
                              const SizedBox(height: 16),
                              Wrap(spacing: 8, children: [
                                for (final (key, label) in const [
                                  ('blue', 'Blue note'),
                                  ('pink', 'Pink note'),
                                  ('mint', 'Mint note'),
                                  ('yellow', 'Yellow note'),
                                  ('peach', 'Peach note'),
                                  ('lav', 'Lavender note'),
                                ])
                                  IconButton(
                                      tooltip: label,
                                      onPressed: () {
                                        setSheet(() => selectedColor = key);
                                        _changeNote(
                                            _note!.copyWith(color: key));
                                      },
                                      icon: CircleAvatar(
                                          radius: 16,
                                          backgroundColor: _noteColor(key),
                                          child: selectedColor == key
                                              ? const ReferenceIcon('check',
                                                  size: 16)
                                              : null))
                              ]),
                              const SizedBox(height: 16),
                              Wrap(spacing: 8, children: [
                                for (final c in categories)
                                  ChoiceChip(
                                      label: Text(c),
                                      selected: c == selectedCategory,
                                      labelStyle: TextStyle(
                                          color: c == selectedCategory
                                              ? Theme.of(ctx)
                                                  .colorScheme
                                                  .onPrimary
                                              : Theme.of(ctx)
                                                  .colorScheme
                                                  .onSurface,
                                          fontWeight: FontWeight.w500),
                                      selectedColor:
                                          Theme.of(ctx).colorScheme.primary,
                                      backgroundColor:
                                          Theme.of(ctx).colorScheme.surface,
                                      checkmarkColor:
                                          Theme.of(ctx).colorScheme.onPrimary,
                                      side: BorderSide(
                                          color: c == selectedCategory
                                              ? Theme.of(ctx)
                                                  .colorScheme
                                                  .primary
                                              : Theme.of(ctx)
                                                  .colorScheme
                                                  .outline),
                                      onSelected: (_) =>
                                          pickCategory(setSheet, c))
                              ]),
                              if (error != null)
                                Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(error!,
                                        style: TextStyle(
                                            color: Theme.of(ctx)
                                                .colorScheme
                                                .error))),
                              const SizedBox(height: 12),
                              Semantics(
                                  label: 'Add a category',
                                  textField: true,
                                  child: TextField(
                                      controller: controller,
                                      autofocus: false,
                                      decoration: InputDecoration(
                                          hintText: 'Add a category',
                                          suffixIcon: IconButton(
                                              tooltip: 'Add category',
                                              onPressed: () {
                                                if (controller.text
                                                    .trim()
                                                    .isNotEmpty) {
                                                  pickCategory(setSheet,
                                                      controller.text);
                                                  controller.clear();
                                                }
                                              },
                                              icon:
                                                  const ReferenceIcon('plus'))),
                                      onSubmitted: (v) {
                                        if (v.trim().isNotEmpty) {
                                          pickCategory(setSheet, v);
                                          controller.clear();
                                        }
                                      })),
                              const SizedBox(height: 20),
                              Text('Manage categories',
                                  style: Theme.of(ctx).textTheme.labelLarge),
                              for (final c in categories)
                                ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(c),
                                    trailing: PopupMenuButton<String>(
                                        tooltip: 'Manage $c',
                                        onSelected: (action) =>
                                            switch (action) {
                                              'rename' =>
                                                renameCategory(c, setSheet),
                                              'merge' =>
                                                mergeCategory(c, setSheet),
                                              'delete' =>
                                                deleteCategory(c, setSheet),
                                              _ => null
                                            },
                                        itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                  value: 'rename',
                                                  child: Text('Rename')),
                                              PopupMenuItem(
                                                  value: 'merge',
                                                  child: Text('Merge into')),
                                              PopupMenuItem(
                                                  value: 'delete',
                                                  child:
                                                      Text('Delete category'))
                                            ]))
                            ]))))));
  }

  Future<void> _date() async {
    final value = await showDatePicker(
        context: context,
        initialDate: _note!.createdAt,
        firstDate: DateTime(1970),
        lastDate: DateTime(2100));
    if (value != null && mounted) {
      _changeNote(_note!.copyWith(createdAt: value));
    }
  }

  Future<void> _members() => notedSheet<void>(context,
      label: 'Collaborators',
      builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 24),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Collaborators',
                    style: Theme.of(context).textTheme.titleLarge),
                for (final id in {_note!.userId, ..._note!.liveMemberIds})
                  FutureBuilder(
                      future: ProfileRepository().load(id),
                      builder: (context, snapshot) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(snapshot.data?.name ?? 'Collaborator'),
                          subtitle: Text(id == _note!.userId
                              ? 'Owner'
                              : _note!.liveRoles[id] == 'edit'
                                  ? 'Can edit'
                                  : 'Can view'))),
              ])));

  Future<void> _share() async {
    final snapshot = _note!.copyWith(title: _title.text, content: _body.text);
    if (snapshot.title.trim().isEmpty &&
        snapshot.plainText.trim().isEmpty &&
        snapshot.attachments.isEmpty) {
      _titleFocus.requestFocus();
      notedToast(context, 'Add a title or some text before sharing.');
      return;
    }
    if (!await _save() || !mounted || _note!.noteId.isEmpty) return;
    if (_dirty) {
      notedToast(context, 'Finish saving this note before sharing.');
      return;
    }
    final result = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => NoteShareSheet(note: _note!));
    if (mounted && result != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result)));
    }
  }

  Future<void> _ai() async {
    final selection = _rich.selection;
    Offset? anchor;
    final renderEditor = _editorKey.currentState?.renderEditor;
    if (selection.isValid && !selection.isCollapsed && renderEditor != null) {
      final endpoints = renderEditor.getEndpointsForSelection(selection);
      if (endpoints.isNotEmpty) {
        anchor = renderEditor.localToGlobal(endpoints.last.point);
      }
    }
    final initialDocument = DocumentCodec.encode(_rich.document);
    FocusScope.of(context).unfocus();
    if (!await _save() || !mounted) return;
    if (_note!.noteId.isEmpty) {
      setState(() => _error = 'Write something in this note before asking AI.');
      return;
    }
    if (selection.isValid &&
        !selection.isCollapsed &&
        (DocumentCodec.encode(_rich.document) != initialDocument ||
            _rich.selection != selection)) {
      setState(() => _error = 'The note changed. Select the text again.');
      return;
    }
    final plain = _rich.document.toPlainText();
    final selected = selection.isValid && !selection.isCollapsed
        ? plain.substring(selection.start.clamp(0, plain.length),
            selection.end.clamp(0, plain.length))
        : null;
    final selectionDocument = DocumentCodec.encode(_rich.document);
    _titleFocus.canRequestFocus = false;
    _bodyFocus.canRequestFocus = false;
    try {
      if (selected != null && selected.isNotEmpty) {
        await showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: 'Close inline AI',
          barrierColor: Colors.black26,
          pageBuilder: (dialogContext, _, __) {
            final media = MediaQuery.of(dialogContext);
            final width = (media.size.width - 32).clamp(0.0, 400.0);
            final height = (media.size.height * .55).clamp(0.0, 440.0);
            final minTop = media.padding.top + 12;
            final maxTop =
                (media.size.height - media.padding.bottom - height - 12)
                    .clamp(minTop, double.infinity);
            final anchorY = anchor?.dy ?? media.size.height / 2;
            final below = anchorY + 16;
            final top = (below <= maxTop ? below : anchorY - height - 16)
                .clamp(minTop, maxTop);
            final left = ((anchor?.dx ?? media.size.width / 2) - width / 2)
                .clamp(
                    16.0,
                    (media.size.width - width - 16)
                        .clamp(16.0, double.infinity));
            return Stack(children: [
              Positioned(
                left: left,
                top: top,
                width: width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height),
                  child: InlineAiPopup(
                    selection: selected,
                    noteId: _note!.noteId,
                    onApply: !_editable
                        ? null
                        : (markdown, replace) =>
                            _editable &&
                            applyInlineAiEdit(
                                _rich, selection, selectionDocument, markdown,
                                replace: replace),
                    onUndo: !_editable
                        ? null
                        : () => _restoreDocument(selectionDocument),
                  ),
                ),
              ),
            ]);
          },
        );
        return;
      }
      String? beforeAiEdit;
      await notedSheet<void>(context,
          label: 'Noted AI',
          tall: true,
          builder: (_) => AiPage(
                compact: true,
                initialScope: {
                  'kind': 'notes',
                  'ids': [_note!.noteId],
                  'inline': true
                },
                selection: selected,
                selectionNoteId: _note!.noteId,
                onInlineEdit: !_editable || selected == null
                    ? null
                    : (markdown, replace) {
                        if (!_editable) return false;
                        final before = DocumentCodec.encode(_rich.document);
                        final applied = applyInlineAiEdit(
                            _rich, selection, selectionDocument, markdown,
                            replace: replace);
                        if (applied) beforeAiEdit = before;
                        return applied;
                      },
                onUndoEdit: () {
                  final before = beforeAiEdit;
                  if (before == null || !mounted || !_editable) return;
                  beforeAiEdit = null;
                  _restoreDocument(before);
                },
                onInsert: !_editable
                    ? null
                    : (markdown) {
                        beforeAiEdit = DocumentCodec.encode(_rich.document);
                        final appended = DocumentCodec.fromMarkdown(markdown);
                        final wasIgnoringFocus = _rich.ignoreFocusOnTextChange;
                        _rich.ignoreFocusOnTextChange = true;
                        try {
                          _rich.document = quill.Document.fromJson([
                            ..._rich.document.toDelta().toJson(),
                            ...appended.toDelta().toJson(),
                          ]);
                        } finally {
                          _rich.ignoreFocusOnTextChange = wasIgnoringFocus;
                        }
                        _richChanged();
                      },
              ));
    } finally {
      if (mounted) {
        _titleFocus.canRequestFocus = true;
        _bodyFocus.canRequestFocus = true;
      }
    }
  }

  void _viewImage(String reference) =>
      showPhoto(context, reference: reference, bytes: _localPhotos[reference]);

  Future<void> _inlineImageAction(String reference, int index) async {
    if (!_editable) return _viewImage(reference);
    final document = _rich.document;
    final canMoveUp = NoteImageDocument.lineAbove(document, index) != null;
    final canMoveDown = NoteImageDocument.lineBelow(document, index) != null;
    final error = Theme.of(context).colorScheme.error;
    final action = await notedSheet<String>(context, label: 'Image',
        builder: (sheetContext) {
      Widget row(String value, String icon, String title,
              {bool enabled = true, Color? color}) =>
          ListTile(
              enabled: enabled,
              textColor: color,
              leading: ReferenceIcon(icon, color: color),
              title: Text(title),
              onTap: () => Navigator.pop(sheetContext, value));
      return SafeArea(
          child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
        row('view', 'eye', 'View image'),
        if (canMoveUp) row('up', 'arrow-up', 'Move up'),
        if (canMoveDown) row('down', 'arrow-down', 'Move down'),
        row('replace', 'image', 'Replace image', enabled: !_photoUploading),
        row('remove', 'trash', 'Remove image', color: error),
      ])));
    });
    if (action == null || !mounted) return;
    if (action == 'view') return _viewImage(reference);
    if (!_editable) return;
    if (action == 'up' || action == 'down') {
      // The sheet was open while others could edit, so find the image again.
      final at = NoteImageDocument.indexOf(_rich.document, reference,
          nearestTo: index);
      if (at == null) return;
      final line = action == 'up'
          ? NoteImageDocument.lineAbove(_rich.document, at)
          : NoteImageDocument.lineBelow(_rich.document, at);
      if (line != null) _movePhoto(at, line);
      return;
    }
    if (action == 'remove') {
      // The sheet was open while others could edit, so find the image again.
      final at = NoteImageDocument.indexOf(_rich.document, reference,
          nearestTo: index);
      if (at == null) return;
      int copies() => NoteImageDocument.images(_rich.document)
          .where((image) => image.reference == reference)
          .length;
      final before = copies();
      final size = NoteImageDocument.find(_rich.document, at)?.size;
      // The same picture can appear twice; its entry serves both.
      final attachment = before == 1 ? _detachAttachment(reference) : null;
      _rich.replaceText(at, 1, '', null);
      final place =
          DocumentInsertionAnchor(document: _rich.document, offset: at);
      // The file stays in storage: Undo and older versions still point to it.
      notedUndoSnackBar(context, 'Image removed', onUndo: () {
        if (!mounted || !_editable) return;
        place.update(_rich.document);
        // The toolbar's Undo may have restored it already.
        if (copies() < before) {
          NoteImageDocument.insertImage(_rich, place.offset, reference,
              size: size);
        }
        _reattach(attachment);
      });
      return;
    }
    await _pickPhoto(
        replacing: DocumentImageAnchor(
            document: _rich.document, reference: reference, index: index));
  }

  Future<void> _failedPhotoAction() async {
    final photo = _photo.value;
    if (photo == null || !photo.failed) return;
    final retry = await notedSheet<bool>(context,
        label: 'Image not uploaded',
        builder: (sheetContext) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const ReferenceIcon('refresh'),
                  title: const Text('Retry'),
                  onTap: () => Navigator.pop(sheetContext, true)),
              ListTile(
                  textColor: Theme.of(sheetContext).colorScheme.error,
                  leading: ReferenceIcon('trash',
                      color: Theme.of(sheetContext).colorScheme.error),
                  title: const Text('Remove image'),
                  onTap: () => Navigator.pop(sheetContext, false)),
            ])));
    if (retry == null || !mounted || !identical(_photo.value, photo)) return;
    retry ? await _retryPhoto() : _dropPhoto();
  }

  /// Picks a photo, shows it in the note at once, then uploads it.
  Future<void> _pickPhoto({DocumentImageAnchor? replacing}) async {
    final anchor = DocumentInsertionAnchor(
        document: _rich.document, offset: _insertionOffset());
    _imageInsertionAnchor = anchor;
    final PhotoUpload photo;
    try {
      final image = await _pickImage();
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (!mounted || !_editable) return;
      photo = PhotoUpload(
          bytes: bytes,
          name: image.name,
          mime: image.mimeType ?? 'image/jpeg',
          replacing: replacing);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open that image.');
      return;
    } finally {
      if (identical(_imageInsertionAnchor, anchor)) {
        _imageInsertionAnchor = null;
      }
    }
    _dropPhoto();
    anchor.update(_rich.document);
    replacing?.update(_rich.document);
    _photo.value = photo;
    if (replacing == null) {
      _placingPhoto = true;
      try {
        NoteImageDocument.insertLocalPhoto(_rich, anchor.offset);
        if (_rich.selection.isCollapsed &&
            _rich.selection.extentOffset == anchor.offset) {
          // Writing goes on after the photo.
          _rich.updateSelection(
              TextSelection.collapsed(offset: anchor.offset + 1),
              quill.ChangeSource.local);
        }
      } finally {
        _placingPhoto = false;
      }
    }
    await _sendPhoto(photo);
  }

  /// Forgets the photo that is uploading or waiting, and its preview.
  void _dropPhoto() {
    final photo = _photo.value;
    if (photo == null) return;
    _photo.value = null;
    NoteImageDocument.removeLocalPhotos(_rich);
    if (mounted) {
      setState(() {
        if (photo.failed) _error = null;
      });
    }
  }

  Future<void> _retryPhoto() async {
    final photo = _photo.value;
    if (photo == null || !photo.failed) return;
    photo.failed = false;
    await _sendPhoto(photo);
  }

  Future<void> _sendPhoto(PhotoUpload photo) async {
    void fail(String? message) {
      if (!mounted || !identical(_photo.value, photo)) return;
      photo.failed = true;
      setState(() => _error = message ?? _error ?? 'Could not save.');
    }

    setState(() => _error = null);
    final kept = _isRoom ? ' Your note draft is still here.' : '';
    try {
      final saved = await _save(forceCreate: true);
      // An existing no-op save may have been in flight before the force request.
      if (mounted && saved && _note!.noteId.isEmpty) {
        await _save(forceCreate: true);
      }
      if (!mounted || !identical(_photo.value, photo)) return;
      if (!saved || _note!.noteId.isEmpty) return fail(null);
      final item = await _attachments.upload(
          noteId: _note!.noteId,
          bytes: photo.bytes,
          type: 'image',
          name: photo.name,
          contentType: photo.mime);
      if (_isRoom &&
          (!mounted || _accessUnavailable || !widget.roomNotes!.sameAccount)) {
        if (mounted) _dropPhoto();
        return;
      }
      final path = item['path'] as String? ?? '';
      if (!mounted || !identical(_photo.value, photo)) {
        await _discardUpload(path);
        return;
      }
      final reference = path.isNotEmpty
          ? MediaUrlResolver.canonicalUri(_attachments.bucket, path)
          : (item['url'] as String?)?.trim() ?? '';
      if (reference.isEmpty) throw StateError('The upload has no address.');
      if (!_finishPhoto(photo, reference)) {
        await _discardUpload(path);
        return;
      }
      await _save();
    } on StorageException catch (e) {
      fail(e.statusCode == '403'
          ? 'You no longer have permission to upload in this room.'
          : 'Could not upload the image.$kept');
    } catch (e) {
      fail(e is StateError && e.message.contains('20 MB')
          ? e.message
          : 'Could not upload the image.$kept');
    }
  }

  /// Puts the uploaded photo where its preview is, in one step on screen.
  bool _finishPhoto(PhotoUpload photo, String reference) {
    _localPhotos[reference] = photo.bytes;
    if (_localPhotos.length > 8) {
      _localPhotos.remove(_localPhotos.keys.first);
    }
    final replacing = photo.replacing;
    if (replacing == null) {
      final at = NoteImageDocument.localPhotoIndex(_rich.document);
      if (at == null) return false;
      final selection = _rich.selection;
      _photo.value = null;
      NoteImageDocument.removeLocalPhotos(_rich);
      _rich.document.history.lastRecorded = 0;
      NoteImageDocument.insertImage(_rich, at, reference, size: photo.size);
      // The preview and the photo take the same place, so the caret stays.
      _rich.updateSelection(selection, quill.ChangeSource.local);
      setState(() {});
      return true;
    }

    replacing.update(_rich.document);
    _photo.value = null;
    if (!replacing.isValid) {
      setState(() => _error = 'The image was removed from the note.');
      return false;
    }
    final old = NoteImageDocument.find(_rich.document, replacing.index)!;
    final attachment = _detachAttachment(replacing.reference);
    _rich.document.history.lastRecorded = 0;
    NoteImageDocument.replaceImage(_rich, old.index, reference,
        size: photo.size);
    final placed = DocumentImageAnchor(
        document: _rich.document, reference: reference, index: old.index);
    setState(() {});
    notedUndoSnackBar(context, 'Image replaced', onUndo: () {
      if (!mounted || !_editable) return;
      placed.update(_rich.document);
      if (!placed.isValid) return;
      NoteImageDocument.replaceImage(_rich, placed.index, old.reference,
          size: old.size);
      _reattach(attachment);
    });
    return true;
  }

  /// Drops the attachment entry behind an inline image, if it has one, and
  /// returns it with its position so an Undo can put it back.
  ({Map<String, dynamic> item, int index})? _detachAttachment(
      String reference) {
    final target = NoteImageDocument.canonicalReference(reference);
    final index = _note!.attachments.indexWhere((attachment) {
      final attached = NoteImageDocument.attachmentReference(attachment);
      return attached != null &&
          NoteImageDocument.canonicalReference(attached) == target;
    });
    if (index == -1) return null;
    final item = _note!.attachments[index];
    _changeNote(
        _note!.copyWith(attachments: [..._note!.attachments]..removeAt(index)));
    return (item: item, index: index);
  }

  void _reattach(({Map<String, dynamic> item, int index})? removed) {
    if (removed == null) return;
    final key = NoteImageDocument.attachmentKey(removed.item);
    final items = [..._note!.attachments];
    if (items.any((item) => NoteImageDocument.attachmentKey(item) == key)) {
      return;
    }
    items.insert(removed.index.clamp(0, items.length), removed.item);
    _changeNote(_note!.copyWith(attachments: items));
  }

  Future<void> _attach(String type) async {
    if (type == 'image') return _pickPhoto();
    Uint8List? bytes;
    String name = '';
    String mime = '';
    int? duration;
    try {
      if (type == 'doodle') {
        bytes = await showModalBottomSheet<Uint8List>(
            context: context,
            // A drag would close the sheet without asking, and drawing is
            // itself a drag.
            enableDrag: false,
            isScrollControlled: true,
            builder: (_) => const DoodleSheet());
        if (bytes == null) return;
        name = 'doodle.png';
        mime = 'image/png';
      } else {
        final audio = await showModalBottomSheet<RecordedAudio>(
            context: context,
            enableDrag: false,
            isDismissible: false,
            builder: (_) => const AudioRecordingSheet());
        if (audio == null) return;
        bytes = audio.bytes;
        duration = audio.seconds;
        name = 'voice-memo.m4a';
        mime = 'audio/mp4';
      }
      if (!mounted) return;
      if (_isRoom && !_editable) return;
      await _uploadAttachment(type, bytes, name, mime, duration);
    } on StorageException catch (e) {
      _handleAttachmentFailure(
          e.statusCode == '403'
              ? 'You no longer have permission to upload in this room.'
              : _isRoom
                  ? 'Could not upload attachment. Your note draft is still here.'
                  : 'Could not upload attachment.',
          type,
          bytes,
          name,
          mime,
          duration);
    } catch (e) {
      final msg = e is StateError && e.message.contains('20 MB')
          ? e.message
          : _isRoom
              ? 'Could not add attachment. Your note draft is still here.'
              : 'Could not add attachment.';
      _handleAttachmentFailure(msg, type, bytes, name, mime, duration);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Records what's needed to retry an upload (E-03): the bytes/type are
  /// already in memory, so Retry doesn't need to re-pick or re-record.
  void _handleAttachmentFailure(String message, String type, Uint8List? bytes,
      String name, String mime, int? duration) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _pendingAttachmentUpload = bytes == null
          ? null
          : _PendingAttachmentUpload(
              type: type,
              bytes: bytes,
              name: name,
              mime: mime,
              duration: duration);
    });
  }

  /// Saves the note if needed, then uploads already-recorded bytes and attaches
  /// the result. Shared by the initial attempt and by Retry.
  Future<void> _uploadAttachment(String type, Uint8List bytes, String name,
      String mime, int? duration) async {
    final saved = await _save(forceCreate: true);
    if (!mounted || !saved) return;
    // An existing no-op save may have been in flight before the force request.
    if (_note!.noteId.isEmpty) await _save(forceCreate: true);
    if (!mounted) return;
    if (_note!.noteId.isEmpty) {
      throw StateError('Save this note before uploading an attachment.');
    }
    setState(() => _uploading = true);
    final item = await _attachments.upload(
        noteId: _note!.noteId,
        bytes: bytes,
        type: type,
        name: name,
        contentType: mime,
        duration: duration);
    if (_isRoom &&
        (!mounted || _accessUnavailable || !widget.roomNotes!.sameAccount)) {
      return;
    }
    if (mounted) {
      _changeNote(_note!.copyWith(attachments: [..._note!.attachments, item]));
      await _save();
    }
    if (mounted) setState(() => _pendingAttachmentUpload = null);
  }

  Future<void> _retryAttachmentUpload() async {
    final pending = _pendingAttachmentUpload;
    if (pending == null) return;
    setState(() => _error = null);
    try {
      await _uploadAttachment(pending.type, pending.bytes, pending.name,
          pending.mime, pending.duration);
    } on StorageException catch (e) {
      _handleAttachmentFailure(
          e.statusCode == '403'
              ? 'You no longer have permission to upload in this room.'
              : _isRoom
                  ? 'Could not upload attachment. Your note draft is still here.'
                  : 'Could not upload attachment.',
          pending.type,
          pending.bytes,
          pending.name,
          pending.mime,
          pending.duration);
    } catch (e) {
      final msg = e is StateError && e.message.contains('20 MB')
          ? e.message
          : _isRoom
              ? 'Could not add attachment. Your note draft is still here.'
              : 'Could not add attachment.';
      _handleAttachmentFailure(msg, pending.type, pending.bytes, pending.name,
          pending.mime, pending.duration);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  static Future<XFile?> _pickImageFromGallery() => ImagePicker()
      .pickImage(source: ImageSource.gallery, maxWidth: 2400, imageQuality: 90);

  Future<void> _discardUpload(String path) async {
    if (_isRoom || path.trim().isEmpty) return;
    try {
      await _attachments.remove(path);
    } catch (_) {
      // The note-deletion/media-copy cleanup also removes unreferenced prefixes.
    }
  }

  Future<void> _duplicateDraft(String suffix) async {
    if (_note!.noteId.isEmpty) await _save(forceCreate: true);
    if (!mounted) return;
    if (_note!.noteId.isEmpty) {
      throw StateError('Save this note before creating a copy.');
    }
    await CollaborationService().duplicate(noteId: _note!.noteId, draft: {
      'title': '${_title.text} ($suffix)',
      'content': _body.text,
      'category': _note!.category,
      'color': _note!.color,
      'createdAt': DateTime.now().toIso8601String(),
      'attachments': _note!.attachments,
    });
  }

  Future<void> _menu(String action) async {
    if (action == 'focus') {
      setState(() => _focusMode = !_focusMode);
      return;
    }
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(
          text:
              '${_title.text}\n\n${MarkdownFormatter.toPlainText(_body.text)}'));
      return;
    }
    if (action == 'favorite') {
      await _toggleFavorite();
      return;
    }
    if (action == 'share') {
      await _share();
      return;
    }
    if (action == 'date') {
      await _date();
      return;
    }
    if (action == 'duplicate') {
      try {
        await _duplicateDraft('copy');
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Note duplicated')));
        }
      } catch (e) {
        if (mounted) setState(() => _error = 'Could not duplicate.');
      }
      return;
    }
    if (action == 'delete') {
      // Your own note goes to trash right away with Undo. Ask only when other
      // people lose it too.
      if (_isRoom || _note!.isLive) {
        final confirmed = await notedConfirm(context,
            title: _isRoom ? 'Archive room note?' : 'Delete this shared note?',
            message: _isRoom
                ? 'The note will be hidden from the room.'
                : 'It disappears for everyone in it. You can restore it for 30 days.',
            confirmLabel: _isRoom ? 'Archive' : 'Delete',
            destructive: !_isRoom);
        if (!confirmed || !mounted) return;
      }
      if (_deleting) return;
      setState(() => _deleting = true);
      _debounce?.cancel();
      try {
        // A new note can acquire its ID while deletion is being confirmed.
        // Wait for any outstanding write before deciding what to delete.
        final pendingSave = _saveFuture;
        if (pendingSave != null) await pendingSave;
        if (!mounted) return;
        _debounce?.cancel();
        final id = _note!.noteId;
        final title = _title.text.trim().isEmpty ? 'Untitled' : _title.text;
        final messenger = ScaffoldMessenger.of(context);
        final repository = _editorStore;
        if (id.isNotEmpty) await repository.deleteNote(id);
        if (mounted) {
          _debounce?.cancel();
          _roomDraftTimer?.cancel();
          _dirty = false;
          _canPop = true;
          if (_isRoom) unawaited(_clearRoomDraft(noteId: id));
          Navigator.pop(context);
          if (id.isNotEmpty) {
            notedUndoSnackBar(
                context, _isRoom ? 'Archived “$title”' : 'Moved to trash',
                onUndo: () async {
              try {
                await repository.restoreNote(id);
              } catch (error) {
                if (messenger.mounted) {
                  messenger.showSnackBar(
                      const SnackBar(content: Text('Could not restore.')));
                }
              }
            });
          }
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _deleting = false;
            _error = 'Could not delete.';
          });
        }
      }
    }
  }

  Future<void> _reviewConflict() async {
    final remote = _conflict!;
    final base = _baseNote;
    final mine = _note!.copyWith(title: _title.text, content: _body.text);
    final choice = await notedSheet<String>(context,
        label: 'Review changes',
        tall: true,
        builder: (ctx) => Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sheetGutter, 0, AppSpacing.gutter, 8),
                  child: Row(children: [
                    Expanded(
                        child: Text('Review changes',
                            style: Theme.of(ctx).textTheme.titleLarge)),
                    IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(ctx),
                        icon: const ReferenceIcon('x'))
                  ])),
              Expanded(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Expanded(
                        child: _conflictColumn(
                            ctx, 'Latest shared version', remote)),
                    const VerticalDivider(width: 16),
                    Expanded(child: _conflictColumn(ctx, 'Your version', mine)),
                  ])),
              Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sheetGutter, 8, AppSpacing.sheetGutter, 8),
                  child: Text(
                      'Keep mine replaces the shared version. Merge keeps changes that do not touch the same fields.',
                      style: Theme.of(ctx).textTheme.bodySmall)),
              Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 20),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, 'mine'),
                        child: const Text('Keep mine')),
                    OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, 'merge'),
                        child: const Text('Merge changes')),
                    OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, 'latest'),
                        child: const Text('Use latest')),
                    if (!_isRoom)
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, 'copy'),
                          child: const Text('Save mine as copy')),
                    if (_isRoom)
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, 'clipboard'),
                          child: const Text('Copy my draft')),
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Keep reviewing'))
                  ]))
            ]));
    if (choice == null || !mounted) return;
    try {
      switch (choice) {
        case 'copy':
          await _duplicateDraft('recovered');
          if (mounted) _applyLatest(remote);
          break;
        case 'clipboard':
          await Clipboard.setData(ClipboardData(
            text:
                '${_title.text}\n\n${MarkdownFormatter.toPlainText(_body.text)}',
          ));
          if (mounted) _applyLatest(remote);
          break;
        case 'latest':
          _applyLatest(remote);
          break;
        case 'mine':
          _roomSaveUnanswered = false;
          setState(() {
            _note = mine.copyWith(noteId: remote.noteId);
            _baseNote = remote;
            _conflict = null;
            _error = null;
            _dirty = true;
          });
          _adoptSavedNote(mine);
          await _save();
          break;
        case 'merge':
          if (base == null) {
            if (mounted) {
              setState(() => _error =
                  'Merge is unavailable because the earlier version is missing.');
            }
            return;
          }
          try {
            final merged =
                reconcileNoteDraft(base: base, local: mine, remote: remote);
            _roomSaveUnanswered = false;
            setState(() {
              _note = merged;
              _baseNote = remote;
              _conflict = null;
              _error = null;
              _dirty = true;
              _loadText(merged);
            });
            _adoptSavedNote(mine);
            await _save();
          } on NoteConflictException {
            if (mounted) {
              setState(() => _error =
                  'Both versions changed the same fields. Keep one version or save a copy.');
            }
          }
          break;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not recover changes.');
      }
    }
  }

  /// A new note can conflict with its own first save, which got no answer. From
  /// here on this page edits that note instead of creating another.
  void _adoptSavedNote(NoteModel before) {
    if (!_isRoom || before.noteId.isNotEmpty) return;
    unawaited(_persistRoomDraftNow());
    unawaited(_clearRoomDraft(noteId: ''));
    _listen();
  }

  Widget _conflictColumn(BuildContext context, String label, NoteModel note) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: theme.textTheme.labelLarge),
      const SizedBox(height: 6),
      Expanded(
          child: SingleChildScrollView(
              child: Text(
                  '${note.title.isEmpty ? 'Untitled' : note.title}\n\n${MarkdownFormatter.toPlainText(note.content)}',
                  style: theme.textTheme.bodyMedium)))
    ]);
  }

  void _applyLatest(NoteModel remote) {
    if (!mounted) return;
    if (_isRoom) unawaited(_clearRoomDraft());
    _roomSaveUnanswered = false;
    setState(() {
      _note = remote;
      _baseNote = remote;
      _loadText(remote);
      _dirty = false;
      _conflict = null;
      _error = null;
    });
  }
}
