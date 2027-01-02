import 'package:flutter/material.dart';

import '../utils/app_tokens.dart';
import 'noted_controls.dart';
import 'noted_popups.dart';
import 'pen_line.dart';
import 'reference_icon.dart';

/// A screen. The title appears once, large, where the content starts. When it
/// scrolls away the bar shows it instead.
class NotedPage extends StatefulWidget {
  const NotedPage({
    super.key,
    required this.title,
    this.actions = const [],
    this.children,
    this.body,
    this.titleInBody = false,
    this.smallTitle = false,
    this.onRefresh,
    this.padding =
        const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, AppSpacing.gutter, 40),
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
        titleInBody = true,
        smallTitle = false,
        onRefresh = null;

  final String title;
  final List<Widget> actions;

  /// The page as a scrolling list, with its gutters.
  final List<Widget>? children;

  /// The page as one widget that lays itself out.
  final Widget? body;

  /// True when [body] starts with a [NotedTitle] of its own, so that the title
  /// scrolls with it. Otherwise it stands still above the body.
  final bool titleInBody;

  /// Keeps the title in the bar, for a page whose content has a larger one.
  final bool smallTitle;
  final Future<void> Function()? onRefresh;
  final EdgeInsets padding;
  final bool _tab;

  @override
  State<NotedPage> createState() => _NotedPageState();
}

class _NotedPageState extends State<NotedPage> {
  bool _scrolled = false;

  bool _onScroll(ScrollNotification scroll) {
    if (scroll.depth != 0 || scroll.metrics.axis != Axis.vertical) return false;
    final scrolled = scroll.metrics.pixels > 44;
    if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final page = widget;
    final large = !page.smallTitle;
    Widget content = page.body ??
        ListView(
            physics: page.onRefresh == null
                ? null
                : const AlwaysScrollableScrollPhysics(),
            padding: page.padding,
            children: [
              if (page._tab)
                NotedHeading(page.title, actions: page.actions)
              else
                NotedTitle(page.title),
              ...page.children!,
            ]);
    if (page.onRefresh != null) {
      content = RefreshIndicator(onRefresh: page.onRefresh!, child: content);
    }
    content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
            child: content));
    if (page._tab) return SafeArea(bottom: false, child: content);
    final still = large && page.body != null && !page.titleInBody;
    if (still) {
      content = Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                        padding: AppSpacing.page,
                        child: NotedTitle(page.title)),
                    Expanded(child: content),
                  ])));
    }
    final theme = Theme.of(context).textTheme;
    return Scaffold(
        appBar: AppBar(
            titleSpacing: Navigator.maybeOf(context)?.canPop() ?? false
                ? null
                : AppSpacing.gutter,
            title: still || (large && !_scrolled)
                ? null
                : Text(page.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    // A long name keeps its words on two smaller lines.
                    style: large || page.title.length > 24
                        ? theme.titleMedium
                        : theme.titleLarge),
            actions: [...page.actions, const SizedBox(width: AppSpacing.sm)]),
        body: SafeArea(
            top: false,
            child: !large
                ? content
                : NotificationListener<ScrollNotification>(
                    onNotification: _onScroll, child: content)));
  }
}

/// The large title of an opened page.
class NotedTitle extends StatelessWidget {
  const NotedTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: Semantics(
          header: true,
          child: Text(title,
              style: Theme.of(context)
                  .textTheme
                  .headlineMedium
                  ?.copyWith(fontSize: title.length > 24 ? 25 : 30))));
}

/// A tab's large title with its actions on the same line.
class NotedHeading extends StatelessWidget {
  const NotedHeading(this.title, {super.key, this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
            child: Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.headlineMedium))),
        if (actions.isNotEmpty)
          // The icons, not their tap areas, meet the edge.
          Transform.translate(
              offset: const Offset(12, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: actions)),
      ]);
}

/// A titled group: rows on the page with a hairline between them, or any
/// [child].
///
/// [boxed] puts the [child] on its own surface. Use it for something to fill
/// in, not for lists. A section without rows and child is only its title.
class NotedSection extends StatelessWidget {
  const NotedSection({
    super.key,
    this.title,
    this.action,
    this.onAction,
    this.children,
    this.child,
    this.boxed = false,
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
          if (i > 0) const Divider(height: 1),
          row,
        ],
      ]);
    }
    if (content != null && boxed && rows == null) {
      final theme = Theme.of(context);
      content = Material(
          color: theme.colorScheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: AppRadii.surfaceAll,
              side: BorderSide(color: theme.dividerColor)),
          child: Padding(padding: padding, child: content));
    }
    if (title == null) return content ?? const SizedBox.shrink();
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_header(context), if (content != null) content]);
  }

  Widget _header(BuildContext context) {
    final heading = Semantics(
        header: true,
        child: Text(title!, style: Theme.of(context).textTheme.titleSmall));
    return Padding(
        // The action's tap area already leaves space around the title.
        padding: action == null
            ? EdgeInsets.only(top: 26, bottom: children == null ? 10 : 2)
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
    this.valueColor,
    this.strong = false,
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
        enabled = true,
        valueColor = null,
        strong = false;

  final String title;

  /// Crosses the title out when true. Leave null for rows that are not done
  /// or open.
  final bool? struck;
  final String? subtitle;
  final Color? subtitleColor;
  final int subtitleLines;
  final Widget? leading;
  final Widget? trailing;

  /// A short detail at the end of the line: the current choice, a date.
  final String? value;
  final Color? valueColor;

  /// For a name that carries the row, such as an organization.
  final bool strong;
  final VoidCallback? onTap;
  final bool chevron;

  /// Shows a check when true. Leave null for rows that are not a choice.
  final bool? selected;
  final bool danger;
  final bool enabled;
  final bool? _on;
  final ValueChanged<bool>? _onChanged;

  static const _padding = EdgeInsets.symmetric(vertical: 3);

  /// A button's sign or word meets the edge, not its tap area.
  Widget? get _end => trailing is NotedMenuButton ||
          trailing is IconButton ||
          trailing is TextButton
      ? Transform.translate(offset: const Offset(12, 0), child: trailing)
      : trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodyLarge?.copyWith(
        fontSize: 16,
        height: 1.35,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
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
            style: theme.textTheme.bodySmall
                ?.copyWith(fontSize: 13, color: subtitleColor));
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
        contentPadding: _padding,
        // A check brings its own space. Every title then starts at 44.
        horizontalTitleGap: leading is NotedCheck ? 0 : 12,
        minVerticalPadding: 7,
        minTileHeight: 54,
        minLeadingWidth: 32,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: leading,
        title: heading,
        subtitle: detail,
        trailing: _end ??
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
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 13,
                                        color: valueColor,
                                        fontWeight: valueColor == null
                                            ? null
                                            : FontWeight.w600))),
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

/// The one thing to do about a row, as a word at its end: Review, Accept.
class NotedRowAction extends StatelessWidget {
  const NotedRowAction(this.label,
      {super.key, required this.onPressed, this.semanticLabel});
  final String label;
  final String? semanticLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
          padding: const EdgeInsetsDirectional.only(start: 12),
          textStyle: Theme.of(context)
              .textTheme
              .labelLarge
              ?.copyWith(fontWeight: FontWeight.w600)),
      child: Text(label, semanticsLabel: semanticLabel));
}
