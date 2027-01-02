import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/widgets.dart' show Size, TextSelection;
import 'package:flutter_quill/flutter_quill.dart' as quill;

import '../services/media_url_resolver.dart';
import 'document_codec.dart';

/// A private or external image reference found in a Quill document.
class DocumentImageReference {
  const DocumentImageReference({
    required this.index,
    required this.reference,
    this.size,
  });

  final int index;
  final String reference;

  /// The photo's own size, stored with it so the note can keep its space
  /// before the file has loaded. Photos from older versions have none.
  final Size? size;
}

/// Position-aware helpers for images stored in the canonical Quill document.
///
/// New images are private `noted-media://` references embedded in the document.
/// Legacy trailing attachments remain readable and can be moved into the
/// document without deleting their stored metadata or media.
class NoteImageDocument {
  NoteImageDocument._();

  static List<DocumentImageReference> images(quill.Document document) {
    final found = <DocumentImageReference>[];
    var offset = 0;
    for (final operation in document.toDelta().operations) {
      final length = operation.length ?? 0;
      final data = operation.data;
      if (operation.isInsert &&
          data is Map &&
          data['image'] is String &&
          (data['image'] as String).trim().isNotEmpty) {
        found.add(DocumentImageReference(
          index: offset,
          reference: (data['image'] as String).trim(),
          size: sizeFrom(operation.attributes),
        ));
      }
      offset += length;
    }
    return found;
  }

  static DocumentImageReference? find(quill.Document document, int index) {
    for (final image in images(document)) {
      if (image.index == index) return image;
    }
    return null;
  }

  static String? imageAt(quill.Document document, int index) =>
      find(document, index)?.reference;

  static Size? sizeFrom(Map<String, dynamic>? attributes) {
    final width = double.tryParse('${attributes?['width']}') ?? 0;
    final height = double.tryParse('${attributes?['height']}') ?? 0;
    return width > 0 && height > 0 && width.isFinite && height.isFinite
        ? Size(width, height)
        : null;
  }

  static Operation _image(String reference, Size? size) => Operation.insert(
      {'image': reference},
      size == null
          ? null
          : {
              'width': '${size.width.round()}',
              'height': '${size.height.round()}'
            });

  static int? indexOf(
    quill.Document document,
    String reference, {
    int? nearestTo,
  }) {
    final matches = images(document)
        .where((image) => image.reference == reference)
        .toList();
    if (matches.isEmpty) return null;
    if (nearestTo == null) return matches.first.index;
    matches.sort((a, b) =>
        (a.index - nearestTo).abs().compareTo((b.index - nearestTo).abs()));
    return matches.first.index;
  }

  /// Canonical comparison key for an image reference.
  ///
  /// External HTTPS URLs stay as-is. Private storage references are normalized
  /// so a legacy attachment URL and an inline embed path compare equal.
  static String canonicalReference(String reference) {
    final trimmed = reference.trim();
    final parsed = MediaUrlResolver.parsePrivateRef(trimmed);
    if (parsed != null) {
      return MediaUrlResolver.canonicalUri(parsed.bucket, parsed.path);
    }
    return trimmed;
  }

  /// Returns the private canonical URI for an image attachment, if available.
  static String? attachmentReference(Map<String, dynamic> attachment) {
    final url = (attachment['url'] as String?)?.trim() ?? '';
    final path = (attachment['path'] as String?)?.trim() ?? '';
    final parsed = MediaUrlResolver.parsePrivateRef(
      url,
      fallbackPath: path,
    );
    if (parsed != null) {
      return MediaUrlResolver.canonicalUri(parsed.bucket, parsed.path);
    }
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    if (path.isNotEmpty) {
      return MediaUrlResolver.canonicalUri(
          MediaUrlResolver.noteMediaBucket, path);
    }
    return null;
  }

  static String attachmentKey(Map<String, dynamic> attachment) =>
      '${attachment['path'] ?? attachment['url'] ?? attachment['name'] ?? ''}';

  /// Insert an image at [offset] in the live editor and place the caret after it.
  static bool insertImage(
    quill.QuillController controller,
    int offset,
    String reference, {
    Size? size,
  }) {
    final document = controller.document;
    final maximum = (document.length - 1).clamp(0, document.length);
    final at = offset.clamp(0, maximum);
    if (reference.trim().isEmpty) return false;
    final change = Delta();
    if (at > 0) change.retain(at);
    change.push(_image(reference, size));
    _compose(controller, change);
    _placeCaretAfterImage(controller, at);
    return true;
  }

