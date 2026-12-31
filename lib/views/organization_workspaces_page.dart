import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../models/organization_scope.dart';
import '../repositories/organization_repository.dart';
import '../utils/organization_links.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_progress.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';
import 'organization_channel_progress_page.dart';
import 'organization_hierarchy_page.dart';
import 'organization_invitation_page.dart';
import 'organization_members_page.dart';

typedef _DirectoryOrHome = ({
  List<Organization> organizations,
  OrganizationRole? role,
  List<OrganizationScope> channels,
  List<OrganizationScope> rooms,
  Set<String> managedChannels,
  int? memberCount,
});

class OrganizationWorkspacesPage extends StatefulWidget {
  const OrganizationWorkspacesPage({
    super.key,
    this.repository,
    this.organizationId,
  });

  final OrganizationRepository? repository;
  final String? organizationId;

  @override
  State<OrganizationWorkspacesPage> createState() =>
      _OrganizationWorkspacesPageState();
}

class _OrganizationWorkspacesPageState extends State<OrganizationWorkspacesPage>
    with WidgetsBindingObserver {
  late final OrganizationRepository _repository;
  late final String? _userId;
  late final _tasks = _repository.tasks();
  StreamSubscription<AuthState>? _authSubscription;
  late Future<_DirectoryOrHome> _items;
  bool _busy = false;
  bool _accountChanged = false;

  bool get _isList => widget.organizationId == null;
  bool get _sameAccount =>
      !_accountChanged && _userId != null && _repository.userId == _userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repository = widget.repository ?? OrganizationRepository();
    _userId = _repository.userId;
    _refresh();
    _authSubscription = _repository.authChanges?.listen((_) {
      if (mounted && !_accountChanged && _repository.userId != _userId) {
        OrgRecentContext.clearUser(_userId);
        setState(() {
          _accountChanged = true;
          _refresh();
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSubscription?.cancel());
    super.dispose();
  }

  void _refresh() {
    _items = _sameAccount
        ? _load()
        : Future.value((
            organizations: const <Organization>[],
            role: null,
            channels: const <OrganizationScope>[],
            rooms: const <OrganizationScope>[],
            managedChannels: const <String>{},
            memberCount: null,
          ));
    _items.ignore();
  }

  Future<_DirectoryOrHome> _load() async {
    final id = widget.organizationId;
    if (id == null) {
      return (
        organizations: await _repository.list(),
        role: null,
        channels: const <OrganizationScope>[],
        rooms: const <OrganizationScope>[],
        managedChannels: const <String>{},
        memberCount: null,
      );
    }
    final organization = await _repository.find(id);
    if (organization == null) {
      return (
        organizations: const <Organization>[],
        role: null,
        channels: const <OrganizationScope>[],
        rooms: const <OrganizationScope>[],
        managedChannels: const <String>{},
        memberCount: null,
      );
    }
    if (organization.isArchived) {
      // Keep archived-org fetches minimal so sole-owner purge requires no extra RPCs.
      return (
        organizations: [organization],
        role: organization.ownerId == _userId ? OrganizationRole.owner : null,
        channels: const <OrganizationScope>[],
        rooms: const <OrganizationScope>[],
        managedChannels: const <String>{},
        memberCount: null,
      );
    }
    final results = await Future.wait<dynamic>([
      _repository.role(id),
      _repository.scopes(id),
      _repository.members(id),
      _repository.rooms(id),
      _repository.managedChannels(id),
    ]);
    final role = results[0] as OrganizationRole?;
    final channels = results[1] as List<OrganizationScope>;
    final members = results[2] as List<OrganizationMember>;
    OrgRecentContext.record(
      _userId,
      organizationId: organization.id,
      organizationName: organization.name,
    );
    return (
      organizations: [organization],
      role: role,
      channels: channels,
      rooms: results[3] as List<OrganizationScope>,
      managedChannels: results[4] as Set<String>,
      memberCount: members.length,
    );
  }

  Future<void> _open(String id) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: orgOrganizationRouteName(id)),
        builder: (_) => OrganizationWorkspacesPage(
          repository: _repository,
          organizationId: id,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _openRecent(
    ({
      String organizationId,
      String organizationName,
      String? channelId,
      String? channelName,
      String? roomId,
      String? roomName,
    }) recent,
  ) async {
    if (!_sameAccount) return;
    if (recent.channelId != null) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          settings: RouteSettings(
            name: recent.roomId != null
                ? orgRoomRouteName(recent.roomId!)
                : orgChannelRouteName(recent.channelId!),
          ),
          builder: (_) => OrganizationHierarchyPage(
            repository: _repository,
            organizationId: recent.organizationId,
            organizationName: recent.organizationName,
            channelId: recent.channelId,
            channelName: recent.channelName,
            roomId: recent.roomId,
          ),
        ),
      );
      if (mounted) setState(_refresh);
      return;
    }
    await _open(recent.organizationId);
  }

  Future<void> _respondToInvitation() async {
    final token = await showDialog<String>(
      context: context,
      builder: (_) => const _OrganizationInvitationDialog(),
    );
    if (token == null || !mounted || !_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: organizationInviteRouteName),
        builder: (_) => OrganizationInvitationPage(
          token: token,
          repository: _repository,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _showMembers(
      Organization organization, _DirectoryOrHome data) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => OrganizationMembersPage(
                organization: organization,
                repository: _repository,
                showChannels: showsChannels(data.channels),
              )),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _openArea(
    Organization organization, {
    OrganizationScope? channel,
    String? roomId,
    String? channelId,
  }) async {
    if (!_sameAccount) return;
    final channelKey = channel?.id ?? channelId;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(
          name: roomId != null
              ? orgRoomRouteName(roomId)
              : channelKey != null
                  ? orgChannelRouteName(channelKey)
                  : null,
        ),
        builder: (_) => OrganizationHierarchyPage(
          repository: _repository,
          organizationId: organization.id,
          organizationName: organization.name,
          channelId: channelKey,
          channelName: channel?.name,
          roomId: roomId,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _createRoom(
      Organization organization, List<OrganizationScope> choices) async {
    if (!_sameAccount) return;
    final request = await showDialog<({String name, String? channelId})>(
      context: context,
      builder: (_) => _NewRoomDialog(choices),
    );
    if (request == null || !mounted || !_sameAccount) return;
    ({String channelId, String roomId})? created;
    await _run(() async {
      created = await _repository.createRoom(organization.id, request.name,
          channelId: request.channelId);
      if (mounted) notedToast(context, 'Room created.');
    });
    final room = created;
    if (room == null || !mounted) return;
    await _openArea(organization,
        channelId: room.channelId, roomId: room.roomId);
  }

  Future<void> _edit([Organization? organization]) async {
    final profile = await showDialog<({String name, String description})>(
      context: context,
      builder: (context) => _OrganizationProfileDialog(organization),
    );
    if (profile == null || !mounted || !_sameAccount) return;
    await _run(() async {
      if (organization == null) {
        final id = await _repository.create(profile.name, profile.description);
        if (mounted) {
          notedToast(context, 'Organization created.');
          await _open(id);
        }
      } else {
        await _repository.update(
            organization.id, profile.name, profile.description);
        if (mounted) notedToast(context, 'Organization profile saved.');
      }
    });
  }

  Future<void> _archive(Organization organization) async {
    final archive = !organization.isArchived;
    if (archive &&
        !await notedConfirm(
          context,
          title: 'Archive organization?',
          message: 'Members will lose access until you restore it.',
          confirmLabel: 'Archive',
        )) {
      return;
    }
    if (!mounted || !_sameAccount) return;
    await _run(() async {
      await _repository.setArchived(organization.id, archived: archive);
      if (mounted) {
        notedToast(context,
            archive ? 'Organization archived.' : 'Organization restored.');
      }
    });
  }

  Future<void> _delete(Organization organization) async {
    final confirmed = await notedConfirm(
      context,
      title: 'Permanently delete organization?',
      message:
          'This permanently removes ${organization.name}, including all rooms, notes, attachments, tasks and invitations. Only the sole remaining owner can do this.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted || !_sameAccount) return;
    await _run(() async {
      await _repository.deleteArchived(organization.id);
      OrgRecentContext.clearUser(_userId);
      if (mounted) {
        notedToast(context, 'Organization deleted.');
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _run(
    Future<void> Function() action, {
    String permissionMessage =
        'You no longer have permission to make this change.',
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on PostgrestException catch (error) {
      if (mounted) {
        final message = switch (error.code) {
          '42501' => permissionMessage,
          'P8701' => 'Access has changed. Ask a manager to review your role.',
          '55000' =>
            'This organization cannot be changed in its current state.',
          '22023' => 'Check what you entered and try again.',
          '23503' =>
            'This organization still contains data and cannot be deleted.',
          _ => 'Couldn’t save the change. Try again.',
        };
        notedToast(context, message);
      }
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t save the change. Try again.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_isList ? 'Organizations' : 'Organization'),
          actions: [
            if (_isList && _sameAccount)
              IconButton(
                tooltip: 'New organization',
                onPressed: _busy ? null : _edit,
                icon: const ReferenceIcon('plus'),
              ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: _sameAccount
                ? FutureBuilder<_DirectoryOrHome>(
                    future: _items,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(
                            child: CircularProgressIndicator(
                          semanticsLabel: 'Loading organizations',
                        ));
                      }
                      if (snapshot.hasError) {
                        return Padding(
                          padding: const EdgeInsets.all(AppSpacing.gutter),
                          child: InlineError(
                            'Couldn’t load organization information.',
                            onRetry: () => setState(_refresh),
                          ),
                        );
                      }
                      final data = snapshot.data!;
                      final items = data.organizations;
                      return RefreshIndicator(
                        onRefresh: () async {
                          setState(_refresh);
                          try {
                            await _items;
                          } catch (_) {
                            // FutureBuilder displays the refresh error.
                          }
                        },
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(AppSpacing.gutter),
                          children: _isList
                              ? _directory(items)
                              : items.isEmpty
                                  ? const [
                                      EmptyState(
                                        title: 'Organization unavailable',
                                        message:
                                            'This organization is no longer available to your account.',
                                      ),
                                    ]
                                  : _details(items.single, data),
                        ),
                      );
                    },
                  )
                : const Padding(
                    padding: EdgeInsets.all(AppSpacing.gutter),
                    child: Text('Sign in to open organization workspaces.'),
                  ),
          ),
        ),
      );

  List<Widget> _directory(List<Organization> items) {
    final active = items.where((o) => !o.isArchived).toList();
    final archived = items.where((o) => o.isArchived).toList();
    final recent = OrgRecentContext.forUser(_userId);
    final recentValid =
        recent != null && active.any((o) => o.id == recent.organizationId);

    return [
      PageHeading(
        title: 'Organizations',
        metadata: items.isEmpty
            ? null
            : '${pluralize(active.length, 'active organization')}${archived.isEmpty ? '' : ' · ${archived.length} archived'}',
      ),
      const SizedBox(height: 18),
      if (recentValid) ...[
        OrgSectionCard(
          children: [
            OrgNavTile(
              leading: const ReferenceIcon('clock'),
              title:
                  'Continue in ${recent.roomName ?? recent.channelName ?? recent.organizationName}',
              subtitle: [
                recent.organizationName,
                if (recent.channelName != null && recent.roomName != null)
                  recent.channelName!,
              ].join(' / '),
              onTap: _busy ? null : () => _openRecent(recent),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      OrgSectionCard(
        children: [
          OrgNavTile(
            leading: const ReferenceIcon('mail'),
            title: 'Enter invitation code',
            subtitle: 'Paste the code or link you received',
            onTap: _busy ? null : _respondToInvitation,
          ),
        ],
      ),
      const SectionHeader('Your organizations'),
      if (active.isEmpty && archived.isEmpty)
        EmptyState(
          title: 'No organizations yet',
          message:
              'Create an organization for your team or join with an invitation code.',
          actionLabel: 'New organization',
          onAction: _busy ? null : _edit,
        )
      else if (active.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('No active organizations.'),
        )
      else
        OrgSectionCard(
          children: [
            for (final item in active)
              OrgNavTile(
                leading: NotedAvatar(name: item.name, uid: item.id, size: 38),
                title: item.name,
                subtitle: item.description.isEmpty ? null : item.description,
                onTap: _busy ? null : () => _open(item.id),
              ),
          ],
        ),
      if (archived.isNotEmpty) ...[
        const SectionHeader('Archived'),
        OrgSectionCard(
          children: [
            for (final item in archived)
              OrgNavTile(
                leading: NotedAvatar(name: item.name, uid: item.id, size: 38),
                title: item.name,
                subtitle: 'Archived',
                onTap: _busy ? null : () => _open(item.id),
              ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _details(Organization organization, _DirectoryOrHome data) {
    final role = data.role;
    final managesAll = role?.managesMembers == true;
    final activeChannels = data.channels.where((c) => !c.archived).toList();
    // A Channel Manager adds rooms only where they manage.
    final roomChannels = managesAll
        ? activeChannels
        : activeChannels
            .where((channel) => data.managedChannels.contains(channel.id))
            .toList();
    final managesAreas = managesAll || data.managedChannels.isNotEmpty;
    final channelOf = {
      for (final room in data.rooms) room.id: room.channelId
    };

    return [
      PageHeading(title: organization.name),
      if (role != null) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OrgRolePill(role.label, accent: true),
        ),
      ],
      if (organization.description.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            organization.description,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      if (organization.isArchived) ...[
        const SizedBox(height: 16),
        const OrgNoticeBanner(
          icon: 'lock',
          message:
              'Archived. Members cannot access rooms, notes or tasks until the owner restores it.',
        ),
      ],
      const SizedBox(height: 20),
      OrgSectionCard(
        children: [
          if (!organization.isArchived)
            OrgNavTile(
              leading: const ReferenceIcon('bell'),
              title: 'Activity',
              subtitle: 'Updates across rooms, notes and tasks',
              onTap: _busy || !_sameAccount
                  ? null
                  : () => notedSheet<void>(
                        context,
                        label: 'Organization activity',
                        tall: true,
                        builder: (_) => ActivitySheet(
                            uid: _userId!, organizationId: organization.id),
                      ),
            ),
          OrgNavTile(
            leading: const ReferenceIcon('people'),
            title: 'Members',
            subtitle: data.memberCount == null
                ? 'Roles and invitations'
                : pluralize(data.memberCount!, 'member'),
            onTap: _busy ? null : () => _showMembers(organization, data),
          ),
        ],
      ),
      if (!organization.isArchived) ...[
        if (activeChannels.isNotEmpty)
          OrgTaskProgressSection(
            repository: _tasks,
            scopeId: organization.id,
            watches: [
              (
                table: 'organization_tasks',
                filterColumn: null,
                filterValue: null,
              ),
              for (final table in const [
                'organization_channels',
                'organization_rooms',
                'organization_channel_members',
                'organization_room_members',
              ])
                (
                  table: table,
                  filterColumn: 'organization_id',
                  filterValue: organization.id,
                ),
            ],
            load: () => _tasks.overview(organization.id),
            emptyMessage: 'No active tasks in these rooms yet.',
            action: activeChannels.length == 1 ? 'View tasks' : null,
            onAction: () => _openTasks(organization, activeChannels.single),
            onOpenRoom: (roomId) => _openArea(organization,
                channelId: channelOf[roomId], roomId: roomId),
          ),
        ..._roomSections(
          organization,
          data,
          activeChannels: activeChannels,
          onNewRoom: managesAll || roomChannels.isNotEmpty
              ? () => _createRoom(organization, roomChannels)
              : null,
        ),
      ],
      if (organization.ownerId == _userId ||
          (managesAreas && !organization.isArchived)) ...[
        const SectionHeader('Administration'),
        OrgSectionCard(
          children: [
            if (!organization.isArchived && managesAreas)
              OrgNavTile(
                leading: const ReferenceIcon('layers'),
                title: 'Channels',
                subtitle: 'Group rooms and manage shared access',
                onTap: _busy ? null : () => _openArea(organization),
              ),
            if (organization.ownerId == _userId) ...[
              if (!organization.isArchived)
                OrgNavTile(
                  leading: const ReferenceIcon('gear'),
                  title: 'Organization settings',
                  subtitle: 'Edit name and description',
                  onTap: _busy ? null : () => _edit(organization),
                ),
              OrgNavTile(
                leading: const ReferenceIcon('lock'),
                title: organization.isArchived
                    ? 'Restore organization'
                    : 'Archive organization',
                subtitle: organization.isArchived
                    ? 'Reopen rooms and content for members'
                    : 'Pause member access without deleting content',
                onTap: _busy ? null : () => _archive(organization),
              ),
              if (organization.isArchived)
                OrgNavTile(
                  leading: ReferenceIcon(
                    'trash',
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: 'Delete organization',
                  subtitle: 'Permanently delete after removing all other members',
                  danger: true,
                  onTap: _busy ? null : () => _delete(organization),
                ),
            ],
          ],
        ),
      ],
    ];
  }

  Future<void> _openTasks(
      Organization organization, OrganizationScope channel) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OrganizationChannelProgressPage(
          organizationId: organization.id,
          channelId: channel.id,
          // The only channel holds every room, so its name adds nothing.
          channelName: 'All rooms',
          organizationName: organization.name,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  /// Rooms sit directly in the organization. Channel headings appear only when
  /// there are several channels to tell apart.
  List<Widget> _roomSections(
    Organization organization,
    _DirectoryOrHome data, {
    required List<OrganizationScope> activeChannels,
    required VoidCallback? onNewRoom,
  }) {
    final grouped = showsChannels(data.channels);
    final names = {
      for (final channel in data.channels) channel.id: channel.name
    };
    final active = data.rooms.where((room) => !room.archived).toList();
    final archived = data.rooms.where((room) => room.archived).toList();
    Widget card(List<OrganizationScope> rooms) => OrgSectionCard(
          children: [
            for (final room in rooms)
              OrgNavTile(
                leading: const ReferenceIcon('notes'),
                title: room.name,
                subtitle: !room.archived
                    ? null
                    : [
                        if (grouped && names[room.channelId] != null)
                          names[room.channelId]!,
                        'Archived',
                      ].join(' · '),
                onTap: _busy
                    ? null
                    : () => _openArea(organization,
                        channelId: room.channelId, roomId: room.id),
              ),
          ],
        );

    return [
      SectionHeader(
        'Rooms',
        action: onNewRoom == null ? null : 'New room',
        onAction: _busy ? null : onNewRoom,
      ),
      if (grouped)
        for (final channel in activeChannels) ...[
          _ChannelHeading(
            channel.name,
            onTap: _busy ? null : () => _openArea(organization, channel: channel),
          ),
          if (active.any((room) => room.channelId == channel.id))
            card([
              for (final room in active)
                if (room.channelId == channel.id) room
            ])
          else
            Text('No rooms yet.',
                style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.md),
        ]
      else if (active.isNotEmpty)
        card(active)
      else if (archived.isEmpty || onNewRoom != null)
        EmptyState(
          title: 'No rooms yet',
          message: onNewRoom == null
              ? 'Rooms you are invited to will appear here.'
              : 'Create a room for each team or project. It holds their notes and tasks.',
          actionLabel: onNewRoom == null ? null : 'New room',
          onAction: _busy ? null : onNewRoom,
        ),
      if (archived.isNotEmpty) ...[
        const SectionHeader('Archived rooms'),
        card(archived),
      ],
    ];
  }
}

/// A channel's name above its rooms. Tapping it opens the channel.
class _ChannelHeading extends StatelessWidget {
  const _ChannelHeading(this.name, {required this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        button: true,
        child: InkWell(
          borderRadius: AppRadii.controlAll,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Text(name,
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                const SizedBox(width: AppSpacing.sm),
                const ReferenceIcon('next', size: 16),
              ],
            ),
          ),
        ),
      );
}

/// Asks for a name, and for a channel only when there is a choice.
class _NewRoomDialog extends StatefulWidget {
  const _NewRoomDialog(this.channels);

  final List<OrganizationScope> channels;

  @override
  State<_NewRoomDialog> createState() => _NewRoomDialogState();
}

class _NewRoomDialogState extends State<_NewRoomDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  late String? _channelId = widget.channels.firstOrNull?.id;
  bool _valid = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New room'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OrgField(
                controller: _name,
                label: 'Room name',
                autofocus: true,
                maxLength: 100,
                onChanged: (value) =>
                    setState(() => _valid = value.trim().isNotEmpty),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
              ),
              if (widget.channels.length > 1) ...[
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  initialValue: _channelId,
                  isExpanded: true,
                  icon: const ReferenceIcon('chevronDown', size: 16),
                  decoration: const InputDecoration(labelText: 'Channel'),
                  items: [
                    for (final channel in widget.channels)
                      DropdownMenuItem(
                        value: channel.id,
                        child:
                            Text(channel.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => _channelId = value,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: !_valid
                ? null
                : () {
                    if (_form.currentState!.validate()) {
                      Navigator.pop(context,
                          (name: _name.text.trim(), channelId: _channelId));
                    }
                  },
            child: const Text('Create'),
          ),
        ],
      );
}

class _OrganizationProfileDialog extends StatefulWidget {
  const _OrganizationProfileDialog(this.organization);

  final Organization? organization;

  @override
  State<_OrganizationProfileDialog> createState() =>
      _OrganizationProfileDialogState();
}

class _OrganizationProfileDialogState
    extends State<_OrganizationProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.organization?.name);
  late final _description =
      TextEditingController(text: widget.organization?.description);
  late bool _valid = _name.text.trim().isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.organization == null
            ? 'New organization'
            : 'Organization settings'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OrgField(
                controller: _name,
                label: 'Organization name',
                autofocus: true,
                maxLength: 100,
                onChanged: (value) =>
                    setState(() => _valid = value.trim().isNotEmpty),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Enter an organization name.'
                    : null,
              ),
              const SizedBox(height: 12),
              OrgField(
                controller: _description,
                label: 'Description',
                minLines: 2,
                maxLines: 4,
                maxLength: 1000,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: !_valid
                ? null
                : () {
                    if (!_form.currentState!.validate()) return;
                    Navigator.pop(context,
                        (name: _name.text, description: _description.text));
                  },
            child: Text(widget.organization == null ? 'Create' : 'Save'),
          ),
        ],
      );
}

class _OrganizationInvitationDialog extends StatefulWidget {
  const _OrganizationInvitationDialog();

  @override
  State<_OrganizationInvitationDialog> createState() =>
      _OrganizationInvitationDialogState();
}

class _OrganizationInvitationDialogState
    extends State<_OrganizationInvitationDialog> {
  final _form = GlobalKey<FormState>();
  String _input = '';

  void _submit() {
    if (_form.currentState!.validate()) {
      final token = organizationInviteTokenFromLink(_input, allowRawCode: true);
      if (token != null) Navigator.pop(context, token);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Organization invitation'),
        scrollable: true,
        content: Form(
          key: _form,
          child: TextFormField(
            decoration: const InputDecoration(
              labelText: 'Invitation code or link',
            ),
            autofocus: true,
            autocorrect: false,
            onChanged: (value) => _input = value.trim(),
            validator: (value) =>
                organizationInviteTokenFromLink(_input, allowRawCode: true) !=
                        null
                    ? null
                    : 'Paste the full invitation code or link.',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _submit, child: const Text('Review invitation')),
        ],
      );
}
