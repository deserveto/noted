import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../utils/validators.dart';
import '../viewmodels/connection_viewmodel.dart';
import 'noted_ui.dart';

/// Asks someone to connect. People without an account get an email. In the
/// sheet on Teams, and inside Share when there is nobody to share with yet.
class InviteByEmail extends StatefulWidget {
  const InviteByEmail({super.key, this.autofocus = false, this.onSent});
  final bool autofocus;
  final VoidCallback? onSent;

  @override
  State<InviteByEmail> createState() => _InviteByEmailState();
}

class _InviteByEmailState extends State<InviteByEmail> {
  final _email = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    if (_sending) return;
    final email = _email.text.trim(), error = Validators.email(email);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final vm = context.read<ConnectionViewModel>();
    var sent = false;
    try {
      sent = await vm.invite(email);
    } catch (_) {
      // Said below.
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = sent
          ? null
          : vm.errorMessage ?? 'Couldn’t send the invitation. Try again.';
    });
    if (!sent) return;
    _email.clear();
    notedToast(context, 'Invitation sent');
    widget.onSent?.call();
  }

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        NotedField(
            controller: _email,
            label: 'Email',
            error: _error,
            autofocus: widget.autofocus,
            autocorrect: false,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _invite()),
        const SizedBox(height: 16),
        NotedButton('Send invitation', busy: _sending, onPressed: _invite),
      ]);
}
