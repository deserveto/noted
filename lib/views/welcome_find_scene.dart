part of 'welcome_page.dart';

const _findResults = [
  (
    'blue',
    'Strategy',
    'Pricing roadmap for Q3',
    '',
    'Confirm final numbers before the call.'
  ),
  ('lav', 'Meetings', 'Client renewal notes', 'We revisited ',
      ' after legal feedback.'),
  ('mint', 'Projects', 'Launch checklist', 'Final ',
      ' sign-off needed before ship.'),
];

class _FindScene extends StatelessWidget {
  const _FindScene({required this.t, required this.reduced});

  final int t;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final focused = _show(t, 350);
    final opened = _show(t, 3700);
    final duration =
        reduced ? Duration.zero : const Duration(milliseconds: 480);
    final resultTime = 700 + (4 * 1000 / 11).ceil();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedContainer(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
          curve: _tourCurve,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(AppRadii.iconButton),
            border: Border.all(
                color: focused ? colors.primary : colors.outlineVariant),
            boxShadow: [
              if (focused)
                BoxShadow(
                    color: colors.primary.withValues(alpha: .14),
                    spreadRadius: 4),
            ],
          ),
          child: Row(
            children: [
              ReferenceIcon('search',
                  size: 17,
                  color: focused ? colors.primary : colors.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: _TypedLine(
                  text: 'pricing',
                  t: t,
                  start: 700,
                  speed: 11,
                  style: _sceneText(theme),
                  placeholder: 'Search notes',
                ),
              ),
              _PopIn(
                  t: t,
                  start: resultTime,
                  child: Text('3 results', style: _sceneMeta(theme))),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 220,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              _FindLayer(
                duration: duration,
                opacity: opened ? 0 : 1,
                offset: opened ? const Offset(-.18, 0) : Offset.zero,
                child: _ExampleCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Example · Search results',
                          style: _sceneMeta(theme)),
                      const SizedBox(height: 6),
                      for (final (i, result) in _findResults.indexed)
                        _PopIn(
                          t: t,
                          start: resultTime + i * 90,
                          child: _FindResult(
                            result: result,
                            sweep:
                                _progress(t, 1750 + i * 150, 520, _tourCurve),
                            pressed: i == 0 && t >= 3300 && t < 3650,
                            reduced: reduced,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _FindLayer(
                duration: duration,
                opacity: opened ? 1 : 0,
                offset: opened ? Offset.zero : const Offset(.18, 0),
                child: _FindDetail(t: t),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FindLayer extends StatelessWidget {
  const _FindLayer({
    required this.duration,
    required this.opacity,
    required this.offset,
    required this.child,
  });

  final Duration duration;
  final double opacity;
  final Offset offset;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        duration: duration,
        curve: _tourCurve,
        opacity: opacity,
        child: AnimatedSlide(
            duration: duration,
            curve: _tourCurve,
            offset: offset,
            child: child),
      );
}

class _FindResult extends StatelessWidget {
  const _FindResult({
    required this.result,
    required this.sweep,
    required this.pressed,
    required this.reduced,
  });

  final (String, String, String, String, String) result;
  final double sweep;
  final bool pressed;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (colorKey, category, title, prefix, suffix) = result;
    final titleStyle = _sceneText(theme).copyWith(fontWeight: FontWeight.w600);
    final previewStyle =
        _sceneMeta(theme).copyWith(fontWeight: FontWeight.w400);
    final isTitleMatch = prefix.isEmpty;
    final highlight = AppColors.noteColor(theme.brightness, 'yellow');

    return AnimatedContainer(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 110),
      decoration: BoxDecoration(
        color: pressed ? colors.surfaceContainerHighest : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.noteColor(theme.brightness, colorKey),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(category, style: _sceneMeta(theme)),
                if (isTitleMatch)
                  Text.rich(
                    TextSpan(children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: _Sweep('Pricing',
                            progress: sweep,
                            color: highlight,
                            style: titleStyle),
                      ),
                      TextSpan(text: title.substring('Pricing'.length)),
                    ]),
                    style: titleStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                else
                  Text(title,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                Text.rich(
                  TextSpan(
                    text: prefix,
                    children: [
                      if (!isTitleMatch)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.baseline,
                          baseline: TextBaseline.alphabetic,
                          child: _Sweep('pricing',
                              progress: sweep,
                              color: highlight,
                              style: previewStyle.copyWith(
                                  color: colors.onSurface)),
                        ),
                      TextSpan(text: suffix),
                    ],
                  ),
                  style: previewStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FindDetail extends StatelessWidget {
  const _FindDetail({required this.t});

  final int t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = _sceneText(theme).copyWith(height: 1.45);

    return _ExampleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Example · Strategy · 2 days ago', style: _sceneMeta(theme)),
          const SizedBox(height: 12),
          Text('Pricing roadmap for Q3', style: _sceneTitle(theme)),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              text: 'The ',
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: _Sweep(
                    'pricing',
                    progress: _progress(t, 4200, 520, _tourCurve),
                    color: AppColors.noteColor(theme.brightness, 'yellow'),
                    style: body,
                  ),
                ),
                const TextSpan(
                    text: ' change needs sign-off from finance before the next call.'),
              ],
            ),
            style: body,
          ),
          const SizedBox(height: 8),
          Text(
              'Hold the increase for existing customers until their renewal.',
              style: body),
        ],
      ),
    );
  }
}
