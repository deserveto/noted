import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/media_url_resolver.dart';
import '../utils/app_tokens.dart';
import '../utils/image_size.dart';
import '../utils/note_image_document.dart';
import 'reference_icon.dart';

/// A picked photo on its way to storage, shown in the note from the start.
class PhotoUpload extends ChangeNotifier {
  PhotoUpload({
    required this.bytes,
    required this.name,
    required this.mime,
    this.replacing,
  }) : size = imageSize(bytes);

  final Uint8List bytes;
  final String name;
  final String mime;
  final Size? size;

  /// The photo this one takes the place of, if any.
  final DocumentImageAnchor? replacing;

  bool get failed => _failed;
  bool _failed = false;
  set failed(bool value) {
    if (_failed == value) return;
    _failed = value;
    notifyListeners();
  }
}

/// Holds a photo's exact space in the note, loaded or not, so text around it
/// never moves. Takes the full line, so text does not wrap beside a photo.
class PhotoFrame extends StatelessWidget {
  const PhotoFrame({required this.size, required this.child, super.key});

  static const maxHeight = 280.0;

  /// Most photos are 4:3. Used until the real size is known.
  static const guess = Size(1200, 900);

  final Size? size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final photo = size ?? guess;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: photo.width, maxHeight: min(maxHeight, photo.height)),
          child: AspectRatio(
            aspectRatio: photo.aspectRatio,
            child: ClipRRect(borderRadius: AppRadii.noteAll, child: child),
          ),
        ),
      ),
    );
  }
}

/// Decodes at the size a phone shows instead of the camera's full size.
int photoDecodeWidth(BuildContext context) =>
    (min(MediaQuery.sizeOf(context).width, AppSpacing.maxContentWidth) *
            MediaQuery.devicePixelRatioOf(context))
        .ceil();

/// A photo from memory: no download and no waiting.
class LocalPhoto extends StatelessWidget {
  const LocalPhoto({required this.bytes, this.orElse, super.key});

  final Uint8List bytes;
  final WidgetBuilder? orElse;

  @override
  Widget build(BuildContext context) => Image.memory(
        bytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: photoDecodeWidth(context),
        excludeFromSemantics: true,
        errorBuilder: (context, _, __) =>
            orElse?.call(context) ??
            ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest),
      );
}

/// The photo at the top of a card: always 8:5, decoded at the card's size.
class CardPhoto extends StatefulWidget {
  const CardPhoto(this.reference, {super.key});
  final String reference;

  @override
  State<CardPhoto> createState() => _CardPhotoState();
}

class _CardPhotoState extends State<CardPhoto> {
  late String? _url = MediaUrlResolver.peekResolved(widget.reference);

  @override
  void initState() {
    super.initState();
    if (_url == null) _resolve();
  }

  @override
  void didUpdateWidget(CardPhoto old) {
    super.didUpdateWidget(old);
    if (old.reference == widget.reference) return;
    _url = MediaUrlResolver.peekResolved(widget.reference);
    if (_url == null) _resolve();
  }

  Future<void> _resolve() async {
    final reference = widget.reference;
    final url = await MediaUrlResolver.resolve(reference);
    if (mounted && reference == widget.reference && url != null) {
      setState(() => _url = url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    final empty = ColoredBox(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .07));
    final still = MediaQuery.disableAnimationsOf(context);
    return AspectRatio(
        aspectRatio: 8 / 5,
        child: url == null || url.isEmpty
            ? empty
            : LayoutBuilder(
                builder: (context, constraints) => Image(
                    image: ResizeImage(NetworkImage(url),
                        width: (constraints.maxWidth *
                                MediaQuery.devicePixelRatioOf(context))
                            .ceil()),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, __, ___) => empty,
                    frameBuilder: (_, child, frame, ready) => ready || still
                        ? child
                        : Stack(fit: StackFit.expand, children: [
                            empty,
                            AnimatedOpacity(
                                opacity: frame == null ? 0 : 1,
                                duration: const Duration(milliseconds: 200),
                                child: child),
                          ]))));
  }
}

/// A stored photo. Fades in over its reserved space.
class NetworkPhoto extends StatefulWidget {
  const NetworkPhoto({
    required this.reference,
    required this.fallback,
    this.size,
    super.key,
  });

  final String reference;
  final Widget fallback;
  final Size? size;

  @override
  State<NetworkPhoto> createState() => _NetworkPhotoState();
}

class _NetworkPhotoState extends State<NetworkPhoto> {
  /// Sizes learned this session for photos saved without one.
  static final _learned = <String, Size>{};

  ImageProvider? _provider;
  ImageStream? _stream;
  late final _listener = ImageStreamListener((info, _) {
    final size =
        Size(info.image.width.toDouble(), info.image.height.toDouble());
    info.dispose();
    _stopListening();
    _learned[widget.reference] = size;
    if (mounted) setState(() {});
  }, onError: (_, __) {
    _stopListening();
    _fail();
  });
  bool _failed = false;
  bool _resolving = false;
  DateTime _triedAt = DateTime(0);

