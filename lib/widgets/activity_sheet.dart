import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../repositories/activity_repository.dart';
import '../repositories/note_repository.dart';
import '../models/organization_scope.dart';
import '../repositories/organization_repository.dart';
import '../repositories/room_note_repository.dart';
import '../views/add_edit_note_page.dart';
import '../views/organization_hierarchy_page.dart';
import '../views/organization_invitation_page.dart';
import '../views/organization_task_page.dart';
import '../views/organization_workspaces_page.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../views/connections_page.dart';
import 'empty_state.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

class ActivityBell extends StatefulWidget {
  const ActivityBell({super.key, this.onConnections});
  final VoidCallback? onConnections;
  @override
  State<ActivityBell> createState() => _ActivityBellState();
}

class _ActivityBellState extends State<ActivityBell> {
  String? _uid;
  Stream<bool>? _stream;

  @override
  Widget build(BuildContext context) {
    final uid = context.watch<AuthViewModel>().user?.uid;
    if (uid == null) return const SizedBox.shrink();
    if (_uid != uid || _stream == null) {
      _uid = uid;
      _stream = ActivityRepository().watchHasUnread(uid);
    }
    return StreamBuilder<bool>(
        stream: _stream,
        builder: (context, snapshot) {
          final unread = snapshot.data ?? false;
          return IconButton(
              tooltip: unread ? 'Notifications, new activity' : 'Notifications',
              onPressed: () => notedSheet<void>(context,
                  label: 'Activity',
                  tall: true,
                  builder: (_) => ActivitySheet(
                      uid: uid, onConnections: widget.onConnections)),
              icon: Stack(clipBehavior: Clip.none, children: [
                const ReferenceIcon('bell'),
                if (unread)
                  Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Theme.of(context).colorScheme.error,
                              border: Border.all(
                                  color:
                                      Theme.of(context).scaffoldBackgroundColor,
                                  width: 2))))
              ]));
        });
  }
}

class ActivitySheet extends StatefulWidget {
  const ActivitySheet(
      {super.key, required this.uid, this.onConnections, this.organizationId});
  final VoidCallback? onConnections;
  final String uid;
  final String? organizationId;
  @override
  State<ActivitySheet> createState() => _ActivitySheetState();
}

class _ActivitySheetState extends State<ActivitySheet> {
  late Stream<List<Map<String, dynamic>>> _stream;
  String _filter = 'all';
  @override
  void initState() {
    super.initState();
    _stream = _watch();
  }

  Stream<List<Map<String, dynamic>>> _watch() =>
      ActivityRepository().watchNotifications(
        widget.uid,
        organizationId: widget.organizationId,
      );

