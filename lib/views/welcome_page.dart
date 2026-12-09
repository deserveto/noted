import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../utils/app_colors.dart';
import '../utils/app_routes.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

part 'welcome_scenes.dart';
part 'welcome_capture_scene.dart';
part 'welcome_find_scene.dart';
part 'welcome_together_scene.dart';

const _tourCurve = Cubic(.2, .8, .2, 1);

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

enum _TourPage {
  capture(
    'Capture',
    'A peaceful space for powerful thinking.',
    'Write and edit notes offline. Add checklists, sketches or voice memos.',
    11000,
    9600,
  ),
  find(
    'Find',
    'Find the note you need.',
    'Search note titles and text, or filter by category.',
    9800,
    2900,
  ),
  together(
    'Together',
    'Think out loud, together.',
    'Invite people into a live note with edit or view access and watch ideas take shape in real time.',
    11000,
    9800,
  );

  const _TourPage(
      this.label, this.headline, this.body, this.loopMs, this.stillMs);

  final String label;
  final String headline;
  final String body;
  final int loopMs;
  final int stillMs;
}

class _WelcomePageState extends State<WelcomePage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _transition;
  final _scroll = ScrollController();
  var _page = _TourPage.capture;
  var _direction = 1;
  var _dragDistance = 0.0;
  var _motionPaused = false;

  @override
  void initState() {
    super.initState();
    _transition = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
      value: 1,
    );
  }

  void _goTo(int index, bool reduced) {
    if (index < 0 || index >= _TourPage.values.length || index == _page.index) {
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _direction = index > _page.index ? 1 : -1;
      _page = _TourPage.values[index];
    });
    if (reduced) {
      _transition.value = 1;
    } else {
      _transition.forward(from: 0);
    }
  }

  Widget _enter(Widget child, {required double width, int delay = 0}) {
    final progress = _transition.drive(CurveTween(
      curve: Interval(delay / 620, (delay + 560) / 620, curve: _tourCurve),
    ));
    return FadeTransition(
      opacity: progress,
      alwaysIncludeSemantics: true,
      child: SlideTransition(
        position: progress.drive(Tween(
          begin: Offset(32 * _direction / width, 0),
          end: Offset.zero,
        )),
        child: child,
      ),
    );
  }

  @override
  void dispose() {
    _transition.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduceMotion = context.select(
      (SettingsViewModel model) => model.settings.reduceMotion,
    );
    final prefersReducedMotion =
        MediaQuery.disableAnimationsOf(context) || reduceMotion;
    final reduced = prefersReducedMotion || _motionPaused;
    final last = _page == _TourPage.together;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scene = _TourScene(
                    key: ValueKey(_page),
                    page: _page,
                    reduced: reduced,
                  );
                  final copy = Semantics(
                    container: true,
                    liveRegion: true,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 150),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _page.headline,
                            style: theme.textTheme.headlineLarge?.copyWith(
                              fontSize: 30,
                              fontVariations: const [FontVariation('opsz', 30)],
                              fontWeight: FontWeight.w600,
                              letterSpacing: -.9,
                              height: 1.1,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _page.body,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    excludeFromSemantics: true,
                    onHorizontalDragStart: (_) => _dragDistance = 0,
                    onHorizontalDragUpdate: (details) =>
                        _dragDistance += details.primaryDelta ?? 0,
                    onHorizontalDragEnd: (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      final swipe = _dragDistance.abs() >= 48
                          ? _dragDistance
                          : velocity.abs() >= 350
                              ? velocity
                              : 0;
                      if (swipe != 0) {
                        _goTo(_page.index + (swipe < 0 ? 1 : -1), reduced);
                      }
                    },
                    child: CustomScrollView(
                      controller: _scroll,
                      slivers: [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  height: 48,
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      const NotedBrand(size: 30),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!prefersReducedMotion)
                                            IconButton(
                                              tooltip: _motionPaused
                                                  ? 'Play tour animation'
                                                  : 'Pause tour animation',
                                              color: colors.onSurfaceVariant,
                                              onPressed: () {
                                                _transition.value = 1;
                                                setState(() {
                                                  _motionPaused =
                                                      !_motionPaused;
                                                });
                                              },
                                              icon: ReferenceIcon(
                                                _motionPaused
                                                    ? 'play'
                                                    : 'pause',
                                                size: 20,
                                              ),
                                            ),
                                          if (!last)
                                            TextButton(
                                              style: TextButton.styleFrom(
                                                minimumSize: const Size(44, 44),
                                                foregroundColor:
                                                    colors.onSurfaceVariant,
                                              ),
                                              onPressed: () =>
                                                  _goTo(2, reduced),
                                              child: const Text('Skip'),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(minHeight: 304),
                                    child: reduced
                                        ? Center(child: scene)
                                        : _enter(Center(child: scene),
                                            width: constraints.maxWidth),
                                  ),
                                ),
                                if (reduced)
                                  copy
                                else
                                  _enter(copy,
                                      width: constraints.maxWidth, delay: 60),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (final page in _TourPage.values)
                                      _PageDot(
                                        page: page,
                                        selected: page == _page,
                                        reduced: reduced,
                                        onPressed: () =>
                                            _goTo(page.index, reduced),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    if (_page == _TourPage.find) ...[
                                      SizedBox.square(
                                        dimension: 52,
                                        child: Tooltip(
                                          message: 'Previous page',
                                          child: OutlinedButton(
                                            style: OutlinedButton.styleFrom(
                                                padding: EdgeInsets.zero),
                                            onPressed: () =>
                                                _goTo(_page.index - 1, reduced),
                                            child: const ReferenceIcon('back',
                                                size: 19),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Expanded(
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(44, 52),
                                        ),
                                        onPressed: last
                                            ? () => Navigator.pushNamed(
                                                context, AppRoutes.signUp)
                                            : () =>
                                                _goTo(_page.index + 1, reduced),
                                        child: Text(last
                                            ? 'Create an account'
                                            : 'Continue →'),
                                      ),
                                    ),
                                  ],
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(44, 44),
                                    foregroundColor: colors.onSurfaceVariant,
                                  ),
                                  onPressed: () => Navigator.pushNamed(
                                      context, AppRoutes.signIn),
                                  child: Text.rich(
                                    TextSpan(
                                      text: 'Already have an account? ',
                                      children: [
                                        TextSpan(
                                          text: 'Sign in',
                                          style: TextStyle(
                                            color: colors.onSurface,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageDot extends StatelessWidget {
  const _PageDot({
    required this.page,
    required this.selected,
    required this.reduced,
    required this.onPressed,
  });

  final _TourPage page;
  final bool selected;
  final bool reduced;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = '${page.label}, page ${page.index + 1} of 3';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        label: label,
        selected: selected,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: SizedBox.square(
            dimension: 44,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
              ),
              onPressed: onPressed,
              child: AnimatedContainer(
                duration:
                    reduced ? Duration.zero : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                width: selected ? 28 : 5,
                height: 5,
                decoration: BoxDecoration(
                  color: selected ? colors.onSurface : colors.outlineVariant,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
