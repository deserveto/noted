part of 'welcome_page.dart';

class _TogetherScene extends StatelessWidget {
  const _TogetherScene({required this.t, required this.reduced});

  final int t;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peach = AppColors.noteColor(theme.brightness, 'peach');
    final blue = AppColors.noteColor(theme.brightness, 'blue');
    final moveEditor = _show(t, 6300);
    final style = _sceneText(theme);
    final meta = _sceneMeta(theme);

    return _ExampleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Example · Presentation', style: meta),
          const SizedBox(height: 8),
          Row(
            children: [
              _PulseDot(colors.primary, t: t, reduced: reduced),
              const SizedBox(width: 6),
              Text('3 editing', style: meta.copyWith(color: colors.primary)),
              const Spacer(),
              for (final (letter, color, start) in [
                ('E', peach, 400),
                ('V', blue, 660),
                ('Y', AppColors.noteColor(theme.brightness, 'mint'), 920),
              ])
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: _PopIn(
                    t: t,
                    start: start,
                    child: Container(
                      alignment: Alignment.center,
                      width: 22,
                      height: 22,
                      decoration:
                          BoxDecoration(shape: BoxShape.circle, color: color),
                      child: Text(letter,
                          style: meta.copyWith(color: colors.onSurface)),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Final presentation', style: _sceneTitle(theme)),
          const SizedBox(height: 10),
          Text('1. Problem & motivation', style: style),
          const SizedBox(height: 12),
          SizedBox(
            height: 18,
            child: _EditorLine(
              text: '2. Our approach',
              start: 1300,
              t: t,
              color: peach,
              cursor: !moveEditor && _show(t, 1300),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Text('3. Results: ', style: style),
              if (_show(t, 7600))
                _PopIn(t: t, start: 7600, child: _ChartChip(t: t, color: blue))
              else ...[
                _Sweep('add the chart',
                    progress: _progress(t, 2700, 520, _tourCurve),
                    color: blue,
                    style: style),
                if (_show(t, 2700))
                  _PopIn(
                    t: t,
                    start: 2700,
                    child: _CursorFlag(label: 'Viewer', color: blue),
                  ),
              ],
            ],
          ),
          _RevealRow(
            t: t,
            start: 6300,
            reduced: reduced,
            child: Padding(
              padding: const EdgeInsets.only(top: 13),
              child: SizedBox(
                height: 18,
                child: _EditorLine(
                  text: '4. Next steps',
                  start: 6300,
                  t: t,
                  color: peach,
                  cursor: true,
                ),
              ),
            ),
          ),
          _RevealRow(
            t: t,
            start: 3900,
            reduced: reduced,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Transform.scale(
                alignment: Alignment.bottomLeft,
                scale: .96 + .04 * _progress(t, 3900, 480, _popCurve),
                child: Container(
                  constraints:
                      const BoxConstraints(minWidth: 55, minHeight: 34),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: const BorderRadiusDirectional.only(
                      topStart: Radius.circular(AppRadii.iconButton),
                      topEnd: Radius.circular(AppRadii.iconButton),
                      bottomEnd: Radius.circular(AppRadii.iconButton),
                      bottomStart: Radius.circular(4),
                    ),
                  ),
                  child: t < 4900
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < 3; i++)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 3),
                                child: _PulseDot(colors.onSurfaceVariant,
                                    t: (t - 3900) * 2 + i * 150,
                                    reduced: reduced),
                              ),
                          ],
                        )
                      : _TypedLine(
                          text: "I'll take slides 4–6 tonight.",
                          t: t,
                          start: 4900,
                          speed: 32,
                          style: style,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorLine extends StatelessWidget {
  const _EditorLine({
    required this.text,
    required this.start,
    required this.t,
    required this.color,
    required this.cursor,
  });

  final String text;
  final int start;
  final int t;
  final Color color;
  final bool cursor;

  @override
  Widget build(BuildContext context) {
    final current = _typed(text, t, start, 14);
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Text(current, style: _sceneText(Theme.of(context))),
          if (cursor)
            _CursorFlag(
              label: 'Editor',
              color: color,
              caretVisible: current != text && _blink(t - start),
            ),
        ],
      ),
    );
  }
}

class _CursorFlag extends StatelessWidget {
  const _CursorFlag(
      {required this.label, required this.color, this.caretVisible = true});

  final String label;
  final Color color;
  final bool caretVisible;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final flagStyle =
        _sceneMeta(theme).copyWith(color: ink, fontSize: 9, height: 1);
    final line = Color.alphaBlend(ink.withValues(alpha: .32), color);

    return SizedBox(
      width: 2,
      height: 16,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (caretVisible) Positioned.fill(child: ColoredBox(color: line)),
          Positioned(
            left: 0,
            top: -12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                border: Border.all(color: line, width: .5),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(3),
                  topRight: Radius.circular(3),
                  bottomRight: Radius.circular(3),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(label, style: flagStyle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartChip extends StatelessWidget {
  const _ChartChip({required this.t, required this.color});

  final int t;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;

    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)),
      child: Row(
        children: [
          SizedBox(
            height: 13,
            child: Row(
              spacing: 2,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, height) in [5.0, 8.0, 10.0, 12.0].indexed)
                  _SoundBar(
                    height:
                        height * _progress(t, 7600 + i * 85, 360, _popCurve),
                    width: 2,
                    color: ink.withValues(alpha: .65),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          Text('Chart', style: _sceneMeta(theme).copyWith(color: ink)),
        ],
      ),
    );
  }
}
