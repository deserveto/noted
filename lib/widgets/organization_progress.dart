import 'dart:async';

import 'package:flutter/material.dart';

import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import '../utils/app_tokens.dart';
import 'noted_ui.dart';
import 'organization_ui.dart';
import 'reference_icon.dart';

/// Completion percentage, progress bar and status counts for a set of active
/// tasks. Shared by the organization, channel and room screens.
class OrgProgressPanel extends StatelessWidget {
  const OrgProgressPanel({
    super.key,
    required this.progress,
    required this.overdue,
  });

  final OrganizationChannelProgress progress;
  final int overdue;

  Widget _metric(BuildContext context, String label, int value,
      {bool highlightDanger = false}) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label, $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: highlightDanger
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final percent = progress.completionPercent;
    return SurfacePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            // Wraps at large text sizes instead of splitting a word.
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.sm,
              children: [
                Text(
                  '${percent.toStringAsFixed(percent % 1 == 0 ? 0 : 1)}% complete',
                  style: theme.textTheme.titleLarge,
                ),
                if (overdue > 0)
                  Text(
                    '$overdue overdue',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.error,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${progress.completed} of ${progress.total} active tasks completed',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: percent / 100,
              minHeight: 8,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              _metric(context, 'Active tasks', progress.total),
              _metric(context, 'To Do', progress.todo),
              _metric(context, 'In Progress', progress.inProgress),
              _metric(context, 'Completed', progress.completed),
              if (overdue > 0)
                _metric(context, 'Overdue', overdue, highlightDanger: true),
            ],
          ),
        ],
      ),
    );
  }
}

/// One room's share of the progress above it.
class OrgRoomProgressTile extends StatelessWidget {
  const OrgRoomProgressTile({
    super.key,
    required this.name,
    required this.summary,
    this.showChannel = false,
    this.onTap,
  });

  final String name;
  final OrganizationRoomProgressSummary summary;
  final bool showChannel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      title: Text(name, style: theme.textTheme.titleMedium),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value:
                    summary.total == 0 ? 0 : summary.completed / summary.total,
                minHeight: 5,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              [
                if (showChannel && summary.channelName != null)
                  summary.channelName!,
                '${summary.completed}/${summary.total} completed',
                if (summary.overdue > 0) '${summary.overdue} overdue',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      trailing: onTap == null ? null : const ReferenceIcon('next', size: 16),
      onTap: onTap,
    );
  }
}

/// Task progress embedded in an organization or room screen. It loads and
/// refreshes on its own, so a failure or a slow response never blocks the
/// page around it.
class OrgTaskProgressSection extends StatefulWidget {
  const OrgTaskProgressSection({
    super.key,
    required this.repository,
    required this.scopeId,
    required this.watches,
    required this.load,
    required this.emptyMessage,
    this.action,
    this.onAction,
    this.onOpenRoom,
  });

  final OrganizationTaskRepository repository;
  final String scopeId;
  final List<RealtimeTableWatch> watches;

  /// Returns null when there is nothing to report on, which hides the section.
  final Future<OrganizationTaskOverview?> Function() load;
  final String emptyMessage;
  final String? action;
  final VoidCallback? onAction;

  /// Opens a room from the breakdown. Rows are plain text without it.
  final ValueChanged<String>? onOpenRoom;

  @override
  State<OrgTaskProgressSection> createState() => _OrgTaskProgressSectionState();
}

class _OrgTaskProgressSectionState extends State<OrgTaskProgressSection>
    with WidgetsBindingObserver {
  late Future<OrganizationTaskOverview?> _overview;
  OrganizationRealtimeSubscription? _realtime;
  Timer? _timer;
  bool _showRooms = false;
  bool _wasCovered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _realtime = OrganizationRealtimeSubscription(
      channelName: 'task-progress-${widget.scopeId}',
      watches: widget.watches,
      onInvalidate: _refreshIfVisible,
    );
    _timer =
        Timer.periodic(const Duration(seconds: 20), (_) => _refreshIfVisible());
  }

  // Tasks are edited on pages pushed above this one; pick up those changes on
  // the way back instead of waiting for the timer.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.isCurrent == false;
    if (_wasCovered && !covered && widget.repository.sameAccount) _refresh();
    _wasCovered = covered;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshIfVisible();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_realtime?.dispose());
    super.dispose();
  }

  // FutureBuilder drops the previous future, so a late response cannot
  // replace a newer one.
  void _refresh() {
    _overview = widget.load();
    _overview.ignore();
  }

  void _refreshIfVisible() {
    if (mounted &&
        widget.repository.sameAccount &&
        ModalRoute.of(context)?.isCurrent == true) {
      setState(_refresh);
    }
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<OrganizationTaskOverview?>(
        future: _overview,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null &&
              !snapshot.hasError &&
              snapshot.connectionState == ConnectionState.done) {
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeader(
                'Task progress',
                action: widget.action,
                onAction: widget.onAction,
              ),
              if (snapshot.hasError)
                InlineError('Couldn’t load task progress.',
                    onRetry: () => setState(_refresh))
              else if (data == null)
                const SurfacePanel(
                  child: SizedBox(
                    height: 96,
                    child: Center(
                      child: CircularProgressIndicator(
                          semanticsLabel: 'Loading task progress'),
                    ),
                  ),
                )
              else
                ..._content(context, data),
            ],
          );
        },
      );

  List<Widget> _content(BuildContext context, OrganizationTaskOverview data) {
    final caption = Theme.of(context).textTheme.bodySmall;
    final roomCount = data.roomCount;
    final onOpenRoom = widget.onOpenRoom;
    final namesChannels =
        data.rooms.map((room) => room.channelName).toSet().length > 1;
    return [
      if (roomCount != null)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Text(
            'Counts tasks in the ${pluralize(roomCount, 'room')} you can access.',
            style: caption,
          ),
        ),
      if (data.progress.total == 0)
        SurfacePanel(child: Text(widget.emptyMessage))
      else
        OrgProgressPanel(progress: data.progress, overdue: data.overdue),
      // Closed at first, so a long list of rooms does not push the rest of
      // the page out of reach.
      if ((roomCount ?? 0) > 1 && data.rooms.isNotEmpty) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _showRooms = !_showRooms),
            child: Text(_showRooms
                ? 'Hide progress by room'
                : 'Show progress by room'),
          ),
        ),
        if (_showRooms)
          OrgSectionCard(
            children: [
              for (final room in data.rooms)
                OrgRoomProgressTile(
                  name: room.name ?? 'Room',
                  summary: room,
                  showChannel: namesChannels,
                  onTap: onOpenRoom == null
                      ? null
                      : () => onOpenRoom(room.roomId),
                ),
            ],
          ),
      ],
    ];
  }
}
