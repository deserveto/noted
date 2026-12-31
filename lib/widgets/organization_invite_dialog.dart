import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../models/organization_membership.dart';
import '../utils/app_tokens.dart';
import '../utils/organization_links.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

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
  final form = GlobalKey<FormState>();
  var selected = roles.contains(initialRole) ? initialRole : roles.first;
  var delivery = InvitationDelivery.direct;
  var email = '';

  return showDialog<InvitationRequest<T>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final note = roleDescription?.call(selected);
        final textTheme = Theme.of(context).textTheme;
        return AlertDialog(
          title: const Text('Invite member'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<InvitationDelivery>(
                    showSelectedIcon: false,
                    segments: [
                      for (final option in InvitationDelivery.values)
                        ButtonSegment(
                          value: option,
                          label: Text(option.label),
                        ),
                    ],
                    selected: {delivery},
                    onSelectionChanged: (value) =>
                        setState(() => delivery = value.single),
                  ),
                ),
                const SizedBox(height: 10),
                Semantics(
                  liveRegion: true,
                  child: Text(delivery.description, style: textTheme.bodySmall),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  autofocus: true,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email address'),
                  onChanged: (value) => email = value.trim(),
                  validator: (value) =>
                      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)
                          ? null
                          : 'Enter a valid email address.',
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<T>(
                  icon: const ReferenceIcon('chevronDown', size: 16),
                  decoration: const InputDecoration(labelText: 'Role'),
                  initialValue: selected,
                  items: [
                    for (final role in roles)
                      DropdownMenuItem(
                        value: role,
                        child: Text(roleLabel(role)),
                      ),
                  ],
                  onChanged: (role) {
                    if (role != null) setState(() => selected = role);
                  },
                ),
                if (note != null && note.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(note, style: textTheme.bodySmall),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(context,
                      (email: email, role: selected, delivery: delivery));
                }
              },
              child: Text(delivery == InvitationDelivery.direct
                  ? 'Create invitation'
                  : 'Send email'),
            ),
          ],
        );
      },
    ),
  );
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
    notedSheet<void>(
      context,
      label: 'Share invitation',
      builder: (_) => _ShareInvitationSheet(
        title: receipt.emailSent ? 'Share invitation' : 'Invitation created',
        explanation: receipt.emailSent
            ? 'Noted emailed this code to ${request.email}. You can also send it yourself.'
            : request.delivery == InvitationDelivery.email
                ? 'Noted couldn’t confirm the email to ${request.email}. The invitation still works, so send this message yourself.'
                : 'If ${request.email} has a verified Noted account, the invitation is already in their Activity. You can also send this message.',
        message: organizationInviteMessage(
            area: area, email: request.email, code: code),
      ),
    );
  }

  if (!receipt.emailSent) {
    share();
    return;
  }
  notedSnackBar(
    context,
    SnackBar(
      content: Text(sent),
      duration: const Duration(seconds: 6),
      persist: false,
      action: SnackBarAction(label: 'Share code', onPressed: share),
    ),
  );
}

class _ShareInvitationSheet extends StatefulWidget {
  const _ShareInvitationSheet({
    required this.title,
    required this.explanation,
    required this.message,
  });

  final String title;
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.sheetGutter, 0, AppSpacing.sheetGutter, AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.title, style: theme.textTheme.titleLarge),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: const ReferenceIcon('x'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.explanation, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: AppSpacing.lg),
                  SurfacePanel(
                    child: SelectableText(
                      widget.message,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Noted won’t show this code again.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          if (_status != null) ...[
            const SizedBox(height: AppSpacing.md),
            Semantics(
              liveRegion: true,
              child: Text(_status!, style: theme.textTheme.bodyMedium),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => _attempt(
                () async =>
                    Clipboard.setData(ClipboardData(text: widget.message)),
                'Message copied.',
                'Couldn’t copy the message. Select the text instead.',
              ),
              child: const Text('Copy message'),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => _attempt(
                () async => SharePlus.instance
                    .share(ShareParams(text: widget.message)),
                null,
                'Couldn’t open sharing. Copy the message instead.',
              ),
              child: const Text('Share message'),
            ),
          ),
        ],
      ),
    );
  }
}
