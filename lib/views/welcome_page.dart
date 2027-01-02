import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../utils/app_colors.dart';
import '../utils/app_routes.dart';
import '../utils/app_tokens.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/custom_button.dart';
import '../widgets/noted_ui.dart';
import '../widgets/pen_line.dart';
import '../widgets/reference_icon.dart';

/// The first screen: notes fall into place, then one pen line runs through
/// them and writes the logo. It plays once and both actions work from the
/// first frame.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage>
    with SingleTickerProviderStateMixin {
  late final _intro = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context) ||
        context.watch<SettingsViewModel>().settings.reduceMotion;
    if (still) {
      _intro.value = 1;
    } else if (_intro.value == 0) {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 330),
                      child: Semantics(
                        label: 'Noted',
                        image: true,
                        child: ExcludeSemantics(
                            child: _FillsSpace(child: _Desk(intro: _intro))),
                      ),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                              AppSpacing.gutter, 18, AppSpacing.gutter, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  'Write it down.\nWork on it together.',
                                  style: theme.textTheme.headlineLarge,
                                ),
                              ),
                              const SizedBox(height: 26),
                              CustomButton(
                                label: 'Create account',
                                onPressed: () => Navigator.pushNamed(
                                    context, AppRoutes.signUp),
                              ),
                              const SizedBox(height: 10),
                              CustomButton(
                                label: 'Sign in',
                                isSecondary: true,
                                onPressed: () => Navigator.pushNamed(
                                    context, AppRoutes.signIn),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes whatever height is left. [IntrinsicHeight] cannot measure a
/// [LayoutBuilder], so this reports that it needs none.
class _FillsSpace extends SingleChildRenderObjectWidget {
  const _FillsSpace({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFillsSpace();
}

class _RenderFillsSpace extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
}

/// Example notes on a desk. Decorative: the page describes it as the logo.
class _Desk extends StatelessWidget {
  const _Desk({required this.intro});
  final Animation<double> intro;

  /// The scene is drawn for a phone this wide and scaled to fit.
  static const _unit = 390.0;

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(
        child: LayoutBuilder(builder: (context, box) {
          final scale = math.min(math.min(box.maxWidth / _unit, 1.5),
              box.maxHeight / (_unit * 1.34));
          final w = box.maxWidth / scale, h = box.maxHeight / scale;
          final x0 = (w - _unit) / 2;
          Widget card(int order, String color, double left, double top,
              double width, double turn, Widget child) {
            final drop = CurvedAnimation(
                parent: intro,
                curve: Interval(order * .09, order * .09 + .34,
                    curve: Curves.easeOutCubic));
            return Positioned(
              left: x0 + left * _unit,
              top: top * h,
              width: width * _unit,
              child: AnimatedBuilder(
                animation: drop,
                builder: (context, child) => Opacity(
                  opacity: drop.value,
                  child: Transform.translate(
                    offset: Offset(0, (1 - drop.value) * -46),
                    child: Transform.rotate(
                        angle: turn * (2 - drop.value), child: child),
                  ),
                ),
                child: _Paper(color: color, child: child),
              ),
            );
          }

          return ClipRect(
            child: FittedBox(
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(clipBehavior: Clip.none, children: [
                  card(0, 'blue', .50, .065, .62, .08, const _Voice()),
                  card(1, 'yellow', .05, .195, .54, -.055, const _Checklist()),
                  card(2, 'mint', .43, .46, .52, .045, const _Sketch()),
                  card(3, 'pink', -.12, .535, .46, -.09, const _Idea()),
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: intro,
                      builder: (context, _) => CustomPaint(
                        painter: _LinePainter(
                          const Interval(.2, 1, curve: Curves.easeInOutSine)
                              .transform(intro.value),
                          Theme.of(context).colorScheme.onSurface,
                          x0,
                          math.max(AppSpacing.gutter,
                                  (box.maxWidth - 480) / 2 + 24) /
                              scale,
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          );
        }),
      );
}

/// Writes the "n", then carries its tail up through the notes and off the
/// right edge, all in one stroke.
class _LinePainter extends CustomPainter {
  const _LinePainter(this.t, this.ink, this.x0, this.markLeft);
  final double t, x0, markLeft;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 78.0, k = width / 82.5;
    final top = size.height - width * 53.54 / 82.5 - 4;
    final path = notedMarkPath(left: markLeft, top: top, width: width);
    final tail = Offset(markLeft + 77.25 * k, top + 31.29 * k);
    double x(double v) => x0 + v * _Desk._unit;
    double y(double v) => v * size.height;
    path
      ..cubicTo(tail.dx + 46, tail.dy - 49, x(.42), y(.80), x(.385), y(.665))
      ..cubicTo(x(.35), y(.53), x(.40), y(.435), x(.56), y(.43))
      ..cubicTo(x(.74), y(.425), x(.84), y(.47), size.width + 14, y(.36));
    drawPen(canvas, path, t, ink, 10.5 * k);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.t != t || old.ink != ink || old.x0 != x0 || old.markLeft != markLeft;
}

class _Paper extends StatelessWidget {
  const _Paper({required this.color, required this.child});
  final String color;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.noteColor(Theme.of(context).brightness, color),
          borderRadius: AppRadii.surfaceAll,
        ),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );
}

class _Checklist extends StatelessWidget {
  const _Checklist();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Launch plan',
          style: theme.textTheme.titleLarge?.copyWith(letterSpacing: -.5)),
      const SizedBox(height: 10),
      for (final (label, done) in const [
        ('Agree on scope', true),
        ('Write the release note', true),
        ('Pick a date', false),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            Container(
              width: 17,
              height: 17,
              decoration: BoxDecoration(
                color: done ? theme.colorScheme.primary : null,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                    width: 1.6,
                    color: done
                        ? theme.colorScheme.primary
                        : ink.withValues(alpha: .55)),
              ),
              child: done
                  ? ReferenceIcon('check',
                      size: 12, color: theme.colorScheme.onPrimary)
                  : null,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.3,
                      color: ink.withValues(alpha: done ? .62 : 1),
                      decoration: done ? TextDecoration.lineThrough : null)),
            ),
          ]),
        ),
    ]);
  }
}