  Future<void> _openOrganizationActivity(String id) async {
    final repository = ActivityRepository();
    try {
      final destination =
          await repository.organizationDestination(widget.uid, id);
      if (!mounted) return;
      if (destination == null) {
        notedToast(
            context, 'This organization activity is no longer available.');
        return;
      }
      final roomId = destination.roomId;
      final event = destination.event;
      final Widget page;
      if (event == 'room_note_published' && roomId != null) {
        final notes = RoomNoteRepository(roomId);
        final note = await notes.find(destination.entityId);
        if (!mounted) return;
        if (note == null) {
          notedToast(context, 'This room note is no longer available.');
          return;
        }
        page = AddEditNotePage(note: note, roomNotes: notes);
      } else if (event.startsWith('task_') && roomId != null) {
        page = OrganizationTaskPage(
            taskId: destination.entityId,
            roomId: roomId,
            organizationId: destination.organizationId);
      } else if (event == 'invitation') {
        page = OrganizationInvitationPage.fromActivity(
            invitationId: destination.entityId);
      } else if (destination.channelId != null &&
          (roomId != null ||
              showsChannels(await OrganizationRepository()
                  .scopes(destination.organizationId)))) {
        page = OrganizationHierarchyPage(
          repository: OrganizationRepository(),
          organizationId: destination.organizationId,
          channelId: destination.channelId,
          roomId: roomId,
        );
      } else {
        page = OrganizationWorkspacesPage(
            organizationId: destination.organizationId);
      }

      if (!mounted || !repository.ownsCurrentSession(widget.uid)) return;
      final navigator = Navigator.of(context);
      navigator.pop();
      await navigator.push<void>(MaterialPageRoute(builder: (_) => page));
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Couldn’t open this organization activity.');
      }
    }
  }

  Future<void> _open(Map<String, dynamic> data) async {
    final notificationId = data['id'] as String? ?? '';
    if (notificationId.isNotEmpty && data['read'] != true) {
      try {
        await ActivityRepository().markAsRead(widget.uid, [notificationId]);
      } catch (_) {
        // Opening the destination still works when marking read fails.
      }
    }
    if (!mounted) return;
    if (data['type'] == 'organization') {
      await _openOrganizationActivity(data['id'] as String? ?? '');
      return;
    }
    final id = data['noteId'] as String?;
    if (id != null && id.isNotEmpty) {
      try {
        final note = await NoteRepository().getNoteById(id);
        if (!mounted) return;
        if (note != null) {
          Navigator.pop(context);
          openNote(context, note);
        } else {
          notedToast(context, 'This note is no longer available.');
        }
      } catch (error) {
        if (mounted) notedToast(context, 'Couldn’t open this note.');
      }
    } else {
      Navigator.pop(context);
      if (widget.onConnections != null) {
        widget.onConnections!();
      } else {
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Connections')),
                body: const ConnectionsPage())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthViewModel?>();
    if (!ActivityRepository().ownsCurrentSession(widget.uid)) {
      return const Center(child: Text('Sign in to view activity.'));
    }
    return _activityContent();
  }

  Widget _activityContent() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, 16, 16),
            child: Row(children: [
              Expanded(
                  child: Text('Activity',
                      style: Theme.of(context).textTheme.titleLarge)),
              IconButton(
                  tooltip: 'Close Activity',
                  onPressed: () => Navigator.pop(context),
                  icon: const ReferenceIcon('x'))
            ])),
        Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _stream,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        child: InlineError('Couldn’t load activity.',
                            onRetry: () => setState(() {
                                  _stream = _watch();
                                })));
                  }
                  if (!snapshot.hasData) {
                    return const Padding(
                        padding: EdgeInsets.all(AppSpacing.gutter),
                        child: NoteSkeleton());
                  }
                  final docs = snapshot.data!;
                  final unreadIds = docs
                      .where((d) =>
                          d['read'] != true &&
                          (d['id'] as String? ?? '').isNotEmpty)
                      .map((d) => d['id'] as String)
                      .toList();
                  if (docs.isEmpty) {
                    return Padding(
                        padding: const EdgeInsets.all(AppSpacing.gutter),
                        child: EmptyState(
                            title: 'All caught up',
                            message: widget.organizationId == null
                                ? 'Connection requests and shared-note activity will appear here.'
                                : 'Organization activity will appear here.'));
                  }
                  final hasOrg = docs.any((d) => d['type'] == 'organization');
                  final hasPersonal =
                      docs.any((d) => d['type'] != 'organization');
                  final showFilter =
                      widget.organizationId == null && hasOrg && hasPersonal;
                  final filtered = !showFilter || _filter == 'all'
                      ? docs
                      : docs
                          .where((d) => _filter == 'org'
                              ? d['type'] == 'organization'
                              : d['type'] != 'organization')
                          .toList();
                  return Column(
                    children: [
                      if (unreadIds.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                              AppSpacing.sheetGutter, 0, AppSpacing.gutter, 4),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () async {
                                try {
                                  await ActivityRepository()
                                      .markAsRead(widget.uid, unreadIds);
                                } catch (_) {
                                  if (context.mounted) {
                                    notedToast(context,
                                        'Couldn’t mark activity read.');
                                  }
                                }
                              },
                              icon: const ReferenceIcon('check', size: 16),
                              label: const Text('Mark all read'),
                            ),
                          ),
                        ),
                      if (showFilter)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                              AppSpacing.sheetGutter,
                              0,
                              AppSpacing.sheetGutter,
                              10),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: const Text('All'),
                                  selected: _filter == 'all',
                                  onSelected: (_) =>
                                      setState(() => _filter = 'all'),
                                ),
                                ChoiceChip(
                                  label: const Text('Organizations'),
                                  selected: _filter == 'org',
                                  onSelected: (_) =>
                                      setState(() => _filter = 'org'),
                                ),
                                ChoiceChip(
                                  label: const Text('Personal'),
                                  selected: _filter == 'personal',
                                  onSelected: (_) =>
                                      setState(() => _filter = 'personal'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(
                        child: ListView.builder(
                            padding: AppSpacing.sheet,
                            itemCount: filtered.length,
                            itemBuilder: (context, i) {
                              final data = filtered[i],
                                  title = data['title'] as String? ??
                                      'Noted activity',
                                  body = data['body'] as String? ?? '',
                                  unread = data['read'] != true,
                                  rawDate = data['createdAt'],
                                  date = rawDate is DateTime
                                      ? rawDate
                                      : DateTime.tryParse('${rawDate ?? ''}');
                              return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      vertical: 8, horizontal: 4),
                                  leading: NotedAvatar(
                                      name:
                                          data['actorName'] as String? ?? title,
                                      uid: data['actorId'] as String? ??
                                          (data['id'] as String? ?? '$i')),
                                  title: Row(
                                    children: [
                                      if (unread)
                                        Container(
                                          width: 7,
                                          height: 7,
                                          margin:
                                              const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                        ),
                                      Expanded(
                                        child: Text(title,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(
                                                    fontWeight: unread
                                                        ? FontWeight.w700
                                                        : FontWeight.w600)),
                                      ),
                                    ],
                                  ),
                                  subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (data['type'] == 'organization' &&
                                            (data['actorName'] as String? ?? '')
                                                .trim()
                                                .isNotEmpty)
                                          Text(data['actorName'] as String,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium),
                                        if (body.isNotEmpty)
                                          Text(body,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium),
                                        if (date != null)
                                          Text(relativeTime(date),
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall)
                                      ]),
                                  trailing:
                                      const ReferenceIcon('next', size: 16),
                                  onTap: () => _open(data));
                            }),
                      ),
                    ],
                  );
                }))
      ]);
}
