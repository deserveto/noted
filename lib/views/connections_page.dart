import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/connection_model.dart';
import '../repositories/connection_repository.dart';
import '../utils/app_tokens.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/connection_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../widgets/invite_by_email.dart';
import '../widgets/note_card.dart';
import '../widgets/my_tasks_section.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/waiting_rows.dart';
import 'organizations_section.dart';

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({super.key, this.active = true});

  final bool active;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage>
    with WidgetsBindingObserver {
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
    super.dispose();
  }

  Future<void> _invite() => showNotedSheet<void>(context,
      title: 'Invite someone',
      builder: (sheet) => InviteByEmail(
          autofocus: true, onSent: () => Navigator.maybePop(sheet)));

  Future<void> _action(Future<bool> Function() action, String success) async {
    final vm = context.read<ConnectionViewModel>();
    final ok = await action();
    if (mounted) {
      notedToast(context,
          ok ? success : vm.errorMessage ?? 'Couldn’t complete that action.');
    }
  }

  Future<void> _person(ConnectionModel c) async {
    final uid = context.read<ConnectionViewModel>().user?.uid ?? '';
    final picked = await showNotedOptions<void>(context,
        title: c.otherName(uid),
        message: c.otherEmail(uid),
        options: const [
          NotedOption(null, 'Remove connection', icon: 'x', danger: true)
        ]);
    if (picked != null && mounted) await _remove(c);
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
        actions: [
          // Already here, so a connection item has nowhere else to go.
          ActivityBell(onConnections: () {}),
        ],
        padding: EdgeInsets.fromLTRB(AppSpacing.gutter, 24, AppSpacing.gutter,
            24 + MediaQuery.paddingOf(context).bottom),
        children: [
          OrganizationsSection(active: widget.active),
          const MyTasksSection(),
          if (notes.isNotEmpty)
            NotedSection(
                title: 'Writing together',
                child: NoteCards(notes,
                    brief: true,
                    onOpen: (note, card) =>
                        openNote(context, note, card: card))),
          NotedSection(title: 'People', action: 'Invite', onAction: _invite),
          if (vm.errorMessage != null) ...[
            NotedStatus.error(vm.errorMessage!, onRetry: () => vm.refresh()),
            const SizedBox(height: 12),
          ],
          if (vm.isLoading && vm.connections.isEmpty)
            const NotedStatus.loading('Loading connections')
          else if (vm.connections.isEmpty)
            Text('Invite someone to write notes together.',
                style: Theme.of(context).textTheme.bodySmall)
          else
            Semantics(
                liveRegion: true,
                child: NotedSection(children: [
                  for (final c in vm.incomingRequests) ConnectionRequestRow(c),
                  for (final c in vm.acceptedConnections)
                    NotedRow(
                        leading: NotedAvatar(
                            name: c.otherName(uid),
                            uid: c.otherUserId(uid),
                            size: 32),
                        title: c.otherName(uid),
                        chevron: false,
                        onTap: () => _person(c)),
                ])),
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
          leading: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: ReferenceIcon('mail', size: 20)),
          title: email,
          value: 'Invited',
          chevron: false,
          onTap: () async {
            final picked =
                await showNotedOptions<bool>(context, title: email, options: [
              NotedOption(true, 'Send again',
                  icon: 'refresh', enabled: onResend != null),
              NotedOption(false, cancel, icon: 'x', danger: true),
            ]);
            if (picked != null) (picked.value ? onResend! : onCancel)();
          });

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
                  NotedSection(children: [
                    // Continues the list of people above it.
                    if (vm.connections.length > vm.outgoingRequests.length)
                      const SizedBox.shrink(),
                    ...rows,
                  ]),
                if (snapshot.hasError) ...[
                  const SizedBox(height: 16),
                  const NotedStatus.error('Couldn’t load sent invitations.'),
                ],
              ]);
        });
  }
}
