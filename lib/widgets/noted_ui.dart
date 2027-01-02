import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../services/media_url_resolver.dart';
import '../utils/app_tokens.dart';
import '../utils/app_colors.dart';
import 'reference_icon.dart';
export '../utils/pluralize.dart';

String initials(String name) => name
    .trim()
    .split(RegExp(r'\s+'))
    .where((s) => s.isNotEmpty)
    .take(2)
    .map((s) => s[0].toUpperCase())
    .join();
bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
String dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';
String relativeTime(DateTime date, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final minutes = today.difference(date).inMinutes;
  if (minutes < 1) return 'Just now';
  if (minutes < 60) return '$minutes min ago';
  if (sameDay(date, today)) return '${today.difference(date).inHours} h ago';
  if (sameDay(date, today.subtract(const Duration(days: 1)))) {
    return 'Yesterday';
  }
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday'
  ];
  if (today.difference(date).inDays < 6) return days[date.weekday - 1];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  return '${months[date.month - 1]} ${date.day}';
}

/// The Noted logo: an "n" written in one line, with no tile or border. It uses
/// the theme's text colour, so it is dark on light and light on dark. The
/// source drawing is docs/assets/logo/noted-mark.svg.
class NotedMark extends StatelessWidget {
  const NotedMark({super.key, this.height = 24});
  final double height;

  static const _svg = '<svg xmlns="http://www.w3.org/2000/svg" '
      'viewBox="6.75 24.71 82.5 53.54"><path fill="none" stroke="#000" '
      'stroke-width="10.5" stroke-linecap="round" stroke-linejoin="round" '
      'd="M12 42C20 28 32 25 31 40L26 73C31 48 42 29 54 30C66 31 59 50 57 60'
      'C55 73 66 75 84 56"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(_svg,
      width: height * 82.5 / 53.54,
      height: height,
      semanticsLabel: 'Noted',
      colorFilter: ColorFilter.mode(
          Theme.of(context).colorScheme.onSurface, BlendMode.srcIn));
}

/// Text that depends on [relativeTime]. It refreshes itself once a minute, so
/// "Just now" moves on without redrawing the screen around it.
class RelativeTimeText extends StatefulWidget {
  const RelativeTimeText(this.date,
      {super.key, this.style, this.format, this.maxLines, this.overflow});
  final DateTime date;
  final TextStyle? style;

  /// Wraps the time in a longer label.
  final String Function(String time)? format;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<RelativeTimeText> createState() => _RelativeTimeTextState();
}

class _RelativeTimeTextState extends State<RelativeTimeText> {
  late final _tick =
      Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = relativeTime(widget.date);
    return Text(widget.format?.call(time) ?? time,
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow);
  }
}

class NotedAvatar extends StatelessWidget {
  const NotedAvatar(
      {super.key,
      required this.name,
      this.uid = '',
      this.size = 36,
      this.photoUrl,
      this.color});
  final String name, uid;
  final double size;
  final String? photoUrl;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final hash = uid.codeUnits.fold<int>(0, (a, b) => a * 31 + b).abs();
    final fill = color ??
        (uid.isEmpty
            ? AppColors.secondary
            : AppColors.noteColorFor(brightness, [4, 0, 2, 5][hash % 4]));
    // Yellow is identical in both themes, so its ink stays dark.
    final ink = fill == AppColors.secondary || brightness == Brightness.light
        ? AppColors.text
        : AppColors.darkText;
    final rawPhoto = photoUrl?.trim() ?? '';
    Widget avatarChild;
    Widget letters() => _letters(ink);
    if (rawPhoto.isEmpty) {
      avatarChild = letters();
    } else {
      final immediate = MediaUrlResolver.peekResolved(
        rawPhoto,
        defaultBucket: MediaUrlResolver.avatarsBucket,
      );
      if (immediate != null) {
        avatarChild = Image.network(
          immediate,
          fit: BoxFit.cover,
          errorBuilder: (_, error, stack) => letters(),
        );
      } else {
        avatarChild = FutureBuilder<String?>(
          future: MediaUrlResolver.resolve(
            rawPhoto,
            defaultBucket: MediaUrlResolver.avatarsBucket,
          ),
          builder: (context, snapshot) {
            final resolved = snapshot.data;
            if (resolved == null || resolved.isEmpty) return letters();
            return Image.network(
              resolved,
              fit: BoxFit.cover,
              errorBuilder: (_, error, stack) => letters(),
            );
          },
        );
      }
    }
    return Semantics(
        label: name,
        image: true,
        child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
            clipBehavior: Clip.antiAlias,
            child: avatarChild));
  }

  Widget _letters(Color ink) => Center(
      child: Text(initials(name).isEmpty ? '?' : initials(name),
          style: TextStyle(
              fontSize: size * .36, fontWeight: FontWeight.w600, color: ink)));
}

class PageHeading extends StatelessWidget {
  const PageHeading({super.key, required this.title, this.metadata});
  final String title;
  final String? metadata;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (metadata != null) ...[
          Text(metadata!,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall),
          const SizedBox(height: 4)
        ],
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
      ]);
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final titleWidget = Text(title,
        style: Theme.of(context)
            .textTheme
            .titleLarge
            ?.copyWith(letterSpacing: -.2));
    return Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 12),
        child: action == null
            ? Row(children: [Expanded(child: titleWidget)])
            : LayoutBuilder(builder: (context, constraints) {
                final narrow = constraints.maxWidth < 340 ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.3;
                final button = TextButton(
                    onPressed: onAction,
                    child: Text(action!));
                if (narrow) {
                  return SizedBox(
                      width: double.infinity,
                      child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ConstrainedBox(
                                constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth),
                                child: titleWidget),
                            button,
                          ]));
                }
                return Row(children: [Expanded(child: titleWidget), button]);
              }));
  }
}

