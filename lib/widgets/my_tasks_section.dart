import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../repositories/organization_task_repository.dart';
import '../utils/app_tokens.dart';
import '../views/organization_task_page.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

/// My tasks across every team, used on Home and Teams.
class MyTasksSection extends StatefulWidget {
  const MyTasksSection({super.key, this.onSeeAll, this.limit = 3});
  final VoidCallback? onSeeAll;
  final int limit;
  @override
  State<MyTasksSection> createState() => _MyTasksSectionState();
}

class _MyTasksSectionState extends State<MyTasksSection> {
  Future<List<MyTask>>? _future;

  @override
  void initState() {
    super.initState();
    _future = OrganizationTaskRepository().myTasks();
  }

  void _retry() {
    setState(() => _future = OrganizationTaskRepository().myTasks());
  }

  String _due(MyTask task) {
    final due = task.dueOn;
    if (due == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final days = day.difference(today).inDays;
    if (days < 0) return 'Overdue';
    if (days == 0) return 'Today';
    if (days == 1) return 'Tomorrow';
    return DateFormat.MMMd().format(due);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MyTask>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox.shrink();
          }
          if (snapshot.hasError) {
            final message = snapshot.error.toString();
            if (message.contains('PGRST202') ||
                message.contains('Could not find the function')) {
              // An older backend without the cross-team task RPC simply has no
              // task inbox yet; do not show a scary error for a missing feature.
              return const SizedBox.shrink();
            }
            return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: InlineError('Couldn’t load your tasks.', onRetry: _retry));
          }
          final tasks = (snapshot.data ?? const <MyTask>[])
              .where((t) => t.status != 'completed' && t.archivedAt == null)
              .toList();
          if (tasks.isEmpty) return const SizedBox.shrink();
          final theme = Theme.of(context);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionHeader(
                tasks.length == 1
                    ? 'My tasks · 1 open'
                    : 'My tasks · ${tasks.length} open',
                action: tasks.length > widget.limit && widget.onSeeAll != null
                    ? 'See all'
                    : null,
                onAction: widget.onSeeAll),
            SurfacePanel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  for (var i = 0; i < tasks.take(widget.limit).length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    Builder(builder: (context) {
                      final task = tasks[i];
                      final due = _due(task);
                      return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.lg, vertical: 2),
                          title: Text(task.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${task.organizationName} · ${task.roomName}${due.isEmpty ? '' : ' · $due'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                  color: task.isOverdue
                                      ? theme.colorScheme.error
                                      : null)),
                          trailing: const ReferenceIcon('next', size: 16),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) => OrganizationTaskPage(
                                      taskId: task.id,
                                      roomId: task.roomId,
                                      organizationId: task.organizationId))));
                    })
                  ]
                ]))
          ]);
        });
  }
}
