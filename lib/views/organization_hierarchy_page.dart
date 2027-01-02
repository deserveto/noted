import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_model.dart';
import '../models/organization_membership.dart';
import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_invite_dialog.dart';
import '../widgets/organization_progress.dart';
import '../widgets/organization_room_overview.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';
import 'organization_channel_progress_page.dart';
import 'organization_task_editor.dart';
import 'organization_task_page.dart';
import 'organization_workspaces_page.dart';
import 'room_notes_page.dart';
import 'room_tasks_page.dart';

class OrganizationHierarchyPage extends StatefulWidget {
  const OrganizationHierarchyPage({
    super.key,
    required this.repository,
    required this.organizationId,
    this.organizationName,
    this.channelId,
    this.channelName,
    this.roomId,
  });

  final OrganizationRepository repository;
  final String organizationId;
  final String? organizationName;
  final String? channelId;
  final String? channelName;
  final String? roomId;

  @override
  State<OrganizationHierarchyPage> createState() =>
      _OrganizationHierarchyPageState();
}

typedef _Hierarchy = ({
  String organizationName,
  String? channelName,
  bool showChannel,
  OrganizationRole? organizationRole,
  OrganizationScope? scope,
  ScopeRole? scopeRole,
  List<OrganizationScope> children,
  bool available,
  bool manage,
  bool createChild,
  bool manageGrants,
  bool canInvite,
  List<ScopeInvitation> invitations,
  bool grantManager,
  List<OrganizationMember> members,
  Map<String, ScopeRole> grants,
  Map<String, ScopeRole> channelGrants,
  bool? hasContent,
});

enum _GrantAction { manager, member, viewer, remove }

enum _ScopeMenuAction { rename, archive, restore, delete }

