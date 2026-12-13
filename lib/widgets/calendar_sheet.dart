import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

Future<({DateTime date, bool edited})?> showNotedCalendar(
        BuildContext context, DateTime initial,
        {bool allowFilter = false}) =>
    notedSheet<({DateTime date, bool edited})>(context,
        label: 'Calendar',
        tall: true,
        builder: (_) =>
            CalendarSheet(initial: initial, allowFilter: allowFilter));

class CalendarSheet extends StatefulWidget {
  const CalendarSheet(
      {super.key,
      required this.initial,
      this.today,
      this.allowFilter = false});
  final DateTime? today;
  final DateTime initial;
  final bool allowFilter;
  @override
  State<CalendarSheet> createState() => _CalendarSheetState();
}

class _CalendarSheetState extends State<CalendarSheet> {
  late DateTime _month, _selected;
  bool _edited = false;
  final _days = <String, FocusNode>{};
  DateTime? _focused;

  DateTime _dateOf(NoteModel note) => _edited ? note.updatedAt : note.createdAt;
  @override
  void dispose() {
    for (final node in _days.values) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !_days.values.any((n) => n.hasFocus)) {
      return KeyEventResult.ignored;
    }
    final shift = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp => -7,
      LogicalKeyboardKey.arrowDown => 7,
      _ => 0,
    };
    if (shift == 0) return KeyEventResult.ignored;
    final base = _focused ?? _selected;
    final next = DateTime(base.year, base.month, base.day + shift);
    _pick(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _days[dayKey(next)]?.requestFocus();
    });
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    _selected = widget.initial;
    _month = DateTime(_selected.year, _selected.month);
  }

  void _pick(DateTime d) => setState(() {
        _selected = d;
        _month = DateTime(d.year, d.month);
      });
  @override
  Widget build(BuildContext context) {
    final notes = context.watch<NoteViewModel>().notes;
    final monday =
        context.watch<SettingsViewModel>().settings.weekStart == 'mon';
    final now = widget.today ?? DateTime.now(), theme = Theme.of(context);
    final offset = monday ? (_month.weekday - 1) % 7 : _month.weekday % 7;
    final count = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((offset + count) / 7).ceil().clamp(4, 6);
    final start = DateTime(_month.year, _month.month, 1 - offset);
    final days = List.generate(7, (i) => start.add(Duration(days: i)));
    final monthNotes = notes
        .where((n) =>
            _dateOf(n).year == _month.year &&
            _dateOf(n).month == _month.month)
        .toList();
    final active = monthNotes.map((n) => dayKey(_dateOf(n))).toSet().length;
    final dayNotes = notes
        .where((n) => sameDay(_dateOf(n), _selected))
        .toList()
      ..sort((a, b) => _dateOf(b).compareTo(_dateOf(a)));
    return Focus(
        onKeyEvent: _key,
        child: SingleChildScrollView(
            child: Column(children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, 12, 12),
              child: Row(children: [
                Expanded(
                    child: Semantics(
                        liveRegion: true,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                  TextSpan(
                                      text:
                                          '${DateFormat.MMMM().format(_month)} ',
                                      children: [
                                        TextSpan(
                                            text: '${_month.year}',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w400,
                                                color: theme.colorScheme
                                                    .onSurfaceVariant))
                                      ]),
                                  style: theme.textTheme.titleLarge),
                              Text(
                                  '${pluralize(monthNotes.length, 'note')} · ${pluralize(active, 'active day')}',
                                  style: theme.textTheme.bodySmall)
                            ]))),
                if (!sameDay(_selected, now) ||
                    _month.month != now.month ||
                    _month.year != now.year)
                  TextButton(
                      onPressed: () => _pick(now), child: const Text('Today')),
                IconButton(
                    tooltip: 'Previous month',
                    onPressed: () => setState(
                        () => _month = DateTime(_month.year, _month.month - 1)),
                    icon: const ReferenceIcon('back', size: 18)),
                IconButton(
                    tooltip: 'Next month',
                    onPressed: () => setState(
                        () => _month = DateTime(_month.year, _month.month + 1)),
                    icon: const ReferenceIcon('next', size: 18)),
              ])),
          const SizedBox(height: 8),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
              child: Row(children: [
                Expanded(
                    child: Text('Show notes by',
                        style: theme.textTheme.labelLarge)),
                SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Created')),
                      ButtonSegment(value: true, label: Text('Edited'))
                    ],
                    selected: {_edited},
                    onSelectionChanged: (value) =>
                        setState(() => _edited = value.first))
              ])),
          const SizedBox(height: 8),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                for (final day in days)
                  Expanded(
                      child: Center(
                          child: Text(
                              DateFormat.E().format(day).characters.first,
                              semanticsLabel: DateFormat.EEEE().format(day),
                              style: theme.textTheme.bodySmall)))
              ])),
          const SizedBox(height: 6),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Table(children: [
                for (var row = 0; row < rows; row++)
                  TableRow(children: [
                    for (var col = 0; col < 7; col++)
                      Builder(builder: (context) {
                        final d = DateTime(start.year, start.month,
                                start.day + row * 7 + col),
                            selected = sameDay(d, _selected),
                            today = sameDay(d, now);
                        final n =
                            notes.where((n) => sameDay(_dateOf(n), d)).length;
                        return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Semantics(
                                selected: selected,
                                label:
                                    '${DateFormat.yMMMMd().format(d)}, ${pluralize(n, 'note')}${today ? ', today' : ''}',
                                excludeSemantics: true,
                                button: true,
                                onTap: () => _pick(d),
                                child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(minHeight: 48),
                                    child: TextButton(
                                        focusNode: _days.putIfAbsent(
                                            dayKey(d),
                                            () => FocusNode(
                                                debugLabel: dayKey(d))),
                                        onFocusChange: (focused) {
                                          if (focused) _focused = d;
                                        },
                                        style: TextButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                            minimumSize: const Size(44, 48),
                                            textStyle: theme.textTheme.bodyLarge
                                                ?.copyWith(
                                                    fontWeight: selected || today
                                                        ? FontWeight.w600
                                                        : FontWeight.w400),
                                            shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        AppRadii.iconButton),
                                                side: today && !selected
                                                    ? BorderSide(
                                                        color: theme.colorScheme
                                                            .primary)
                                                    : BorderSide.none),
                                            backgroundColor: selected
                                                ? theme.colorScheme.onSurface
                                                : null,
                                            foregroundColor: selected
                                                ? theme.scaffoldBackgroundColor
                                                : today
                                                    ? theme.colorScheme.primary
                                                    : theme.colorScheme.onSurface
                                                        .withValues(
                                                            alpha: d.month ==
                                                                    _month.month
                                                                ? 1
                                                                : .79)),
                                        onPressed: () => _pick(d),
                                        child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text('${d.day}'),
                                              const SizedBox(height: 4),
                                              ActivityDots(n,
                                                  selected: selected)
                                            ])))));
                      })
                  ])
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.gutter, 10, AppSpacing.gutter, 16),
              child: Row(children: [
                const ActivityDots(1),
                const SizedBox(width: 6),
                Text('1 note', style: theme.textTheme.bodySmall),
                const SizedBox(width: 16),
                const ActivityDots(3),
                const SizedBox(width: 6),
                Text('3+ notes', style: theme.textTheme.bodySmall)
              ])),
          const Divider(),
          Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.gutter, 16, AppSpacing.gutter, 8),
              child: Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(
                          '${sameDay(_selected, now) ? 'Today' : DateFormat.EEEE().format(_selected)}, ${DateFormat.MMMd().format(_selected)}',
                          style: theme.textTheme.titleSmall),
                      Text(
                          dayNotes.isEmpty
                              ? 'Nothing written'
                              : '${pluralize(dayNotes.length, 'note')} ${_edited ? 'edited' : 'created'}',
                          style: theme.textTheme.bodySmall)
                    ])),
                if (widget.allowFilter)
                  TextButton(
                      onPressed: () => Navigator.pop(
                          context, (date: _selected, edited: _edited)),
                      child: const Text('Filter notes')),
                IconButton.filled(
                    tooltip: 'New note on this day',
                    onPressed: () {
                      final target = _selected;
                      Navigator.pop(context);
                      createNote(context, date: target);
                    },
                    style: IconButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary),
                    icon: const ReferenceIcon('plus', size: 18))
              ])),
          SizedBox(
              height: 280,
              child: dayNotes.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      child: Align(
                          alignment: Alignment.topLeft,
                          child: Text(
                              'A quiet day. Tap + to write something for it.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant))))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: dayNotes.length,
                      itemBuilder: (context, i) {
                        final n = dayNotes[i];
                        return ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            leading: Container(
                                width: 6,
                                height: 36,
                                decoration: BoxDecoration(
                                    color: theme.colorScheme.primary
                                        .withValues(alpha: .3),
                                    borderRadius: BorderRadius.circular(4))),
                            title: Text(n.title.isEmpty ? 'Untitled' : n.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge),
                            subtitle: Text(
                                '${n.category} · ${DateFormat.jm().format(_dateOf(n))}',
                                style: theme.textTheme.bodySmall),
                            trailing: n.isLive
                                ? const LiveBadge()
                                : n.isFavorite
                                    ? const ReferenceIcon('star',
                                        filled: true, size: 16)
                                    : null,
                            onTap: () {
                              Navigator.pop(context);
                              openNote(context, n);
                            });
                      })),
        ])));
  }
}
