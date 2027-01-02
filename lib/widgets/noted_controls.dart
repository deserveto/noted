import 'package:flutter/material.dart';

import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import 'noted_popups.dart';
import 'reference_icon.dart';

/// Primary is the one main action of a screen or sheet. Danger is for what
/// cannot be undone.
enum NotedButtonKind { primary, secondary, quiet, danger }

class NotedButton extends StatelessWidget {
  const NotedButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = NotedButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final NotedButtonKind kind;
  final String? icon;

  /// Shows progress in place of the icon and ignores taps.
  final bool busy;

  /// Fills the width. Turn off inside a row.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pressed = busy ? null : onPressed;
    final size = Size(expand ? double.infinity : 48, expand ? 52 : 48);
    final content = Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (busy) ...[
            Builder(
                builder: (context) => SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: IconTheme.of(context).color))),
            const SizedBox(width: 10),
          ] else if (icon != null) ...[
            Builder(
                builder: (context) => ReferenceIcon(icon!,
                    size: 18, color: IconTheme.of(context).color)),
            const SizedBox(width: 8),
          ],
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ]);
    return switch (kind) {
      NotedButtonKind.primary => FilledButton(
          onPressed: pressed,
          style: FilledButton.styleFrom(minimumSize: size),
          child: content),
      NotedButtonKind.danger => FilledButton(
          onPressed: pressed,
          style: FilledButton.styleFrom(
              minimumSize: size,
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError),
          child: content),
      NotedButtonKind.secondary => OutlinedButton(
          onPressed: pressed,
          style: OutlinedButton.styleFrom(minimumSize: size),
          child: content),
      NotedButtonKind.quiet => TextButton(
          onPressed: pressed,
          style: TextButton.styleFrom(minimumSize: size),
          child: content),
    };
  }
}

/// A small button that stays in the background, for what you can do next with
/// something you are reading. [filled] marks the one that fits best.
class NotedPill extends StatelessWidget {
  const NotedPill(this.label,
      {super.key, required this.onPressed, this.filled = false, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final bool filled;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fill = AppColors.noteColorFor(theme.brightness, 2);
    return TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
            // 34 high to look at, 44 to tap.
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: const VisualDensity(vertical: -1),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            shape: const StadiumBorder(),
            side: filled
                ? BorderSide.none
                : BorderSide(color: theme.dividerColor),
            backgroundColor: filled ? fill : null,
            disabledBackgroundColor: filled ? fill.withValues(alpha: .5) : null,
            foregroundColor: scheme.onSurface,
            disabledForegroundColor: scheme.onSurfaceVariant,
            textStyle: theme.textTheme.labelLarge?.copyWith(
                fontSize: 13.5,
                fontWeight: filled ? FontWeight.w600 : FontWeight.w500)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Builder(
                builder: (context) => ReferenceIcon(icon!,
                    size: 14, color: IconTheme.of(context).color)),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(label)),
        ]));
  }
}

/// A round check for something to finish. It fills with a tick.
class NotedCheck extends StatelessWidget {
  const NotedCheck(
      {super.key,
      required this.value,
      required this.label,
      required this.onChanged});
  final bool value;

  /// What gets finished, for a screen reader.
  final String label;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final tap = onChanged == null ? null : () => onChanged!(!value);
    final time = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
        container: true,
        checked: value,
        enabled: tap != null,
        label: label,
        onTap: tap,
        excludeSemantics: true,
        child: InkResponse(
            onTap: tap,
            radius: 22,
            child: SizedBox(
                width: 44,
                height: 48,
                child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AnimatedContainer(
                        duration: time,
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: value
                                ? scheme.primary
                                : scheme.primary.withValues(alpha: 0),
                            border: Border.all(
                                width: 2,
                                color: value
                                    ? scheme.primary
                                    : dark
                                        ? AppColors.darkControlOutline
                                        : AppColors.controlOutline)),
                        child: AnimatedScale(
                            duration: time,
                            curve: Curves.easeOutBack,
                            scale: value ? 1 : 0,
                            child: ReferenceIcon('check',
                                size: 14, color: scheme.onPrimary)))))));
  }
}

/// A first step to choose from, side by side with others: an icon and a name.
class NotedTile extends StatelessWidget {
  const NotedTile(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap});
  final String icon, label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
        color: theme.colorScheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: AppRadii.surfaceAll,
            side: BorderSide(color: theme.dividerColor)),
        child: Semantics(
            button: true,
            child: InkWell(
                onTap: onTap,
                child: Container(
                    constraints: const BoxConstraints(minHeight: 54),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(children: [
                      ReferenceIcon(icon,
                          size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                          child:
                              Text(label, style: theme.textTheme.titleSmall)),
                    ])))));
  }
}

