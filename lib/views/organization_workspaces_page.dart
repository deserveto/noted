import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../models/organization_scope.dart';
import '../repositories/organization_repository.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_progress.dart';
import '../widgets/organization_ui.dart';
import '../utils/app_tokens.dart';
import '../widgets/reference_icon.dart';
import 'organization_channel_progress_page.dart';
import 'organization_hierarchy_page.dart';
import 'organization_members_page.dart';

typedef _DirectoryOrHome = ({
  List<Organization> organizations,
  OrganizationRole? role,
  List<OrganizationScope> channels,
  List<OrganizationScope> rooms,
  Set<String> managedChannels,
  int? memberCount,
});

/// One organization: its progress, rooms, members and administration. The list
/// of organizations is on the Teams tab.
class OrganizationWorkspacesPage extends StatefulWidget {
  const OrganizationWorkspacesPage({
    super.key,
    this.repository,
    required this.organizationId,
  });

  final OrganizationRepository? repository;
  final String organizationId;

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

  Future<void> _showMembers(
      Organization organization, _DirectoryOrHome data) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => OrganizationMembersPage(
                organization: organization,
                repository: _repository,
                // An archived organization does not load its channels, so
                // nothing says there was only one.
                showChannels:
                    organization.isArchived || showsChannels(data.channels),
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

  /// The progress list refreshes on its own and can name a room that was added
  /// after this page loaded.
  Future<void> _openRoom(
      Organization organization, String roomId, String? channelId) async {
    var channel = channelId;
    try {
      channel ??= (await _repository.rooms(organization.id))
          .where((room) => room.id == roomId)
          .firstOrNull
          ?.channelId;
    } catch (_) {
      // Reported below, like a room that is gone.
    }
    if (!mounted) return;
    if (channel == null) {
      notedToast(context, 'This room is unavailable. Try again.');
      return;
    }
    await _openArea(organization, channelId: channel, roomId: roomId);
  }

  Future<void> _createRoom(
      Organization organization, List<OrganizationScope> choices) async {
    if (!_sameAccount) return;
    final request = await askOrgName(context,
        title: 'New room',
        label: 'Room name',
        confirmLabel: 'Create',
        choiceLabel: 'Channel',
        choices: {for (final channel in choices) channel.id: channel.name});
    if (request == null || !mounted || !_sameAccount) return;
    ({String channelId, String roomId})? created;
    await _run(() async {
      created = await _repository.createRoom(organization.id, request.name,
          channelId: request.choice);
    });
    final room = created;
    if (room == null || !mounted) return;
    await _openArea(organization,
        channelId: room.channelId, roomId: room.roomId);
  }

  Future<void> _edit(Organization organization) async {
    final profile = await askOrganizationProfile(context, organization);
    if (profile == null || !mounted || !_sameAccount) return;
    await _run(() async {
      await _repository.update(
          organization.id, profile.name, profile.description);
      if (mounted) notedToast(context, 'Organization profile saved.');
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
  Widget build(BuildContext context) => FutureBuilder<_DirectoryOrHome>(
      future: _sameAccount ? _items : null,
      builder: (context, snapshot) {
        final items = snapshot.data?.organizations;
        return NotedPage(
            title: items?.firstOrNull?.name ?? 'Organization',
            body: _body(snapshot));
      });

  Widget _body(AsyncSnapshot<_DirectoryOrHome> snapshot) {
    if (!_sameAccount) {
      return const NotedStatus.empty('Sign in to open organizations');
    }
    if (snapshot.hasError) {
      return Padding(
          padding: const EdgeInsets.all(AppSpacing.gutter),
          child: NotedStatus.error('Couldn’t load organization information.',
              onRetry: () => setState(_refresh)));
    }
    // A refresh keeps the page on screen; only the first load has nothing to
    // show.
    final data = snapshot.data;
    if (data == null) return const NotedStatus.loading('Loading organizations');
    final items = data.organizations;
    return RefreshIndicator(
        onRefresh: () async {
          setState(_refresh);
          try {
            await _items;
          } catch (_) {
            // The page shows the refresh error.
          }
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
            children: items.isEmpty
                ? const [
                    NotedStatus.empty('Organization unavailable',
                        message:
                            'This organization is no longer available to your account.'),
                  ]
                : _details(items.single, data)));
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
    final channelOf = {for (final room in data.rooms) room.id: room.channelId};

    return [
      if (organization.description.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(organization.description,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant))),
      if (organization.isArchived)
        const NotedStatus.notice(
            'Archived. Members can’t open it until the owner restores it.'),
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
            onOpenRoom: (roomId) =>
                _openRoom(organization, roomId, channelOf[roomId]),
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
      const SizedBox(height: AppSpacing.gutter),
      NotedSection(children: [
        if (!organization.isArchived)
          NotedRow(
              title: 'Activity',
              onTap: _busy || !_sameAccount
                  ? null
                  : () => showActivity(context,
                      uid: _userId!, organizationId: organization.id)),
        NotedRow(
            title: 'Members',
            value: data.memberCount == null ? null : '${data.memberCount}',
            onTap: _busy ? null : () => _showMembers(organization, data)),
      ]),
      if (organization.ownerId == _userId ||
          (managesAreas && !organization.isArchived))
        NotedSection(title: 'Administration', children: [
          if (!organization.isArchived && managesAreas)
            NotedRow(
                title: 'Channels',
                onTap: _busy ? null : () => _openArea(organization)),
          if (organization.ownerId == _userId) ...[
            if (!organization.isArchived)
              NotedRow(
                  title: 'Organization settings',
                  onTap: _busy ? null : () => _edit(organization)),
            NotedRow(
                title: organization.isArchived
                    ? 'Restore organization'
                    : 'Archive organization',
                subtitle: organization.isArchived
                    ? null
                    : 'Pause member access without deleting content',
                chevron: false,
                onTap: _busy ? null : () => _archive(organization)),
            if (organization.isArchived)
              NotedRow(
                  title: 'Delete organization',
                  subtitle:
                      'Permanently delete after removing all other members',
                  danger: true,
                  chevron: false,
                  onTap: _busy ? null : () => _delete(organization)),
          ],
        ]),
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
    Widget card(List<OrganizationScope> rooms) => NotedSection(
          children: [
            for (final room in rooms)
              NotedRow(
                  title: room.name,
                  subtitle:
                      room.archived && grouped ? names[room.channelId] : null,
                  onTap: _busy
                      ? null
                      : () => _openArea(organization,
                          channelId: room.channelId, roomId: room.id)),
          ],
        );

    return [
      NotedSection(
          title: 'Rooms',
          action: onNewRoom == null ? null : 'New room',
          onAction: _busy ? null : onNewRoom),
      if (grouped)
        for (final channel in activeChannels) ...[
          _ChannelHeading(
            channel.name,
            onTap:
                _busy ? null : () => _openArea(organization, channel: channel),
          ),
          if (active.any((room) => room.channelId == channel.id))
            card([
              for (final room in active)
                if (room.channelId == channel.id) room
            ])
          else
            Text('No rooms yet.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.md),
        ]
      else if (active.isNotEmpty)
        card(active)
      else if (activeChannels.isEmpty && data.channels.isNotEmpty)
        NotedStatus.empty('Rooms are archived',
            message:
                'They belong to an archived channel. Restore it to bring its rooms, notes and tasks back.',
            actionLabel: 'Open channels',
            onAction: _busy ? null : () => _openArea(organization))
      else if (archived.isEmpty || onNewRoom != null)
        NotedStatus.empty('No rooms yet',
            message: onNewRoom == null
                ? 'Rooms you are invited to will appear here.'
                : 'A room holds a team’s notes and tasks.',
            actionLabel: onNewRoom == null ? null : 'New room',
            onAction: _busy ? null : onNewRoom),
      if (archived.isNotEmpty) ...[
        const NotedSection(title: 'Archived rooms'),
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

/// Asks for the name and description of [organization], or of a new one.
Future<({String name, String description})?> askOrganizationProfile(
        BuildContext context,
        [Organization? organization]) =>
    showNotedSheet<({String name, String description})>(context,
        title:
            organization == null ? 'New organization' : 'Organization settings',
        builder: (_) => _OrganizationProfileForm(organization));

class _OrganizationProfileForm extends StatefulWidget {
  const _OrganizationProfileForm(this.organization);

  final Organization? organization;

  @override
  State<_OrganizationProfileForm> createState() =>
      _OrganizationProfileFormState();
}

class _OrganizationProfileFormState extends State<_OrganizationProfileForm> {
  late final _name = TextEditingController(text: widget.organization?.name);
  late final _description =
      TextEditingController(text: widget.organization?.description);

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        NotedField(
            controller: _name,
            label: 'Organization name',
            autofocus: true,
            maxLength: 100,
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 16),
        NotedField(
            controller: _description,
            label: 'Description',
            minLines: 2,
            maxLines: 4,
            maxLength: 1000),
        const SizedBox(height: 20),
        NotedButton(widget.organization == null ? 'Create' : 'Save',
            onPressed: _name.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context,
                    (name: _name.text, description: _description.text))),
      ]);
}
