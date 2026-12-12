import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_scope.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_invite_dialog.dart';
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
  OrganizationScope? scope,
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
});

enum _GrantAction { manager, member, viewer, remove }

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
    final manager = scope != null &&
        channelId != null &&
        await _repo.scopeRole(channelId, roomId: _roomId) == ScopeRole.manager;
    final organizationManager = role?.managesMembers == true;
    final canGrant =
        active && manager && (_roomId != null || organizationManager);
    return (
      scope: scope,
      children: active && _roomId == null
          ? await _repo.scopes(_organizationId, channelId: channelId)
          : const <OrganizationScope>[],
      available: available,
      manage: manager,
      createChild:
          active && (channelId == null ? organizationManager : manager),
      manageGrants: canGrant,
      canInvite: active && manager,
      invitations: active && manager
          ? await _repo.scopeInvitations(_organizationId, channelId, _roomId)
          : const <ScopeInvitation>[],
      grantManager:
          canGrant && await _repo.scopeRole(channelId) == ScopeRole.manager,
      members: canGrant
          ? await _repo.members(_organizationId)
          : const <OrganizationMember>[],
      grants: canGrant
          ? await _repo.scopeMembers(channelId, roomId: _roomId)
          : const <String, ScopeRole>{},
    );
  }

  Future<void> _open(OrganizationScope child) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => OrganizationHierarchyPage(
                repository: _repo,
                organizationId: _organizationId,
                channelId: _channelId ?? child.id,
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

  List<Widget> _permissions(_Hierarchy data) => [
        const Divider(),
        Text(_roomId == null ? 'Channel access' : 'Room access',
            style: Theme.of(context).textTheme.titleMedium),
        for (final member in data.members)
          if (!member.role.managesMembers && member.userId != _uid)
            _memberGrant(member, data),
      ];

  Widget _memberGrant(OrganizationMember member, _Hierarchy data) {
    final grant = data.grants[member.userId];
    final choices = <_GrantAction>[
      if (data.grantManager && member.role != OrganizationRole.viewer)
        _GrantAction.manager,
      if (member.role != OrganizationRole.viewer) _GrantAction.member,
      _GrantAction.viewer,
      if (grant != null) _GrantAction.remove,
    ];
    return ListTile(
      title: Text(member.name),
      subtitle: Text(grant?.label ?? 'No direct grant'),
      trailing: !data.grantManager && grant == ScopeRole.manager
          ? null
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
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(
                _isRoot ? 'Channels' : (_roomId == null ? 'Channel' : 'Room'))),
        body: StreamBuilder<AuthState>(
          stream: _repo.authChanges,
          builder: (context, _) => Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: !_sameAccount
                  ? const Text('Sign in to open this workspace.')
                  : FutureBuilder<_Hierarchy>(
                      future: _snapshot,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(
                              child: CircularProgressIndicator(
                            semanticsLabel: 'Loading channels and rooms',
                          ));
                        }
                        if (snapshot.hasError) {
                          return Padding(
                            padding: const EdgeInsets.all(24),
                            child: InlineError(
                                'Couldn’t load this workspace area.',
                                onRetry: () => setState(_refresh)),
                          );
                        }
                        final data = snapshot.data!;
                        if (!data.available) {
                          return const Text('This area is unavailable.');
                        }
                        final scope = data.scope;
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
                              if (scope != null) ...[
                                Text(scope.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineMedium),
                                if (scope.archived) const Text('Archived'),
                                if (data.manage)
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (!scope.archived)
                                        TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _renameOrCreate(scope),
                                            child: const Text('Rename')),
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _changeArchive(
                                                scope,
                                                scope.archived
                                                    ? ScopeAction.restore
                                                    : ScopeAction.archive),
                                        child: Text(scope.archived
                                            ? 'Restore'
                                            : 'Archive'),
                                      ),
                                      if (scope.archived)
                                        TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _changeArchive(
                                                    scope, ScopeAction.delete),
                                            child: const Text('Delete')),
                                    ],
                                  ),
                              ],
                              if (_roomId != null && scope?.archived != true)
                                ListTile(
                                  leading: const ReferenceIcon('notes'),
                                  title: const Text('Notes'),
                                  onTap: () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            RoomNotesPage(roomId: _roomId!)),
                                  ),
                                ),
                              if (_roomId != null && scope?.archived != true)
                                ListTile(
                                  leading: const ReferenceIcon('check'),
                                  title: const Text('Tasks'),
                                  onTap: () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                        builder: (_) => RoomTasksPage(
                                              roomId: _roomId!,
                                              organizationId: _organizationId,
                                            )),
                                  ),
                                ),
                              if (_channelId != null &&
                                  _roomId == null &&
                                  scope?.archived != true)
                                ListTile(
                                  leading: const ReferenceIcon('check'),
                                  title: const Text('Task progress'),
                                  onTap: () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            OrganizationChannelProgressPage(
                                              organizationId: _organizationId,
                                              channelId: _channelId!,
                                            )),
                                  ),
                                ),
                              if (_roomId == null &&
                                  scope?.archived != true) ...[
                                if (!_isRoot)
                                  Text('Rooms',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium),
                                if (data.createChild)
                                  ListTile(
                                    leading: const ReferenceIcon('plus'),
                                    title: Text(
                                        _isRoot ? 'New channel' : 'New room'),
                                    onTap: _busy ? null : _renameOrCreate,
                                  ),
                                if (data.children.isEmpty)
                                  Text(_isRoot
                                      ? 'No channels available.'
                                      : 'No rooms available.'),
                                for (final child in data.children)
                                  ListTile(
                                    title: Text(child.name),
                                    subtitle: child.archived
                                        ? const Text('Archived')
                                        : null,
                                    onTap: () => _open(child),
                                  ),
                              ],
                              if (data.manageGrants) ..._permissions(data),
                              if (data.canInvite) ...[
                                const Divider(),
                                ListTile(
                                  leading: const ReferenceIcon('plus'),
                                  title: const Text('Invite member'),
                                  onTap: _busy
                                      ? null
                                      : () => _inviteScope(data.grantManager),
                                ),
                                for (final invitation in data.invitations)
                                  ListTile(
                                    title: Text(invitation.email),
                                    subtitle: Text(
                                        '${invitation.role.label} · ${invitation.status}'),
                                    trailing: invitation.status == 'pending'
                                        ? TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _run(
                                                      () => _repo
                                                          .revokeInvitation(
                                                              _organizationId,
                                                              invitation.id),
                                                      'Invitation revoked.',
                                                    ),
                                            child: const Text('Revoke'),
                                          )
                                        : null,
                                  ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      );
}
