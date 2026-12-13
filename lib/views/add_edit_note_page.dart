import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../repositories/note_editor_store.dart';
import '../repositories/room_note_repository.dart';
import '../repositories/workspace_repository.dart';
import '../services/attachment_service.dart';
import '../services/collaboration_service.dart';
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
import '../widgets/note_share_sheet.dart';
import '../widgets/note_card.dart' show LiveAvatarStack;
import '../widgets/live_metadata.dart';
import '../repositories/profile_repository.dart';
import '../widgets/noted_ui.dart'
    show notedConfirm, notedSheet, notedToast, notedUndoSnackBar, relativeTime;
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/inline_ai_popup.dart';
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

class _PendingImageMove {
  _PendingImageMove.inline(this.inlineTracker) : attachment = null;
  _PendingImageMove.trailing(this.attachment) : inlineTracker = null;

  final DocumentImageAnchor? inlineTracker;
  final Map<String, dynamic>? attachment;

  bool get isValid => inlineTracker?.isValid ?? true;
}

/// What a failed attachment upload needs to retry without re-picking or
/// re-recording: the bytes are already in memory, only the network call
/// (and, for an image, its insertion point) failed.
class _PendingAttachmentUpload {
  _PendingAttachmentUpload({
    required this.type,
    required this.bytes,
    required this.name,
    required this.mime,
    this.duration,
    this.anchor,
  });
  final String type;
  final Uint8List bytes;
  final String name;
  final String mime;
  final int? duration;
  final DocumentInsertionAnchor? anchor;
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
  _PendingImageMove? _imageMove;
  int? _imageMoveTarget;
  bool _imageMoveBusy = false;
  _PendingAttachmentUpload? _pendingAttachmentUpload;
  quill.DefaultStyles? _quillStylesCache;
  double? _quillStylesTextSize;
  Brightness? _quillStylesBrightness;
  bool _focusMode = false;
  bool _format = false;
  bool _canPop = false;
  String? _error;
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
    WidgetsBinding.instance.addObserver(this);
    _repository = widget.repository ?? NoteRepository();
    _editorStore = widget.roomNotes ?? _repository;
    _attachments = widget.attachmentService ??
        AttachmentService(roomId: widget.roomNotes?.roomId);
    _pickImage = widget.pickImage ?? _pickImageFromGallery;
    _title.addListener(_changed);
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
    final move = _imageMove;
    if (move != null) {
      move.inlineTracker?.update(_rich.document);
      _refreshImageMoveTarget();
    }
    if (_loadingText || _documentError != null) return;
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
    try {
      _rich.document = DocumentCodec.decode(encoded);
    } finally {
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

  void _refreshImageMoveTarget() {
    final move = _imageMove;
    if (move == null || _imageMoveBusy || !mounted) return;
    final selection = _rich.selection;
    if (!selection.isValid || !selection.isCollapsed) return;
    final maximum = (_rich.document.length - 1).clamp(0, _rich.document.length);
    final target = selection.extentOffset.clamp(0, maximum);
    final source = move.inlineTracker?.index;
    if (source != null && (target == source || target == source + 1)) {
      if (_imageMoveTarget != null) setState(() => _imageMoveTarget = null);
      return;
    }
    if (_imageMoveTarget != target) setState(() => _imageMoveTarget = target);
  }

  void _startInlineImageMove(String reference, int index) {
    if (!_editable || _imageMoveBusy) return;
    final tracker = DocumentImageAnchor(
      document: _rich.document,
      reference: reference,
      index: index,
    );
    if (!tracker.isValid) {
      setState(() => _error = 'That image is no longer in the note.');
      return;
    }
    setState(() {
      _imageMove = _PendingImageMove.inline(tracker);
      _imageMoveTarget = null;
    });
    _bodyFocus.requestFocus();
    _refreshImageMoveTarget();
  }

  void _startTrailingImageMove(Map<String, dynamic> attachment) {
    if (!_editable || _imageMoveBusy) return;
    if (NoteImageDocument.attachmentReference(attachment) == null) {
      setState(() => _error = 'This image cannot be moved into the note.');
      return;
    }
    setState(() {
      _imageMove = _PendingImageMove.trailing(attachment);
      _imageMoveTarget = null;
    });
    _bodyFocus.requestFocus();
    _refreshImageMoveTarget();
  }

  void _cancelImageMove() {
    if (_imageMoveBusy) return;
    setState(() {
      _imageMove = null;
      _imageMoveTarget = null;
    });
  }

  Future<void> _confirmImageMove() async {
    final move = _imageMove;
    final target = _imageMoveTarget;
    if (move == null || target == null || _imageMoveBusy) return;
    setState(() => _imageMoveBusy = true);
    var moved = false;
    try {
      final document = _rich.document;
      final maximum = (document.length - 1).clamp(0, document.length);
      final destination = target.clamp(0, maximum);
      final inline = move.inlineTracker;
      if (inline != null) {
        inline.update(document);
        if (!inline.isValid) {
          throw StateError('That image is no longer in the note.');
        }
        if (destination == inline.index || destination == inline.index + 1) {
          setState(() {
            _imageMove = null;
            _imageMoveTarget = null;
            _imageMoveBusy = false;
          });
          return;
        }
        if (!NoteImageDocument.moveImage(
          _rich,
          from: inline.index,
          to: destination,
        )) {
          throw StateError('That image is no longer in the note.');
        }
      } else {
        final attachmentKey = NoteImageDocument.attachmentKey(move.attachment!);
        if (!_note!.attachments.any(
            (item) => NoteImageDocument.attachmentKey(item) == attachmentKey)) {
          throw StateError('This image is no longer attached to the note.');
        }
        final reference =
            NoteImageDocument.attachmentReference(move.attachment!);
        if (reference == null) {
          throw StateError('This image is not available.');
        }
        final existing = NoteImageDocument.indexOf(document, reference);
        if (existing != null) {
          if (destination != existing && destination != existing + 1) {
            NoteImageDocument.moveImage(
              _rich,
              from: existing,
              to: destination,
            );
          }
        } else {
          NoteImageDocument.insertImage(_rich, destination, reference);
        }
      }
      moved = true;
      if (mounted) {
        setState(() {
          _imageMove = null;
          _imageMoveTarget = null;
          _imageMoveBusy = false;
        });
      }
      final saved = await _save();
      if (saved && mounted) {
        notedUndoSnackBar(context, 'Image moved', onUndo: () {
          _rich.undo();
          _save();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _imageMove = null;
          _imageMoveTarget = null;
          _imageMoveBusy = false;
          _error = 'Could not move image.';
        });
      }
    } finally {
      if (!moved && mounted) {
        setState(() => _imageMoveBusy = false);
      }
    }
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
    final base = original ?? _baseNote!;
    final local = _note!.copyWith(title: _title.text, content: _body.text);
    try {
      final merged =
          reconcileNoteDraft(base: base, local: local, remote: remote);
      setState(() {
        _baseNote = remote;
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
          _loadText(remote);
        });
      } else if (remote.revision != _baseNote!.revision) {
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
    final local = current.copyWith(
      title: draft.title,
      content: draft.content,
      category: draft.category,
      color: draft.color,
    );
    if (current.noteId.isEmpty || draft.baseRevision == current.revision) {
      setState(() {
        _recoveredDraft = null;
        _note = local;
        _loadText(local);
        _dirty = true;
        _error = null;
      });
      _editVersion++;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 200), _save);
    } else {
      // Server revision moved while offline: reconcile draft or surface review.
      _loadingText = true;
      try {
        _title.text = draft.title;
        _body.text = draft.content;
      } finally {
        _loadingText = false;
      }
      setState(() => _recoveredDraft = null);
      _mergeRemote(
        current,
        original: current.copyWith(revision: draft.baseRevision),
      );
    }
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
      if (snapshot.noteId.isEmpty) {
        final id = await _editorStore.createNote(snapshot);
        saved = snapshot.copyWith(noteId: id, updatedAt: DateTime.now());
      } else {
        saved = await _editorStore.saveCollaborative(snapshot, _baseNote!);
      }
      if (!mounted) return true;
      if (_isRoom && (_accessUnavailable || !widget.roomNotes!.sameAccount)) {
        setState(() => _saving = false);
        return false;
      }
      setState(() => _saving = false);
      if (_editVersion == version) {
        if (_isRoom) {
          _roomDraftTimer?.cancel();
          if (snapshot.noteId.isEmpty) {
            unawaited(_clearRoomDraft(noteId: ''));
          }
          unawaited(_clearRoomDraft(noteId: saved.noteId));
        }
        setState(() {
          _note = saved;
          _baseNote = saved;
          _dirty = false;
          _loadText(saved);
        });
      } else {
        // More typing may arrive while the transaction is awaiting the server.
        // Rebase those later operations on the actual committed result.
        _mergeRemote(saved, original: snapshot);
      }
      if (snapshot.noteId.isEmpty) _listen();
      final pending = _pendingRemote;
      _pendingRemote = null;
      if (pending != null && pending.revision > _baseNote!.revision) {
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
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save.';
        });
      }
      return false;
    }
  }

  Future<void> _back() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final saved = await _save();
    if (!mounted) return;
    if (_uploading) {
      notedToast(context, 'Finishing the upload before you can leave.');
      return;
    }
    if (!saved) {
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
    Navigator.pop(context);
  }

  @override
  void dispose() {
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
              label: rejected || queued
                  ? '$label. Open pending changes.'
                  : label,
              child: InkWell(
                  borderRadius: AppRadii.controlAll,
                  onTap: rejected || queued ? () => _showPendingChanges() : null,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        ReferenceIcon(icon,
                            size: 14,
                            color: error || rejected
                                ? scheme.error
                                : scheme.primary),
                        const SizedBox(width: 5),
                        Text(label,
                            style: textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: error || rejected
                                    ? scheme.error
                                    : scheme.onSurfaceVariant))
                      ]))));
        });
  }

  Future<void> _showPendingChanges() async {
    final uid = _uid;
    final note = _note;
    if (uid.isEmpty || note == null) return;
    const store = OfflineNoteStore();
    final ops = await store.opsForNote(uid, note.noteId);
    if (!mounted || ops.isEmpty) return;
    final rejected = ops.any((op) => op.rejected);
    String? detail;
    for (final op in ops) {
      final text = op.lastError?.trim();
      if (text != null && text.isNotEmpty) {
        detail = text;
        break;
      }
    }
    final message = rejected
        ? detail ??
            'The server could not accept this change. Retry it, keep it as a copy, or discard it.'
        : 'Saved on this device. It uploads as soon as your connection returns.';
    await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 24),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Pending changes',
                          style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 6),
                      Text(message),
                      const SizedBox(height: 20),
                      FilledButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _retryPendingChanges(uid);
                          },
                          style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48)),
                          child: const Text('Retry')),
                      const SizedBox(height: 8),
                      OutlinedButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _savePendingCopy(uid, note);
                          },
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48)),
                          child: const Text('Save as copy')),
                      const SizedBox(height: 8),
                      TextButton(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _discardPendingChanges(uid, note, ops);
                          },
                          style: TextButton.styleFrom(
                              foregroundColor:
                                  Theme.of(context).colorScheme.error,
                              minimumSize: const Size.fromHeight(48)),
                          child: const Text('Discard'))
                    ]))));
  }

  Future<void> _retryPendingChanges(String uid) async {
    try {
      await _repository.retryRejectedOutbox(uid, noteId: _note?.noteId);
      if (!mounted) return;
      final pending = OfflineNoteStore.statusFor(uid, _note?.noteId ?? '');
      notedToast(
          context,
          pending == null
              ? 'Changes uploaded'
              : 'Still waiting to sync. Check your connection.');
    } on OfflineSyncException {
      if (mounted) {
        notedToast(context,
            'This change still needs attention. Keep it as a copy or discard it.');
      }
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Couldn’t retry. Check your connection.');
      }
    }
  }

  Future<void> _savePendingCopy(String uid, NoteModel note) async {
    final current = (_note ?? note).copyWith(
      title: _title.text,
      content: _body.text,
    );
    final baseTitle = current.title.trim();
    final copyTitle = baseTitle.isEmpty
        ? 'Untitled copy'
        : '${baseTitle.length > 980 ? baseTitle.substring(0, 980) : baseTitle} (copy)';
    final copy = current.copyWith(
      noteId: '',
      title: copyTitle,
      isFavorite: false,
      updatedAt: DateTime.now(),
      clearDeletedAt: true,
    );
    try {
      final newId = await _editorStore.createNote(copy);
      await const OfflineNoteStore().removeOpsForNote(uid, note.noteId);
      if (!mounted) return;
      final saved = copy.copyWith(noteId: newId);
      setState(() {
        _note = saved;
        _baseNote = saved;
        _dirty = false;
        _conflict = null;
        _error = null;
        _loadText(saved);
      });
      _listen();
      notedToast(context, 'Saved as a copy');
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t save a copy. Try again.');
    }
  }

  Future<void> _discardPendingChanges(
      String uid, NoteModel note, List<PendingNoteOperation> ops) async {
    final confirmed = await notedConfirm(
      context,
      title: 'Discard pending changes?',
      message:
          'The queued upload is removed. Text already on the server stays.',
      confirmLabel: 'Discard',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final neverSaved = ops.any((op) => op.kind == PendingNoteOpKind.create);
    await const OfflineNoteStore().removeOpsForNote(uid, note.noteId);
    if (!mounted) return;
    if (neverSaved) {
      Navigator.pop(context);
      return;
    }
    final base = _baseNote;
    if (base != null) {
      setState(() {
        _note = base;
        _dirty = false;
        _conflict = null;
        _error = null;
        _loadText(base);
      });
    }
    notedToast(context, 'Pending changes discarded');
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
                tooltip: 'Back to notes',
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
              if (!_isRoom)
                IconButton(
                    tooltip: note.isFavorite
                        ? 'Remove from favorites'
                        : 'Add to favorites',
                    onPressed: _toggleFavorite,
                    icon: ReferenceIcon('star',
                        filled: note.isFavorite,
                        color: note.isFavorite
                            ? AppColors.starFor(Theme.of(context).brightness)
                            : null)),
              if (!_isRoom)
                IconButton(
                    tooltip: 'Share',
                    onPressed: note.isOwner(_uid) ? _share : null,
                    icon: const ReferenceIcon('share')),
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
                          const PopupMenuItem(
                              value: 'duplicate', child: Text('Duplicate')),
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
                                            : _pendingAttachmentUpload != null
                                                ? _retryAttachmentUpload
                                                : _save,
                                        child: Text(_conflict != null
                                            ? 'Review'
                                            : 'Retry'))
                                  ]))),
                        if (_uploading) const LinearProgressIndicator(),
                        if (_imageMove != null) _imageMoveBanner(scheme),
                        Expanded(
                            child: SingleChildScrollView(
                                padding:
                                    const EdgeInsets.fromLTRB(AppSpacing.gutter,
                                        4, AppSpacing.gutter, 28),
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
                                        Wrap(
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            spacing: 8,
                                            children: [
                                              ActionChip(
                                                  backgroundColor: scheme
                                                      .surfaceContainerHighest,
                                                  side: BorderSide.none,
                                                  shape: RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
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
                                                    label:
                                                        const Text('Workspace'),
                                                    onPressed:
                                                        note.noteId.isEmpty
                                                            ? null
                                                            : () async {
                                                                final workspace =
                                                                    await pickWorkspace(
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
                                                                  if (context
                                                                      .mounted) {
                                                                    ScaffoldMessenger.of(
                                                                            context)
                                                                        .showSnackBar(const SnackBar(
                                                                            content:
                                                                                Text('Workspace updated')));
                                                                  }
                                                                } catch (_) {
                                                                  if (context
                                                                      .mounted) {
                                                                    ScaffoldMessenger.of(
                                                                            context)
                                                                        .showSnackBar(const SnackBar(
                                                                            content:
                                                                                Text('Could not update workspace.')));
                                                                  }
                                                                }
                                                              }),
                                              TextButton.icon(
                                                  onPressed: _editable && !_isRoom
                                                      ? _date
                                                      : null,
                                                  style: TextButton.styleFrom(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                              horizontal: 8),
                                                      minimumSize:
                                                          const Size(0, 36)),
                                                  icon: ReferenceIcon('cal',
                                                      size: 14,
                                                      color: scheme
                                                          .onSurfaceVariant),
                                                  label: Text(
                                                      DateFormat('MMM d, yyyy')
                                                          .format(
                                                              note.createdAt),
                                                      style: textTheme.labelSmall
                                                          ?.copyWith(
                                                              color: scheme
                                                                  .onSurfaceVariant))),
                                              if (settings.wordCount)
                                                ValueListenableBuilder<
                                                    TextEditingValue>(
                                                  valueListenable: _body,
                                                  builder: (context, value, _) {
                                                    final words =
                                                        MarkdownFormatter
                                                                .toPlainText(
                                                                    value.text)
                                                            .trim()
                                                            .split(
                                                                RegExp(r'\s+'))
                                                            .where((w) =>
                                                                w.isNotEmpty)
                                                            .length;
                                                    return Text('$words words',
                                                        style: textTheme
                                                            .bodySmall
                                                            ?.copyWith(
                                                                color: scheme
                                                                    .onSurfaceVariant));
                                                  },
                                                ),
                                              if (note.isLive)
                                                LiveMetadata(note: note),
                                            ]),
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
                                          child: quill.QuillEditor.basic(
                                            controller: _rich,
                                            focusNode: _bodyFocus,
                                            scrollController: _richScroll,
                                            config: quill.QuillEditorConfig(
                                              editorKey: _editorKey,
                                              embedBuilders: [
                                                RichNoteEmbed(
                                                  requiredMediaPrefix:
                                                      roomMediaPrefix,
                                                  onMove: _editable
                                                      ? _startInlineImageMove
                                                      : null,
                                                )
                                              ],
                                              unknownEmbedBuilder:
                                                  RichNoteEmbed(
                                                requiredMediaPrefix:
                                                    roomMediaPrefix,
                                                onMove: _editable
                                                    ? _startInlineImageMove
                                                    : null,
                                              ),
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
                                          ),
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
                                                  ? () =>
                                                      _startTrailingImageMove(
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
                                    ]))),
                        if (!_focusMode)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (_editable && writing)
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
                                                        _tool(
                                                            'Record audio',
                                                            'mic',
                                                            () => _attach(
                                                                'audio')),
                                                        _tool(
                                                            'Add image',
                                                            'image',
                                                            () => _attach(
                                                                'image')),
                                                        _tool(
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
                                    if (!writing || !_editable) const Spacer(),
                                    if (settings.aiEnabled &&
                                        !_isRoom &&
                                        !(_format && writing && _editable)) ...[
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

  Widget _imageMoveBanner(ColorScheme scheme) {
    final move = _imageMove!;
    final valid = move.isValid;
    final target = _imageMoveTarget;
    final message = !valid
        ? 'That image is no longer in the note.'
        : target == null
            ? 'Tap in the note where the image should go.'
            : 'The image will move to the selected position.';
    return Material(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              ReferenceIcon('target',
                  size: 18, color: scheme.onPrimaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(color: scheme.onPrimaryContainer),
                  ),
                ),
              ),
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                onPressed: _imageMoveBusy ? null : _cancelImageMove,
                child: const Text('Cancel'),
              ),
              if (valid && target != null)
                FilledButton(
                  onPressed: _imageMoveBusy ? null : _confirmImageMove,
                  child: Text(_imageMoveBusy ? 'Moving…' : 'Move here'),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _tool(String label, String icon, VoidCallback action) => IconButton(
      tooltip: label,
      onPressed: _uploading ? null : action,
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
    final categories = {
      _note!.category,
      if (!_isRoom) ...context.read<NoteViewModel>().categories,
    }.toList()
      ..sort();
    final controller = TextEditingController();
    final value = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
            child: Padding(
                padding: EdgeInsets.fromLTRB(
                    AppSpacing.sheetGutter,
                    0,
                    AppSpacing.sheetGutter,
                    MediaQuery.viewInsetsOf(ctx).bottom + 20),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Category & color',
                          style: Theme.of(ctx).textTheme.titleLarge),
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
                                _changeNote(_note!.copyWith(color: key));
                                Navigator.pop(ctx);
                              },
                              icon: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: _noteColor(key),
                                  child: _note!.color == key
                                      ? const ReferenceIcon('check', size: 16)
                                      : null))
                      ]),
                      const SizedBox(height: 16),
                      Wrap(spacing: 8, children: [
                        for (final c in categories)
                          ChoiceChip(
                              label: Text(c),
                              selected: c == _note!.category,
                              labelStyle: TextStyle(
                                  color: c == _note!.category
                                      ? Theme.of(ctx).colorScheme.onPrimary
                                      : Theme.of(ctx).colorScheme.onSurface,
                                  fontWeight: FontWeight.w500),
                              selectedColor: Theme.of(ctx).colorScheme.primary,
                              backgroundColor:
                                  Theme.of(ctx).colorScheme.surface,
                              checkmarkColor:
                                  Theme.of(ctx).colorScheme.onPrimary,
                              side: BorderSide(
                                  color: c == _note!.category
                                      ? Theme.of(ctx).colorScheme.primary
                                      : Theme.of(ctx).colorScheme.outline),
                              onSelected: (_) => Navigator.pop(ctx, c))
                      ]),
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
                                        if (controller.text.trim().isNotEmpty) {
                                          Navigator.pop(
                                              ctx, controller.text.trim());
                                        }
                                      },
                                      icon: const ReferenceIcon('plus'))),
                              onSubmitted: (v) {
                                if (v.trim().isNotEmpty) {
                                  Navigator.pop(ctx, v.trim());
                                }
                              })),
                    ]))));
    controller.dispose();
    if (value != null && mounted) _changeNote(_note!.copyWith(category: value));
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

  Future<void> _attach(String type) async {
    DocumentInsertionAnchor? anchor;
    Uint8List? bytes;
    String name = '';
    String mime = '';
    int? duration;
    try {
      if (type == 'image') {
        anchor = DocumentInsertionAnchor(
          document: _rich.document,
          offset: _insertionOffset(),
        );
        _imageInsertionAnchor = anchor;
        final image = await _pickImage();
        if (image == null) return;
        if (!mounted) return;
        bytes = await image.readAsBytes();
        name = image.name;
        mime = image.mimeType ?? 'image/jpeg';
      } else if (type == 'doodle') {
        bytes = await showModalBottomSheet<Uint8List>(
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
            builder: (_) => const DoodleSheet());
        if (bytes == null) return;
        name = 'doodle.png';
        mime = 'image/png';
      } else {
        final audio = await showModalBottomSheet<RecordedAudio>(
            context: context,
            showDragHandle: true,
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
      await _uploadAttachment(type, bytes, name, mime, duration, anchor);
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
          duration,
          anchor);
    } catch (e) {
      final msg = e is StateError && e.message.contains('20 MB')
          ? e.message
          : _isRoom
              ? 'Could not add attachment. Your note draft is still here.'
              : 'Could not add attachment.';
      _handleAttachmentFailure(msg, type, bytes, name, mime, duration, anchor);
    } finally {
      if (identical(_imageInsertionAnchor, anchor)) {
        _imageInsertionAnchor = null;
      }
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Records what's needed to retry an upload (E-03): the bytes/type are
  /// already in memory, so Retry doesn't need to re-pick or re-record.
  void _handleAttachmentFailure(
      String message,
      String type,
      Uint8List? bytes,
      String name,
      String mime,
      int? duration,
      DocumentInsertionAnchor? anchor) {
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
              duration: duration,
              anchor: type == 'image' ? anchor : null);
    });
  }

  /// Saves the note if needed, then uploads already-picked bytes and attaches
  /// or inlines the result. Shared by the initial attempt and by Retry.
  Future<void> _uploadAttachment(String type, Uint8List bytes, String name,
      String mime, int? duration, DocumentInsertionAnchor? anchor) async {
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
    if (type == 'image') {
      final path = item['path'] as String? ?? '';
      if (!mounted) {
        await _discardUpload(path);
        return;
      }
      anchor?.update(_rich.document);
      final reference = path.isNotEmpty
          ? MediaUrlResolver.canonicalUri(_attachments.bucket, path)
          : (item['url'] as String?)?.trim() ?? '';
      if (anchor == null || reference.isEmpty) {
        await _discardUpload(path);
        throw StateError(
            'The note changed while the image was uploading. Try again.');
      }
      NoteImageDocument.insertImage(_rich, anchor.offset, reference);
      await _save();
    } else if (mounted) {
      _changeNote(_note!.copyWith(attachments: [..._note!.attachments, item]));
      await _save();
    }
    if (mounted) setState(() => _pendingAttachmentUpload = null);
  }

  Future<void> _retryAttachmentUpload() async {
    final pending = _pendingAttachmentUpload;
    if (pending == null) return;
    setState(() => _error = null);
    if (pending.type == 'image') _imageInsertionAnchor = pending.anchor;
    try {
      await _uploadAttachment(pending.type, pending.bytes, pending.name,
          pending.mime, pending.duration, pending.anchor);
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
          pending.duration,
          pending.anchor);
    } catch (e) {
      final msg = e is StateError && e.message.contains('20 MB')
          ? e.message
          : _isRoom
              ? 'Could not add attachment. Your note draft is still here.'
              : 'Could not add attachment.';
      _handleAttachmentFailure(msg, pending.type, pending.bytes, pending.name,
          pending.mime, pending.duration, pending.anchor);
    } finally {
      if (pending.type == 'image' &&
          identical(_imageInsertionAnchor, pending.anchor)) {
        _imageInsertionAnchor = null;
      }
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
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text(_isRoom ? 'Archive room note?' : 'Delete note?'),
                  content: Text(_isRoom
                      ? 'The note will be hidden from the room.'
                      : 'This note will move to trash. You can restore it from Settings.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Delete'))
                  ]));
      if (confirmed != true || !mounted) return;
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
            notedUndoSnackBar(context, 'Deleted “$title”', onUndo: () async {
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
    final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Review changes'),
                content: SizedBox(
                    width: double.maxFinite,
                    child: SingleChildScrollView(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          const Text('Latest shared version',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                              '${remote.title}\n${MarkdownFormatter.toPlainText(remote.content)}'),
                          const SizedBox(height: 16),
                          const Text('Your version',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                              '${_title.text}\n${MarkdownFormatter.toPlainText(_body.text)}')
                        ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Keep reviewing')),
                  if (!_isRoom)
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, 'copy'),
                        child: const Text('Save mine as copy')),
                  if (_isRoom)
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, 'clipboard'),
                        child: const Text('Copy my draft')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, 'latest'),
                      child: const Text('Use latest'))
                ]));
    if (choice == null || !mounted) return;
    try {
      if (choice == 'copy') {
        await _duplicateDraft('recovered');
      } else if (choice == 'clipboard') {
        await Clipboard.setData(ClipboardData(
          text:
              '${_title.text}\n\n${MarkdownFormatter.toPlainText(_body.text)}',
        ));
        if (mounted) notedToast(context, 'Your draft was copied.');
      }
      if (mounted) {
        if (_isRoom) unawaited(_clearRoomDraft());
        setState(() {
          _note = remote;
          _baseNote = remote;
          _loadText(remote);
          _dirty = false;
          _conflict = null;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not recover changes.');
    }
  }
}
