import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/connection_model.dart';
import '../repositories/connection_repository.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../utils/validators.dart';
import '../viewmodels/connection_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../widgets/note_card.dart';
import '../widgets/my_tasks_section.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/activity_sheet.dart';
import 'organization_workspaces_page.dart';

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({super.key, this.active = true});

  final bool active;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage>
    with WidgetsBindingObserver {
  final _email = TextEditingController();
  bool _sending = false;
  String? _error;
  bool _wasActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshWhenActivated();
  }

  @override
  void didUpdateWidget(covariant ConnectionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshWhenActivated();
  }

  void _refreshWhenActivated() {
    if (!widget.active) {
      _wasActive = false;
      return;
    }
    if (_wasActive) return;
    _wasActive = true;
    unawaited(context.read<ConnectionViewModel>().refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) {
      unawaited(context.read<ConnectionViewModel>().refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _email.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    final email = _email.text.trim(), error = Validators.email(email);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final vm = context.read<ConnectionViewModel>();
      final ok = await vm.invite(email);
      if (!ok) {
        if (mounted) {
          setState(
              () => _error = vm.errorMessage ?? 'Couldn’t send invitation.');
        }
        return;
      }
      if (mounted) {
        _email.clear();
        notedToast(context, 'Invitation sent');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Couldn’t send invitation. Try again.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _action(Future<bool> Function() action, String success) async {
    final vm = context.read<ConnectionViewModel>();
    final ok = await action();
    if (mounted) {
      notedToast(context,
          ok ? success : vm.errorMessage ?? 'Couldn’t complete that action.');
    }
  }

  Future<void> _remove(ConnectionModel c) async {
    final vm = context.read<ConnectionViewModel>();
    final name = c.otherName(vm.user?.uid ?? '');
    final yes = await notedConfirm(context,
        title: 'Remove $name?',
        message: 'You can reconnect later by sending a new invitation.',
        confirmLabel: 'Remove',
        destructive: true);
    if (yes && mounted) {
      await _action(() => vm.removeConnection(c), '$name has been removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ConnectionViewModel>();
    final notes = context.watch<NoteViewModel>().liveNotes;
    final uid = vm.user?.uid ?? '';
    return NotedPage.tab(
        title: 'Teams',
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.gutter, 24, AppSpacing.gutter, 100),
        children: [
          const SizedBox(height: 16),
          NotedSection(children: [
            NotedRow(
                title: 'Organizations',
                onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => const OrganizationWorkspacesPage()))),
            NotedRow(
                title: 'Activity',
                onTap: () => showActivity(context, uid: uid)),
          ]),
          const MyTasksSection(limit: 20),
          if (notes.isNotEmpty)
            NotedSection(title: 'Live notes', children: [
              for (final note in notes)
                NoteRow(note, onTap: () => openNote(context, note)),
            ]),
          if (vm.incomingRequests.isNotEmpty)
            Semantics(
                liveRegion: true,
                child: NotedSection(title: 'Requests', children: [
                  for (final c in vm.incomingRequests)
                    NotedRow(
                        leading: NotedAvatar(
                            name: c.otherName(uid),
                            uid: c.otherUserId(uid),
                            size: 40),
                        title: c.otherName(uid),
                        subtitle: c.otherEmail(uid),
                        subtitleLines: 1,
                        trailing:
                            Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                              tooltip: 'Decline ${c.otherName(uid)}',
                              onPressed: vm.isLoading
                                  ? null
                                  : () => _action(() => vm.reject(c),
                                      'Declined ${c.otherName(uid)}'),
                              icon: const ReferenceIcon('x', size: 16)),
                          NotedButton('Accept',
                              expand: false,
                              onPressed: vm.isLoading
                                  ? null
                                  : () => _action(() => vm.accept(c),
                                      'You and ${c.otherName(uid)} are now connected')),
                        ])),
                ])),
          const NotedSection(title: 'People'),
          NotedField(
              controller: _email,
              label: 'Invite by email',
              error: _error,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.send,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) {
                if (!_sending) _invite();
              }),
          if (_email.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            NotedButton('Invite', busy: _sending, onPressed: _invite),
          ],
          const SizedBox(height: 16),
          if (vm.errorMessage != null) ...[
            NotedStatus.error(vm.errorMessage!, onRetry: () => vm.refresh()),
            const SizedBox(height: 12),
          ],
          if (vm.isLoading && vm.connections.isEmpty)
            const NotedStatus.loading('Loading connections')
          else if (vm.acceptedConnections.isNotEmpty)
            NotedSection(children: [
              for (final c in vm.acceptedConnections)
                NotedRow(
                    leading: NotedAvatar(
                        name: c.otherName(uid),
                        uid: c.otherUserId(uid),
                        size: 40),
                    title: c.otherName(uid),
                    subtitle: c.otherEmail(uid),
                    subtitleLines: 1,
                    trailing: NotedMenuButton<void>(
                        tooltip: 'Manage ${c.otherName(uid)}',
                        options: const [
                          NotedOption(null, 'Remove connection', danger: true)
                        ],
                        onSelected: (_) => _remove(c))),
            ]),
          if (uid.isNotEmpty) _Sent(uid: uid, onAction: _action),
        ]);
  }
}

