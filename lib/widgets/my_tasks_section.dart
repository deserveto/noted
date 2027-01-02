import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../repositories/organization_task_repository.dart';
import '../views/organization_task_page.dart';
import 'noted_ui.dart';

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
                child: NotedStatus.error('Couldn’t load your tasks.',
                    onRetry: _retry));
          }
          final tasks = (snapshot.data ?? const <MyTask>[])
              .where((t) => t.status != 'completed' && t.archivedAt == null)
              .toList();
          if (tasks.isEmpty) return const SizedBox.shrink();
          return NotedSection(
              title: 'My tasks',
              action: tasks.length > widget.limit && widget.onSeeAll != null
                  ? 'See all'
                  : null,
              onAction: widget.onSeeAll,
              children: [
                for (final task in tasks.take(widget.limit))
                  NotedRow(
                      title: task.title,
                      subtitle: [task.roomName, _due(task)]
                          .where((part) => part.isNotEmpty)
                          .join(' · '),
                      subtitleColor: task.isOverdue
                          ? Theme.of(context).colorScheme.error
                          : null,
                      chevron: false,
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => OrganizationTaskPage(
                                  taskId: task.id,
                                  roomId: task.roomId,
                                  organizationId: task.organizationId)))),
              ]);
        });
  }
}