  Size? get _size => widget.size ?? _learned[widget.reference];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_provider == null && !_resolving) _resolve();
  }

  @override
  void didUpdateWidget(NetworkPhoto old) {
    super.didUpdateWidget(old);
    if (old.reference != widget.reference) {
      _stopListening();
      _provider = null;
      _failed = false;
      _resolve();
    } else if (_failed &&
        !_resolving &&
        DateTime.now().difference(_triedAt) > const Duration(seconds: 5)) {
      // It may only have been offline, or not shared yet.
      _resolve();
    }
  }

  @override
  void dispose() {
    _stopListening();
    super.dispose();
  }

  void _stopListening() {
    _stream?.removeListener(_listener);
    _stream = null;
  }

  void _fail() {
    if (mounted && !_failed) setState(() => _failed = true);
  }

  Future<void> _resolve() async {
    final reference = widget.reference;
    _triedAt = DateTime.now();
    var url = MediaUrlResolver.peekResolved(reference);
    if (url == null) {
      _resolving = true;
      url = await MediaUrlResolver.resolve(reference);
      if (!mounted || reference != widget.reference) return;
      _resolving = false;
      if (url == null || url.isEmpty) return _fail();
      setState(() {});
    }
    _failed = false;
    final provider = _provider = ResizeImage.resizeIfNeeded(
        photoDecodeWidth(context), null, NetworkImage(url));
    if (_size == null) {
      _stream = provider.resolve(createLocalImageConfiguration(context))
        ..addListener(_listener);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = _provider;
    final size = _size;
    final empty = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (_failed) {
      return size == null
          ? widget.fallback
          : PhotoFrame(
              size: size,
              child: ColoredBox(
                  color: empty, child: Center(child: widget.fallback)));
    }
    final still = MediaQuery.disableAnimationsOf(context);
    return PhotoFrame(
      size: size,
      child: provider == null
          ? ColoredBox(color: empty)
          : Image(
              image: provider,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => ColoredBox(
                  color: empty, child: Center(child: widget.fallback)),
              frameBuilder: (_, child, frame, ready) => ready || still
                  ? child
                  : ColoredBox(
                      color: frame == null ? empty : Colors.transparent,
                      child: AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: const Duration(milliseconds: 200),
                          child: child)),
            ),
    );
  }
}

/// The picked photo, at full size right away, with its upload state on top.
class PhotoUploadPreview extends StatelessWidget {
  const PhotoUploadPreview({required this.upload, this.onTap, super.key});

  final PhotoUpload upload;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: upload,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final failed = upload.failed;
          return Semantics(
            button: failed,
            liveRegion: true,
            label: failed ? 'Image not uploaded' : 'Uploading image',
            child: GestureDetector(
              onTap: failed ? onTap : null,
              child: ExcludeSemantics(
                child: PhotoFrame(
                  size: upload.size,
                  child: Stack(fit: StackFit.expand, children: [
                    Opacity(
                        opacity: failed ? .5 : 1,
                        child: LocalPhoto(bytes: upload.bytes)),
                    if (failed)
                      Align(
                        alignment: AlignmentDirectional.bottomStart,
                        child: Container(
                          margin: const EdgeInsets.all(8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius:
                                  BorderRadius.circular(AppRadii.pill)),
                          child: Text('Not uploaded',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onErrorContainer)),
                        ),
                      )
                    else
                      const Align(
                          alignment: Alignment.bottomCenter,
                          child: LinearProgressIndicator(minHeight: 4)),
                  ]),
                ),
              ),
            ),
          );
        },
      );
}

/// Shows one photo on the whole screen. Pinch to zoom.
Future<void> showPhoto(BuildContext context,
        {required String reference, Uint8List? bytes}) =>
    showDialog<void>(
      context: context,
      barrierLabel: 'Close image',
      useSafeArea: false,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          InteractiveViewer(
              maxScale: 5,
              child: bytes != null
                  ? Image.memory(bytes,
                      fit: BoxFit.contain, semanticLabel: 'Note image')
                  : FutureBuilder<String?>(
                      future: MediaUrlResolver.resolve(reference),
                      builder: (context, url) =>
                          url.connectionState != ConnectionState.done
                              ? const SizedBox.expand()
                              : url.data == null
                                  ? const _Unavailable()
                                  : Image.network(url.data!,
                                      fit: BoxFit.contain,
                                      semanticLabel: 'Note image',
                                      errorBuilder: (_, __, ___) =>
                                          const _Unavailable()))),
          SafeArea(
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton(
                    tooltip: 'Close image',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        backgroundColor: Colors.black54),
                    icon: const ReferenceIcon('x',
                        size: 20, color: Colors.white)),
              ),
            ),
          ),
        ]),
      ),
    );

class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) => const Center(
      child: Text('Image unavailable', style: TextStyle(color: Colors.white)));
}