/// A labelled text field. The label sits above it and never moves.
class NotedField extends StatefulWidget {
  const NotedField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.error,
    this.labelAction,
    this.secret = false,
    this.autofocus = false,
    this.autocorrect = true,
    this.enabled,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.keyboardType,
    this.autofillHints,
    this.textInputAction,
    this.validator,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController? controller;
  final String label;
  final String? hint, helper, error;

  /// Sits at the end of the label line, such as "Forgot password?".
  final Widget? labelAction;

  /// A password: hidden, with an eye button to check it.
  final bool secret;
  final bool autofocus, autocorrect;
  final bool? enabled;
  final int? minLines;
  final int maxLines;

  /// The limit. The count appears only when it is close.
  final int? maxLength;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged, onSubmitted;

  @override
  State<NotedField> createState() => _NotedFieldState();
}

class _NotedFieldState extends State<NotedField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (widget.labelAction == null)
        ExcludeSemantics(child: NotedLabel(widget.label))
      else
        SizedBox(
            width: double.infinity,
            // Takes two lines instead of squeezing the label.
            child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ExcludeSemantics(child: NotedLabel(widget.label)),
                  // Aligns the action's text, not its tap area, with the
                  // field's edge.
                  Transform.translate(
                      offset: const Offset(12, 0), child: widget.labelAction),
                ])),
      SizedBox(height: widget.labelAction == null ? 6 : 0),
      Semantics(
          label: widget.label,
          child: TextFormField(
              controller: widget.controller,
              enabled: widget.enabled,
              autofocus: widget.autofocus,
              keyboardType: widget.keyboardType,
              obscureText: widget.secret && _hidden,
              enableSuggestions: !widget.secret,
              autocorrect: widget.autocorrect && !widget.secret,
              minLines: widget.minLines,
              maxLines: widget.maxLines,
              maxLength: widget.maxLength,
              buildCounter: (_,
                      {required currentLength,
                      required isFocused,
                      required maxLength}) =>
                  maxLength == null || currentLength < maxLength * .9
                      ? null
                      : Text('$currentLength/$maxLength',
                          style: theme.textTheme.bodySmall),
              validator: widget.validator,
              onChanged: widget.onChanged,
              autofillHints: widget.autofillHints,
              textInputAction: widget.textInputAction,
              onFieldSubmitted: widget.onSubmitted,
              style: theme.textTheme.bodyLarge,
              decoration: InputDecoration(
                  hintText: widget.hint,
                  helperText: widget.helper,
                  errorText: widget.error,
                  errorMaxLines: 3,
                  suffixIcon: !widget.secret
                      ? null
                      : IconButton(
                          tooltip: _hidden ? 'Show password' : 'Hide password',
                          onPressed: () => setState(() => _hidden = !_hidden),
                          icon: ReferenceIcon(_hidden ? 'eye' : 'eyeOff',
                              size: 18,
                              color: theme.colorScheme.onSurfaceVariant)))))
    ]);
  }
}

/// The label above a field or a group of choices.
class NotedLabel extends StatelessWidget {
  const NotedLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(text,
      style: Theme.of(context)
          .textTheme
          .bodyMedium
          ?.copyWith(fontWeight: FontWeight.w500));
}

/// The one search field, with a clear button while it has text.
class NotedSearchField extends StatelessWidget {
  const NotedSearchField({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    this.action,
  });

  final TextEditingController controller;
  final String label;

  /// Sits at the end of the field, such as a filter button.
  final Widget? action;

  /// Called with an empty text when the field is cleared.
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
              hintText: label,
              prefixIcon: const Padding(
                  padding: EdgeInsets.all(14),
                  child: ReferenceIcon('search', size: 18)),
              suffixIcon: value.text.isEmpty && action == null
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      if (value.text.isNotEmpty)
                        IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              controller.clear();
                              onChanged('');
                            },
                            icon: const ReferenceIcon('x', size: 18)),
                      if (action != null) action!,
                    ]))));
}

/// Looks like a field and opens a sheet to choose from.
class NotedPickerField<T> extends StatelessWidget {
  const NotedPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<NotedOption<T>> options;

  /// Null shows the value without letting it change.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final current =
        options.where((option) => option.value == value).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ExcludeSemantics(child: NotedLabel(label)),
      const SizedBox(height: 6),
      Semantics(
          button: true,
          enabled: onChanged != null,
          label: label,
          value: current?.label,
          excludeSemantics: true,
          onTap: onChanged == null ? null : () => _pick(context),
          child: InkWell(
              borderRadius: AppRadii.controlAll,
              onTap: onChanged == null ? null : () => _pick(context),
              child: InputDecorator(
                  decoration: InputDecoration(
                      enabled: onChanged != null,
                      suffixIcon: const Padding(
                          padding: EdgeInsets.all(14),
                          child: ReferenceIcon('chevronDown', size: 16))),
                  child: Text(current?.label ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge)))),
    ]);
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showNotedOptions<T>(context, title: label, options: [
      for (final option in options) option.marked(option.value == value)
    ]);
    if (picked != null) onChanged?.call(picked.value);
  }
}

