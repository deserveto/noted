import 'package:flutter/material.dart';

import '../utils/app_tokens.dart';

/// A page that grows out of a card, and shrinks back into it when it closes.
///
/// It says where the page came from and where it goes, which a slide cannot.
/// With reduced motion, or when the card is gone by then (deleted, or moved by
/// a new order), the page simply fades.
class CardPageRoute<T> extends MaterialPageRoute<T> {
  CardPageRoute({
    required super.builder,
    required BuildContext card,
    required this.picture,
    required this.paper,
    super.settings,
    // The page behind must stay still: the card belongs to it.
  })  : _card = card,
        super(fullscreenDialog: true);

  final BuildContext _card;

  /// What the card looks like. It fades out as the page fades in.
  final Widget picture;

  /// The card's colour, which fills the space between the two.
  final Color paper;

  Rect? _place;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);

  @override
  void install() {
    super.install();
    _place = _find();
  }

  @override
  bool didPop(T? result) {
    _place = _find();
    return super.didPop(result);
  }

  /// Where the card is now, or null when it is not on screen.
  Rect? _find() {
    if (!_card.mounted) return null;
    final card = _card.findRenderObject();
    final screen = navigator?.overlay?.context.findRenderObject();
    if (card is! RenderBox ||
        screen is! RenderBox ||
        !card.attached ||
        !card.hasSize) {
      return null;
    }
    final place = card.localToGlobal(Offset.zero, ancestor: screen) & card.size;
    return place.overlaps(Offset.zero & screen.size) ? place : null;
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    // Pages opened on top of this one move it as usual.
    final page = super.buildTransitions(
        context, kAlwaysCompleteAnimation, secondaryAnimation, child);
    if (MediaQuery.disableAnimationsOf(context)) {
      return FadeTransition(opacity: animation, child: page);
    }
    return AnimatedBuilder(
        animation: animation,
        child: page,
        builder: (context, page) {
          final place = _place;
          final v = animation.value;
          // Quick at first and soft at the end, in both directions.
          final t = animation.status == AnimationStatus.reverse
              ? 1 - AppMotion.ease.transform(1 - v)
              : AppMotion.ease.transform(v);
          // The same widgets whether moving or not, so the page keeps its
          // state.
          return _Growing(
              v: v,
              t: t,
              place: place,
              picture: picture,
              paper: paper,
              child: page!);
        });
  }
}

class _Growing extends StatelessWidget {
  const _Growing({
    required this.v,
    required this.t,
    required this.place,
    required this.picture,
    required this.paper,
    required this.child,
  });

  /// The time, and how far the surface is by then.
  final double v, t;
  final Rect? place;
  final Widget picture, child;
  final Color paper;

  static double _part(double v, double from, double to) =>
      ((v - from) / (to - from)).clamp(0, 1);

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final full = Offset.zero & constraints.biggest;
        final from = place ?? full;
        final now = Rect.lerp(from, full, t)!;
        // One after the other: two texts at once would look like a ghost.
        final pictureOpacity = 1 - _part(v, .02, .22);
        return Stack(children: [
          Positioned.fromRect(
              rect: now,
              child: Opacity(
                  // Without a card there is nothing to grow from.
                  opacity: place == null ? v : 1,
                  child: ClipRRect(
                      clipBehavior: v >= 1 ? Clip.none : Clip.antiAlias,
                      borderRadius:
                          BorderRadius.circular(AppRadii.surface * (1 - t)),
                      child: ColoredBox(
                          color: Color.lerp(
                              paper,
                              Theme.of(context).scaffoldBackgroundColor,
                              _part(v, .2, .7))!,
                          child: Stack(fit: StackFit.expand, children: [
                            _Scaled(
                                size: full.size,
                                scale: now.width / full.width,
                                opacity: _part(v, .22, .6),
                                child: child),
                            if (place != null && pictureOpacity > 0)
                              IgnorePointer(
                                  child: ExcludeSemantics(
                                      child: _Scaled(
                                          size: from.size,
                                          scale: now.width / from.width,
                                          opacity: pictureOpacity,
                                          child: picture))),
                          ]))))),
        ]);
      });
}

/// Lays [child] out at its own [size] and draws it scaled from the top left.
class _Scaled extends StatelessWidget {
  const _Scaled({
    required this.size,
    required this.scale,
    required this.opacity,
    required this.child,
  });

  final Size size;
  final double scale, opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) => OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: size.width,
      maxWidth: size.width,
      minHeight: size.height,
      maxHeight: size.height,
      child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: Opacity(opacity: opacity, child: child)));
}
