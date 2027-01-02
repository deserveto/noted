import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

import '../services/media_url_resolver.dart';
import '../utils/app_tokens.dart';
import '../utils/document_codec.dart';
import '../utils/note_image_document.dart';
import 'note_photo.dart';

typedef NoteImageActionCallback = void Function(String reference, int index);

/// The photo being dragged, as it was when the drag began.
class DraggedPhoto {
  const DraggedPhoto(this.reference, this.index);
  final String reference;
  final int index;
}

/// Keeps imported documents readable when they contain inline media.
class RichNoteEmbed extends quill.EmbedBuilder {
  const RichNoteEmbed({
    this.onAction,
    this.onDragStarted,
    this.requiredMediaPrefix,
    this.upload,
    this.localPhotos = const {},
  });

  final NoteImageActionCallback? onAction;

  /// Set when photos can be moved by holding and dragging them.
  final NoteImageActionCallback? onDragStarted;
  final String? requiredMediaPrefix;
  final ValueListenable<PhotoUpload?>? upload;

  /// Photos added in this session, by reference. They need no download.
  final Map<String, Uint8List> localPhotos;

  @override
  String get key => 'image';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final embed = embedContext.node.value;
    final reference = '${embed.data}'.trim();
    return NoteImageEmbed(
      reference: reference,
      type: embed.type,
      index: embedContext.node.documentOffset,
      size: NoteImageDocument.sizeFrom(embedContext.node.style.toJson()),
      bytes: localPhotos[reference],
      onAction: onAction,
      onDragStarted: embedContext.readOnly ? null : onDragStarted,
      requiredMediaPrefix: requiredMediaPrefix,
      upload: upload,
    );
  }
}

/// Draws the photo that is still uploading.
class LocalPhotoEmbed extends quill.EmbedBuilder {
  const LocalPhotoEmbed({required this.upload, this.onTap});

  final ValueListenable<PhotoUpload?> upload;
  final VoidCallback? onTap;

  @override
  String get key => DocumentCodec.localPhoto;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) =>
      ValueListenableBuilder(
          valueListenable: upload,
          builder: (_, upload, __) => upload == null
              ? const SizedBox.shrink()
              : PhotoUploadPreview(upload: upload, onTap: onTap));
}

/// A photo in the text. Tap it for its actions, hold it to move it.
class NoteImageEmbed extends StatelessWidget {
  const NoteImageEmbed({
    required this.reference,
    required this.type,
    required this.index,
    this.size,
    this.bytes,
    this.onAction,
    this.onDragStarted,
    this.requiredMediaPrefix,
    this.upload,
    super.key,
  });

  final String reference;
  final String type;
  final int index;
  final Size? size;
  final Uint8List? bytes;
  final NoteImageActionCallback? onAction;
  final NoteImageActionCallback? onDragStarted;
  final String? requiredMediaPrefix;
  final ValueListenable<PhotoUpload?>? upload;

  @override
  Widget build(BuildContext context) {
    final raw = reference.trim();
    final uri = Uri.tryParse(raw);
    final isImage = type == 'image';
    final fallback = Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Text(isImage ? 'Image unavailable' : 'Embedded $type'),
    );
    final prefix = requiredMediaPrefix;
    if (!isImage ||
        raw.isEmpty ||
        (prefix != null && !raw.startsWith(prefix))) {
      return fallback;
    }

    final privateRef = MediaUrlResolver.parsePrivateRef(raw);
    final isExternalHttps = uri?.scheme == 'https' && uri!.host.isNotEmpty;
    if (privateRef == null && !isExternalHttps) {
      return fallback;
    }

    Widget stored() =>
        NetworkPhoto(reference: raw, size: size, fallback: fallback);
    final local = bytes;
    final photo = local == null || size == null
        ? stored()
        : PhotoFrame(
            size: size,
            child: LocalPhoto(bytes: local, orElse: (_) => stored()));

    Widget result = Semantics(
      image: true,
      button: onAction != null,
      label: 'Note image',
      onTapHint: onAction == null ? null : 'open image actions',
      child: GestureDetector(
          onTap: onAction == null ? null : () => onAction!(raw, index),
          child: photo),
    );
    if (onDragStarted != null) {
      result = LongPressDraggable<DraggedPhoto>(
        data: DraggedPhoto(raw, index),
        // Ahead of the editor's own long press, which selects text.
        delay: const Duration(milliseconds: 350),
        maxSimultaneousDrags: 1,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => onDragStarted!(raw, index),
        childWhenDragging: Opacity(opacity: .35, child: photo),
        // Above the finger, so the landing line stays in view.
        feedback: FractionalTranslation(
          translation: const Offset(-.5, -1.1),
          child: SizedBox(
            width: 140,
            child: Opacity(
                opacity: .92,
                child: Material(type: MaterialType.transparency, child: photo)),
          ),
        ),
        child: result,
      );
    }
    final uploads = upload;
    if (uploads == null) return result;
    return ValueListenableBuilder(
      valueListenable: uploads,
      child: result,
      builder: (_, upload, child) {
        if (upload == null || upload.replacing?.index != index) return child!;
        return ListenableBuilder(
            listenable: upload,
            builder: (_, __) =>
                upload.failed ? child! : PhotoUploadPreview(upload: upload));
      },
    );
  }
}
