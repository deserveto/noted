import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../utils/app_tokens.dart';
import 'noted_controls.dart';
import 'noted_layout.dart';
import 'reference_icon.dart';

/// A sheet for choosing or filling something in. It always has a title and a
/// visible way to close, stays above the keyboard and the gesture bar, and
/// scrolls when it does not fit.
///
/// Never open a sheet from a sheet: close the first one, or use a page.
Future<T?> showNotedSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,

  /// A control beside the close button, such as Clear.
  WidgetBuilder? action,

  /// 85% of the screen, for lists. [builder] then scrolls by itself.
  bool tall = false,

  /// The content asks before it lets go of unsaved work (a PopScope), so a
  /// drag must not close the sheet.
  bool guarded = false,

  /// Closes only through its own buttons.
  bool locked = false,

  /// Turn off when the content handles drags itself, such as a canvas.
  bool scrolls = true,
  RouteSettings? routeSettings,
  EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(
      AppSpacing.sheetGutter, 4, AppSpacing.sheetGutter, 20),
}) =>
    showModalBottomSheet<T>(
        context: context,
        routeSettings: routeSettings,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: !locked,
        enableDrag: !locked && !guarded,
        showDragHandle: !locked && !guarded,
        barrierLabel: 'Close $title',
        constraints: const BoxConstraints(maxWidth: 600),
        builder: (context) {
          final media = MediaQuery.of(context);
          final body = Builder(builder: builder);
          final header = Padding(
              padding: EdgeInsets.fromLTRB(AppSpacing.sheetGutter,
                  locked || guarded ? 16 : 0, AppSpacing.sm, 4),
              child: Row(children: [
                Expanded(
                    child: Semantics(
                        header: true,
                        child: Text(title,
                            style: Theme.of(context).textTheme.titleLarge))),
                if (action != null) Builder(builder: action),
                if (locked)
                  const SizedBox(height: 44)
                else
                  IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.maybePop(context),
                      icon: const ReferenceIcon('x', size: 18)),
              ]));
          final content = SafeArea(
              top: false,
              child: Padding(
                  padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    header,
                    if (tall)
                      Expanded(child: body)
                    else
                      Flexible(
                          child: scrolls
                              ? SingleChildScrollView(
                                  padding: padding, child: body)
                              : Padding(padding: padding, child: body)),
                  ])));
          return Semantics(
              namesRoute: true,
              label: title,
              explicitChildNodes: true,
              child: tall
                  ? SizedBox(height: media.size.height * .85, child: content)
                  : content);
        });

/// One choice in a menu or an options sheet.
class NotedOption<T> {
  const NotedOption(this.value, this.label,
      {this.icon,
      this.detail,
      this.selected,
      this.danger = false,
      this.enabled = true,
      this.gap = false});

  final T value;
  final String label;
  final String? icon, detail;

  /// Set for a choice, where one option is the current one.
  final bool? selected;
  final bool danger, enabled;

  /// Starts a new group in a menu.
  final bool gap;

  NotedOption<T> marked(bool selected) => NotedOption(value, label,
      icon: icon,
      detail: detail,
      selected: selected,
      danger: danger,
      enabled: enabled);
}

/// A sheet with a few actions or choices. Returns the one that was tapped.
/// For a button that stays on screen, use [NotedMenuButton].
Future<NotedOption<T>?> showNotedOptions<T>(
  BuildContext context, {
  required String title,
  required List<NotedOption<T>> options,
  String? message,
}) =>
    showNotedSheet<NotedOption<T>>(context,
        title: title,
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, 12),
        builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (message != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(message,
                            style: Theme.of(context).textTheme.bodyMedium)),
                  for (final option in options)
                    NotedRow(
                        title: option.label,
                        subtitle: option.detail,
                        leading: option.icon == null
                            ? null
                            : ReferenceIcon(option.icon!,
                                color: option.danger && option.enabled
                                    ? Theme.of(context).colorScheme.error
                                    : null),
                        selected: option.selected,
                        chevron: false,
                        danger: option.danger,
                        enabled: option.enabled,
                        onTap: option.enabled
                            ? () => Navigator.pop(context, option)
                            : null),
                ]));

/// A button that opens a small menu next to itself.
class NotedMenuButton<T> extends StatelessWidget {
  const NotedMenuButton({
    super.key,
    required this.tooltip,
    required this.options,
    required this.onSelected,
    this.icon = 'more',
    this.enabled = true,
    this.quiet = false,
  });

