import '../utils/app_tokens.dart';
import '../utils/app_colors.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../services/media_url_resolver.dart';
import 'noted_ui.dart' show notedConfirm;
import 'reference_icon.dart';

class NoteAttachment extends StatefulWidget {
  const NoteAttachment({
    required this.attachment,
    this.onRemove,
    this.onMove,
    super.key,
  });
  final Map<String, dynamic> attachment;
  final VoidCallback? onRemove;
  final VoidCallback? onMove;
  @override
  State<NoteAttachment> createState() => _NoteAttachmentState();
}

class _NoteAttachmentState extends State<NoteAttachment> {
  final _player = AudioPlayer();
  bool _playing = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = false);
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Widget _buildNetworkImage(String resolvedUrl, String semanticLabel) =>
      Image.network(
        resolvedUrl,
        width: double.infinity,
        fit: BoxFit.contain,
        semanticLabel: semanticLabel,
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Padding(
                padding: EdgeInsets.all(AppSpacing.gutter),
                child: LinearProgressIndicator()),
        errorBuilder: (context, error, stack) => const Padding(
            padding: EdgeInsets.all(AppSpacing.sheetGutter),
            child: Text(
                'Image unavailable. Check your connection and reopen the note.')),
      );

  Widget _buildImageAttachment(
      String rawUrl, String? rawPath, String semanticLabel) {
    final immediate = MediaUrlResolver.peekResolved(
      rawUrl,
      fallbackPath: rawPath,
    );
    if (immediate != null) {
      return _buildNetworkImage(immediate, semanticLabel);
    }
    return FutureBuilder<String?>(
      future: MediaUrlResolver.resolve(rawUrl, fallbackPath: rawPath),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(AppSpacing.gutter),
            child: LinearProgressIndicator(),
          );
        }
        final resolved = snapshot.data;
        if (resolved == null || resolved.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(AppSpacing.sheetGutter),
            child: Text(
                'Image unavailable. Check your connection and reopen the note.'),
          );
        }
        return _buildNetworkImage(resolved, semanticLabel);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    final audio = a['type'] == 'audio';
    final duration = a['duration'];
    final seconds = duration is num ? duration.toInt() : 0;
    final rawUrl = (a['url'] as String?) ?? '';
    final rawPath = a['path'] as String?;
    final isDoodle = a['type'] == 'doodle';
    final imageSemanticLabel = isDoodle ? 'Drawing' : 'Note image';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (audio)
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: AppRadii.controlAll),
            child: Row(children: [
              IconButton(
                  tooltip: _playing ? 'Pause voice memo' : 'Play voice memo',
                  onPressed: () async {
                    try {
                      if (_playing) {
                        await _player.pause();
                      } else {
                        final resolved = await MediaUrlResolver.resolve(
                          rawUrl,
                          fallbackPath: rawPath,
                        );
                        if (resolved == null || resolved.isEmpty) {
                          throw StateError('Audio unavailable');
                        }
                        await _player.play(UrlSource(resolved));
                      }
                      if (mounted) {
                        setState(() {
                          _playing = !_playing;
                          _error = null;
                        });
                      }
                    } catch (e) {
                      if (mounted) {
                        setState(() =>
                            _error = 'Unable to play audio. Tap to retry.');
                      }
                    }
                  },
                  icon: ReferenceIcon(_playing ? 'pause' : 'play')),
              const ReferenceIcon('mic', size: 18),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                      'Voice memo · ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}')),
              if (widget.onRemove != null)
                IconButton(
                    tooltip: 'Remove attachment',
                    onPressed: widget.onRemove,
                    icon: const ReferenceIcon('x', size: 16)),
            ]),
          )
        else
          Stack(clipBehavior: Clip.none, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: _buildImageAttachment(rawUrl, rawPath, imageSemanticLabel),
            ),
            if (widget.onMove != null || widget.onRemove != null)
              Positioned(
                  right: 4,
                  top: 4,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (widget.onMove != null)
                      IconButton.filledTonal(
                          tooltip: a['type'] == 'doodle'
                              ? 'Place drawing in the text'
                              : 'Place image in the text',
                          onPressed: widget.onMove,
                          style: IconButton.styleFrom(
                              minimumSize: const Size(44, 44)),
                          icon: const ReferenceIcon('target', size: 16)),
                    if (widget.onRemove != null) ...[
                      const SizedBox(width: 4),
                      IconButton.filledTonal(
                          tooltip: 'Remove attachment',
                          onPressed: widget.onRemove,
                          style: IconButton.styleFrom(
                              minimumSize: const Size(44, 44)),
                          icon: const ReferenceIcon('x', size: 16)),
                    ],
                  ])),
          ]),
        if (_error != null)
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]),
    );
  }
}

