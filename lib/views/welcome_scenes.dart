part of 'welcome_page.dart';

const _popCurve = Cubic(.34, 1.56, .64, 1);

double _progress(int t, int start, int duration,
        [Curve curve = Curves.linear]) =>
    curve.transform(((t - start) / duration).clamp(0.0, 1.0));

bool _show(int t, int atMs) => t >= atMs;

String _typed(String text, int t, int startMs, num charsPerSecond) {
  final count = ((t - startMs) * charsPerSecond / 1000).floor();
  return text.substring(0, count.clamp(0, text.length));
}

bool _blink(int t) => t % 1000 < 540;

class _TourScene extends StatefulWidget {
  const _TourScene({super.key, required this.page, required this.reduced});

  final _TourPage page;
  final bool reduced;

  @override
  State<_TourScene> createState() => _TourSceneState();
}

class _TourSceneState extends State<_TourScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.page.loopMs),
    );
    if (!widget.reduced) _clock.repeat();
  }

  @override
  void didUpdateWidget(covariant _TourScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduced == oldWidget.reduced) return;
    if (widget.reduced) {
      _clock.stop();
    } else {
      _clock.value = 0;
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: MediaQuery.withNoTextScaling(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 290),
            child: widget.reduced
                ? _frame(widget.page.stillMs)
                : AnimatedBuilder(
                    animation: _clock,
                    builder: (context, child) {
                      final end = widget.page.loopMs - 520;
                      final t = (_clock.value * widget.page.loopMs).floor();
                      final entering = _progress(t, 80, 700, _tourCurve);
                      final leaving = _progress(t, end - 700, 700, _tourCurve);
                      final opacity = math.min(
                        _progress(t, 80, 500),
                        1 - _progress(t, end - 500, 500),
                      );
                      return Opacity(
                        opacity: opacity,
                        child: Transform.translate(
                          offset: Offset(
                              0,
                              (16 * (1 - entering) - 10 * leaving)
                                  .roundToDouble()),
                          child: _frame(t),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  Widget _frame(int t) => switch (widget.page) {
        _TourPage.capture => _CaptureScene(t: t, reduced: widget.reduced),
        _TourPage.find => _FindScene(t: t, reduced: widget.reduced),
        _TourPage.together => _TogetherScene(t: t, reduced: widget.reduced),
      };
}

class _ExampleCard extends StatelessWidget {
  const _ExampleCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
                alpha: theme.brightness == Brightness.dark ? .14 : .12),
            blurRadius: 48,
            offset: const Offset(0, 24),
            spreadRadius: -24,
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: child,
    );
  }
}

TextStyle _sceneMeta(ThemeData theme) => theme.textTheme.bodySmall!.copyWith(
      fontSize: 11,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: theme.colorScheme.onSurfaceVariant,
    );

TextStyle _sceneTitle(ThemeData theme) => theme.textTheme.titleMedium!.copyWith(
      fontSize: 17,
      height: 1.2,
      letterSpacing: -.25,
    );

TextStyle _sceneText(ThemeData theme) => theme.textTheme.bodyMedium!.copyWith(
      fontSize: 13,
      height: 1.25,
    );

class _PopIn extends StatelessWidget {
  const _PopIn({required this.t, required this.start, required this.child});

  final int t;
  final int start;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final position = _progress(t, start, 480, _popCurve);
    return Opacity(
      opacity: _progress(t, start, 260),
      child: Transform.translate(
        offset: Offset(0, (6 * (1 - position)).roundToDouble()),
        child: child,
      ),
    );
  }
}

class _RevealRow extends StatelessWidget {
  const _RevealRow({
    required this.t,
    required this.start,
    required this.reduced,
    required this.child,
  });

  final int t;
  final int start;
  final bool reduced;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 460),
      alignment: Alignment.topLeft,
      curve: _tourCurve,
      clipBehavior: Clip.none,
      child: _show(t, start)
          ? _PopIn(t: t, start: start, child: child)
          : const SizedBox(width: double.infinity),
    );
  }
}

class _PulseDot extends StatelessWidget {
  const _PulseDot(this.color, {required this.t, required this.reduced});

  final Color color;
  final int t;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final opacity = reduced ? 1.0 : .7 + .3 * math.cos(t * math.pi / 600);
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: opacity),
      ),
      child: const SizedBox.square(dimension: 6),
    );
  }
}

WidgetSpan _caret(int t, Color color, {double height = 14}) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Opacity(
        opacity: _blink(t) ? 1 : 0,
        child:
            SizedBox(width: 2, height: height, child: ColoredBox(color: color)),
      ),
    );

class _TypedLine extends StatelessWidget {
  const _TypedLine({
    required this.text,
    required this.t,
    required this.start,
    required this.speed,
    required this.style,
    this.placeholder = '',
  });

  final String text;
  final int t;
  final int start;
  final num speed;
  final TextStyle style;
  final String placeholder;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final current = _typed(text, t, start, speed);
    final waiting = !_show(t, start);
    return Text.rich(
      TextSpan(
        text: waiting ? placeholder : current,
        children: [
          if (!waiting && current != text)
            _caret(t - start, colors.primary, height: style.fontSize ?? 13),
        ],
      ),
      style: waiting
          ? style.copyWith(
              color: colors.onSurfaceVariant.withValues(alpha: .72))
          : style,
    );
  }
}

class _Sweep extends StatelessWidget {
  const _Sweep(this.text,
      {required this.progress, required this.color, required this.style});

  final String text;
  final double progress;
  final Color color;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          top: 1,
          bottom: 1,
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress,
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: color, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
        Text(text, style: style),
      ],
    );
  }
}
