import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import 'reference_icon.dart';

typedef CapsuleNavItem = ({String label, String icon});

/// The shell's tabs, in a capsule that floats over the page. The open tab
/// unfolds to show its name; the others are icons with a tooltip.
class CapsuleNav extends StatelessWidget {
  const CapsuleNav({
    super.key,
    required this.items,
    required this.index,
    required this.onSelect,
  });

  final List<CapsuleNavItem> items;
  final int index;
  final ValueChanged<int> onSelect;

  static const height = 68.0;

  /// The space the capsule keeps to the screen's edges.
  static const margin = 16.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final page = theme.scaffoldBackgroundColor;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Stack(alignment: Alignment.bottomCenter, children: [
      // The page fades out below the capsule instead of running behind it.
      // It takes no taps, so what shows around the capsule stays usable.
      Positioned.fill(
          child: IgnorePointer(
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0, .55],
                          colors: [page.withValues(alpha: 0), page]))))),
      Padding(
          padding: EdgeInsets.fromLTRB(
              margin, 8, margin, bottom > 0 ? bottom + 4 : margin),
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: Border.all(color: theme.dividerColor),
                      boxShadow: [
                        BoxShadow(
                            color:
                                Colors.black.withValues(alpha: dark ? .4 : .1),
                            blurRadius: 24,
                            offset: const Offset(0, 8)),
                      ]),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: SizedBox(
                          height: height,
                          child: Semantics(
                              container: true,
                              explicitChildNodes: true,
                              child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    for (final (i, item) in items.indexed)
                                      _Tab(
                                          item: item,
                                          selected: i == index,
                                          position:
                                              'Tab ${i + 1} of ${items.length}',
                                          onTap: () {
                                            if (i != index) {
                                              HapticFeedback.selectionClick();
                                            }
                                            onSelect(i);
                                          }),
                                  ]))))))),
    ]);
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.item,
    required this.selected,
    required this.position,
    required this.onTap,
  });

  final CapsuleNavItem item;
  final bool selected;
  final String position;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final time = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.standard;
    const curve = Curves.easeOutCubic;
    // The smallest phones give up some air so that four tabs still fit.
    final tight = MediaQuery.sizeOf(context).width < 350;
    final ink =
        theme.brightness == Brightness.dark ? scheme.onSurface : scheme.primary;
    return Semantics(
        button: true,
        selected: selected,
        label: item.label,
        hint: position,
        excludeSemantics: true,
        onTap: onTap,
        child: Tooltip(
            message: item.label,
            child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: AnimatedContainer(
                        duration: time,
                        curve: curve,
                        height: 48,
                        padding: EdgeInsets.symmetric(
                            horizontal: tight
                                ? 12
                                : selected
                                    ? 18
                                    : 14),
                        decoration: BoxDecoration(
                            color: AppColors.noteColorFor(theme.brightness, 2)
                                .withValues(alpha: selected ? 1 : 0),
                            borderRadius: BorderRadius.circular(AppRadii.pill)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          ReferenceIcon(item.icon,
                              size: 24,
                              color: selected ? ink : scheme.onSurfaceVariant),
                          ClipRect(
                              child: AnimatedAlign(
                                  duration: time,
                                  curve: curve,
                                  alignment: AlignmentDirectional.centerStart,
                                  widthFactor: selected ? 1 : 0,
                                  child: AnimatedOpacity(
                                      duration: time,
                                      curve: curve,
                                      opacity: selected ? 1 : 0,
                                      child: Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                  start: 8),
                                          child: Text(item.label,
                                              maxLines: 1,
                                              softWrap: false,
                                              // Larger text would push the
                                              // other tabs off the capsule.
                                              // Screen readers and tooltips
                                              // carry the full name.
                                              textScaler: MediaQuery
                                                      .textScalerOf(context)
                                                  .clamp(maxScaleFactor: 1.3),
                                              style: theme.textTheme.labelLarge
                                                  ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: ink)))))),
                        ]))))));
  }
}
