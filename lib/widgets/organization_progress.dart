import 'dart:async';

import 'package:flutter/material.dart';

import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../services/organization_realtime.dart';
import 'noted_ui.dart';
import 'pen_line.dart';
import 'reference_icon.dart';

/// How far a set of tasks is: a pen line with the count below it. Shared by the organization, channel and room screens.
class OrgProgressPanel extends StatelessWidget {
  const OrgProgressPanel({
    super.key,
    required this.progress,
    required this.overdue,
  });

  final OrganizationChannelProgress progress;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final quiet = theme.bodySmall?.copyWith(fontSize: 13);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PenLine(
          value: progress.completionPercent / 100,
          semanticsLabel: 'Tasks done'),
      const SizedBox(height: 4),
      // Wraps at large text sizes instead of splitting a word.
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
        Text('${progress.completed} of ${progress.total} done', style: quiet),
        if (overdue > 0)
          Text('$overdue overdue',
              style: quiet?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.error)),
      ]),
    ]);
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
      contentPadding: const EdgeInsets.symmetric(vertical: 4),
      title: Text(name, style: theme.textTheme.titleSmall),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PenLine(
                value:
                    summary.total == 0 ? 0 : summary.completed / summary.total),
            const SizedBox(height: 6),
            Text(
              [
                if (showChannel && summary.channelName != null)
                  summary.channelName!,
                '${summary.completed} of ${summary.total} done',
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
    this.title = 'Task progress',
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

  /// Null where the line sits right below the page's title.
  final String? title;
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
  StreamSubscription<bool>? _changes;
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
    _changes =
        OrganizationTaskRepository.changes.listen((_) => _refreshIfVisible());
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
    unawaited(_changes?.cancel());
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
              if (widget.title != null)
                NotedSection(
                    title: widget.title,
                    action: widget.action,
                    onAction: widget.onAction),
              if (snapshot.hasError)
                NotedStatus.error('Couldn’t load task progress.',
                    onRetry: () => setState(_refresh))
              else if (data == null)
                // The line waits in place, empty.
                Semantics(
                    label: 'Loading task progress',
                    child: const SizedBox(height: 34, child: PenLine(value: 0)))
              else
                ..._content(context, data),
            ],
          );
        },
      );

  List<Widget> _content(BuildContext context, OrganizationTaskOverview data) {
    final roomCount = data.roomCount;
    final onOpenRoom = widget.onOpenRoom;
    final namesChannels =
        data.rooms.map((room) => room.channelName).toSet().length > 1;
    return [
      if (data.progress.total == 0)
        Text(widget.emptyMessage, style: Theme.of(context).textTheme.bodySmall)
      else
        OrgProgressPanel(progress: data.progress, overdue: data.overdue),
      // Closed at first, so a long list of rooms does not push the rest of
      // the page out of reach.
      if ((roomCount ?? 0) > 1 && data.rooms.isNotEmpty) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => setState(() => _showRooms = !_showRooms),
            child: Text(
                _showRooms ? 'Hide progress by room' : 'Show progress by room'),
          ),
        ),
        if (_showRooms)
          NotedSection(
            children: [
              for (final room in data.rooms)
                OrgRoomProgressTile(
                  name: room.name ?? 'Room',
                  summary: room,
                  showChannel: namesChannels,
                  onTap:
                      onOpenRoom == null ? null : () => onOpenRoom(room.roomId),
                ),
            ],
          ),
      ],
    ];
  }
}
