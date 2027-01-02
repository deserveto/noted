import 'package:flutter/material.dart';

import '../utils/app_tokens.dart';
import 'pen_line.dart';
import 'reference_icon.dart';

/// A screen. The title appears once: in the app bar of a page you opened, or
/// large at the top of a tab ([NotedPage.tab]).
class NotedPage extends StatelessWidget {
  const NotedPage({
    super.key,
    required this.title,
    this.actions = const [],
    this.children,
    this.body,
    this.onRefresh,
    this.padding = const EdgeInsets.fromLTRB(
        AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
  })  : _tab = false,
        assert((children == null) != (body == null));

  /// A tab of the shell, which has its own Scaffold.
  const NotedPage.tab({
    super.key,
    required this.title,
    this.actions = const [],
    required List<Widget> this.children,
    this.padding =
        const EdgeInsets.fromLTRB(AppSpacing.gutter, 24, AppSpacing.gutter, 40),
  })  : _tab = true,
        body = null,
        onRefresh = null;

  final String title;
  final List<Widget> actions;

  /// The page as a scrolling list, with its gutters.
  final List<Widget>? children;

  /// The page as one widget that lays itself out.
  final Widget? body;
  final Future<void> Function()? onRefresh;
  final EdgeInsets padding;
  final bool _tab;

  @override
  Widget build(BuildContext context) {
    Widget content = body ??
        ListView(
            physics: onRefresh == null
                ? null
                : const AlwaysScrollableScrollPhysics(),
            padding: padding,
            children: [
              if (_tab) NotedHeading(title, actions: actions),
              ...children!,
            ]);
    if (onRefresh != null) {
      content = RefreshIndicator(onRefresh: onRefresh!, child: content);
    }
    content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
            child: content));
    if (_tab) return SafeArea(bottom: false, child: content);
    final theme = Theme.of(context).textTheme;
    return Scaffold(
        appBar: AppBar(
            titleSpacing: Navigator.maybeOf(context)?.canPop() ?? false
                ? null
                : AppSpacing.gutter,
            title: Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                // A long name keeps its words on two smaller lines.
                style:
                    title.length > 24 ? theme.titleMedium : theme.titleLarge),
            actions: [...actions, const SizedBox(width: AppSpacing.sm)]),
        body: SafeArea(top: false, child: content));
  }
}

/// A tab's large title with its actions on the same line.
class NotedHeading extends StatelessWidget {
  const NotedHeading(this.title, {super.key, this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child: Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.headlineMedium))),
        ...actions,
      ]);
}

/// A titled group: rows in one panel, or any [child].
///
/// Set [boxed] to false for content that brings its own surface, such as note
/// cards. A section without rows and child is only its title.
class NotedSection extends StatelessWidget {
  const NotedSection({
    super.key,
    this.title,
    this.action,
    this.onAction,
    this.children,
    this.child,
    this.boxed = true,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
  }) : assert(children == null || child == null);

  final String? title;
  final String? action;
  final VoidCallback? onAction;
  final List<Widget>? children;
  final Widget? child;
  final bool boxed;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final rows = children;
    Widget? content = child;
    if (rows != null && rows.isNotEmpty) {
      content = Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0 && boxed) const Divider(height: 1),
          row,
        ],
      ]);
    }
    if (content != null && boxed) {
      final theme = Theme.of(context);
      content = Material(
          color: theme.colorScheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: AppRadii.surfaceAll,
              side: BorderSide(color: theme.dividerColor)),
          child: rows == null
              ? Padding(padding: padding, child: content)
              : content);
    }
    if (title == null) return content ?? const SizedBox.shrink();
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_header(context), if (content != null) content]);
  }

  Widget _header(BuildContext context) {
    final heading = Semantics(
        header: true,
        child: Text(title!, style: Theme.of(context).textTheme.titleMedium));
    return Padding(
        // The action's tap area already leaves space around the title.
        padding: action == null
            ? const EdgeInsets.only(top: 28, bottom: 8)
            : const EdgeInsets.only(top: 16),
        child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: action == null ? 0 : 44),
            child: action == null
                ? heading
                // Wraps instead of squeezing the title at large text sizes.
                : Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                        heading,
                        Transform.translate(
                            // The words, not the tap area, meet the edge.
                            offset: const Offset(12, 0),
                            child: TextButton(
                                onPressed: onAction, child: Text(action!))),
                      ])));
  }
}

/// One line in a list. With [onTap] it shows a chevron, unless [chevron] is
/// false: use that for content (a task, a note) and for actions.
class NotedRow extends StatelessWidget {
  const NotedRow({
    super.key,
    required this.title,
    this.struck,
    this.subtitle,
    this.subtitleColor,
    this.subtitleLines = 3,
    this.leading,
    this.trailing,
    this.value,
    this.onTap,
    this.chevron = true,
    this.selected,
    this.danger = false,
    this.enabled = true,
  })  : _on = null,
        _onChanged = null;

  /// A setting that is on or off.
  const NotedRow.toggle({
    super.key,
    required this.title,
    this.subtitle,
    required bool on,
    required ValueChanged<bool>? onChanged,
  })  : _on = on,
        _onChanged = onChanged,
        struck = null,
        subtitleColor = null,
        subtitleLines = 3,
        leading = null,
        trailing = null,
        value = null,
        onTap = null,
        chevron = false,
        selected = null,
        danger = false,
        enabled = true;

  final String title;

  /// Crosses the title out when true. Leave null for rows that are not done
  /// or open.
  final bool? struck;
  final String? subtitle;
  final Color? subtitleColor;
  final int subtitleLines;
  final Widget? leading;
  final Widget? trailing;

  /// The current choice, shown before the chevron.
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;

  /// Shows a check when true. Leave null for rows that are not a choice.
  final bool? selected;
  final bool danger;
  final bool enabled;
  final bool? _on;
  final ValueChanged<bool>? _onChanged;

  static const _padding = EdgeInsets.symmetric(horizontal: 16, vertical: 4);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w500,
        color: !enabled
            ? scheme.onSurfaceVariant
            : danger
                ? scheme.error
                : scheme.onSurface);
    final heading = struck == null
        ? Text(title, style: style)
        : StruckText(title, struck: struck!, style: style);
    final detail = subtitle == null || subtitle!.isEmpty
        ? null
        : Text(subtitle!,
            maxLines: subtitleLines,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: subtitleColor));
    if (_on != null) {
      return SwitchListTile.adaptive(
          contentPadding: _padding,
          title: heading,
          subtitle: detail,
          value: _on,
          onChanged: _onChanged);
    }
    final next = onTap != null && chevron && selected == null;
    return Semantics(
      selected: selected,
      child: ListTile(
        enabled: enabled,
        // A checkbox brings its own space around it.
        contentPadding: leading is Checkbox
            ? const EdgeInsets.fromLTRB(4, 4, 16, 4)
            : _padding,
        horizontalTitleGap: leading is Checkbox ? 4 : null,
        minVerticalPadding: 10,
        minLeadingWidth: 0,
        leading: leading,
        title: heading,
        subtitle: detail,
        trailing: trailing ??
            (selected == true
                ? ReferenceIcon('check', size: 18, color: scheme.primary)
                : value == null && !next
                    ? null
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 170),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (value != null)
                            Flexible(
                                child: Text(value!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall)),
                          if (value != null && next) const SizedBox(width: 6),
                          if (next)
                            ReferenceIcon('next',
                                size: 16, color: scheme.onSurfaceVariant),
                        ]))),
        onTap: onTap,
      ),
    );
  }
}