  final String tooltip;
  final List<NotedOption<T>> options;
  final ValueChanged<T> onSelected;
  final String icon;
  final bool enabled;

  /// Smaller and grey, beside something to read.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<NotedOption<T>>(
        tooltip: tooltip,
        enabled: enabled,
        icon: ReferenceIcon(icon,
            size: quiet ? 17 : 20,
            color: quiet ? scheme.onSurfaceVariant : null),
        onSelected: (option) => onSelected(option.value),
        itemBuilder: (_) => [
              for (final option in options) ...[
                if (option.gap) const PopupMenuDivider(),
                PopupMenuItem(
                    value: option,
                    enabled: option.enabled,
                    child: Semantics(
                        selected: option.selected,
                        child: Row(children: [
                          if (option.icon != null) ...[
                            ReferenceIcon(option.icon!,
                                size: 18,
                                color: option.danger ? scheme.error : null),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                              child: Text(option.label,
                                  style: !option.danger
                                      ? null
                                      : TextStyle(color: scheme.error))),
                          if (option.selected == true) ...[
                            const SizedBox(width: 12),
                            ReferenceIcon('check',
                                size: 16, color: scheme.primary),
                          ],
                        ]))),
              ],
            ]);
  }
}

/// Asks before something that cannot be undone, or that takes access away
/// from other people. Say what is lost. For everything else act right away
/// and offer Undo through [notedToast].
Future<bool> notedConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async =>
    await showDialog<bool>(
        context: context,
        // Near the thumb, and still a dialog: it can also cover a sheet.
        builder: (context) => Dialog(
            alignment: Alignment.bottomCenter,
            insetPadding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                          header: true,
                          namesRoute: true,
                          child: Text(title,
                              style: Theme.of(context).textTheme.titleLarge)),
                      const SizedBox(height: 8),
                      Text(message,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant)),
                      const SizedBox(height: 20),
                      NotedButton(confirmLabel,
                          kind: destructive
                              ? NotedButtonKind.danger
                              : NotedButtonKind.primary,
                          onPressed: () => Navigator.pop(context, true)),
                      const SizedBox(height: 4),
                      NotedButton(cancelLabel,
                          kind: NotedButtonKind.quiet,
                          onPressed: () => Navigator.pop(context, false)),
                    ])))) ??
    false;

/// A short message at the bottom, with Undo or another action.
///
/// It replaces the one before it and always times out, also with a screen
/// reader. Over an open sheet or dialog it is drawn on top; an ordinary
/// snack bar would be hidden behind it.
void notedToast(BuildContext context, String text,
    {VoidCallback? undo, String? actionLabel, VoidCallback? onAction}) {
  final label = undo != null ? 'Undo' : actionLabel;
  final action = undo ?? onAction;
  final duration = Duration(milliseconds: label == null ? 2400 : 4500);
  _covering?.call();
  final route = ModalRoute.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null ||
      // A page or sheet that was just closed no longer covers anything.
      (route != null &&
          route.isActive &&
          (route is PopupRoute || !route.isCurrent))) {
    _toastOnTop(context, text, duration, label, action);
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        content: Text(text),
        duration: duration,
        persist: false,
        action: label == null
            ? null
            : SnackBarAction(label: label, onPressed: action!)));
}

/// Removes the toast that is drawn over a sheet, if there is one.
VoidCallback? _covering;

void _toastOnTop(BuildContext context, String text, Duration duration,
    String? label, VoidCallback? action) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  late final Timer timer;
  void close() {
    timer.cancel();
    _covering = null;
    entry
      ..remove()
      ..dispose();
  }

  entry = OverlayEntry(builder: (context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    return Positioned(
        left: 16,
        right: 16,
        bottom: 16 + max(media.viewInsets.bottom, media.padding.bottom),
        child: Semantics(
            liveRegion: true,
            child: Material(
                color: theme.snackBarTheme.backgroundColor,
                shape: theme.snackBarTheme.shape,
                elevation: 6,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(children: [
                          Expanded(
                              child: Text(text,
                                  style: theme.snackBarTheme.contentTextStyle)),
                          if (label != null)
                            TextButton(
                                onPressed: () {
                                  close();
                                  action?.call();
                                },
                                style: TextButton.styleFrom(
                                    foregroundColor:
                                        theme.snackBarTheme.actionTextColor),
                                child: Text(label)),
                        ]))))));
  });
  timer = Timer(duration, close);
  _covering = close;
  overlay.insert(entry);
}
