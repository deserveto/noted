import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_model.dart';
import '../models/organization_membership.dart';
import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_invite_dialog.dart';
import '../widgets/organization_progress.dart';
import '../widgets/organization_room_overview.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';
import 'organization_channel_progress_page.dart';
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

  Future<void> _openNote(NoteModel note, String roomLabel) async {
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

  Future<void> _renameOrCreate([OrganizationScope? scope]) async {
    final isRoom = scope == null ? !_isRoot : _roomId != null;
    final kind = isRoom ? 'room' : 'channel';
    final creating = scope == null;
    final form = GlobalKey<FormState>();
    final controller = TextEditingController(text: scope?.name ?? '');
    var valid = controller.text.trim().isNotEmpty;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(creating ? 'New $kind' : 'Rename $kind'),
          content: Form(
            key: form,
            child: OrgField(
              controller: controller,
              label: isRoom ? 'Room name' : 'Channel name',
              autofocus: true,
              maxLength: 100,
              onChanged: (value) =>
                  setState(() => valid = value.trim().isNotEmpty),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: !valid
                  ? null
                  : () {
                      if (form.currentState!.validate()) {
                        Navigator.pop(context, controller.text.trim());
                      }
                    },
              child: Text(creating ? 'Create' : 'Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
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
      SectionHeader(_roomId == null ? 'Channel access' : 'Room access'),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          _roomId == null
              ? 'Organization owners and admins automatically manage every channel. Channel grants apply to all rooms inside it.'
              : data.showChannel
                  ? 'Channel grants are inherited automatically here unless you set a direct room grant.'
                  : 'People with access to all rooms can open this one too. You can also give someone access to just this room.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (eligible.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('No other members in this organization yet.'),
        )
      else
        OrgSectionCard(
          children: [
            for (final member in eligible) _memberGrant(member, data),
          ],
        ),
    ];
  }

  /// Owners and admins manage every channel and room automatically, so the
  /// backend always reports their scope role as manager. Showing that raw
  /// label next to the "Owner" pill they see at the organization level would
  /// read as a contradiction, so an owner or admin sees their organization
  /// role with "access inherited" instead of a bare "Manager".
  String _effectiveRoleLabel(_Hierarchy data) => switch (data.organizationRole) {
        OrganizationRole.owner => 'Owner · access inherited',
        OrganizationRole.admin => 'Admin · access inherited',
        _ => data.scopeRole?.label ?? '',
      };

  Widget _memberGrant(OrganizationMember member, _Hierarchy data) {
    final direct = data.grants[member.userId];
    final inherited =
        _roomId == null ? null : data.channelGrants[member.userId];
    final statusText = direct != null
        ? _roomId == null
            ? '${direct.label} · Direct channel grant'
            : '${direct.label} · Direct room grant'
        : inherited != null
            ? '${inherited.label} · ${data.showChannel ? 'Inherited from channel' : 'Access to all rooms'}'
            : member.role == OrganizationRole.viewer
                ? 'Organization Viewer · No direct grant'
                : 'No direct grant';
    final choices = <_GrantAction>[
      if (data.grantManager && member.role != OrganizationRole.viewer)
        _GrantAction.manager,
      if (member.role != OrganizationRole.viewer) _GrantAction.member,
      _GrantAction.viewer,
      if (direct != null) _GrantAction.remove,
    ];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: NotedAvatar(name: member.name, uid: member.userId, size: 36),
      title: Text(member.name),
      subtitle: Text(statusText),
      trailing: !data.grantManager && direct == ScopeRole.manager
          ? const OrgRolePill('Manager')
          : PopupMenuButton<_GrantAction>(
              enabled: !_busy,
              tooltip: 'Change access for ${member.name}',
              itemBuilder: (_) => [
                for (final choice in choices)
                  PopupMenuItem(
                    value: choice,
                    child: Text(choice == _GrantAction.remove
                        ? 'Remove direct grant'
                        : ScopeRole.values.byName(choice.name).label),
                  ),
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
          return Scaffold(
            appBar: AppBar(
              // Root shows the organization name here since the page body's
              // own heading already says "Channels"; repeating "Channels"
              // in both places would print the same title twice.
              title: Text(_isRoot
                  ? (data?.organizationName.trim().isNotEmpty == true
                      ? data!.organizationName
                      : 'Channels')
                  : (_roomId == null ? 'Channel' : 'Room')),
              actions: [
                if (manage)
                  PopupMenuButton<_ScopeMenuAction>(
                    tooltip: _roomId == null ? 'Manage channel' : 'Manage room',
                    enabled: !_busy,
                    icon: const ReferenceIcon('more'),
                    onSelected: (action) {
                      switch (action) {
                        case _ScopeMenuAction.rename:
                          _renameOrCreate(scope);
                        case _ScopeMenuAction.archive:
                          _changeArchive(scope, ScopeAction.archive);
                        case _ScopeMenuAction.restore:
                          _changeArchive(scope, ScopeAction.restore);
                        case _ScopeMenuAction.delete:
                          _changeArchive(scope, ScopeAction.delete);
                      }
                    },
                    itemBuilder: (_) => [
                      if (!scope.archived)
                        const PopupMenuItem(
                          value: _ScopeMenuAction.rename,
                          child: Text('Rename'),
                        ),
                      PopupMenuItem(
                        value: scope.archived
                            ? _ScopeMenuAction.restore
                            : _ScopeMenuAction.archive,
                        child: Text(scope.archived ? 'Restore' : 'Archive'),
                      ),
                      if (scope.archived && data?.hasContent != true)
                        PopupMenuItem(
                          value: _ScopeMenuAction.delete,
                          child: Text(
                            'Delete',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            body: StreamBuilder<AuthState>(
              stream: _repo.authChanges,
              builder: (context, _) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: !_sameAccount
                      ? const Padding(
                          padding: EdgeInsets.all(AppSpacing.gutter),
                          child: Text('Sign in to open this workspace.'),
                        )
                      : snapshot.connectionState != ConnectionState.done
                          ? const Center(
                              child: CircularProgressIndicator(
                              semanticsLabel: 'Loading channels and rooms',
                            ))
                          : snapshot.hasError
                              ? Padding(
                                  padding: const EdgeInsets.all(AppSpacing.gutter),
                                  child: InlineError(
                                      'Couldn’t load this workspace area.',
                                      onRetry: () => setState(_refresh)),
                                )
                              : !(data?.available ?? false)
                                  ? const Padding(
                                      padding: EdgeInsets.all(AppSpacing.gutter),
                                      child: EmptyState(
                                        title: 'Area unavailable',
                                        message:
                                            'This channel or room is no longer available to your account.',
                                      ),
                                    )
                                  : _buildContent(data!),
                ),
              ),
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
        padding: const EdgeInsets.all(AppSpacing.gutter),
        children: [
          if (_isRoot) ...[
            OrgBreadcrumb([_organizationSegment(data)]),
            const PageHeading(title: 'Channels'),
            const SizedBox(height: 8),
            Text(
              'Channels group rooms, for example by department. People see channel names only when there are two or more.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
          ] else if (scope != null) ...[
            OrgBreadcrumb([
              if (_roomId == null) _organizationSegment(data),
              if (_roomId != null) ...roomBreadcrumb,
            ]),
            PageHeading(title: scope.name),
            if (data.scopeRole != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OrgRolePill(_effectiveRoleLabel(data), accent: true),
                  if (data.scopeRole == ScopeRole.viewer)
                    Text(
                      'View-only access',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall,
                    ),
                ],
              ),
              if (!data.manage && !scope.archived) ...[
                const SizedBox(height: 6),
                Text(
                  _roomId == null
                      ? 'Channel managers, and organization owners or admins, can invite members and set channel access.'
                      : 'Room managers can invite members and set room access.',
                  style:
                      Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            if (scope.archived) ...[
              const SizedBox(height: 14),
              OrgNoticeBanner(
                icon: 'lock',
                message: data.hasContent == true
                    ? _undeletableReason
                    : 'This ${_roomId == null ? 'channel' : 'room'} is archived. Use the top-right menu to restore or delete it.',
              ),
            ],
            const SizedBox(height: 18),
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
              emptyMessage: 'No active tasks in this room yet.',
            ),
            OrgRoomOverview(
              roomId: _roomId!,
              tasks: _tasks,
              notes: _notes,
              onOpenTask: _openTask,
              onOpenNote: (note) => _openNote(note, roomLabel),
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
            OrgSectionCard(
              children: [
                OrgNavTile(
                  leading: const ReferenceIcon('target'),
                  title: 'Task progress',
                  subtitle: 'Active counts, overdue tasks and room filters',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => OrganizationChannelProgressPage(
                              organizationId: _organizationId,
                              channelId: _channelId!,
                              channelName: scope?.name,
                              organizationName: data.organizationName,
                            )),
                  ),
                ),
              ],
            ),
          if (_roomId == null && scope?.archived != true) ...[
            if (!_isRoot || data.createChild)
              SectionHeader(
                _isRoot ? 'Available channels' : 'Rooms',
                action: data.createChild
                    ? (_isRoot ? 'New channel' : 'New room')
                    : null,
                onAction: _busy ? null : _renameOrCreate,
              ),
            if (activeChildren.isEmpty && archivedChildren.isEmpty)
              EmptyState(
                title: _isRoot ? 'No channels available' : 'No rooms yet',
                message: data.createChild
                    ? (_isRoot
                        ? 'Create a channel to organize rooms and tasks.'
                        : 'Create a room for shared notes and tasks.')
                    : (_isRoot
                        ? 'Channels you have access to will appear here.'
                        : 'Rooms you have access to will appear here.'),
                actionLabel: data.createChild
                    ? (_isRoot ? 'New channel' : 'New room')
                    : null,
                onAction: _busy ? null : _renameOrCreate,
              )
            else ...[
              if (activeChildren.isNotEmpty)
                OrgSectionCard(
                  children: [
                    for (final child in activeChildren)
                      OrgNavTile(
                        leading: ReferenceIcon(_isRoot ? 'layers' : 'notes'),
                        title: child.name,
                        onTap: () => _open(child, data),
                      ),
                  ],
                ),
              if (archivedChildren.isNotEmpty) ...[
                const SectionHeader('Archived'),
                OrgSectionCard(
                  children: [
                    for (final child in archivedChildren)
                      OrgNavTile(
                        leading: ReferenceIcon(_isRoot ? 'layers' : 'notes'),
                        title: child.name,
                        subtitle: 'Archived',
                        onTap: () => _open(child, data),
                      ),
                  ],
                ),
              ],
            ],
          ],
          if (data.manageGrants) ..._permissions(data),
          if (data.canInvite) ...[
            SectionHeader(
              'Invitations',
              action: 'Invite member',
              onAction: _busy
                  ? null
                  : () => _inviteScope(
                      data.grantManager,
                      scope == null
                          ? data.organizationName
                          : '${scope.name} in ${data.organizationName}'),
            ),
            if (data.invitations.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('No scoped invitations yet.'),
              )
            else
              OrgSectionCard(
                children: [
                  for (final invitation in data.invitations)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      title: Text(invitation.email),
                      subtitle: Text(
                          '${invitation.role.label} · ${invitationStatusLabel(invitation.status)}'),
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