class SurfacePanel extends StatelessWidget {
  const SurfacePanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(AppSpacing.lg),
      this.color});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
      padding: padding,
      decoration: BoxDecoration(
          color: color ?? Theme.of(context).colorScheme.surface,
          borderRadius: AppRadii.surfaceAll,
          border: Border.all(color: Theme.of(context).dividerColor)),
      child: child);
}

class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.label = 'Live'});
  final String label;
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        ReferenceIcon('live',
            size: 13, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 4),
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary))
      ]);
}

class ActivityDots extends StatelessWidget {
  const ActivityDots(this.count,
      {super.key, this.selected = false, this.visible = true});
  final int count;
  final bool selected, visible;
  @override
  Widget build(BuildContext context) => SizedBox(
      height: 6,
      child: ExcludeSemantics(
          child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
            if (visible)
              for (var i = 0; i < count.clamp(0, 3); i++)
                Container(
                    width: 5,
                    height: 5,
                    margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected
                            ? AppColors.secondary
                            : Theme.of(context).colorScheme.primary)),
          ])));
}

class InlineError extends StatelessWidget {
  const InlineError(this.message, {super.key, this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Semantics(
      liveRegion: true,
      child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.error.withValues(alpha: .04),
              borderRadius: BorderRadius.circular(AppRadii.iconButton)),
          child: Row(children: [
            Expanded(
                child: Text(message,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(color: Theme.of(context).colorScheme.error))),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Retry'))
          ])));
}

Future<T?> notedSheet<T>(BuildContext context,
        {required String label,
        required WidgetBuilder builder,
        bool tall = false}) =>
    showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        barrierLabel: 'Close $label',
        constraints: const BoxConstraints(maxWidth: 600),
        builder: (context) => Semantics(
            namesRoute: true,
            label: label,
            child: Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: tall
                    ? SizedBox(
                        height: (MediaQuery.sizeOf(context).height * .85 -
                                MediaQuery.viewInsetsOf(context).bottom)
                            .clamp(0.0, double.infinity),
                        child: builder(context))
                    : builder(context))));

/// Asks before an action that cannot be undone. Resolves to `true` only when
/// the person confirms. Prefer [notedUndoSnackBar] for reversible actions.
Future<bool> notedConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// The app's single navigation/settings row: leading icon, title, optional
/// subtitle, and a chevron when tappable. Set [danger] for destructive rows.
class NotedListTile extends StatelessWidget {
  const NotedListTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      enabled: enabled,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      minVerticalPadding: 10,
      leading: leading,
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w500,
          color: danger ? scheme.error : scheme.onSurface,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
      trailing: trailing ??
          (onTap == null
              ? null
              : ReferenceIcon('next', size: 16, color: scheme.onSurfaceVariant)),
      onTap: onTap,
    );
  }
}

void notedSnackBar(BuildContext context, SnackBar snackBar) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(snackBar);
}

/// Shows an Undo snackbar that still times out with accessible navigation.
///
/// Flutter defaults [SnackBar.persist] to true when an action is present, so
/// TalkBack/VoiceOver users can leave an Undo bar covering the editor forever.
/// Explicitly disabling persistence keeps the finite duration for everyone.
void notedUndoSnackBar(
  BuildContext context,
  String text, {
  required VoidCallback onUndo,
}) {
  notedSnackBar(
    context,
    SnackBar(
      content: Text(text),
      duration: const Duration(milliseconds: 4500),
      persist: false,
      action: SnackBarAction(label: 'Undo', onPressed: onUndo),
    ),
  );
}

void notedToast(BuildContext context, String text, {VoidCallback? undo}) {
  if (undo != null) {
    notedUndoSnackBar(context, text, onUndo: undo);
    return;
  }
  notedSnackBar(
    context,
    SnackBar(
      content: Text(text),
      duration: const Duration(milliseconds: 2400),
    ),
  );
}

class _SkeletonShapes extends StatelessWidget {
  const _SkeletonShapes();
  @override
  Widget build(BuildContext context) => Semantics(
      label: 'Loading notes',
      liveRegion: true,
      child: Column(children: [
        for (var row = 0; row < 2; row++)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                for (var col = 0; col < 2; col++)
                  Expanded(
                      child: Container(
                          height: 180,
                          margin: EdgeInsets.only(
                              left: col == 1 ? 6 : 0, right: col == 0 ? 6 : 0),
                          decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              borderRadius: AppRadii.noteAll),
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var i = 0; i < 4; i++)
                                  Container(
                                      height: i == 1 ? 18 : 8,
                                      width: i == 3 ? 60 : double.infinity,
                                      margin: const EdgeInsets.only(bottom: 12),
                                      color: Theme.of(context).dividerColor)
                              ])))
              ]))
      ]));
}

class NoteSkeleton extends StatefulWidget {
  const NoteSkeleton({super.key});
  @override
  State<NoteSkeleton> createState() => _NoteSkeletonState();
}

class _NoteSkeletonState extends State<NoteSkeleton>
    with SingleTickerProviderStateMixin {
  late final _opacity = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
      lowerBound: .55,
      upperBound: 1,
      value: 1);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _opacity.stop();
      _opacity.value = 1;
    } else if (!_opacity.isAnimating) {
      _opacity.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: const _SkeletonShapes());
}
