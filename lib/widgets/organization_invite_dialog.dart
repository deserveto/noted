import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../models/organization_membership.dart';
import '../utils/organization_links.dart';
import 'noted_ui.dart';

typedef InvitationRequest<T> = ({
  String email,
  T role,
  InvitationDelivery delivery,
});

Future<InvitationRequest<T>?> showOrganizationInviteDialog<T extends Enum>(
  BuildContext context, {
  required List<T> roles,
  required T initialRole,
  required String Function(T) roleLabel,
  String Function(T)? roleDescription,
}) {
  return showNotedSheet<InvitationRequest<T>>(context,
      title: 'Invite member',
      builder: (_) => _InviteForm<T>(
          roles: roles,
          initialRole: roles.contains(initialRole) ? initialRole : roles.first,
          roleLabel: roleLabel,
          roleDescription: roleDescription));
}

class _InviteForm<T extends Enum> extends StatefulWidget {
  const _InviteForm({
    required this.roles,
    required this.initialRole,
    required this.roleLabel,
    required this.roleDescription,
  });

  final List<T> roles;
  final T initialRole;
  final String Function(T) roleLabel;
  final String Function(T)? roleDescription;

  @override
  State<_InviteForm<T>> createState() => _InviteFormState<T>();
}

class _InviteFormState<T extends Enum> extends State<_InviteForm<T>> {
  final _email = TextEditingController();
  late T _role = widget.initialRole;
  var _delivery = InvitationDelivery.direct;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    Navigator.pop(context, (email: email, role: _role, delivery: _delivery));
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final note = widget.roleDescription?.call(_role) ?? '';
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NotedField(
              controller: _email,
              label: 'Email address',
              error: _error,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              }),
          const SizedBox(height: 16),
          NotedPickerField<T>(
              label: 'Role',
              value: _role,
              options: [
                for (final role in widget.roles)
                  NotedOption(role, widget.roleLabel(role),
                      detail: widget.roleDescription?.call(role))
              ],
              onChanged: (role) => setState(() => _role = role)),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(note, style: small),
          ],
          const SizedBox(height: 16),
          SizedBox(
              width: double.infinity,
              child: SegmentedButton<InvitationDelivery>(
                  showSelectedIcon: false,
                  segments: [
                    for (final option in InvitationDelivery.values)
                      ButtonSegment(value: option, label: Text(option.label)),
                  ],
                  selected: {_delivery},
                  onSelectionChanged: (value) =>
                      setState(() => _delivery = value.single))),
          const SizedBox(height: 6),
          Semantics(
              liveRegion: true,
              child: Text(_delivery.description, style: small)),
          const SizedBox(height: 20),
          NotedButton(
              _delivery == InvitationDelivery.direct
                  ? 'Create invitation'
                  : 'Send email',
              onPressed: _submit),
        ]);
  }
}

/// Says what happened to a new invitation and offers its code, which the
/// server returns only this once.
void reportInvitation(
  BuildContext context, {
  required InvitationReceipt receipt,
  required InvitationRequest<Object> request,
  required String area,
}) {
  final code = receipt.code;
  final sent = 'Invitation sent to ${request.email}.';
  if (code == null) {
    notedToast(context, sent);
    return;
  }
  void share() {
    if (!context.mounted) return;
    showNotedSheet<void>(context,
        title: receipt.emailSent ? 'Share invitation' : 'Invitation created',
        builder: (_) => _ShareInvitationSheet(
            explanation: receipt.emailSent
                ? 'Noted emailed this code to ${request.email}. You can also send it yourself.'
                : request.delivery == InvitationDelivery.email
                    ? 'Noted couldn’t confirm the email to ${request.email}. The invitation still works, so send this message yourself.'
                    : 'It’s in their Activity if they use Noted. You can also send this.',
            message: organizationInviteMessage(
                area: area, email: request.email, code: code)));
  }

  if (!receipt.emailSent) {
    share();
    return;
  }
  notedToast(context, sent, actionLabel: 'Share code', onAction: share);
}

class _ShareInvitationSheet extends StatefulWidget {
  const _ShareInvitationSheet({
    required this.explanation,
    required this.message,
  });

  final String explanation;
  final String message;

  @override
  State<_ShareInvitationSheet> createState() => _ShareInvitationSheetState();
}

class _ShareInvitationSheetState extends State<_ShareInvitationSheet> {
  String? _status;

  Future<void> _attempt(
      Future<void> Function() action, String? done, String failed) async {
    String? status;
    try {
      await action();
      status = done;
    } catch (_) {
      status = failed;
    }
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.explanation, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          SizedBox(
              width: double.infinity,
              child: NotedSection(
                  boxed: true,
                  child: SelectableText(widget.message,
                      style: theme.textTheme.bodyMedium))),
          const SizedBox(height: 12),
          Text('Noted won’t show this code again.',
              style: theme.textTheme.bodySmall),
          if (_status != null) ...[
            const SizedBox(height: 12),
            Semantics(
                liveRegion: true,
                child: Text(_status!, style: theme.textTheme.bodyMedium)),
          ],
          const SizedBox(height: 16),
          NotedButton('Copy message',
              onPressed: () => _attempt(
                  () async =>
                      Clipboard.setData(ClipboardData(text: widget.message)),
                  'Message copied.',
                  'Couldn’t copy the message. Select the text instead.')),
          const SizedBox(height: 8),
          NotedButton('Share message',
              kind: NotedButtonKind.secondary,
              onPressed: () => _attempt(
                  () async => SharePlus.instance
                      .share(ShareParams(text: widget.message)),
                  null,
                  'Couldn’t open sharing. Copy the message instead.')),
        ]);
  }
}