enum NotedTone { neutral, good, danger }

/// A small label. With [onTap] it is a filter or choice, with [onRemove] a
/// filter that is on, and with neither a plain badge.
class NotedChip extends StatelessWidget {
  const NotedChip(
    this.label, {
    super.key,
    this.selected = false,
    this.onTap,
    this.onRemove,
    this.caret = false,
    this.leading,
    this.tone = NotedTone.neutral,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap, onRemove;

  /// Shows that tapping opens a list.
  final bool caret;
  final Widget? leading;
  final NotedTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (onTap == null && onRemove == null) {
      final (fill, ink) = switch (tone) {
        NotedTone.neutral => (scheme.surfaceContainerHighest, scheme.onSurface),
        NotedTone.good => (
            AppColors.noteColorFor(theme.brightness, 2),
            scheme.onSurface
          ),
        NotedTone.danger => (scheme.errorContainer, scheme.onErrorContainer),
      };
      return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
              color: fill, borderRadius: BorderRadius.circular(AppRadii.pill)),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: ink)));
    }
    final ink = selected ? theme.scaffoldBackgroundColor : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: OutlinedButton(
        onPressed: onTap ?? onRemove,
        style: OutlinedButton.styleFrom(
            backgroundColor: selected ? scheme.onSurface : scheme.surface,
            foregroundColor: ink,
            side: BorderSide(
                color: selected ? scheme.onSurface : theme.dividerColor),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            minimumSize: const Size(44, 44),
            textStyle: theme.textTheme.labelSmall?.copyWith(fontSize: 13)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (caret || onRemove != null) ...[
            const SizedBox(width: 6),
            Semantics(
                label: onRemove == null ? null : 'Remove',
                child: ReferenceIcon(onRemove == null ? 'chevronDown' : 'x',
                    size: 13, color: ink)),
          ],
        ]),
      ),
    );
  }
}

enum _StatusKind { loading, empty, error, notice }

/// What a screen shows in place of, or above, its content.
class NotedStatus extends StatelessWidget {
  /// Waiting, with nothing to show yet. Keep old content on a refresh.
  const NotedStatus.loading(String label, {super.key})
      : _kind = _StatusKind.loading,
        title = label,
        message = null,
        actionLabel = null,
        onAction = null,
        secondLabel = null,
        onSecond = null,
        danger = false;

  /// Nothing here. Add a message only when it tells what to do.
  const NotedStatus.empty(String this.title,
      {super.key, this.message, this.actionLabel, this.onAction})
      : _kind = _StatusKind.empty,
        secondLabel = null,
        onSecond = null,
        danger = false;

  const NotedStatus.error(String this.message,
      {super.key, VoidCallback? onRetry})
      : _kind = _StatusKind.error,
        title = null,
        actionLabel = onRetry == null ? null : 'Retry',
        onAction = onRetry,
        secondLabel = null,
        onSecond = null,
        danger = true;

  /// Something worth knowing about the page as a whole.
  const NotedStatus.notice(String this.message,
      {super.key,
      this.actionLabel,
      this.onAction,
      this.secondLabel,
      this.onSecond,
      this.danger = false})
      : _kind = _StatusKind.notice,
        title = null;

  final _StatusKind _kind;
  final String? title, message, actionLabel, secondLabel;
  final VoidCallback? onAction, onSecond;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    switch (_kind) {
      case _StatusKind.loading:
        return Padding(
            padding: const EdgeInsets.all(AppSpacing.xxl),
            child: Center(
                child: CircularProgressIndicator(semanticsLabel: title)));
      case _StatusKind.empty:
        return Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg, vertical: 40),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(title!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium),
              if (message != null) ...[
                const SizedBox(height: 4),
                Text(message!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: scheme.onSurfaceVariant)),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: 20),
                FilledButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ]));
      case _StatusKind.error:
      case _StatusKind.notice:
        return Semantics(
            liveRegion: true,
            child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                constraints: const BoxConstraints(minHeight: 48),
                decoration: BoxDecoration(
                    color: danger
                        ? scheme.errorContainer
                        : scheme.surfaceContainerHighest,
                    borderRadius: AppRadii.controlAll),
                child: Row(children: [
                  Expanded(
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(message!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                  color: danger
                                      ? scheme.onErrorContainer
                                      : scheme.onSurface)))),
                  for (final (label, run) in [
                    (secondLabel, onSecond),
                    (actionLabel, onAction)
                  ])
                    if (label != null)
                      TextButton(
                          onPressed: run,
                          style: TextButton.styleFrom(
                              foregroundColor: danger
                                  ? scheme.onErrorContainer
                                  : scheme.onSurface),
                          child: Text(label)),
                  if (actionLabel == null) const SizedBox(width: 10),
                ])));
    }
  }
}
