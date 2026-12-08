part of 'welcome_page.dart';

class _CaptureScene extends StatelessWidget {
  const _CaptureScene({required this.t, required this.reduced});

  final int t;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final recording = t >= 6100 && t < 8900;
    final saving = t > 300 && t < 5800;
    final status = recording
        ? 'Recording'
        : saving
            ? 'Saving…'
            : 'Saved';
    final meta = _sceneMeta(theme);
    final body = _sceneText(theme);

    return _ExampleCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Example · Lecture · Tue 9:41', style: meta),
              AnimatedSwitcher(
                duration:
                    reduced ? Duration.zero : const Duration(milliseconds: 260),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerRight,
                  children: [...previous, if (current != null) current],
                ),
                child: Row(
                  key: ValueKey(status),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (recording || saving)
                      _PulseDot(
                          recording ? colors.error : colors.onSurfaceVariant,
                          t: t,
                          reduced: reduced)
                    else
                      ReferenceIcon('check', size: 13, color: colors.primary),
                    const SizedBox(width: 4),
                    Text(status,
                        style: meta.copyWith(
                            color: recording ? colors.error : null)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TypedLine(
              text: 'Neural networks, week 3',
              t: t,
              start: 350,
              speed: 26,
              style: _sceneTitle(theme),
              placeholder: 'Title'),
          _RevealRow(
            t: t,
            start: 1500,
            reduced: reduced,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 14,
                    height: 16,
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: colors.primary, shape: BoxShape.circle),
                        child: const SizedBox.square(dimension: 4),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _TypedLine(
                      text: 'Backprop = chain rule, applied layer by layer',
                      t: t,
                      start: 1500,
                      speed: 40,
                      style: body,
                    ),
                  ),
                ],
              ),
            ),
          ),
          _RevealRow(
            t: t,
            start: 3050,
            reduced: reduced,
            child: _CaptureTask(
              text: 'Read chapter 6',
              t: t,
              start: 3050,
              speed: 26,
              checkedAt: 3950,
            ),
          ),
          _RevealRow(
            t: t,
            start: 4400,
            reduced: reduced,
            child: _CaptureTask(
              text: 'Ask about vanishing gradients',
              t: t,
              start: 4400,
              speed: 26,
            ),
          ),
          _RevealRow(
            t: t,
            start: 9000,
            reduced: reduced,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Row(
                    children: [
                      Container(
                        width: 25,
                        height: 25,
                        decoration: BoxDecoration(
                            color: colors.primary, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: ReferenceIcon('play',
                            size: 14, color: colors.onPrimary),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: SizedBox(
                          height: 22,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              for (var i = 0; i < 26; i++)
                                _SoundBar(
                                  height: 4 +
                                      15 *
                                          (.25 + .75 * math.sin(i * 1.8).abs()),
                                  color: colors.primary.withValues(
                                      alpha: _progress(t, 9000 + i * 12, 200)),
                                  width: 2,
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Text('0:14', style: meta),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _CaptureToolbar(t: t, recording: recording),
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptureTask extends StatelessWidget {
  const _CaptureTask({
    required this.text,
    required this.t,
    required this.start,
    required this.speed,
    this.checkedAt,
  });

  final String text;
  final int t;
  final int start;
  final int speed;
  final int? checkedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final checkTime = checkedAt;
    final fill = checkTime == null ? 0.0 : _progress(t, checkTime, 180);
    final spring =
        checkTime == null ? 1.0 : _progress(t, checkTime, 340, _popCurve);
    final strike = checkTime == null
        ? 0.0
        : _progress(t, checkTime + 140, 380, _tourCurve);
    final strikeColor = colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        children: [
          Transform.scale(
            scale: checkTime != null && _show(t, checkTime)
                ? .92 + .08 * spring
                : 1,
            child: Container(
              width: 14,
              height: 14,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: fill),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: Color.lerp(strikeColor, colors.primary, fill)!),
              ),
              child: checkTime == null
                  ? null
                  : _PopIn(
                      t: t,
                      start: checkTime + 60,
                      child: ReferenceIcon('check',
                          size: 10, color: colors.onPrimary),
                    ),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Stack(
              children: [
                _TypedLine(
                  text: text,
                  t: t,
                  start: start,
                  speed: speed,
                  style: _sceneText(theme).copyWith(
                      color: Color.lerp(colors.onSurface, strikeColor, fill)),
                ),
                if (strike > 0)
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: strike,
                      child: Align(
                        child: SizedBox(
                          height: 1,
                          width: double.infinity,
                          child: ColoredBox(color: strikeColor),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptureToolbar extends StatelessWidget {
  const _CaptureToolbar({required this.t, required this.recording});

  final int t;
  final bool recording;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final press = _progress(t, 5900, 50) - _progress(t, 5950, 250, _popCurve);
    final ring = ((t - 6100) % 1200) / 1200;
    final seconds = (((t - 6100) * 15) / 2800).floor().clamp(0, 14);

    return Row(
      children: [
        for (final tool in ['todo', 'mic', 'image', 'pen'])
          SizedBox.square(
            dimension: 32,
            child: tool == 'mic'
                ? Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      if (recording)
                        OverflowBox(
                          maxWidth: 42,
                          maxHeight: 42,
                          child: Container(
                            width: 28 + 14 * ring,
                            height: 28 + 14 * ring,
                            decoration: BoxDecoration(
                              border: Border.all(
                                  color: colors.error
                                      .withValues(alpha: .65 * (1 - ring))),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      Transform.scale(
                        scale: 1 - .14 * press,
                        child: Container(
                          width: 30,
                          height: 30,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: recording
                                ? AppColors.noteColor(theme.brightness, 'peach')
                                : null,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: ReferenceIcon(tool,
                              size: 17,
                              color: recording
                                  ? colors.error
                                  : colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  )
                : Center(
                    child: ReferenceIcon(tool,
                        size: 17, color: colors.onSurfaceVariant)),
          ),
        const Spacer(),
        SizedBox(
          height: 18,
          child: Row(
            spacing: 2,
            children: [
              for (var i = 0; i < 5; i++)
                _SoundBar(
                  height: recording
                      ? 4 + 11 * (.5 + .5 * math.sin(t / 130 + i * 1.3))
                      : 3,
                  width: 2.5,
                  color: recording
                      ? colors.error
                      : colors.onSurfaceVariant.withValues(alpha: .55),
                ),
            ],
          ),
        ),
        const SizedBox(width: 7),
        SizedBox(
          width: 26,
          child: Text(
            '0:${(recording ? seconds : (t >= 8900 ? 14 : 0)).toString().padLeft(2, '0')}',
            textAlign: TextAlign.end,
            style: _sceneMeta(theme)
                .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    );
  }
}

class _SoundBar extends StatelessWidget {
  const _SoundBar(
      {required this.height, required this.width, required this.color});

  final double height;
  final double width;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration:
            BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
      );
}
