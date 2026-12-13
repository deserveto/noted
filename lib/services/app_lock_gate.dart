import 'package:flutter/material.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import 'package:provider/provider.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import 'account_services.dart';
import 'editor_session.dart';

/// Lives above Navigator, preserving all routes and drafts behind an opaque gate.
class AppLockGate extends StatefulWidget {
  const AppLockGate(
      {super.key,
      required this.child,
      this.authenticate,
      this.onObscuredChanged});
  final Widget child;
  final Future<bool> Function()? authenticate;
  final ValueChanged<bool>? onObscuredChanged;
  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  static const _grace = Duration(seconds: 30);
  bool _locked = true, _authenticating = false, _wasEnabled = false;
  bool _confirmSignOut = false;
  String? _error;
  bool? _reportedObscured;
  DateTime? _obscuredAt;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_wasEnabled || _authenticating) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Only a previously unlocked app can earn the short grace, and only for
      // a transient interruption. Once the app is truly backgrounded the
      // marker is dropped, so returning always asks for a fingerprint or PIN.
      if (!_locked) {
        if (state == AppLifecycleState.inactive) {
          _obscuredAt = DateTime.now();
        } else {
          _obscuredAt = null;
        }
        setState(() => _locked = true);
      }
    }
    if (state == AppLifecycleState.resumed && _locked) {
      final leftAt = _obscuredAt;
      _obscuredAt = null;
      // The notification shade or app switcher returns in seconds; do not
      // demand a fingerprint for that. A pause or hide has cleared the marker.
      if (leftAt != null && DateTime.now().difference(leftAt) <= _grace) {
        setState(() {
          _locked = false;
          _error = null;
        });
        return;
      }
      _unlock();
    }
  }

  Future<void> _unlock() async {
    if (_authenticating) return;
    setState(() {
      _authenticating = true;
      _error = null;
    });
    try {
      final unlocked = await (widget.authenticate?.call() ??
          AppLockService().authenticate());
      if (mounted) setState(() => _locked = !unlocked);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is StateError && error.message.isNotEmpty
              ? error.message
              : 'Couldn’t unlock Noted. Try again.';
        });
      }
    }
    if (mounted) setState(() => _authenticating = false);
  }

  void _startSignOut() {
    if (EditorSession.active > 0) {
      setState(() {
        _confirmSignOut = false;
        _error = 'Unlock Noted and close the open note before signing out.';
      });
      return;
    }
    setState(() => _confirmSignOut = true);
  }

  Future<void> _signOut() async {
    if (EditorSession.active > 0) {
      if (mounted) {
        setState(() {
          _confirmSignOut = false;
          _error = 'Unlock and close the open note before signing out.';
        });
      }
      return;
    }
    try {
      await context.read<AuthViewModel>().signOut();
    } catch (_) {
      if (mounted) {
        setState(() {
          _confirmSignOut = false;
          _error = 'Couldn’t sign out. Check your connection.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<SettingsViewModel>();
    final signedIn = context.watch<AuthViewModel>().isAuthenticated;
    final loading = signedIn && preferences.isLoading;
    final enabled = signedIn && preferences.settings.appLock;
    if (enabled && !_wasEnabled) {
      _locked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _unlock();
      });
    }
    _wasEnabled = enabled;
    final obscured = loading || (enabled && _locked);
    if (_reportedObscured != obscured) {
      _reportedObscured = obscured;
      widget.onObscuredChanged?.call(obscured);
    }
    return Stack(fit: StackFit.expand, children: [
      ExcludeFocus(
          excluding: obscured,
          child: Offstage(
              offstage: obscured,
              child: TickerMode(enabled: !obscured, child: widget.child))),
      if (obscured)
        Scaffold(
            body: loading
                ? const Center(
                    child: CircularProgressIndicator(
                        semanticsLabel: 'Checking app lock'))
                : SafeArea(
                    child: Center(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset('docs/Logo.png',
                                      height: 64, excludeFromSemantics: true),
                                  const SizedBox(height: 24),
                                  const ReferenceIcon('lock', size: 36),
                                  const SizedBox(height: 16),
                                  const Text('Your notes are locked',
                                      style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 8),
                                  const Text(
                                      'Use your fingerprint, face or device PIN to continue.',
                                      textAlign: TextAlign.center),
                                  if (_error != null)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: InlineError(_error!)),
                                  const SizedBox(height: 24),
                                  FilledButton(
                                      onPressed:
                                          _authenticating ? null : _unlock,
                                      child: Text(_authenticating
                                          ? 'Unlocking…'
                                          : 'Unlock Noted')),
                                  if (_confirmSignOut) ...[
                                    const SizedBox(height: 12),
                                    Text(
                                        'Sign out? Downloaded notes stay on this device for this account.',
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall),
                                    const SizedBox(height: 8),
                                    Row(children: [
                                      Expanded(
                                          child: OutlinedButton(
                                              onPressed: () => setState(
                                                  () => _confirmSignOut = false),
                                              child: const Text('Cancel'))),
                                      const SizedBox(width: 8),
                                      Expanded(
                                          child: FilledButton(
                                              onPressed: _signOut,
                                              child:
                                                  const Text('Sign out')))
                                    ])
                                  ] else
                                    TextButton(
                                        onPressed: _authenticating || EditorSession.active > 0
                                            ? null
                                            : _startSignOut,
                                        child: Text(EditorSession.active > 0
                                            ? 'Sign out (close the note first)'
                                            : 'Sign out'))
                                ])))))
    ]);
  }
}
