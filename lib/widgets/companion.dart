import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'pen_line.dart';

enum CompanionMood { resting, reading, pleased, sorry }

/// Noted AI's companion: the logo's one-line "n" with two eyes.
///
/// It draws itself once, blinks now and then, reads along while an answer is
/// being written and is pleased when it arrives. It says nothing that the text
/// beside it does not, so screen readers skip it. With reduced motion it holds
/// still.
class Companion extends StatefulWidget {
  const Companion(
      {super.key, this.mood = CompanionMood.resting, this.size = 96});

  final CompanionMood mood;

  /// Its width. The height follows.
  final double size;

  @override
  State<Companion> createState() => _CompanionState();
}

class _CompanionState extends State<Companion> with TickerProviderStateMixin {
  late final _draw = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));
  late final _blink = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 180));
  late final _read = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));
  Timer? _next;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _draw.value = 1;
      _next?.cancel();
    } else {
      if (_draw.value == 0) _draw.forward();
      _wait();
    }
    _follow();
  }

  @override
  void didUpdateWidget(Companion old) {
    super.didUpdateWidget(old);
    if (old.mood != widget.mood) _follow();
  }

  void _follow() {
    if (widget.mood == CompanionMood.reading && !_still) {
      if (!_read.isAnimating) _read.repeat(reverse: true);
    } else {
      _read
        ..stop()
        ..value = .5;
    }
  }

  /// A timer between blinks, so nothing ticks while it rests.
  void _wait() {
    _next?.cancel();
    _next =
        Timer(Duration(milliseconds: 3200 + Random().nextInt(2600)), () async {
      if (!mounted) return;
      if (TickerMode.valuesOf(context).enabled) {
        await _blink.forward(from: 0);
      }
      if (mounted && !_still) _wait();
    });
  }

  @override
  void dispose() {
    _next?.cancel();
    _draw.dispose();
    _blink.dispose();
    _read.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
      child: RepaintBoundary(
          child: CustomPaint(
              size: Size(widget.size, widget.size * .8),
              painter: _CompanionPainter(
                  mood: widget.mood,
                  ink: Theme.of(context).colorScheme.onSurface,
                  draw: _draw,
                  blink: _blink,
                  read: _read))));
}

class _CompanionPainter extends CustomPainter {
  _CompanionPainter({
    required this.mood,
    required this.ink,
    required this.draw,
    required this.blink,
    required this.read,
  }) : super(repaint: Listenable.merge([draw, blink, read]));

  final CompanionMood mood;
  final Color ink;
  final Animation<double> draw, blink, read;

  // Drawn on a field of 100 by 80.
  static final _body = Path()
    ..moveTo(15, 73)
    ..cubicTo(17, 62, 16, 52, 17, 41)
    ..cubicTo(19, 17, 32, 7, 45, 7)
    ..cubicTo(60, 7, 71, 18, 71, 40)
    ..cubicTo(71, 50, 69, 56, 69, 63)
    ..cubicTo(69, 75, 82, 75, 94, 58);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    // The line starts at the left edge, in line with the text below it.
    canvas.translate(-10, 0);
    drawPen(canvas, _body, Curves.easeInOutCubic.transform(draw.value), ink, 8);
    // The eyes open once the line has passed them.
    final open = ((draw.value - .75) / .25).clamp(0.0, 1.0);
    if (open == 0) return;
    final look = switch (mood) {
      // Along the line it is reading, a little down.
      CompanionMood.reading =>
        Offset((Curves.easeInOut.transform(read.value) - .5) * 11, 4),
      CompanionMood.sorry => const Offset(0, 3),
      _ => Offset.zero,
    };
    // Shut in the middle of a blink.
    final lid = 1 - sin(blink.value * pi);
    final fill = Paint()..color = ink;
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final x in const [35.0, 53.0]) {
      final eye = Offset(x, 35) + look;
      switch (mood) {
        case CompanionMood.pleased:
          canvas.drawArc(Rect.fromCircle(center: eye, radius: 4.6), pi * 1.1,
              pi * .8 * open, false, line);
        case CompanionMood.sorry:
          final inward = x < 44 ? 1.0 : -1.0;
          canvas.drawLine(eye + Offset(-4 * inward, 1.5),
              eye + Offset(4 * inward, -1.5), line);
        case CompanionMood.resting:
        case CompanionMood.reading:
          canvas.drawOval(
              Rect.fromCenter(
                  center: eye, width: 8, height: max(2.4, 11 * open * lid)),
              fill);
      }
    }
  }

  @override
  bool shouldRepaint(_CompanionPainter old) =>
      old.mood != mood || old.ink != ink;
}
