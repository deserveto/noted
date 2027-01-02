import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_task.dart';
import '../repositories/organization_task_repository.dart';
import '../services/supabase_service.dart';
import '../utils/error_messages.dart';
import '../views/organization_task_page.dart';
import 'finishable_row.dart';
import 'noted_ui.dart';

/// The person's open tasks across every organization, on Home and Teams.
class MyTasksSection extends StatefulWidget {
  const MyTasksSection({super.key, this.onSeeAll, this.limit});

  /// Opens the full list. Needed only with a [limit].
  final VoidCallback? onSeeAll;
  final int? limit;

  @override
  State<MyTasksSection> createState() => _MyTasksSectionState();
}

class _MyTasksSectionState extends State<MyTasksSection>
    with WidgetsBindingObserver {
  List<MyTask> _tasks = const [];
  String? _uid;
  bool _failed = false;
  int _load = 0;
  Timer? _later;
  StreamSubscription<bool>? _changes;
  StreamSubscription<AuthState>? _auth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes = OrganizationTaskRepository.changes.listen((leaving) {
      _later?.cancel();
      _later =
          Timer(leaving ? const Duration(seconds: 1) : Duration.zero, _refresh);
    });
    _auth = SupabaseService.maybeClient?.auth.onAuthStateChange.listen((data) {
      final now = data.session?.user.id;
      if (!mounted || _uid == null || now == _uid) return;
      // Another account: nothing of the previous one may stay on screen.
      setState(() {
        _uid = now;
        _tasks = const [];
      });
      _refresh();
    });
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _later?.cancel();
    unawaited(_changes?.cancel());
    unawaited(_auth?.cancel());
    super.dispose();
  }

  /// Keeps the tasks on screen until the new ones arrive.
  Future<void> _refresh() async {
    final load = ++_load;
    final repository = OrganizationTaskRepository();
    List<MyTask>? tasks;
    try {
      tasks = await repository.myTasks();
    } catch (error) {
      // An older backend has no task inbox. That is not worth an error.
      if (isMissingRpc(error) || repository.userId == null) tasks = const [];
    }
    if (!mounted || load != _load) return;
    setState(() {
      _failed = tasks == null;
      _uid = repository.userId;
      if (tasks != null) {
        _tasks = [
          for (final task in tasks)
            if (task.status != OrganizationTaskStatus.completed.key &&
                task.archivedAt == null)
              task
        ];
      }
    });
  }

  String _due(MyTask task) {
    final due = task.dueOn;
    if (due == null) return '';
    final days = DateUtils.dateOnly(due)
        .difference(DateUtils.dateOnly(DateTime.now()))
        .inDays;
    if (days < 0) return 'Overdue';
    if (days == 0) return 'Today';
    if (days == 1) return 'Tomorrow';
    return DateFormat.MMMd().format(due);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: NotedStatus.error('Couldn’t load your tasks.',
              onRetry: _refresh));
    }
    if (_tasks.isEmpty) return const SizedBox.shrink();
    final limit = widget.limit ?? _tasks.length;
    return NotedSection(
        title: 'My tasks',
        action:
            _tasks.length > limit && widget.onSeeAll != null ? 'See all' : null,
        onAction: widget.onSeeAll,
        children: [
          for (final task in _tasks.take(limit))
            FinishableRow(
                key: ValueKey(task.id),
                title: task.title,
                subtitle: [task.roomName, _due(task)]
                    .where((part) => part.isNotEmpty)
                    .join(' · '),
                overdue: task.isOverdue,
                completed: false,
                leaves: true,
                // The list also has tasks this person gave to someone else.
                setDone: task.assigneeId != _uid
                    ? null
                    : (done, {required leaving}) => OrganizationTaskRepository()
                        .setDone(task.id, done,
                            before: OrganizationTaskStatus.fromKey(task.status),
                            leaving: leaving),
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) => OrganizationTaskPage(
                            taskId: task.id,
                            roomId: task.roomId,
                            organizationId: task.organizationId)))),
        ]);
  }
}
