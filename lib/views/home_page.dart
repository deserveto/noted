import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../repositories/activity_repository.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/markdown_formatter.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/my_tasks_section.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/activity_sheet.dart';

class HomePage extends StatelessWidget {
  const HomePage(
      {super.key,
      this.onNavigate,
      this.onProfile,
      this.onConnections,
      this.onTeams});
  final ValueChanged<String>? onNavigate;
  final VoidCallback? onProfile;
  final VoidCallback? onConnections;
  final VoidCallback? onTeams;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NoteViewModel>(),
        user = context.watch<AuthViewModel>().user;
    final settings = context.watch<SettingsViewModel>().settings,
        theme = Theme.of(context);
    final now = DateTime.now();
    final start = DateTime(
        now.year,
        now.month,
        now.day -
            (settings.weekStart == 'mon'
                ? (now.weekday - 1) % 7
                : now.weekday % 7));
    final week = List.generate(
        7, (i) => DateTime(start.year, start.month, start.day + i));
    final weekCount = vm.notes
        .where((n) =>
            !n.createdAt.isBefore(start) &&
            n.createdAt
                .isBefore(DateTime(start.year, start.month, start.day + 7)))
        .length;
    final greet = now.hour < 12
        ? 'Good morning'
        : now.hour < 18
            ? 'Good afternoon'
            : 'Good evening';
    final first = user?.name.trim().split(' ').first ?? '';
    final recent = vm.notes;
    final bottomPadding =
        AppSpacing.fabClearance + MediaQuery.paddingOf(context).bottom;
    return SafeArea(
        bottom: false,
        child: ListView(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.gutter, 10, AppSpacing.gutter, bottomPadding),
            children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const NotedBrand(),
                Row(children: [
                  ActivityBell(onConnections: onConnections),
                  IconButton(
                      tooltip: 'Profile',
                      onPressed: onProfile,
                      icon: NotedAvatar(
                          name: user?.name ?? '',
                          size: 36,
                          photoUrl: user?.avatarUrl,
                          color: AppColors.secondary))
                ])
              ]),
              const SizedBox(height: 28),
              Text(DateFormat('EEEE, MMMM d').format(now).toUpperCase(),
                  style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600, letterSpacing: .96)),
              const SizedBox(height: 8),
              Text(first.isEmpty ? '$greet.' : '$greet, $first.',
                  style: theme.textTheme.headlineMedium),
              const SizedBox(height: 24),
              SurfacePanel(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Column(children: [
                    Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Row(children: [
                          Expanded(
                              child: Text.rich(
                                  TextSpan(
                                      text: pluralize(weekCount, 'note'),
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: theme.colorScheme.onSurface),
                                      children: [
                                        TextSpan(
                                            text: ' this week',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w400,
                                                color: theme.colorScheme
                                                    .onSurfaceVariant))
                                      ]),
                                  style: theme.textTheme.bodySmall)),
                          TextButton(
                              onPressed: () => showNotedCalendar(context, now),
                              style: TextButton.styleFrom(
                                  textStyle: theme.textTheme.labelSmall),
                              child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ReferenceIcon('cal', size: 16),
                                    SizedBox(width: 6),
                                    Text('Calendar')
                                  ]))
                        ])),
                    Row(children: [
                      for (final d in week)
                        Expanded(child: Builder(builder: (context) {
                          final today = sameDay(d, now),
                              n = vm.notes
                                  .where((n) => sameDay(n.createdAt, d))
                                  .length;
                          return Semantics(
                              label:
                                  '${DateFormat.yMMMMEEEEd().format(d)}, ${pluralize(n, 'note')}',
                              child: TextButton(
                                  style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(0, 64),
                                      shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                              AppRadii.iconButton)),
                                      backgroundColor: today
                                          ? theme.colorScheme.onSurface
                                          : null,
                                      foregroundColor: today
                                          ? theme.scaffoldBackgroundColor
                                          : theme.colorScheme.onSurface),
                                  onPressed: () =>
                                      showNotedCalendar(context, d),
                                  child: Column(children: [
                                    Text(DateFormat.E().format(d).substring(0, 1),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                                color: today
                                                    ? theme.scaffoldBackgroundColor
                                                        .withValues(alpha: .7)
                                                    : theme.colorScheme
                                                        .onSurfaceVariant)),
                                    const SizedBox(height: 3),
                                    Text('${d.day}',
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                                color: today
                                                    ? theme
                                                        .scaffoldBackgroundColor
                                                    : theme
                                                        .colorScheme.onSurface)),
                                    const SizedBox(height: 4),
                                    ActivityDots(n,
                                        selected: today,
                                        visible: settings.calendarDots)
                                  ])));
                        }))
                    ]),
                  ])),
              if (vm.errorMessage != null) ...[
                const SizedBox(height: 16),
                InlineError(vm.errorMessage!, onRetry: vm.retry)
              ],
              if (vm.isLoading && recent.isEmpty) ...[
                const SizedBox(height: 24),
                const NoteSkeleton()
              ] else if (recent.isEmpty) ...[
                const SectionHeader('Continue writing'),
                EmptyState(
                    title: 'A blank page',
                    message: 'Capture your first idea.',
                    actionLabel: 'New note',
                    onAction: () => createNote(context))
              ] else ...[
                const SectionHeader('Continue writing'),
                _ContinueCard(note: recent.first, theme: theme),
                MyTasksSection(onSeeAll: onTeams),
                if (recent.length > 1) ...[
                  SectionHeader('Recent',
                      action: 'See all', onAction: () => onNavigate?.call('All')),
                  SurfacePanel(
                      padding: EdgeInsets.zero,
                      child: Column(children: [
                        for (var i = 0; i < recent.skip(1).take(4).length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _RecentRow(note: recent.skip(1).take(4).elementAt(i))
                        ]
                      ]))
                ],
                _HomeActivity(onConnections: onConnections),
              ],
            ]));
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.note, required this.theme});
  final NoteModel note;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Material(
        color: theme.colorScheme.surface,
        shape: RoundedRectangleBorder(
            borderRadius: AppRadii.surfaceAll,
            side: BorderSide(color: theme.dividerColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: () => openNote(context, note),
            child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: IntrinsicHeight(
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      Container(
                          width: 6,
                          decoration: BoxDecoration(
                              color: AppColors.noteColor(
                                  theme.brightness, note.color),
                              borderRadius: BorderRadius.circular(10))),
                      const SizedBox(width: 16),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Wrap(
                                spacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                      '${note.category} · edited ${relativeTime(note.updatedAt).toLowerCase()}',
                                      style: theme.textTheme.bodySmall),
                                  if (note.isLive) const LiveBadge()
                                ]),
                            const SizedBox(height: 4),
                            Text(
                                note.title.isEmpty
                                    ? 'Untitled'
                                    : note.title,
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(letterSpacing: -.17)),
                            const SizedBox(height: 4),
                            Text(
                                MarkdownFormatter.toPlainText(
                                    note.content),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant))
                          ])),
                      const SizedBox(width: 8),
                      const Center(child: ReferenceIcon('next', size: 18))
                    ])))));
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({required this.note});
  final NoteModel note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
        onTap: () => openNote(context, note),
        child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg, vertical: 14),
            child: Row(children: [
              Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.noteColor(
                          theme.brightness, note.color))),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        note.title.isEmpty
                            ? 'Untitled'
                            : note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                        '${note.category} · ${relativeTime(note.updatedAt).toLowerCase()}',
                        style: theme.textTheme.bodySmall)
                  ])),
              const ReferenceIcon('next', size: 16)
            ])));
  }
}