class RecordedAudio {
  const RecordedAudio(this.bytes, this.seconds);
  final Uint8List bytes;
  final int seconds;
}

class AudioRecordingSheet extends StatefulWidget {
  const AudioRecordingSheet({super.key});
  @override
  State<AudioRecordingSheet> createState() => _AudioRecordingSheetState();
}

class _AudioRecordingSheetState extends State<AudioRecordingSheet> {
  final _recorder = AudioRecorder();
  final _watch = Stopwatch();
  Timer? _timer;
  bool _recording = false;
  bool _stopping = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          setState(() => _error =
              'Allow microphone access in device settings to record a voice memo.');
        }
        return;
      }
      final directory = await getTemporaryDirectory();
      await _recorder.start(
          const RecordConfig(
              encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100),
          path:
              '${directory.path}/noted_${DateTime.now().microsecondsSinceEpoch}.m4a');
      _watch.start();
      if (!mounted) {
        await _recorder.cancel();
        return;
      }
      setState(() => _recording = true);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_watch.elapsed.inSeconds >= 300) {
          _timer?.cancel();
          _stop();
          return;
        }
        setState(() {});
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Couldn’t record the voice memo. Try again.');
      }
    }
  }

  Future<void> _stop() async {
    setState(() => _stopping = true);
    try {
      final path = await _recorder.stop();
      _watch.stop();
      if (path == null) {
        throw StateError('Recording could not be saved. Please try again.');
      }
      final bytes = await XFile(path).readAsBytes();
      if (mounted) {
        Navigator.pop(context, RecordedAudio(bytes, _watch.elapsed.inSeconds));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Couldn’t record the voice memo. Try again.';
          _stopping = false;
        });
      }
    }
  }

  bool get _hasRecording => _recording && _watch.elapsed.inSeconds >= 3;

  /// Every way out of the sheet comes through here, so a recording is never
  /// lost to a stray swipe or the back button.
  Future<void> _close() async {
    if (_stopping) return;
    if (_hasRecording) {
      final discard = await notedConfirm(context,
          title: 'Discard this recording?',
          message: 'It can’t be recovered.',
          confirmLabel: 'Discard',
          cancelLabel: 'Keep recording',
          destructive: true);
      if (!discard || !mounted || _stopping) return;
    }
    await _recorder.cancel();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sec = _watch.elapsed.inSeconds;
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: SafeArea(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sheetGutter, 26, AppSpacing.sheetGutter, 24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_recording ? 'Recording' : 'Record audio',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text('Up to 5 minutes',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Text('${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}',
                      style: Theme.of(context).textTheme.displayLarge?.copyWith(
                          fontWeight: FontWeight.w400,
                          fontFeatures: const [
                            ui.FontFeature.tabularFigures()
                          ])),
                  if (_error != null)
                    Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error))),
                  const SizedBox(height: 20),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton(
                            onPressed: _stopping ? null : _close,
                            child: const Text('Discard'))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: FilledButton(
                            onPressed: _recording && !_stopping ? _stop : null,
                            child: Text(_stopping ? 'Adding…' : 'Stop & add'))),
                  ]),
                ]))));
  }
}

class DoodleSheet extends StatefulWidget {
  const DoodleSheet({super.key});
  @override
  State<DoodleSheet> createState() => _DoodleSheetState();
}