class _OrganizationHierarchyPageState extends State<OrganizationHierarchyPage>
    with WidgetsBindingObserver {
  OrganizationRepository get _repo => widget.repository;
  String get _organizationId => widget.organizationId;
  String? get _channelId => widget.channelId;
  String? get _roomId => widget.roomId;
  bool get _isRoot => _channelId == null;

  late final String? _uid = _repo.userId;
  late final _tasks = _repo.tasks();
  late final _notes = _repo.notes(_roomId!);
  late Future<_Hierarchy> _snapshot;
  bool _busy = false;
  bool get _sameAccount => _uid != null && _uid == _repo.userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _sameAccount) setState(_refresh);
  }

  void _refresh() {
    _snapshot = _load();
    _snapshot.ignore();
  }

  Future<_Hierarchy> _load() async {
    final channelId = _channelId;
    final organization =
        _sameAccount ? await _repo.find(_organizationId) : null;
    final role = organization != null && !organization.isArchived
        ? await _repo.role(_organizationId)
        : null;
    final scope = role != null && channelId != null
        ? await _repo.scope(_organizationId, channelId, _roomId)
        : null;
    final available = role != null && (channelId == null || scope != null);
    final active = available && scope?.archived != true;
    final scopeRole = scope != null && channelId != null
        ? await _repo.scopeRole(channelId, roomId: _roomId)
        : null;
    final manager = scopeRole == ScopeRole.manager;
    final organizationManager = role?.managesMembers == true;
    final canGrant =
        active && manager && (_roomId != null || organizationManager);
    final orgName = organization?.name ?? widget.organizationName ?? '';
    String? resolvedChannelName = widget.channelName;
    var showChannel = true;
    if (channelId != null && _roomId == null) {
      resolvedChannelName = scope?.name ?? resolvedChannelName;
    } else if (channelId != null && available) {
      final channels = await _repo.scopes(_organizationId);
      showChannel = showsChannels(channels);
      resolvedChannelName = channels
              .where((channel) => channel.id == channelId)
              .firstOrNull
              ?.name ??
          resolvedChannelName;
    }

    if (active && organization != null && channelId != null) {
      OrgRecentContext.record(
        _uid,
        organizationId: _organizationId,
        organizationName: organization.name,
        channelId: channelId,
        channelName: showChannel ? resolvedChannelName : null,
        roomId: _roomId,
        roomName: _roomId == null ? null : scope?.name,
      );
    }

    return (
      organizationName: orgName,
      channelName: resolvedChannelName,
      showChannel: showChannel,
      organizationRole: role,
      scope: scope,
      scopeRole: scopeRole,
      children: active && _roomId == null
          ? await _repo.scopes(_organizationId, channelId: channelId)
          : const <OrganizationScope>[],
      available: available,
      manage: manager,
      createChild:
          active && (channelId == null ? organizationManager : manager),
      manageGrants: canGrant,
      canInvite: active && manager && channelId != null,
      invitations: active && manager && channelId != null
          ? await _repo.scopeInvitations(_organizationId, channelId, _roomId)
          : const <ScopeInvitation>[],
      grantManager: canGrant &&
          channelId != null &&
          await _repo.scopeRole(channelId) == ScopeRole.manager,
      members: canGrant
          ? await _repo.members(_organizationId)
          : const <OrganizationMember>[],
      grants: canGrant && channelId != null
          ? await _repo.scopeMembers(channelId, roomId: _roomId)
          : const <String, ScopeRole>{},
      channelGrants: canGrant && channelId != null && _roomId != null
          ? await _repo.inheritedRoomRoles(channelId, _roomId!)
          : const <String, ScopeRole>{},
      hasContent: manager && channelId != null && scope!.archived
          ? await _repo.areaHasContent(channelId, roomId: _roomId)
          : null,
    );
  }

  Future<void> _open(OrganizationScope child, _Hierarchy data) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          settings: RouteSettings(
            name: _isRoot
                ? orgChannelRouteName(child.id)
                : orgRoomRouteName(child.id),
          ),
          builder: (_) => OrganizationHierarchyPage(
                repository: _repo,
                organizationId: _organizationId,
                organizationName: data.organizationName,
                channelId: _channelId ?? child.id,
                channelName: _isRoot ? child.name : data.scope?.name,
                roomId: _isRoot ? null : child.id,
              )),
    );
    if (mounted) setState(_refresh);
  }

  /// Opening reads from the server first, so a second quick tap would open a
  /// second page.
  bool _opening = false;

  Future<void> _openNote(NoteModel note, String roomLabel) async {
    if (_opening) return;
    _opening = true;
    try {
      await openRoomNote(
        context,
        editor: _repo.notes(_roomId!),
        noteId: note.noteId,
        roomLabel: roomLabel,
        organizationId: _organizationId,
      );
    } catch (_) {
      if (mounted) notedToast(context, 'This room note is unavailable.');
    } finally {
      _opening = false;
    }
  }

  Future<void> _openTask(OrganizationTask task) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => OrganizationTaskPage(
            taskId: task.id,
            roomId: task.roomId,
            organizationId: _organizationId,
          ),
        ),
      );

  Future<void> _newTask(ScopeRole role) async {
    if (_opening) return;
    _opening = true;
    try {
      await editOrganizationTask(context,
          repository: _tasks,
          roomId: _roomId!,
          mayAssign: role == ScopeRole.manager);
    } catch (_) {
      if (mounted) {
        notedToast(context,
            'Couldn’t create the task. Check your access and try again.');
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _newNote(String roomLabel) async {
    if (_opening) return;
    _opening = true;
    try {
      await createRoomNote(context,
          roomId: _roomId!,
          roomLabel: roomLabel,
          organizationId: _organizationId);
    } catch (_) {
      if (mounted) {
        notedToast(
            context, 'Couldn’t start a note. Check your access and try again.');
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _renameOrCreate([OrganizationScope? scope]) async {
    final isRoom = scope == null ? !_isRoot : _roomId != null;
    final kind = isRoom ? 'room' : 'channel';
    final creating = scope == null;
    final value = (await askOrgName(context,
            title: creating ? 'New $kind' : 'Rename $kind',
            label: isRoom ? 'Room name' : 'Channel name',
            confirmLabel: creating ? 'Create' : 'Save',
            initialName: scope?.name ?? ''))
        ?.name;
    if (!mounted || value == null) return;
    await _run(
        () => _repo.manageScope(
              _organizationId,
              channelId: _channelId,
              roomId: _roomId,
              isRoom: isRoom,
              action: ScopeAction.save,
              name: value,
            ),
        creating ? '${isRoom ? 'Room' : 'Channel'} created.' : 'Saved.');
  }

  Future<void> _changeArchive(
      OrganizationScope scope, ScopeAction action) async {
    final isRoom = _roomId != null;
    final kind = isRoom ? 'room' : 'channel';
    final deleting = action == ScopeAction.delete;
    if (action != ScopeAction.restore) {
      final accepted = await notedConfirm(
        context,
        title: deleting ? 'Delete $kind?' : 'Archive $kind?',
        message: deleting
            ? 'Only an empty $kind can be deleted. This can’t be undone.'
            : 'Members will lose access until a manager restores this $kind.',
        confirmLabel: deleting ? 'Delete' : 'Archive',
        destructive: deleting,
      );
      if (!mounted || !accepted) return;
    }
    await _run(() async {
      await _repo.manageScope(_organizationId,
          channelId: _channelId,
          roomId: _roomId,
          isRoom: isRoom,
          action: action);
      if (deleting && mounted) Navigator.of(context).pop();
    }, deleting ? 'Deleted.' : 'Updated.');
  }

  Future<void> _inviteScope(bool mayDelegate, String areaName) async {
    final channelId = _channelId;
    if (channelId == null) return;
    final invitation = await showOrganizationInviteDialog(
      context,
      roles: [
        if (mayDelegate) ScopeRole.manager,
        ScopeRole.member,
        ScopeRole.viewer
      ],
      initialRole: ScopeRole.member,
      roleLabel: (value) => value.label,
      roleDescription: (value) => switch (value) {
        ScopeRole.manager => _roomId == null
            ? 'Manage this channel, its rooms, tasks, notes, and access.'
            : 'Manage this room, its notes, tasks, assignments, and access.',
        ScopeRole.member =>
          'Create and edit shared notes and tasks in this ${_roomId == null ? 'channel' : 'room'}.',
        ScopeRole.viewer => 'Read notes, tasks, and progress without editing.',
      },
    );
    if (!mounted || invitation == null) return;
    await _run(() async {
      final receipt = await _repo.inviteToScope(
        _organizationId,
        channelId,
        _roomId,
        invitation.email,
        invitation.role,
        invitation.delivery,
      );
      if (!mounted || !_sameAccount) return;
      reportInvitation(context,
          receipt: receipt, request: invitation, area: areaName);
    });
  }

  Future<void> _revokeInvitation(ScopeInvitation invitation) async {
    final confirmed = await notedConfirm(
      context,
      title: 'Revoke invitation?',
      message:
          '${invitation.email} will no longer be able to accept this invitation.',
      confirmLabel: 'Revoke',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => _repo.revokeInvitation(_organizationId, invitation.id),
      'Invitation revoked.',
    );
  }

  Future<void> _run(Future<void> Function() action, [String? success]) async {
    if (_busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await action();
      if (success != null && mounted && _sameAccount) {
        notedToast(context, success);
      }
    } on BackendFunctionException catch (error) {
      if (mounted && _sameAccount) notedToast(context, error.message);
    } on PostgrestException catch (error) {
      if (mounted && _sameAccount) {
        notedToast(
            context,
            switch (error.code) {
              '42501' => 'You no longer have permission for this change.',
              '23503' => _undeletableReason,
              _ => 'Couldn’t save the change. Try again.',
            });
      }
    } catch (_) {
      if (mounted && _sameAccount) {
        notedToast(context, 'Couldn’t save the change. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  String get _undeletableReason => _roomId == null
      ? 'This channel can’t be deleted because it has rooms. You can restore it from the top-right menu.'
      : 'This room can’t be deleted because it has notes or tasks, including archived ones. You can restore it from the top-right menu.';

  List<Widget> _permissions(_Hierarchy data) {
    final eligible = data.members
        .where((member) => !member.role.managesMembers && member.userId != _uid)
        .toList();
    return [
      NotedSection(title: _roomId == null ? 'Channel access' : 'Room access'),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          _roomId == null
              ? 'Applies to every room in this channel.'
              : 'Some people also have access from outside this room.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (eligible.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('No other members in this organization yet.'),
        )
      else
        NotedSection(
          children: [
            for (final member in eligible) _memberGrant(member, data),
          ],
        ),
    ];
  }

  /// Only owners and admins see every channel. For anyone else, a single
  /// visible channel does not mean there are no others.
  bool _seesEveryRoom(_Hierarchy data) =>
      data.organizationRole?.managesMembers == true;

  Widget _memberGrant(OrganizationMember member, _Hierarchy data) {
    final direct = data.grants[member.userId];
    final inherited =
        _roomId == null ? null : data.channelGrants[member.userId];
    final statusText = direct != null
        ? direct.label
        : inherited != null
            ? '${inherited.label} · ${data.showChannel ? 'From the channel' : _seesEveryRoom(data) ? 'Access to all rooms' : 'Inherited access'}'
            : 'No access';
    final choices = <_GrantAction>[
      if (data.grantManager && member.role != OrganizationRole.viewer)
        _GrantAction.manager,
      if (member.role != OrganizationRole.viewer) _GrantAction.member,
      _GrantAction.viewer,
      if (direct != null) _GrantAction.remove,
    ];
    return NotedRow(
      leading: NotedAvatar(name: member.name, uid: member.userId, size: 36),
      title: member.name,
      subtitle: statusText,
      trailing: !data.grantManager && direct == ScopeRole.manager
          ? null
          : NotedMenuButton<_GrantAction>(
              enabled: !_busy,
              tooltip: 'Change access for ${member.name}',
              options: [
                for (final choice in choices)
                  choice == _GrantAction.remove
                      ? NotedOption(
                          choice,
                          inherited == null
                              ? 'Remove access'
                              : 'Use inherited access',
                          danger: inherited == null)
                      : NotedOption(
                          choice, ScopeRole.values.byName(choice.name).label,
                          selected: choice.name == direct?.name),
              ],
              onSelected: (choice) => _run(
                  () => _repo.setScopeMember(
                        _organizationId,
                        _channelId!,
                        _roomId,
                        member.userId,
                        choice == _GrantAction.remove
                            ? null
                            : ScopeRole.values.byName(choice.name),
                      ),
                  'Access updated.'),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Hierarchy>(
        future: _snapshot,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final scope = data?.scope;
          final manage = data?.manage == true && scope != null;
          return NotedPage(
            title: _isRoot
                ? 'Channels'
                : scope?.name ?? (_roomId == null ? 'Channel' : 'Room'),
            actions: [
              if (_isRoot && data?.createChild == true)
                IconButton(
                    tooltip: 'New channel',
                    onPressed: _busy ? null : _renameOrCreate,
                    icon: const ReferenceIcon('plus')),
              if (manage)
                NotedMenuButton<_ScopeMenuAction>(
                    tooltip: _roomId == null ? 'Manage channel' : 'Manage room',
                    enabled: !_busy,
                    options: [
                      if (!scope.archived)
                        const NotedOption(_ScopeMenuAction.rename, 'Rename'),
                      scope.archived
                          ? const NotedOption(
                              _ScopeMenuAction.restore, 'Restore')
                          : const NotedOption(
                              _ScopeMenuAction.archive, 'Archive'),
                      if (scope.archived && data?.hasContent != true)
                        const NotedOption(_ScopeMenuAction.delete, 'Delete',
                            danger: true),
                    ],
                    onSelected: (action) => switch (action) {
                          _ScopeMenuAction.rename => _renameOrCreate(scope),
                          _ScopeMenuAction.archive =>
                            _changeArchive(scope, ScopeAction.archive),
                          _ScopeMenuAction.restore =>
                            _changeArchive(scope, ScopeAction.restore),
                          _ScopeMenuAction.delete =>
                            _changeArchive(scope, ScopeAction.delete),
                        }),
            ],
            titleInBody:
                _sameAccount && !snapshot.hasError && data?.available == true,
            body: StreamBuilder<AuthState>(
              stream: _repo.authChanges,
              builder: (context, _) => !_sameAccount
                  ? const Padding(
                      padding: EdgeInsets.all(AppSpacing.gutter),
                      child: Text('Sign in to open this organization.'),
                    )
                  : snapshot.connectionState != ConnectionState.done &&
                          !snapshot.hasData
                      ? NotedStatus.loading(_roomId != null
                          ? 'Loading room'
                          : _isRoot
                              ? 'Loading channels'
                              : 'Loading channel')
                      : snapshot.hasError
                          ? Padding(
                              padding: const EdgeInsets.all(AppSpacing.gutter),
                              child: NotedStatus.error(
                                  'Couldn’t load this area.',
                                  onRetry: () => setState(_refresh)),
                            )
                          : !(data?.available ?? false)
                              ? const Padding(
                                  padding: EdgeInsets.all(AppSpacing.gutter),
                                  child: NotedStatus.empty('Area unavailable',
                                      message:
                                          'This area is no longer available to your account.'),
                                )
                              : _buildContent(data!),
            ),
          );
        },
      );

  /// The organization breadcrumb segment: pops to the organization's own
  /// detail page if it is still on the stack, otherwise pushes it fresh
  /// (for example when this page was reached through an Activity deep
  /// link that never put the detail page on this stack).
  OrgBreadcrumbSegment _organizationSegment(_Hierarchy data) => (
        label: data.organizationName,
        onTap: () => navigateToOrgLevel(
              context,
              routeName: orgOrganizationRouteName(_organizationId),
              fallback: (_) => OrganizationWorkspacesPage(
                repository: _repo,
                organizationId: _organizationId,
              ),
            ),
      );

  /// The channel breadcrumb segment, shown only while viewing a room. See
  /// [_organizationSegment] for the pop-or-push rule.
  OrgBreadcrumbSegment _channelSegment(_Hierarchy data) {
    final channelId = _channelId;
    return (
      label: data.channelName ?? '',
      onTap: channelId == null
          ? null
          : () => navigateToOrgLevel(
                context,
                routeName: orgChannelRouteName(channelId),
                fallback: (_) => OrganizationHierarchyPage(
                  repository: _repo,
                  organizationId: _organizationId,
                  organizationName: data.organizationName,
                  channelId: channelId,
                  channelName: data.channelName,
                ),
              ),
    );
  }

  Widget _buildContent(_Hierarchy data) {
    final scope = data.scope;
    final namesChannel =
        data.showChannel && (data.channelName ?? '').isNotEmpty;
    final ancestorNames = [
      if (data.organizationName.isNotEmpty) data.organizationName,
      if (namesChannel) data.channelName!,
    ];
    final roomBreadcrumb = [
      _organizationSegment(data),
      if (namesChannel) _channelSegment(data),
    ];
    final roomLabel = [
      ...ancestorNames,
      if (scope != null) scope.name,
    ].join(' / ');
    final activeChildren = data.children.where((c) => !c.archived).toList();
    final archivedChildren = data.children.where((c) => c.archived).toList();

    return RefreshIndicator(
      onRefresh: () async {
        setState(_refresh);
        try {
          await _snapshot;
        } catch (_) {
          // The builder displays the refresh error.
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter, 0, AppSpacing.gutter, 40),
        children: [
          NotedTitle(_isRoot ? 'Channels' : scope?.name ?? 'Room'),
          if (_isRoot)
            Text('Channels group rooms. Names show once there are two.',
                style: Theme.of(context).textTheme.bodySmall)
          else if (scope != null) ...[
            OrgBreadcrumb([
              if (_roomId == null) _organizationSegment(data),
              if (_roomId != null) ...roomBreadcrumb,
            ]),
            if (scope.archived)
              NotedStatus.notice(data.hasContent == true
                  ? _undeletableReason
                  : 'This ${_roomId == null ? 'channel' : 'room'} is archived. Use the top-right menu to restore or delete it.')
            else if (data.scopeRole == ScopeRole.viewer)
              const NotedStatus.notice('View only'),
          ],
          if (_roomId != null && scope?.archived != true) ...[
            OrgTaskProgressSection(
              repository: _tasks,
              scopeId: _roomId!,
              watches: [
                for (final table in const [
                  'organization_tasks',
                  'organization_room_members',
                ])
                  (
                    table: table,
                    filterColumn: 'room_id',
                    filterValue: _roomId,
                  ),
              ],
              load: () => _tasks.roomProgress(_channelId!, _roomId!),
              title: null,
              emptyMessage: 'No active tasks in this room yet.',
            ),
            OrgRoomOverview(
              roomId: _roomId!,
              organizationId: _organizationId,
              tasks: _tasks,
              notes: _notes,
              onOpenTask: _openTask,
              onOpenNote: (note) => _openNote(note, roomLabel),
              onNewTask: _newTask,
              onNewNote: () => _newNote(roomLabel),
              onAllTasks: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                    builder: (_) => RoomTasksPage(
                          roomId: _roomId!,
                          organizationId: _organizationId,
                          roomName: scope?.name,
                          roomLabel: roomLabel,
                          breadcrumb: roomBreadcrumb,
                        )),
              ),
              onAllNotes: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                    builder: (_) => RoomNotesPage(
                          roomId: _roomId!,
                          organizationId: _organizationId,
                          roomName: scope?.name,
                          roomLabel: roomLabel,
                          breadcrumb: roomBreadcrumb,
                        )),
              ),
            ),
          ],
          if (_channelId != null && _roomId == null && scope?.archived != true)
            NotedSection(
              children: [
                NotedRow(
                    title: 'Task progress',
                    onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                              builder: (_) => OrganizationChannelProgressPage(
                                    organizationId: _organizationId,
                                    channelId: _channelId!,
                                    channelName: scope?.name,
                                    organizationName: data.organizationName,
                                  )),
                        )),
              ],
            ),
          if (_roomId == null && scope?.archived != true) ...[
            if (_isRoot)
              const SizedBox(height: 16)
            else
              NotedSection(
                  title: 'Rooms',
                  action: data.createChild ? 'New room' : null,
                  onAction: _busy ? null : _renameOrCreate),
            if (activeChildren.isEmpty && archivedChildren.isEmpty)
              NotedStatus.empty(
                  _isRoot ? 'No channels available' : 'No rooms yet',
                  message: data.createChild
                      ? null
                      : '${_isRoot ? 'Channels' : 'Rooms'} you have access to will appear here.',
                  actionLabel: data.createChild
                      ? (_isRoot ? 'New channel' : 'New room')
                      : null,
                  onAction: _busy ? null : _renameOrCreate)
            else ...[
              if (activeChildren.isNotEmpty)
                NotedSection(
                  children: [
                    for (final child in activeChildren)
                      NotedRow(
                          title: child.name, onTap: () => _open(child, data)),
                  ],
                ),
              if (archivedChildren.isNotEmpty) ...[
                NotedSection(title: 'Archived', children: [
                  for (final child in archivedChildren)
                    NotedRow(
                        title: child.name, onTap: () => _open(child, data)),
                ]),
              ],
            ],
          ],
          if (data.manageGrants) ..._permissions(data),
          if (data.canInvite) ...[
            NotedSection(
                title: 'Invitations',
                action: 'Invite member',
                onAction: _busy
                    ? null
                    : () => _inviteScope(
                        data.grantManager,
                        scope == null
                            ? data.organizationName
                            : '${scope.name} in ${data.organizationName}')),
            if (data.invitations.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('No invitations yet.'),
              )
            else
              NotedSection(
                children: [
                  for (final invitation in data.invitations)
                    NotedRow(
                      title: invitation.email,
                      subtitle:
                          '${invitation.role.label} · ${invitationStatusLabel(invitation.status)}',
                      trailing: invitation.status == 'pending'
                          ? TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _revokeInvitation(invitation),
                              child: const Text('Revoke'),
                            )
                          : null,
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
