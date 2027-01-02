import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/connection_model.dart';
import '../models/note_model.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/connection_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/my_tasks_section.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';
import '../widgets/waiting_rows.dart';

class HomePage extends StatelessWidget {
  const HomePage(
      {super.key,
      this.onNavigate,
      this.onProfile,
      this.onConnections,
      this.onTeams});
  final ValueChanged<String>? onNavigate;

  /// Opens the profile and settings page.
  final VoidCallback? onProfile;
  final VoidCallback? onConnections;
  final VoidCallback? onTeams;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NoteViewModel>();
    final user = context.watch<AuthViewModel>().user;
    final theme = Theme.of(context);
    final now = DateTime.now();
    final greeting = now.hour < 12
        ? 'Good morning'
        : now.hour < 18
            ? 'Good afternoon'
            : 'Good evening';
    final first = user?.name.trim().split(' ').first ?? '';
    final notes = vm.notes;
    // Also without notes: a teammate who was just invited may have tasks.
    final tasks = MyTasksSection(
        key: const ValueKey('my-tasks'),
        title: 'Waiting for you',
        onSeeAll: onTeams,
        limit: 3,
        others: [
          for (final note in vm.pendingSharedNotes) SharedNoteRow(note),
          for (final request
              in context.watch<ConnectionViewModel?>()?.incomingRequests ??
                  const <ConnectionModel>[])
            ConnectionRequestRow(request),
        ]);
    return SafeArea(
        bottom: false,
        child: ListView(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.gutter,
                10,
                AppSpacing.gutter,
                AppSpacing.fabClearance + MediaQuery.paddingOf(context).bottom),
            children: [
              Row(children: [
                const NotedMark(),
                const Spacer(),
                ActivityBell(onConnections: onConnections),
                IconButton(
                    tooltip: 'Profile and settings',
                    onPressed: onProfile,
                    icon: NotedAvatar(
                        name: user?.name ?? '',
                        size: 36,
                        photoUrl: user?.avatarUrl,
                        color: AppColors.secondary)),
              ]),
              const SizedBox(height: 18),
              Semantics(
                  header: true,
                  child: Text(first.isEmpty ? greeting : '$greeting, $first',
                      style: theme.textTheme.headlineMedium)),
              const SizedBox(height: 14),
              _WeekStrip(notes: notes, now: now),
              const SizedBox(height: 16),
              if (vm.errorMessage != null) ...[
                const SizedBox(height: 16),
                NotedStatus.error(vm.errorMessage!, onRetry: vm.retry)
              ],
              if (vm.isLoading && notes.isEmpty) ...[
                const SizedBox(height: 24),
                const NoteSkeleton()
              ] else if (notes.isEmpty) ...[
                tasks,
                NotedStatus.empty('No notes yet',
                    actionLabel: 'New note',
                    onAction: () => createNote(context)),
              ] else ...[
                NoteCard(
                    note: notes.first,
                    big: true,
                    onTap: (card) =>
                        openNote(context, notes.first, card: card)),
                tasks,
                if (notes.length > 1)
                  NotedSection(
                      title: 'Recent',
                      action: 'See all',
                      onAction: () => onNavigate?.call('All'),
                      children: [
                        for (final note in notes.skip(1).take(4))
                          NoteRow(note, onTap: () => openNote(context, note)),
                      ]),
              ],
            ]));
  }
}

/// This week, with a dot for each note. A day opens the calendar on it.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({required this.notes, required this.now});
  final List<NoteModel> notes;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsViewModel>().settings;
    final theme = Theme.of(context);
    final back =
        settings.weekStart == 'mon' ? (now.weekday - 1) % 7 : now.weekday % 7;
    return LayoutBuilder(
        builder: (context, constraints) => SizedBox(
            height: 80 + (MediaQuery.textScalerOf(context).scale(13) - 13),
            // The letters, not the tap areas, line up with the page's edges.
            child: OverflowBox(
                maxWidth: constraints.maxWidth + 12,
                child: Row(children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                        child: _day(
                            context,
                            theme,
                            DateTime(now.year, now.month, now.day - back + i),
                            settings.calendarDots)),
                ]))));
  }

  Widget _day(
      BuildContext context, ThemeData theme, DateTime day, bool showDots) {
    final today = sameDay(day, now);
    final count = notes.where((n) => sameDay(n.createdAt, day)).length;
    final ink = theme.colorScheme.onSurface;
    return Semantics(
        button: true,
        label:
            '${today ? 'Today, ' : ''}${DateFormat.yMMMMEEEEd().format(day)}, ${pluralize(count, 'note')}',
        excludeSemantics: true,
        onTap: () => showNotedCalendar(context, day),
        child: InkResponse(
            radius: 36,
            onTap: () => showNotedCalendar(context, day),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(DateFormat.E().format(day).substring(0, 1),
                  style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 13,
                      fontWeight: today ? FontWeight.w600 : null,
                      color: today ? ink : null)),
              const SizedBox(height: 6),
              // Only the number is filled, so the letter above it and the
              // dots below it keep their space.
              Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle, color: today ? ink : null),
                  child: Text('${day.day}',
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.4),
                      style: theme.textTheme.titleMedium?.copyWith(
                          height: 1.1,
                          color: today ? theme.scaffoldBackgroundColor : ink))),
              const SizedBox(height: 4),
              ActivityDots(count, visible: showDots),
            ])));
  }
}
