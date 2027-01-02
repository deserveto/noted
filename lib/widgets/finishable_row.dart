import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/app_tokens.dart';
import '../utils/error_messages.dart';
import 'noted_ui.dart';

/// Saves whether a task is done. [leaving] is true when its row is about to
/// fold away, so lists wait for that before they reload.
typedef SetDone = Future<void> Function(bool done, {required bool leaving});

/// A task that can be finished where it stands.
///
/// The check answers at once: the title is crossed out while the change is
/// saved, and comes back if that fails. In a list of open tasks ([leaves]) the
/// row then folds away, and Undo brings it back.
class FinishableRow extends StatefulWidget {
  const FinishableRow({
    super.key,
    required this.title,
    this.subtitle,
    this.due,
    this.who,
    required this.completed,
    required this.onTap,
    required this.setDone,
    this.overdue = false,
    this.leaves = false,
  });

  final String title;
  final String? subtitle;

  /// When it is due, at the end of the line. Gone once the task is done.
  final String? due;

  /// The picture of the person who does it.
  final Widget? who;
  final bool completed, overdue, leaves;
  final VoidCallback? onTap;

  /// Null when this person may not finish the task. It then has no check.
  final SetDone? setDone;

  /// How long a finished row stays, so its stroke can be seen.
  static const linger = Duration(milliseconds: 700);

  @override
  State<FinishableRow> createState() => _FinishableRowState();
}

class _FinishableRowState extends State<FinishableRow> {
  late bool _done = widget.completed;
  bool _gone = false, _saving = false;
  Timer? _fold;

  @override
  void didUpdateWidget(FinishableRow old) {
    super.didUpdateWidget(old);
    // What the server says wins, except over a change still on its way.
    if (!_saving && old.completed != widget.completed) _done = widget.completed;
  }

  @override
  void dispose() {
    _fold?.cancel();
    super.dispose();
  }

  Future<void> _set(bool done) async {
    final save = widget.setDone;
    if (save == null || _saving) return;
    final page = Navigator.of(context).context;
    HapticFeedback.lightImpact();
    setState(() {
      _done = done;
      _saving = true;
    });
    final started = DateTime.now();
    try {
      await save(done, leaving: done && widget.leaves);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _done = !done;
        _saving = false;
      });
      notedToast(
          context,
          friendlyError(error,
              fallback: 'Couldn’t change this task. Try again.'));
      return;
    }
    if (done && page.mounted) {
      notedToast(page, 'Task finished', undo: () => _undo(page, save));
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!done || !widget.leaves) return;
    final shown = DateTime.now().difference(started);
    _fold = Timer(
        shown >= FinishableRow.linger
            ? Duration.zero
            : FinishableRow.linger - shown, () {
      if (mounted && _done) setState(() => _gone = true);
    });
  }

  /// Works after the row is gone too: the list reloads and shows it again.
  Future<void> _undo(BuildContext page, SetDone save) async {
    _fold?.cancel();
    if (mounted) {
      setState(() {
        _done = false;
        _gone = false;
      });
    }
    try {
      await save(false, leaving: false);
    } catch (_) {
      if (mounted) setState(() => _done = true);
      if (page.mounted) notedToast(page, 'Couldn’t undo. Open the task.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final time = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.standard;
    return IgnorePointer(
        ignoring: _gone,
        child: ExcludeSemantics(
            excluding: _gone,
            child: ClipRect(
                child: AnimatedAlign(
                    duration: time,
                    curve: Curves.easeInOutCubic,
                    alignment: Alignment.bottomCenter,
                    heightFactor: _gone ? 0 : 1,
                    child: AnimatedOpacity(
                        duration: time,
                        opacity: _gone ? 0 : 1,
                        child: _row(context))))));
  }

  /// Large text needs the whole line for the title, so the date goes below.
  bool get _large => MediaQuery.textScalerOf(context).scale(10) > 13;

  Widget _row(BuildContext context) => NotedRow(
      title: widget.title,
      struck: _done,
      subtitle: [
        if (_large && !_done && widget.due != null) widget.due!,
        if (widget.subtitle?.isNotEmpty ?? false) widget.subtitle!,
      ].join(' · '),
      subtitleColor: _large && widget.overdue && !_done
          ? Theme.of(context).colorScheme.error
          : null,
      leading: widget.setDone == null
          ? null
          : NotedCheck(
              value: _done, label: 'Finish ${widget.title}', onChanged: _set),
      trailing: (widget.due == null || _large) && widget.who == null
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.due != null && !_done && !_large) _due(context),
              if (widget.who != null) ...[
                const SizedBox(width: 10),
                widget.who!
              ],
            ]),
      chevron: false,
      onTap: widget.onTap);

  Widget _due(BuildContext context) {
    final theme = Theme.of(context);
    return Text(widget.due!,
        style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 13,
            color: widget.overdue ? theme.colorScheme.error : null,
            fontWeight: widget.overdue ? FontWeight.w600 : null));
  }
}