class _Voice extends StatelessWidget {
  const _Voice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Client call', style: theme.textTheme.titleMedium),
      const SizedBox(height: 12),
      Row(children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              shape: BoxShape.circle, color: theme.colorScheme.onSurface),
          child:
              ReferenceIcon('play', size: 15, color: theme.colorScheme.surface),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 34,
            child:
                CustomPaint(painter: _WavePainter(theme.colorScheme.onSurface)),
          ),
        ),
      ]),
    ]);
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink.withValues(alpha: .72)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i * 6.0 < size.width; i++) {
      final half = 3 + (math.sin(i * 1.7) * 9 + math.sin(i * .6) * 5).abs();
      final x = i * 6.0 + 1.5;
      canvas.drawLine(Offset(x, size.height / 2 - half),
          Offset(x, size.height / 2 + half), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.ink != ink;
}

/// A whiteboard photo with two people writing in the same note.
class _Sketch extends StatelessWidget {
  const _Sketch();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.iconButton),
        child: AspectRatio(
          aspectRatio: 1.9,
          child: CustomPaint(
              painter: _BoardPainter(theme.colorScheme.onSurface,
                  theme.colorScheme.primary, theme.colorScheme.surface)),
        ),
      ),
      const SizedBox(height: 11),
      Row(children: [
        Expanded(child: Text('Workshop', style: theme.textTheme.titleMedium)),
        const NotedAvatar(name: 'J', uid: 'example-b', size: 26),
        Transform.translate(
            offset: const Offset(-6, 0),
            child: const NotedAvatar(name: 'P', uid: 'example-c', size: 26)),
      ]),
    ]);
  }
}

class _BoardPainter extends CustomPainter {
  const _BoardPainter(this.ink, this.sage, this.board);
  final Color ink, sage, board;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = board);
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final w = size.width, h = size.height;
    for (var i = 0; i < 3; i++) {
      final box = Rect.fromLTWH(w * (.08 + i * .31), h * .22, w * .2, h * .38);
      canvas.drawRRect(
          RRect.fromRectAndRadius(box, const Radius.circular(5)), pen);
      for (var l = 0; l < 2; l++) {
        canvas.drawLine(
            Offset(box.left + 6, box.top + box.height * (.36 + l * .3)),
            Offset(box.right - (l == 0 ? 6 : 14),
                box.top + box.height * (.36 + l * .3)),
            pen);
      }
      if (i < 2) {
        final arrow = Paint()
          ..color = sage
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round;
        final y = box.center.dy, x = box.right + w * .025, e = x + w * .06;
        canvas.drawLine(Offset(x, y), Offset(e, y), arrow);
        canvas.drawLine(Offset(e - 4, y - 4), Offset(e, y), arrow);
        canvas.drawLine(Offset(e - 4, y + 4), Offset(e, y), arrow);
      }
    }
    canvas.drawLine(Offset(w * .08, h * .79), Offset(w * .62, h * .78), pen);
  }

  @override
  bool shouldRepaint(_BoardPainter old) =>
      old.ink != ink || old.sage != sage || old.board != board;
}

class _Idea extends StatelessWidget {
  const _Idea();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // The card hangs off the edge, so its words start further in.
      padding: const EdgeInsets.only(left: 30),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('3 am idea', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text('Charge per team, not per person.',
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.35)),
      ]),
    );
  }
}
