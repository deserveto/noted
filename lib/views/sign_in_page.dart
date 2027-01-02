import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../repositories/auth_repository.dart' show AuthLinkFailure;
import '../utils/app_routes.dart';
import '../utils/app_tokens.dart';
import '../utils/note_links.dart';
import '../utils/organization_links.dart';
import '../utils/validators.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/auth_page.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/noted_ui.dart';
import 'verify_email_page.dart';

class SignInPage extends StatefulWidget {
  const SignInPage({super.key});
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController(), _password = TextEditingController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AuthViewModel>().clearError();
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  double get _progress =>
      ((Validators.email(_email.text) == null ? 1 : 0) +
          (_password.text.isNotEmpty ? 1 : 0)) /
      2;

  void _changed(String _) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    return AuthPage(
      color: 'blue',
      title: 'Welcome back',
      progress: _progress,
      onBack: () => Navigator.pop(context),
      footer: AuthSwitch(
        question: 'New here?',
        action: 'Create an account',
        onPressed: () {
          auth.clearError();
          Navigator.pushReplacementNamed(context, AppRoutes.signUp);
        },
      ),
      children: [
        AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomTextField(
                    controller: _email,
                    label: 'Email',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    textInputAction: TextInputAction.next,
                    onChanged: _changed,
                    validator: Validators.email),
                const SizedBox(height: 10),
                CustomTextField(
                    controller: _password,
                    label: 'Password',
                    labelAction: TextButton(
                        onPressed: () => showPasswordResetSheet(context,
                            initialEmail: _email.text),
                        child: const Text('Forgot password?')),
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.done,
                    onChanged: _changed,
                    onFieldSubmitted: (_) => _submit(),
                    validator: (v) =>
                        v == null || v.isEmpty ? 'Enter your password.' : null),
                if (auth.errorMessage != null) ...[
                  const SizedBox(height: 16),
                  InlineError(auth.errorMessage!)
                ],
                if (auth.needsEmailVerification) ...[
                  const SizedBox(height: 8),
                  TextButton(
                      onPressed: () => _enterCode(auth),
                      child: const Text('Enter 6-digit verification code')),
                ],
                const SizedBox(height: 24),
                CustomButton(
                    label: auth.isLoading ? 'Signing in…' : 'Sign in',
                    isLoading: auth.isLoading,
                    onPressed: _submit),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _enterCode(AuthViewModel auth) {
    final email =
        (auth.pendingVerificationEmail ?? _email.text).trim().toLowerCase();
    if (email.isEmpty) return;
    auth.clearError();
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            VerifyEmailPage(email: email, allowImmediateResend: true),
      ),
    );
  }

  Future<void> _submit() async {
    final auth = context.read<AuthViewModel>();
    if (auth.isLoading || !_formKey.currentState!.validate()) return;
    final success =
        await auth.signIn(email: _email.text, password: _password.text);
    if (!mounted || !success) return;
    Navigator.popUntil(
        context,
        (route) =>
            route.isFirst ||
            noteIdFromLink(route.settings.name ?? '') != null ||
            isOrganizationInviteRoute(route.settings.name));
  }
}

const linkFailureRouteName = '/link-failure';

/// Asks for a reset link. With [failure], explains first why the link that was
/// just opened did not work.
Future<void> showPasswordResetSheet(BuildContext context,
    {String initialEmail = '', AuthLinkFailure? failure}) async {
  final sent = await showModalBottomSheet<bool>(
      context: context,
      routeSettings: failure == null
          ? null
          : const RouteSettings(name: linkFailureRouteName),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          _PasswordResetForm(initialEmail: initialEmail, failure: failure));
  if (sent == true && context.mounted) {
    notedToast(context, 'Password reset link sent. Check your email.');
  }
}

class _PasswordResetForm extends StatefulWidget {
  const _PasswordResetForm({required this.initialEmail, this.failure});
  final String initialEmail;
  final AuthLinkFailure? failure;
  @override
  State<_PasswordResetForm> createState() => _PasswordResetFormState();
}

class _PasswordResetFormState extends State<_PasswordResetForm> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
      child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              AppSpacing.sheetGutter,
              0,
              AppSpacing.sheetGutter,
              24 + MediaQuery.viewInsetsOf(context).bottom),
          child: Form(
              key: _form,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        widget.failure == null
                            ? 'Reset your password'
                            : 'This link didn’t work',
                        style: Theme.of(context).textTheme.titleLarge),
                    if (widget.failure case final failure?) ...[
                      const SizedBox(height: 8),
                      Text(switch (failure) {
                        AuthLinkFailure.expired =>
                          'It may have expired or been used. Request a new one.',
                        AuthLinkFailure.otherDevice =>
                          'It may be used, or from another device. Request a new one here.',
                        AuthLinkFailure.connection =>
                          'Noted couldn’t reach the server. Check your connection, then request a new link.',
                      }),
                    ],
                    const SizedBox(height: 20),
                    CustomTextField(
                        controller: _email,
                        label: 'Email',
                        keyboardType: TextInputType.emailAddress,
                        validator: Validators.email),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      InlineError(_error!)
                    ],
                    const SizedBox(height: 20),
                    CustomButton(
                        label: 'Send reset link',
                        isLoading: _busy,
                        onPressed: _send)
                  ]))));

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = context.read<AuthViewModel>();
    final ok = await auth.resetPassword(_email.text);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = auth.errorMessage;
      });
    }
  }
}