  /// Swaps the image at [index] for another one, as one undoable change.
  static void replaceImage(
    quill.QuillController controller,
    int index,
    String reference, {
    Size? size,
  }) {
    final change = Delta();
    if (index > 0) change.retain(index);
    change
      ..push(_image(reference, size))
      ..delete(1);
    _compose(controller, change);
  }

  /// The line an image would land on with Move up, or null at the top.
  /// Blank lines are passed over, so every step is visible.
  static int? lineAbove(quill.Document document, int index) {
    final lines = _lines(document);
    final at = _lineOf(lines, index);
    if (!_isImageOnly(lines[at])) return at;
    for (var line = at - 1; line >= 0; line--) {
      if (!_isBlank(lines[line])) return line;
    }
    return null;
  }

  /// The line an image would land on with Move down, or null at the bottom.
  static int? lineBelow(quill.Document document, int index) {
    final lines = _lines(document);
    final at = _lineOf(lines, index);
    if (!_isImageOnly(lines[at])) return at + 1;
    for (var line = at + 1; line < lines.length; line++) {
      if (!_isBlank(lines[line])) return line + 1;
    }
    return null;
  }

  /// The line to use for a drop before [line], or null when the image is
  /// already there.
  static int? dropLine(quill.Document document, int index, int line) {
    final lines = _lines(document);
    final from = _lineOf(lines, index);
    var to = line.clamp(0, lines.length);
    // Keeps an empty last line below the image, so there is room to write.
    if (to == lines.length && _isBlank(lines.last)) to--;
    final stays = _isImageOnly(lines[from]) && (to == from || to == from + 1);
    return stays ? null : to;
  }

  /// Moves the image at [from] to a line of its own, before line [line].
  ///
  /// One change in the document, so a single Undo restores it, and everything
  /// around it keeps its text and list or heading style. Returns how to undo
  /// it later, or null when nothing moved.
  static DocumentUndo? moveToLine(
    quill.QuillController controller, {
    required int from,
    required int line,
  }) {
    final document = controller.document;
    final image = find(document, from);
    if (image == null) return null;
    final to = dropLine(document, from, line);
    if (to == null) return null;
    final lines = _lines(document);
    final source = _lineOf(lines, from);
    final moved = [_image(image.reference, image.size), Operation.insert('\n')];
    if (_isImageOnly(lines[source])) {
      lines[source] = const [];
    } else {
      var offset =
          lines.take(source).fold(0, (sum, line) => sum + _length(line));
      lines[source].removeWhere((operation) {
        final here = offset == from;
        offset += operation.length!;
        return here;
      });
    }
    lines.insert(to, moved);

    final before = document.toDelta();
    final after = Delta();
    for (final operation in lines.expand((line) => line)) {
      after.push(operation);
    }
    controller.document.history.lastRecorded = 0;
    _compose(controller, _change(before, after));
    // Writing goes on after the image. Leaving the caret would also make the
    // editor draw it on the image's old line.
    _placeCaretAfterImage(
        controller, lines.take(to).fold(0, (sum, line) => sum + _length(line)));
    return DocumentUndo(before: before, after: after);
  }

  static void _compose(quill.QuillController controller, Delta change) =>
      controller.compose(change, const TextSelection.collapsed(offset: 0),
          quill.ChangeSource.local);

  /// What turns [before] into [after]. Nothing may be added after a document's
  /// last line break, so that one is compared on its own.
  static Delta _change(Delta before, Delta after) {
    // Delta.length counts operations, not characters.
    final end = _length(before.operations) - 1;
    final change = before
        .slice(0, end)
        .diff(after.slice(0, _length(after.operations) - 1));
    final style =
        Delta.diffAttributes(before.last.attributes, after.last.attributes);
    if (style == null) return change;
    final covered = change.operations.fold(0,
        (sum, operation) => sum + (operation.isInsert ? 0 : operation.length!));
    if (end > covered) change.retain(end - covered);
    return change..retain(1, style);
  }

  static List<List<Operation>> _lines(quill.Document document) {
    final lines = <List<Operation>>[[]];
    for (final operation in document.toDelta().operations) {
      final data = operation.data;
      if (data is! String) {
        lines.last.add(operation);
        continue;
      }
      final pieces = data.split('\n');
      for (var i = 0; i < pieces.length; i++) {
        if (pieces[i].isNotEmpty) {
          lines.last.add(Operation.insert(pieces[i], operation.attributes));
        }
        if (i < pieces.length - 1) {
          lines.last.add(Operation.insert('\n', operation.attributes));
          lines.add([]);
        }
      }
    }
    // A document ends with a line break, which opens no further line.
    if (lines.last.isEmpty && lines.length > 1) lines.removeLast();
    return lines;
  }