class _Stroke {
  _Stroke(this.color, this.points);
  final Color color;
  final List<Offset> points;
}

class _DoodleSheetState extends State<DoodleSheet> {
  final _key = GlobalKey();
  final _strokes = <_Stroke>[];
  Color _ink = const Color(0xff2f2f2f);
  bool _busy = false;
  Future<void> _close() async {
    if (_strokes.isNotEmpty) {
      final discard = await notedConfirm(context,
          title: 'Discard this drawing?',
          message: 'It can’t be recovered.',
          confirmLabel: 'Discard',
          cancelLabel: 'Keep drawing',
          destructive: true);
      if (!discard || !mounted) return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: _strokes.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: SafeArea(
          child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.sheetGutter, 14, AppSpacing.sheetGutter, 20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(
                      child: Text('Doodle',
                          style: Theme.of(context).textTheme.titleMedium)),
                  IconButton(
                      tooltip: 'Close doodle',
                      onPressed: _close,
                      icon: const ReferenceIcon('x'))
                ]),
                DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? AppColors.darkControlOutline
                            : AppColors.controlOutline,
                        width: 1.5,
                      ),
                    ),
                    child: RepaintBoundary(
                        key: _key,
                        child: GestureDetector(
                          onPanStart: (e) => setState(() =>
                              _strokes.add(_Stroke(_ink, [e.localPosition]))),
                          onPanUpdate: (e) => setState(
                              () => _strokes.last.points.add(e.localPosition)),
                          child: AspectRatio(
                              aspectRatio: 700 / 480,
                              child: CustomPaint(
                                  painter: _DoodlePainter(_strokes),
                                  child: const SizedBox.expand())),
                        ))),
                const SizedBox(height: 12),
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                  for (final (c, label) in const [
                    (Color(0xff2f2f2f), 'Charcoal ink'),
                    (Color(0xff4f7e6c), 'Sage ink'),
                    (Color(0xffb83b3b), 'Coral ink'),
                    (Color(0xff375da9), 'Blue ink'),
                  ])
                    Semantics(
                        selected: _ink == c,
                        child: IconButton(
                            tooltip: label,
                            onPressed: () => setState(() => _ink = c),
                            icon: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                    color: c,
                                    shape: BoxShape.circle,
                                    border: _ink == c
                                        ? Border.all(
                                            color: Colors.white, width: 3)
                                        : null)))),
                  IconButton(
                      tooltip: 'Undo last stroke',
                      onPressed: _strokes.isEmpty
                          ? null
                          : () => setState(_strokes.removeLast),
                      icon: const ReferenceIcon('undo', size: 18)),
                  TextButton(
                      onPressed: _strokes.isEmpty
                          ? null
                          : () => setState(_strokes.clear),
                      child: const Text('Clear')),
                  FilledButton(
                      onPressed: _strokes.isEmpty || _busy
                          ? null
                          : () async {
                              setState(() => _busy = true);
                              final image = await (_key.currentContext!
                                          .findRenderObject()!
                                      as RenderRepaintBoundary)
                                  .toImage(pixelRatio: 2);
                              final data = await image.toByteData(
                                  format: ui.ImageByteFormat.png);
                              image.dispose();
                              if (context.mounted) {
                                Navigator.pop(
                                    context, data!.buffer.asUint8List());
                              }
                            },
                      child: Text(_busy ? 'Adding…' : 'Add')),
                ]),
              ]))));
}

class _DoodlePainter extends CustomPainter {
  _DoodlePainter(this.strokes);
  final List<_Stroke> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)),
        Paint()..color = const Color(0xFFFDFCF8));
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final stroke in strokes) {
      final p = Paint()
        ..color = stroke.color
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      if (stroke.points.length == 1) {
        canvas.drawCircle(stroke.points.first, 1.25, p);
      }
      for (var i = 1; i < stroke.points.length; i++) {
        canvas.drawLine(stroke.points[i - 1], stroke.points[i], p);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DoodlePainter oldDelegate) => true;
}
