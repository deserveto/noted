import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../repositories/organization_repository.dart';
import '../utils/app_routes.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../utils/app_tokens.dart';
import 'organization_hierarchy_page.dart';
import 'organization_workspaces_page.dart';

class OrganizationInvitationPage extends StatefulWidget {
  const OrganizationInvitationPage({
    super.key,
    required String this.token,
    this.repository,
  }) : invitationId = null;

  /// Opens an invitation from the signed-in account's own Activity.
  const OrganizationInvitationPage.fromActivity({
    super.key,
    required String this.invitationId,
    this.repository,
  }) : token = null;

  final String? token;
  final String? invitationId;
  final OrganizationRepository? repository;

  /// Survives sign-in or an account switch so the invitation stays open.
  static String? pendingToken;

  @override
  State<OrganizationInvitationPage> createState() =>
      _OrganizationInvitationPageState();
}

class _OrganizationInvitationPageState
    extends State<OrganizationInvitationPage> {
  late final OrganizationRepository _repository =
      widget.repository ?? OrganizationRepository();
  String? _loadedUid;
  Future<OrganizationInvitationPreview>? _preview;
  bool _submitting = false;

  void _openWithAccount({required bool createAccount}) {
    OrganizationInvitationPage.pendingToken = widget.token;
    Navigator.pushNamed(
        context, createAccount ? AppRoutes.signUp : AppRoutes.signIn,
        arguments: 'pendingLink');
  }

  Future<void> _useAnotherAccount() async {
    OrganizationInvitationPage.pendingToken = widget.token;
    try {
      await context.read<AuthViewModel>().signOut();
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t sign out. Try again.');
    }
  }

  void _reload(String uid) {
    _loadedUid = uid;
    final token = widget.token;
    _preview = token != null
        ? _repository.previewInvitation(token)
        : _repository.previewInvitationById(widget.invitationId!);
    _preview!.ignore();
  }

  Future<void> _respond(
    OrganizationInvitationPreview? preview, {
    required bool accept,
  }) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final token = widget.token;
      if (token != null) {
        await _repository.respondToInvitation(token, accept: accept);
      } else {
        await _repository.respondToInvitationById(widget.invitationId!,
            accept: accept);
      }
      if (!mounted) return;
      notedToast(
        context,
        accept ? 'Invitation accepted.' : 'Invitation declined.',
      );
      if (accept && preview != null) {
        final Widget destination;
        final String routeName;
        final opensOrganization = preview.channelId == null ||
            (preview.roomId == null && !preview.showsChannels);
        if (!opensOrganization) {
          destination = OrganizationHierarchyPage(
            repository: _repository,
            organizationId: preview.organizationId,
            organizationName: preview.organizationName,
            channelId: preview.channelId,
            channelName: preview.channelName,
            roomId: preview.roomId,
          );
          routeName = preview.roomId != null
              ? orgRoomRouteName(preview.roomId!)
              : orgChannelRouteName(preview.channelId!);
        } else {
          destination = OrganizationWorkspacesPage(
            repository: _repository,
            organizationId: preview.organizationId,
          );
          routeName = orgOrganizationRouteName(preview.organizationId);
        }
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute(
            settings: RouteSettings(name: routeName),
            builder: (_) => destination,
          ),
        );
        return;
      }
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.pop(true);
      } else {
        await navigator.pushNamedAndRemoveUntil(
          AppRoutes.main,
          (route) => false,
        );
      }
    } on PostgrestException catch (error) {
      if (!mounted) return;
      final message = switch (error.code) {
        'P8701' =>
          'Your current role differs from this invitation. Ask a manager to adjust your role first.',
        '42501' =>
          'This invitation is unavailable. Check that you are signed in with the invited verified email.',
        _ => 'Could not complete your response. Try again.',
      };
      notedToast(context, message);
      if (_loadedUid != null) {
        setState(() => _reload(_loadedUid!));
      }
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Could not complete your response. Try again.');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _roleLabel(String raw) => switch (raw) {
        'owner' => 'Owner',
        'admin' => 'Admin',
        'manager' => 'Manager',
        'member' => 'Member',
        'viewer' => 'Viewer',
        _ => raw,
      };

  String _roleSummary(String role, String scopeKind,
          {required bool showsChannels}) =>
      switch (role) {
        'admin' =>
          'Manage rooms and organization members (except owners and other admins).',
        'manager' => scopeKind == 'channel'
            ? showsChannels
                ? 'Manage this channel, its rooms, notes, tasks, and member access.'
                : 'Manage every room, its notes, tasks, and member access.'
            : 'Manage this room, its notes, tasks, assignments, and room access.',
        'member' => scopeKind == 'organization'
            ? 'Belong to this organization and work in the rooms you are given access to.'
            : 'Create and edit shared notes and tasks in ${scopeKind == 'channel' && !showsChannels ? 'every room' : 'this $scopeKind'}.',
        'viewer' =>
          'Read shared notes, tasks, and progress in the areas granted to you.',
        _ => 'Access this organization workspace.',
      };

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    if (auth.isInitializing) {
      return const Scaffold(
        body: NotedStatus.loading('Opening invitation'),
      );
    }

    if (!auth.isAuthenticated) {
      return NotedPage(title: 'Organization invitation', children: [
        Text(
            'Sign in with the invited email address to review this invitation.',
            style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 24),
        NotedButton('Sign in',
            onPressed: () => _openWithAccount(createAccount: false)),
        const SizedBox(height: 8),
        NotedButton('Create account',
            kind: NotedButtonKind.secondary,
            onPressed: () => _openWithAccount(createAccount: true)),
      ]);
    }

    final uid = auth.user?.uid ?? _repository.userId ?? '';
    if (_loadedUid != uid || _preview == null) {
      _reload(uid);
    }

    return NotedPage(
        title: 'Organization invitation',
        smallTitle: true,
        body: FutureBuilder<OrganizationInvitationPreview>(
          future: _preview,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const NotedStatus.loading('Checking invitation');
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return _buildUnavailable(context, snapshot.error, uid);
            }
            return _buildPreview(context, snapshot.data!, auth.user?.email);
          },
        ));
  }

  Widget _buildUnavailable(BuildContext context, Object? error, String uid) {
    final code = error is PostgrestException ? error.code : null;
    final isPermission = code == '42501';
    final needsCode = code == missingFunctionCode;
    return ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
        children: [
          Text('Invitation unavailable',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
              isPermission
                  ? 'This invitation is unavailable. It may have expired, been revoked, already been used, or been sent to a different verified email address.'
                  : needsCode
                      ? 'Invitations can’t be opened from Activity yet. Go to Teams > Organizations > Enter invitation code and paste your code there.'
                      : 'Could not verify this invitation right now. Check your connection and try again.',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 24),
          // An Activity entry belongs to this account, so switching accounts
          // cannot help there.
          if (isPermission && widget.token != null) ...[
            NotedButton('Use another account', onPressed: _useAnotherAccount),
            const SizedBox(height: 8),
          ] else if (!isPermission && !needsCode) ...[
            NotedButton('Retry', onPressed: () => setState(() => _reload(uid))),
            const SizedBox(height: 8),
          ],
          NotedButton('Back to Noted', kind: NotedButtonKind.secondary,
              onPressed: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
            } else {
              navigator.pushReplacementNamed(AppRoutes.main);
            }
          }),
        ]);
  }

  Widget _buildPreview(
    BuildContext context,
    OrganizationInvitationPreview preview,
    String? accountEmail,
  ) {
    final theme = Theme.of(context);
    final scopeBreadcrumb = [
      if (preview.channelName != null && preview.showsChannels)
        preview.channelName!,
      if (preview.roomName != null) preview.roomName!,
    ];
    final scopeLabel = switch (preview.scopeKind) {
      'room' => 'Room access',
      'channel' =>
        preview.showsChannels ? 'Channel access' : 'Access to all rooms',
      _ => null,
    };
    // An older backend does not say when it expires, so say nothing.
    final expires = preview.expiresAt == null
        ? null
        : 'Expires ${MaterialLocalizations.of(context).formatMediumDate(preview.expiresAt!)}';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(preview.organizationName, style: theme.textTheme.headlineSmall),
          if (scopeBreadcrumb.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(scopeBreadcrumb.join(' / '),
                style: theme.textTheme.titleMedium),
          ],
          const SizedBox(height: 16),
          Text(
              [_roleLabel(preview.role), if (scopeLabel != null) scopeLabel]
                  .join(' · '),
              style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
              _roleSummary(preview.role, preview.scopeKind,
                  showsChannels: preview.showsChannels),
              style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          for (final line in [
            'Invited by ${preview.inviterName}',
            if (expires != null) expires,
            if (accountEmail != null && accountEmail.isNotEmpty)
              'Signed in as $accountEmail',
          ])
            Text(line, style: theme.textTheme.bodySmall),
          if (preview.roleConflict) ...[
            const SizedBox(height: 14),
            NotedStatus.notice(
                'You already have ${_roleLabel(preview.currentRole ?? '')} access here, which conflicts with ${_roleLabel(preview.role)}. Ask a manager to update your role, or decline this invitation.',
                danger: true),
          ] else if (preview.alreadyGranted) ...[
            const SizedBox(height: 14),
            NotedStatus.notice(
                'You already have ${_roleLabel(preview.role)} access here. Accepting closes this invitation while keeping your existing access.'),
          ],
          const SizedBox(height: 20),
          NotedButton('Accept invitation',
              busy: _submitting,
              onPressed: preview.roleConflict
                  ? null
                  : () => _respond(preview, accept: true)),
          const SizedBox(height: 8),
          NotedButton('Decline',
              kind: NotedButtonKind.secondary,
              onPressed:
                  _submitting ? null : () => _respond(preview, accept: false)),
        ],
      ),
    );
  }
}