  static int _length(List<Operation> line) =>
      line.fold(0, (sum, operation) => sum + operation.length!);

  static int _lineOf(List<List<Operation>> lines, int index) {
    var end = 0;
    for (var line = 0; line < lines.length; line++) {
      end += _length(lines[line]);
      if (index < end) return line;
    }
    return lines.length - 1;
  }

  static bool _isBlank(List<Operation> line) => line.length == 1;

  static bool _isImageOnly(List<Operation> line) =>
      line.length == 2 && line.first.data is Map;

  /// Where a photo that is still uploading sits, or null without one.
  static int? localPhotoIndex(quill.Document document) {
    var offset = 0;
    for (final operation in document.toDelta().operations) {
      if (DocumentCodec.isLocalPhoto(operation)) return offset;
      offset += operation.length!;
    }
    return null;
  }

  /// Shows an uploading photo at [offset], outside the undo history: Undo
  /// belongs to what the person wrote, not to the upload.
  static void insertLocalPhoto(quill.QuillController controller, int offset) {
    final maximum = controller.document.length - 1;
    final change = Delta();
    final at = offset.clamp(0, maximum);
    if (at > 0) change.retain(at);
    change.insert({DocumentCodec.localPhoto: ''});
    _composeUntracked(controller, change);
  }

  static void removeLocalPhotos(quill.QuillController controller) {
    while (true) {
      final at = localPhotoIndex(controller.document);
      if (at == null) return;
      final change = Delta();
      if (at > 0) change.retain(at);
      _composeUntracked(controller, change..delete(1));
    }
  }

  static void _composeUntracked(
      quill.QuillController controller, Delta change) {
    final history = controller.document.history;
    history.ignoreChange = true;
    try {
      _compose(controller, change);
    } finally {
      history.ignoreChange = false;
    }
    history.transform(change);
  }

  static void _placeCaretAfterImage(
      quill.QuillController controller, int imageIndex) {
    final maximum =
        (controller.document.length - 1).clamp(0, controller.document.length);
    controller.updateSelection(
      TextSelection.collapsed(offset: (imageIndex + 1).clamp(0, maximum)),
      quill.ChangeSource.local,
    );
  }
}

/// Takes back one change, even after more typing or edits by others.
class DocumentUndo {
  DocumentUndo({required Delta before, required Delta after})
      : _inverse = NoteImageDocument._change(after, before),
        _after = after;

  final Delta _inverse;
  final Delta _after;

  void apply(quill.QuillController controller) {
    final since = _after.diff(controller.document.toDelta());
    final change = since.transform(_inverse, true);
    NoteImageDocument._compose(controller, change);
    var at = 0;
    for (final operation in change.operations) {
      if (operation.isInsert && operation.data is Map) {
        NoteImageDocument._placeCaretAfterImage(controller, at);
        break;
      }
      if (!operation.isDelete) at += operation.length!;
    }
  }
}

/// Tracks a document insertion point while a picker/upload is in flight.
///
/// Local typing and remote document replacements both flow through
/// [update]; an insertion at the anchor keeps the anchor before the new text,
/// which preserves the user's original intent.
class DocumentInsertionAnchor {
  DocumentInsertionAnchor({
    required quill.Document document,
    required int offset,
  })  : _snapshot = document.toDelta(),
        _offset =
            offset.clamp(0, (document.length - 1).clamp(0, document.length));

  Delta _snapshot;
  int _offset;

  int get offset => _offset;

  void update(quill.Document document) {
    final current = document.toDelta();
    if (current == _snapshot) return;
    final change = _snapshot.diff(current);
    _offset = change
        .transformPosition(_offset, force: false)
        .clamp(0, (document.length - 1).clamp(0, document.length));
    _snapshot = current;
  }
}

/// Follows a specific image through local and remote document changes.
class DocumentImageAnchor {
  DocumentImageAnchor({
    required quill.Document document,
    required this.reference,
    required int index,
  })  : _snapshot = document.toDelta(),
        _index = index,
        _valid = NoteImageDocument.imageAt(document, index) == reference;

  final String reference;
  Delta _snapshot;
  int _index;
  bool _valid;

  int get index => _index;
  bool get isValid => _valid;

  void update(quill.Document document) {
    final current = document.toDelta();
    if (current == _snapshot) {
      _valid =
          _valid && NoteImageDocument.imageAt(document, _index) == reference;
      return;
    }
    final change = _snapshot.diff(current);
    _index = change
        .transformPosition(_index, force: true)
        .clamp(0, (document.length - 1).clamp(0, document.length));
    _snapshot = current;
    _valid = NoteImageDocument.imageAt(document, _index) == reference;
  }
}
