import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../repositories/organization_repository.dart';
import '../services/supabase_service.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

class OrganizationMembersPage extends StatefulWidget {
  const OrganizationMembersPage({
    super.key,
    required this.organization,
    required this.repository,
  });

  final Organization organization;
  final OrganizationRepository repository;

  @override
  State<OrganizationMembersPage> createState() =>
      _OrganizationMembersPageState();
}

typedef _MembersSnapshot = ({
  OrganizationRole? role,
  bool archived,
  List<OrganizationMember> members,
  List<OrganizationInvitation> invitations,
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
    );
  }

  Future<void> _run(Future<void> Function() operation, String message) async {
    if (_busy || !_sameAccount) return;
    setState(() => _busy = true);
    try {
      await operation();
      if (mounted && _sameAccount) notedToast(context, message);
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
    final invitation =
        await showDialog<({String email, OrganizationRole role})>(
      context: context,
      builder: (_) => _InviteMemberDialog(role),
    );
    if (!mounted || invitation == null) return;
    await _run(() => _repo.invite(_id, invitation.email, invitation.role),
        'Invitation sent.');
  }

  Future<void> _manage(OrganizationMember member, _MemberAction action) async {
    switch (action) {
      case _MemberAction.remove:
        if (!await _confirm('Remove ${member.name}?',
                'They will lose access to this organization.', 'Remove') ||
            !mounted) {
          return;
        }
        await _run(() => _repo.setMemberRole(_id, member.userId, null),
            'Member removed.');
      case _MemberAction.transfer:
        if (!await _confirm(
              'Transfer ownership to ${member.name}?',
              'They will become the owner and your role will change to Admin.',
              'Transfer ownership',
            ) ||
            !mounted) {
          return;
        }
        await _run(() => _repo.transferOwnership(_id, member.userId),
            'Ownership transferred.');
      case _MemberAction.admin:
      case _MemberAction.member:
      case _MemberAction.viewer:
        final role = OrganizationRole.values.byName(action.name);
        await _run(() => _repo.setMemberRole(_id, member.userId, role),
            'Member role updated.');
    }
  }

  Future<bool> _confirm(
          String title, String explanation, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(explanation),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action)),
          ],
        ),
      ) ==
      true;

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
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(
                              child: CircularProgressIndicator(
                            semanticsLabel: 'Loading members',
                          ));
                        }
                        if (snapshot.hasError) {
                          return Padding(
                            padding: const EdgeInsets.all(24),
                            child: InlineError('Couldn’t load members.',
                                onRetry: () => setState(_refresh)),
                          );
                        }
                        final data = snapshot.data!;
                        final role = data.role;
                        if (role == null) {
                          return const Text(
                              'This organization is unavailable.');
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
                            padding: const EdgeInsets.all(24),
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              for (final member in data.members)
                                _memberTile(member, role),
                              if (role.managesMembers) ...[
                                const Divider(),
                                if (!data.archived)
                                  ListTile(
                                    leading: const ReferenceIcon('plus'),
                                    title: const Text('Invite member'),
                                    onTap: _busy ? null : () => _invite(role),
                                  ),
                                Text('Invitations',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                if (data.invitations.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text('No invitations yet.'),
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
                                                          .revokeInvitation(_id,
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
                    )
                  : const Text('Sign in to view organization members.'),
            ),
          ),
        ),
      );

  Widget _memberTile(OrganizationMember member, OrganizationRole actor) {
    final mayManage = actor.managesMembers &&
        member.userId != _uid &&
        member.role != OrganizationRole.owner &&
        (actor == OrganizationRole.owner ||
            member.role != OrganizationRole.admin);
    return ListTile(
      title: Text(member.name),
      subtitle: Text(member.role.label),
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
                const PopupMenuItem(
                  value: _MemberAction.remove,
                  child: Text('Remove member'),
                ),
              ],
            )
          : null,
    );
  }
}

class _InviteMemberDialog extends StatefulWidget {
  const _InviteMemberDialog(this.actorRole);

  final OrganizationRole actorRole;

  @override
  State<_InviteMemberDialog> createState() => _InviteMemberDialogState();
}

class _InviteMemberDialogState extends State<_InviteMemberDialog> {
  final _form = GlobalKey<FormState>();
  var _role = OrganizationRole.member;
  var _email = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Invite member'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email address'),
                onChanged: (value) => _email = value.trim(),
                validator: (value) =>
                    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email)
                        ? null
                        : 'Enter a valid email address.',
              ),
              DropdownButtonFormField<OrganizationRole>(
                decoration: const InputDecoration(labelText: 'Role'),
                initialValue: _role,
                items: [
                  for (final role in widget.actorRole.assignable)
                    DropdownMenuItem(value: role, child: Text(role.label)),
                ],
                onChanged: (role) {
                  if (role != null) setState(() => _role = role);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (_form.currentState!.validate()) {
                Navigator.pop(context, (email: _email, role: _role));
              }
            },
            child: const Text('Send invitation'),
          ),
        ],
      );
}