/// Requests to people with an account, and invitations by email to people
/// without one: to the sender they are the same thing.
class _Sent extends StatefulWidget {
  const _Sent({required this.uid, required this.onAction});
  final String uid;
  final Future<void> Function(Future<bool> Function() action, String success)
      onAction;
  @override
  State<_Sent> createState() => _SentState();
}

class _SentState extends State<_Sent> {
  late Stream<List<Map<String, dynamic>>> _stream;
  @override
  void initState() {
    super.initState();
    _stream = InvitationService().watchInvitations(widget.uid);
  }

  @override
  void didUpdateWidget(covariant _Sent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) {
      _stream = InvitationService().watchInvitations(widget.uid);
    }
  }

  Future<void> _resend(String email, String failure) async {
    try {
      await ConnectionRepository().inviteByEmail(email);
      if (mounted) notedToast(context, 'Invitation sent');
    } catch (_) {
      if (mounted) notedToast(context, failure);
    }
  }

  Future<void> _cancel(Map<String, dynamic> invitation) async {
    final email = invitation['email'] as String? ?? '';
    try {
      await InvitationService().cancelInvitation(
          widget.uid, invitation['email_hash'] as String? ?? '');
      if (!mounted) return;
      notedToast(context, 'Invitation cancelled',
          undo: () => _resend(email, 'Couldn’t resend the invitation.'));
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t cancel.');
    }
  }

  Widget _row(String email,
          {required String cancel,
          required VoidCallback? onResend,
          required VoidCallback onCancel}) =>
      NotedRow(
          title: email,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: onResend, child: const Text('Resend')),
            IconButton(
                tooltip: cancel,
                onPressed: onCancel,
                icon: const ReferenceIcon('x', size: 16)),
          ]));

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ConnectionViewModel>();
    return StreamBuilder<List<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          final invitations = snapshot.data ?? const [];
          final rows = [
            for (final c in vm.outgoingRequests)
              _row(c.otherEmail(widget.uid),
                  cancel: 'Cancel request',
                  onResend: vm.isLoading
                      ? null
                      : () => widget.onAction(
                          () => vm.resend(c), 'Invitation sent'),
                  onCancel: () => widget.onAction(
                      () => vm.removeConnection(c), 'Invitation cancelled')),
            for (final d in invitations)
              _row(d['email'] as String? ?? '',
                  cancel: 'Cancel invitation',
                  onResend: () =>
                      _resend(d['email'] as String, 'Couldn’t resend.'),
                  onCancel: () => _cancel(d)),
          ];
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rows.isNotEmpty)
                  NotedSection(title: 'Sent', children: rows),
                if (snapshot.hasError) ...[
                  const SizedBox(height: 16),
                  const NotedStatus.error('Couldn’t load sent invitations.'),
                ],
              ]);
        });
  }
}
