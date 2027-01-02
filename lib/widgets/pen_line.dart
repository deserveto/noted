import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../utils/app_tokens.dart';

/// The one-line "n" from docs/assets/logo/noted-mark.svg, placed so its ink
/// starts at [left], [top] and is [width] wide. Keep drawing on the returned
/// path to let the letter's tail run on.
Path notedMarkPath(
    {required double left, required double top, required double width}) {
  final k = width / 82.5;
  double x(double v) => left + (v - 6.75) * k;
  double y(double v) => top + (v - 24.71) * k;
  final path = Path()..moveTo(x(12), y(42));
  return path
    ..cubicTo(x(20), y(28), x(32), y(25), x(31), y(40))
    ..lineTo(x(26), y(73))
    ..cubicTo(x(31), y(48), x(42), y(29), x(54), y(30))
    ..cubicTo(x(66), y(31), x(59), y(50), x(57), y(60))
    ..cubicTo(x(55), y(73), x(66), y(75), x(84), y(56));
}

/// Draws the first [t] (0 to 1) of [path] as one round pen stroke.
void drawPen(Canvas canvas, Path path, double t, Color color, double width) {
  if (t <= 0) return;
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  if (t >= 1) {
    canvas.drawPath(path, paint);
    return;
  }
  final metrics = path.computeMetrics().toList();
  var left = metrics.fold<double>(0, (sum, PathMetric m) => sum + m.length) * t;
  for (final metric in metrics) {
    if (left <= 0) break;
    canvas.drawPath(metric.extractPath(0, left.clamp(0, metric.length)), paint);
    left -= metric.length;
  }
}

/// A hand-drawn progress line. The app uses it wherever something is being
/// completed: a form, a code, a list of tasks.
class PenLine extends StatelessWidget {
  const PenLine({super.key, required this.value, this.semanticsLabel});

  final double value;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: semanticsLabel,
      value: semanticsLabel == null ? null : '${(value * 100).round()}%',
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: value.clamp(0, 1)),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppMotion.standard * 1.5,
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => CustomPaint(
            size: const Size(double.infinity, 12),
            painter: _PenLinePainter(
                t, scheme.primary, scheme.onSurface.withValues(alpha: .15)),
          ),
        ),
      ),
    );
  }
}

class _PenLinePainter extends CustomPainter {
  const _PenLinePainter(this.value, this.ink, this.track);
  final double value;
  final Color ink, track;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double v) => 2 + (size.width - 4) * v / 320;
    final path = Path()
      ..moveTo(x(0), 7)
      ..cubicTo(x(37), 3, x(67), 9, x(108), 6)
      ..cubicTo(x(149), 3, x(190), 4, x(231), 7)
      ..cubicTo(x(272), 10, x(300), 5, x(320), 6);
    drawPen(canvas, path, 1, track, 3.2);
    drawPen(canvas, path, value, ink, 3.6);
  }

  @override
  bool shouldRepaint(_PenLinePainter old) =>
      old.value != value || old.ink != ink || old.track != track;
}

/// Text that a pen stroke crosses out once it is done, line by line.
class StruckText extends StatelessWidget {
  const StruckText(this.text, {super.key, required this.struck, this.style});

  final String text;
  final bool struck;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style.merge(style);
    final end = struck ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
        // Starts where it ends: only a change is drawn, not the first look.
        tween: Tween(begin: end, end: end),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.standard * 1.5,
        curve: Curves.easeInOutCubic,
        builder: (context, t, _) {
          final drawn = base.copyWith(
              color: Color.lerp(
                  base.color ?? scheme.onSurface, scheme.onSurfaceVariant, t));
          return CustomPaint(
              foregroundPainter: _StrikePainter(
                  t,
                  text,
                  drawn,
                  MediaQuery.textScalerOf(context),
                  Directionality.of(context),
                  scheme.primary),
              child: Text(text, style: drawn));
        });
  }
}

class _StrikePainter extends CustomPainter {
  const _StrikePainter(
      this.t, this.text, this.style, this.scaler, this.direction, this.ink);
  final double t;
  final String text;
  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: scaler,
        textDirection: direction)
      ..layout(maxWidth: size.width);
    final path = Path();
    for (final line in painter.computeLineMetrics()) {
      if (line.width == 0) continue;
      final y = line.baseline - line.ascent * .3;
      final third = line.width / 3;
      // A hand is never quite straight.
      path
        ..moveTo(line.left - 2, y + 1)
        ..cubicTo(line.left + third, y - 1.5, line.left + third * 2, y + 1.5,
            line.left + line.width + 3, y - .5);
    }
    painter.dispose();
    drawPen(canvas, path, t, ink, 2);
  }

  @override
  bool shouldRepaint(_StrikePainter old) =>
      old.t != t ||
      old.text != text ||
      old.style != style ||
      old.scaler != scaler ||
      old.ink != ink;
}
