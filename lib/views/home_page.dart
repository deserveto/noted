import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/my_tasks_section.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';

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
        key: const ValueKey('my-tasks'), onSeeAll: onTeams, limit: 3);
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
              const SizedBox(height: 28),
              Semantics(
                  header: true,
                  child: Text(first.isEmpty ? greeting : '$greeting, $first',
                      style: theme.textTheme.headlineMedium)),
              const SizedBox(height: 20),
              _WeekStrip(notes: notes, now: now),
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
                NotedSection(
                    title: 'Continue writing',
                    boxed: false,
                    child: NoteCard(
                        note: notes.first,
                        tall: true,
                        onTap: (card) =>
                            openNote(context, notes.first, card: card),
                        onFavoritePressed: () =>
                            vm.toggleFavorite(notes.first))),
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
    return NotedSection(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(children: [
          Row(children: [
            const SizedBox(width: AppSpacing.sm),
            Expanded(
                child: Text(DateFormat.MMMM().format(now),
                    style: theme.textTheme.titleSmall)),
            TextButton(
                onPressed: () => showNotedCalendar(context, now),
                child: const Text('Calendar')),
          ]),
          Row(children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                  child: _day(
                      context,
                      theme,
                      DateTime(now.year, now.month, now.day - back + i),
                      settings.calendarDots)),
          ]),
        ]));
  }

  Widget _day(
      BuildContext context, ThemeData theme, DateTime day, bool showDots) {
    final today = sameDay(day, now);
    final count = notes.where((n) => sameDay(n.createdAt, day)).length;
    final ink =
        today ? theme.scaffoldBackgroundColor : theme.colorScheme.onSurface;
    return Semantics(
        label:
            '${DateFormat.yMMMMEEEEd().format(day)}, ${pluralize(count, 'note')}',
        child: TextButton(
            style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 64),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.iconButton)),
                backgroundColor: today ? theme.colorScheme.onSurface : null,
                foregroundColor: ink),
            onPressed: () => showNotedCalendar(context, day),
            child: Column(children: [
              Text(DateFormat.E().format(day).substring(0, 1),
                  style: theme.textTheme.labelSmall?.copyWith(
                      color: today ? ink.withValues(alpha: .7) : null)),
              const SizedBox(height: 3),
              Text('${day.day}',
                  style: theme.textTheme.titleSmall?.copyWith(color: ink)),
              const SizedBox(height: 4),
              ActivityDots(count, selected: today, visible: showDots)
            ])));
  }
}
