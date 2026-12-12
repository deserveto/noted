import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_scope.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_invite_dialog.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import 'organization_channel_progress_page.dart';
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
    if (channelId != null && _roomId == null) {
      resolvedChannelName = scope?.name ?? resolvedChannelName;
    }

    if (active && organization != null && channelId != null) {
      OrgRecentContext.record(
        _uid,
        organizationId: _organizationId,
        organizationName: organization.name,
        channelId: channelId,
        channelName: resolvedChannelName,
        roomId: _roomId,
        roomName: _roomId == null ? null : scope?.name,
      );
    }

    return (
      organizationName: orgName,
      channelName: resolvedChannelName,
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
          ? await _repo.scopeMembers(channelId)
          : const <String, ScopeRole>{},
    );
  }

  Future<void> _open(OrganizationScope child, _Hierarchy data) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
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

  Future<void> _renameOrCreate([OrganizationScope? scope]) async {
    final isRoom = scope == null ? !_isRoot : _roomId != null;
    final kind = isRoom ? 'room' : 'channel';
    final form = GlobalKey<FormState>();
    var name = scope?.name ?? '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(scope == null ? 'New $kind' : 'Rename $kind'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: name,
            autofocus: true,
            maxLength: 100,
            decoration: InputDecoration(
                labelText: isRoom ? 'Room name' : 'Channel name'),
            onChanged: (value) => name = value,
            validator: (value) => name.trim().isEmpty ? 'Enter a name.' : null,
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, name.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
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
        'Saved.');
  }

  Future<void> _changeArchive(
      OrganizationScope scope, ScopeAction action) async {
    final isRoom = _roomId != null;
    final kind = isRoom ? 'room' : 'channel';
    final deleting = action == ScopeAction.delete;
    final scheme = Theme.of(context).colorScheme;
    if (action != ScopeAction.restore) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(deleting ? 'Delete $kind?' : 'Archive $kind?'),
          content: Text(deleting
              ? 'This permanently removes the archived $kind if it contains no shared content.'
              : 'Members will lose access until a manager restores this $kind.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: deleting
                  ? FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                    )
                  : null,
              child: Text(deleting ? 'Delete' : 'Archive'),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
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

  Future<void> _inviteScope(bool mayDelegate) async {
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
    await _run(
        () => _repo.inviteToScope(
              _organizationId,
              channelId,
              _roomId,
              invitation.email,
              invitation.role,
            ),
        'Invitation sent.');
  }

  Future<void> _revokeInvitation(ScopeInvitation invitation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revoke invitation?'),
        content: Text(
          '${invitation.email} will no longer be able to accept this invitation.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _repo.revokeInvitation(_organizationId, invitation.id),
      'Invitation revoked.',
    );
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && _sameAccount) notedToast(context, success);
    } on BackendFunctionException catch (error) {
      if (mounted && _sameAccount) notedToast(context, error.message);
    } on PostgrestException catch (error) {
      if (mounted && _sameAccount) {
        notedToast(
            context,
            switch (error.code) {
              '42501' => 'You no longer have permission for this change.',
              '23503' =>
                'Remove the remaining content before deleting this area.',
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
              : 'Channel grants are inherited automatically here unless you set a direct room grant.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 13),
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

  Widget _memberGrant(OrganizationMember member, _Hierarchy data) {
    final direct = data.grants[member.userId];
    final inherited =
        _roomId == null ? null : data.channelGrants[member.userId];
    final statusText = direct != null
        ? _roomId == null
            ? '${direct.label} · Direct channel grant'
            : '${direct.label} · Direct room grant'
        : inherited != null
            ? '${inherited.label} · Inherited from channel'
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
              title: Text(_isRoot
                  ? 'Channels'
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
                      if (scope.archived)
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
                          padding: EdgeInsets.all(24),
                          child: Text('Sign in to open this workspace.'),
                        )
                      : snapshot.connectionState != ConnectionState.done
                          ? const Center(
                              child: CircularProgressIndicator(
                              semanticsLabel: 'Loading channels and rooms',
                            ))
                          : snapshot.hasError
                              ? Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: InlineError(
                                      'Couldn’t load this workspace area.',
                                      onRetry: () => setState(_refresh)),
                                )
                              : !(data?.available ?? false)
                                  ? const Padding(
                                      padding: EdgeInsets.all(24),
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

  Widget _buildContent(_Hierarchy data) {
    final scope = data.scope;
    final roomLabel = [
      if (data.organizationName.isNotEmpty) data.organizationName,
      if (data.channelName != null && data.channelName!.isNotEmpty)
        data.channelName!,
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
        padding: const EdgeInsets.all(24),
        children: [
          if (_isRoot) ...[
            OrgBreadcrumb([data.organizationName]),
            const PageHeading(title: 'Channels'),
            const SizedBox(height: 16),
          ] else if (scope != null) ...[
            OrgBreadcrumb([
              data.organizationName,
              if (_roomId != null) data.channelName ?? '',
            ]),
            PageHeading(title: scope.name),
            if (data.scopeRole != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OrgRolePill(data.scopeRole!.label, accent: true),
                  if (data.scopeRole == ScopeRole.viewer)
                    Text(
                      'View-only access',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(fontSize: 13),
                    ),
                ],
              ),
            ],
            if (scope.archived) ...[
              const SizedBox(height: 14),
              OrgNoticeBanner(
                icon: 'lock',
                message:
                    'This ${_roomId == null ? 'channel' : 'room'} is archived. Use the top-right menu to restore or delete it.',
              ),
            ],
            const SizedBox(height: 18),
          ],
          if (_roomId != null && scope?.archived != true)
            OrgSectionCard(
              children: [
                OrgNavTile(
                  leading: const ReferenceIcon('notes'),
                  title: 'Notes',
                  subtitle: 'Shared rich-text notes and attachments',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => RoomNotesPage(
                              roomId: _roomId!,
                              organizationId: _organizationId,
                              roomName: scope?.name,
                              roomLabel: roomLabel,
                            )),
                  ),
                ),
                OrgNavTile(
                  leading: const ReferenceIcon('checkSquare'),
                  title: 'Tasks',
                  subtitle: 'Assigned tasks, deadlines and checklists',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => RoomTasksPage(
                              roomId: _roomId!,
                              organizationId: _organizationId,
                              roomName: scope?.name,
                              roomLabel: roomLabel,
                            )),
                  ),
                ),
              ],
            ),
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
              onAction: _busy ? null : () => _inviteScope(data.grantManager),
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
                          '${invitation.role.label} · ${invitation.status}'),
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