class _HomeActivity extends StatefulWidget {
  const _HomeActivity({this.onConnections});
  final VoidCallback? onConnections;
  @override
  State<_HomeActivity> createState() => _HomeActivityState();
}

class _HomeActivityState extends State<_HomeActivity> {
  Stream<List<Map<String, dynamic>>>? _stream;
  String? _uid;

  @override
  Widget build(BuildContext context) {
    final uid = context.watch<AuthViewModel>().user?.uid ?? '';
    if (uid.isEmpty) return const SizedBox.shrink();
    if (_uid != uid) {
      _uid = uid;
      _stream = ActivityRepository().watchNotifications(uid, limit: 3);
    }
    return StreamBuilder<List<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const SizedBox.shrink();
          final docs = snapshot.data ?? const <Map<String, dynamic>>[];
          if (docs.isEmpty) return const SizedBox.shrink();
          final theme = Theme.of(context);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionHeader('Activity',
                action: 'See all',
                onAction: () => notedSheet<void>(context,
                    label: 'Activity',
                    tall: true,
                    builder: (_) => ActivitySheet(
                        uid: uid, onConnections: widget.onConnections))),
            SurfacePanel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  for (var i = 0; i < docs.take(3).length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    Builder(builder: (context) {
                      final row = docs[i];
                      final createdAt = row['createdAt'] as DateTime?;
                      return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.lg, vertical: 2),
                          leading: const ReferenceIcon('bell', size: 18),
                          title: Text(row['title']?.toString() ?? 'Activity',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              createdAt == null
                                  ? row['body']?.toString() ?? ''
                                  : relativeTime(createdAt),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall),
                          onTap: () => notedSheet<void>(context,
                              label: 'Activity',
                              tall: true,
                              builder: (_) => ActivitySheet(
                                  uid: uid,
                                  onConnections: widget.onConnections)));
                    })
                  ]
                ]))
          ]);
        });
  }
}
