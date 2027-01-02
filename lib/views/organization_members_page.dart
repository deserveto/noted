import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../utils/error_messages.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_invite_dialog.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../utils/app_tokens.dart';

class OrganizationMembersPage extends StatefulWidget {
  const OrganizationMembersPage({
    super.key,
    required this.organization,
    required this.repository,
    this.showChannels = true,
  });

  final Organization organization;
  final OrganizationRepository repository;

  /// Whether invitations name the channel they are for.
  final bool showChannels;

  @override
  State<OrganizationMembersPage> createState() =>
      _OrganizationMembersPageState();
}

typedef _MembersSnapshot = ({
  OrganizationRole? role,
  bool archived,
  List<OrganizationMember> members,
  List<OrganizationInvitation> invitations,
  List<AreaInvitation> areaInvitations,
});

enum _MemberAction { admin, member, viewer, remove, transfer }

class _OrganizationMembersPageState extends State<OrganizationMembersPage>
    with WidgetsBindingObserver {
  OrganizationRepository get _repo => widget.repository;
  String get _id => widget.organization.id;

  late final String? _uid;
  late Future<_MembersSnapshot> _snapshot;
  bool _busy = false;

  bool get _sameAccount => _uid != null && _uid == _repo.userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _uid = _repo.userId;
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _sameAccount) setState(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _refresh() {
    _snapshot = _load();
    _snapshot.ignore();
  }

  Future<_MembersSnapshot> _load() async {
    final organization = _sameAccount ? await _repo.find(_id) : null;
    final role = organization == null ? null : await _repo.role(_id);
    return (
      role: role,
      archived: organization?.isArchived ?? false,
      members: role == null
          ? const <OrganizationMember>[]
          : await _repo.members(_id),
      invitations: role?.managesMembers == true
          ? await _repo.invitations(_id)
          : const <OrganizationInvitation>[],
      areaInvitations: role?.managesMembers == true
          ? await _repo.areaInvitations(_id)
          : const <AreaInvitation>[],
    );
  }

  Future<void> _run(Future<void> Function() operation,
      [String? message]) async {
    if (_busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await operation();
      if (message != null && mounted && _sameAccount) {
        notedToast(context, message);
      }
    } on BackendFunctionException catch (error) {
      if (mounted && _sameAccount) notedToast(context, error.message);
    } on PostgrestException catch (error) {
      if (mounted && _sameAccount) {
        notedToast(
            context,
            error.code == '42501'
                ? 'This change is no longer available to your account.'
                : 'Couldn’t save the membership change. Try again.');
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

  Future<void> _invite(OrganizationRole role) async {
    final invitation = await showOrganizationInviteDialog(
      context,
      roles: role.assignable,
      initialRole: OrganizationRole.member,
      roleLabel: (value) => value.label,
      roleDescription: (value) => switch (value) {
        OrganizationRole.admin =>
          'Can manage rooms and organization members (except owners and other admins).',
        OrganizationRole.member =>
          'Can open rooms they are given access to and create shared notes and tasks.',
        OrganizationRole.viewer =>
          'Read-only in the rooms they are given access to.',
        OrganizationRole.owner => '',
      },
    );
    if (!mounted || invitation == null) return;
    await _run(() async {
      final receipt = await _repo.invite(
          _id, invitation.email, invitation.role, invitation.delivery);
      if (!mounted || !_sameAccount) return;
      reportInvitation(context,
          receipt: receipt,
          request: invitation,
          area: widget.organization.name);
    });
  }

  Future<void> _revoke(String email, String invitationId) async {
    final confirmed = await notedConfirm(
      context,
      title: 'Revoke invitation?',
      message: '$email will no longer be able to accept this invitation.',
      confirmLabel: 'Revoke',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => _repo.revokeInvitation(_id, invitationId),
      'Invitation revoked.',
    );
  }

  Widget _invitationTile({
    required String id,
    required String email,
    required String role,
    required String status,
    String? area,
  }) {
    final small = Theme.of(context).textTheme.bodySmall;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      title: Text(email),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (area != null) ...[
              Text(area, style: small),
              const SizedBox(height: 4),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OrgRolePill(role),
                Text(invitationStatusLabel(status), style: small),
              ],
            ),
          ],
        ),
      ),
      trailing: status == 'pending'
          ? TextButton(
              onPressed: _busy ? null : () => _revoke(email, id),
              child: const Text('Revoke'),
            )
          : null,
    );
  }

  Future<void> _manage(OrganizationMember member, _MemberAction action) async {
    switch (action) {
      case _MemberAction.remove:
        final confirmed = await notedConfirm(
          context,
          title: 'Remove ${member.name}?',
          message:
              'They will lose access to this organization, its rooms, notes and tasks immediately.',
          confirmLabel: 'Remove',
          destructive: true,
        );
        if (!confirmed || !mounted) return;
        await _run(() => _repo.setMemberRole(_id, member.userId, null),
            'Member removed.');
      case _MemberAction.transfer:
        final confirmed = await notedConfirm(
          context,
          title: 'Transfer ownership to ${member.name}?',
          message:
              '${member.name} will become the sole owner and your role will change to Admin. Only the new owner can transfer ownership back or delete the organization.',
          confirmLabel: 'Transfer ownership',
        );
        if (!confirmed || !mounted) return;
        await _run(() => _repo.transferOwnership(_id, member.userId),
            'Ownership transferred.');
      case _MemberAction.admin:
      case _MemberAction.member:
      case _MemberAction.viewer:
        final role = OrganizationRole.values.byName(action.name);
        final consequence = switch (role) {
          OrganizationRole.admin =>
            '${member.name} will be able to manage rooms and other members.',
          OrganizationRole.member =>
            '${member.name} will keep their room access.',
          OrganizationRole.viewer =>
            '${member.name} will become read-only across the organization and lose write access in all rooms.',
          OrganizationRole.owner => '',
        };
        final confirmed = await notedConfirm(
          context,
          title: 'Change ${member.name} to ${role.label}?',
          message: consequence,
          confirmLabel: 'Update role',
        );
        if (!confirmed || !mounted) return;
        await _run(() => _repo.setMemberRole(_id, member.userId, role),
            'Member role updated.');
    }
  }

  /// Removes the caller's own membership. The backend rejects this for the
  /// owner (they must transfer ownership or delete the organization), so
  /// this is only offered to other members (see the `role != owner` guard
  /// around the "Leave organization" row below).
  Future<void> _leave() async {
    final confirmed = await notedConfirm(
      context,
      title: 'Leave ${widget.organization.name}?',
      message:
          'You will lose access to its rooms, notes and tasks immediately. A manager can invite you back later.',
      confirmLabel: 'Leave',
      destructive: true,
    );
    if (!confirmed || !mounted || _busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await _repo.leaveOrganization(_id);
      if (mounted) {
        notedToast(context, 'You left ${widget.organization.name}.');
        popOutOfOrganizationFlow(context);
      }
    } catch (error) {
      if (mounted) {
        notedToast(context,
            friendlyError(error, fallback: "Couldn't leave this organization."));
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Members')),
        body: StreamBuilder<AuthState>(
          stream: _repo.authChanges,
          builder: (context, _) => Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: _sameAccount
                  ? FutureBuilder<_MembersSnapshot>(
                      future: _snapshot,
                      builder: (context, snapshot) {
                        // A refresh keeps the page on screen; only the first load
                        // has nothing to show.
                        if (snapshot.connectionState != ConnectionState.done &&
                            !snapshot.hasData) {
                          return const Center(
                              child: CircularProgressIndicator(
                            semanticsLabel: 'Loading members',
                          ));
                        }
                        if (snapshot.hasError) {
                          return Padding(
                            padding: const EdgeInsets.all(AppSpacing.gutter),
                            child: InlineError('Couldn’t load members.',
                                onRetry: () => setState(_refresh)),
                          );
                        }
                        final data = snapshot.data!;
                        final role = data.role;
                        if (role == null) {
                          return const Padding(
                            padding: EdgeInsets.all(AppSpacing.gutter),
                            child: EmptyState(
                              title: 'Organization unavailable',
                              message:
                                  'Members are unavailable for your account.',
                            ),
                          );
                        }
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
                            padding: const EdgeInsets.all(AppSpacing.gutter),
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              PageHeading(
                                title: widget.organization.name,
                                metadata:
                                    pluralize(data.members.length, 'member'),
                              ),
                              if (data.archived) ...[
                                const SizedBox(height: 14),
                                const OrgNoticeBanner(
                                  icon: 'lock',
                                  message:
                                      'This organization is archived. Invitations are paused until it is restored.',
                                ),
                              ],
                              if (role == OrganizationRole.owner) ...[
                                const SizedBox(height: 14),
                                Text(
                                  "As the owner, you can't leave this organization. "
                                  'Transfer ownership to another member below, or '
                                  'delete it from the organization menu once archived.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall,
                                ),
                              ] else if (!role.managesMembers) ...[
                                const SizedBox(height: 14),
                                Text(
                                  'Only owners and admins can invite members or change roles.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall,
                                ),
                              ],
                              const SizedBox(height: 18),
                              OrgSectionCard(
                                children: [
                                  for (final member in data.members)
                                    _memberTile(member, role),
                                ],
                              ),
                              if (role != OrganizationRole.owner) ...[
                                const SizedBox(height: 12),
                                OrgSectionCard(
                                  children: [
                                    OrgNavTile(
                                      leading: ReferenceIcon('x',
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error),
                                      title: 'Leave organization',
                                      subtitle:
                                          'Remove your own membership',
                                      danger: true,
                                      onTap: _busy ? null : _leave,
                                    ),
                                  ],
                                ),
                              ],
                              if (role.managesMembers) ...[
                                SectionHeader(
                                  'Invitations',
                                  action:
                                      !data.archived ? 'Invite member' : null,
                                  onAction: _busy ? null : () => _invite(role),
                                ),
                                if (!data.archived)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: OrgSectionCard(
                                      children: [
                                        OrgNavTile(
                                          leading: const ReferenceIcon('plus'),
                                          title: 'Invite member',
                                          subtitle:
                                              'Invite directly in Noted or by email',
                                          onTap: _busy
                                              ? null
                                              : () => _invite(role),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (data.invitations.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 4),
                                    child: Text('No invitations yet.'),
                                  )
                                else
                                  OrgSectionCard(
                                    children: [
                                      for (final invitation in data.invitations)
                                        _invitationTile(
                                          id: invitation.id,
                                          email: invitation.email,
                                          role: invitation.role.label,
                                          status: invitation.status,
                                        ),
                                    ],
                                  ),
                                if (data.areaInvitations.isNotEmpty) ...[
                                  SectionHeader(widget.showChannels
                                      ? 'Channel and room invitations'
                                      : 'Room invitations'),
                                  OrgSectionCard(
                                    children: [
                                      for (final invitation
                                          in data.areaInvitations)
                                        _invitationTile(
                                          id: invitation.id,
                                          email: invitation.email,
                                          role: invitation.role.label,
                                          status: invitation.status,
                                          area: [
                                            invitation.area(
                                                showChannel: widget
                                                        .showChannels ||
                                                    invitation.areaArchived),
                                            if (invitation.areaArchived)
                                              '(archived)',
                                          ].join(' '),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ],
                          ),
                        );
                      },
                    )
                  : const Padding(
                      padding: EdgeInsets.all(AppSpacing.gutter),
                      child: Text('Sign in to view organization members.'),
                    ),
            ),
          ),
        ),
      );

  Widget _memberTile(OrganizationMember member, OrganizationRole actor) {
    final isSelf = member.userId == _uid;
    final mayManage = actor.managesMembers &&
        !isSelf &&
        member.role != OrganizationRole.owner &&
        (actor == OrganizationRole.owner ||
            member.role != OrganizationRole.admin);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: NotedAvatar(name: member.name, uid: member.userId, size: 38),
      title: Text(isSelf ? '${member.name} (You)' : member.name),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OrgRolePill(
            member.role.label,
            accent: member.role == OrganizationRole.owner,
          ),
        ),
      ),
      trailing: mayManage
          ? PopupMenuButton<_MemberAction>(
              tooltip: 'Manage ${member.name}',
              enabled: !_busy,
              onSelected: (action) => _manage(member, action),
              itemBuilder: (_) => [
                for (final role in actor.assignable)
                  if (role != member.role)
                    PopupMenuItem(
                      value: _MemberAction.values.byName(role.name),
                      child: Text('Set role to ${role.label}'),
                    ),
                if (actor == OrganizationRole.owner)
                  const PopupMenuItem(
                    value: _MemberAction.transfer,
                    child: Text('Transfer ownership'),
                  ),
                PopupMenuItem(
                  value: _MemberAction.remove,
                  child: Text(
                    'Remove member',
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ],
            )
          : null,
    );
  }
}
