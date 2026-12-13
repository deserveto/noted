import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/markdown_formatter.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/note_card.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/activity_sheet.dart';

class HomePage extends StatelessWidget {
  const HomePage(
      {super.key, this.onNavigate, this.onProfile, this.onConnections});
  final ValueChanged<String>? onNavigate;
  final VoidCallback? onProfile;
  final VoidCallback? onConnections;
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
    final hasMoreThanOne = recent.length > 1;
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
                      fontWeight: FontWeight.w600,
                      letterSpacing: .96)),
              const SizedBox(height: 8),
              Text.rich(
                  TextSpan(text: first.isEmpty ? '$greet.' : '$greet, $first.'),
                  style: theme.textTheme.headlineMedium),
              const SizedBox(height: 24),
              SurfacePanel(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Column(children: [
                    Padding(
                        padding: const EdgeInsets.only(left: 8, right: 0),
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
                                    Text(
                                        DateFormat.E()
                                            .format(d)
                                            .substring(0, 1),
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
                                                    : theme.colorScheme
                                                        .onSurface)),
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
                const SectionHeader('Your library'),
                EmptyState(
                    title: 'A blank page',
                    message: 'Capture your first idea.',
                    actionLabel: 'New note',
                    onAction: () => createNote(context))
              ] else ...[
                const SectionHeader('Continue where you left off'),
                Material(
                    color: theme.colorScheme.surface,
                    shape: RoundedRectangleBorder(
                        borderRadius: AppRadii.surfaceAll,
                        side: BorderSide(color: theme.dividerColor)),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                        onTap: () => openNote(context, recent.first),
                        child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.lg),
                            child: IntrinsicHeight(
                                child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                  Container(
                                      width: 6,
                                      decoration: BoxDecoration(
                                          color: AppColors.noteColor(
                                              theme.brightness,
                                              recent.first.color),
                                          borderRadius:
                                              BorderRadius.circular(10))),
                                  const SizedBox(width: 16),
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        Wrap(
                                            spacing: 5,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                  '${recent.first.category} · edited ${relativeTime(recent.first.updatedAt).toLowerCase()}',
                                                  style: theme
                                                      .textTheme.bodySmall),
                                              if (recent.first.isLive)
                                                const LiveBadge()
                                            ]),
                                        const SizedBox(height: 4),
                                        Text(
                                            recent.first.title.isEmpty
                                                ? 'Untitled'
                                                : recent.first.title,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                    letterSpacing: -.17)),
                                        const SizedBox(height: 4),
                                        Text(
                                            MarkdownFormatter.toPlainText(
                                                recent.first.content),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                    color: theme.colorScheme
                                                        .onSurfaceVariant))
                                      ])),
                                  const SizedBox(width: 8),
                                  const Center(
                                      child: ReferenceIcon('next', size: 18))
                                ]))))),
                if (recent.length > 1) ...[
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final n in recent.skip(1).take(4))
                        Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: OutlinedButton(
                                onPressed: () => openNote(context, n),
                                style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    textStyle: theme.textTheme.labelSmall),
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: AppColors.noteColor(
                                                  theme.brightness, n.color))),
                                      const SizedBox(width: 8),
                                      ConstrainedBox(
                                          constraints: const BoxConstraints(
                                              maxWidth: 160),
                                          child: Text(
                                              n.title.isEmpty
                                                  ? 'Untitled'
                                                  : n.title,
                                              maxLines: 1,
                                              overflow:
                                                  TextOverflow.ellipsis))
                                    ]))),
                    ]),
                  )
                ],
                const SectionHeader('Your library'),
                SurfacePanel(
                    padding: EdgeInsets.zero,
                    color: theme.scaffoldBackgroundColor,
                    child: IntrinsicHeight(
                        child: Row(children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0)
                          VerticalDivider(color: theme.dividerColor, width: 1),
                        Expanded(
                            child: Material(
                                color: Colors.transparent,
                                clipBehavior: Clip.antiAlias,
                                borderRadius: AppRadii.surfaceAll,
                                child: InkWell(
                                    onTap: () => onNavigate
                                        ?.call(['All', 'Favorites', 'Live'][i]),
                                    borderRadius: AppRadii.surfaceAll,
                                    child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 14),
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                  '${[
                                                    vm.totalNotes,
                                                    vm.totalFavorites,
                                                    vm.totalLive
                                                  ][i]}',
                                                  style: theme.textTheme
                                                      .headlineSmall),
                                              const SizedBox(height: 2),
                                              Row(children: [
                                                Flexible(
                                                    child: Text(
                                                        [
                                                          'All notes',
                                                          'Favorites',
                                                          'Live'
                                                        ][i],
                                                        style: theme.textTheme
                                                            .bodySmall)),
                                                const ReferenceIcon('next',
                                                    size: 12)
                                              ])
                                            ]))))),
                      ]
                    ]))),
                if (hasMoreThanOne) ...[
                  SectionHeader('Recent notes',
                      action: 'See all',
                      onAction: () => onNavigate?.call('All')),
                  NotesMasonry(
                      notes: recent.skip(1).take(4).toList(),
                      onOpen: (n) => openNote(context, n),
                      onFavorite: vm.toggleFavorite),
                ],
              ],
            ]));
  }
}
