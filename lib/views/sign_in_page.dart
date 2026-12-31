import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../repositories/auth_repository.dart' show AuthLinkFailure;
import '../utils/app_routes.dart';
import '../utils/app_tokens.dart';
import '../utils/note_links.dart';
import '../utils/organization_links.dart';
import '../utils/validators.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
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

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    return Scaffold(
        body: SafeArea(
            child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
                    child: ConstrainedBox(
                        constraints: BoxConstraints(
                            minHeight: constraints.maxHeight - 36),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Transform.translate(
                                  offset: const Offset(-12, 0),
                                  child: IconButton(
                                      tooltip: 'Back',
                                      onPressed: () => Navigator.pop(context),
                                      icon: const ReferenceIcon('back'))),
                              const SizedBox(height: 24),
                              Text('Welcome back',
                                  style: Theme.of(context).textTheme.headlineMedium),
                              const SizedBox(height: 4),
                              Text('Sign in to pick up where you left off.',
                                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant)),
                              const SizedBox(height: 32),
                              AutofillGroup(
                                  child: Form(
                                      key: _formKey,
                                      child: Column(children: [
                                        CustomTextField(
                                            controller: _email,
                                            label: 'Email',
                                            hint: 'Your email address',
                                            keyboardType:
                                                TextInputType.emailAddress,
                                            autofillHints: const [
                                              AutofillHints.email
                                            ],
                                            textInputAction:
                                                TextInputAction.next,
                                            validator: Validators.email),
                                        const SizedBox(height: 16),
                                        CustomTextField(
                                            controller: _password,
                                            label: 'Password',
                                            hint: 'Your password',
                                            obscureText: true,
                                            autofillHints: const [
                                              AutofillHints.password
                                            ],
                                            textInputAction:
                                                TextInputAction.done,
                                            onFieldSubmitted: (_) => _submit(),
                                            validator: (v) => v == null ||
                                                    v.isEmpty
                                                ? 'Enter your password.'
                                                : null),
                                        if (auth.errorMessage != null) ...[
                                          const SizedBox(height: 16),
                                          InlineError(auth.errorMessage!)
                                        ],
                                        if (auth.needsEmailVerification) ...[
                                          const SizedBox(height: 8),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: SizedBox(
                                              height: 44,
                                              child: TextButton(
                                                onPressed: () {
                                                  final targetEmail =
                                                      (auth.pendingVerificationEmail ??
                                                              _email.text)
                                                          .trim()
                                                          .toLowerCase();
                                                  if (targetEmail.isEmpty) {
                                                    return;
                                                  }
                                                  auth.clearError();
                                                  Navigator.push(
                                                    context,
                                                    MaterialPageRoute<void>(
                                                      builder: (_) =>
                                                          VerifyEmailPage(
                                                        email: targetEmail,
                                                        allowImmediateResend:
                                                            true,
                                                      ),
                                                    ),
                                                  );
                                                },
                                                child: const Text(
                                                  'Enter 6-digit verification code',
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 24),
                                        CustomButton(
                                            label: auth.isLoading
                                                ? 'Signing in…'
                                                : 'Sign in',
                                            isLoading: auth.isLoading,
                                            onPressed: _submit),
                                      ]))),
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                      onPressed: () => showPasswordResetSheet(
                                          context,
                                          initialEmail: _email.text),
                                      style: TextButton.styleFrom(
                                          textStyle: Theme.of(context).textTheme.labelSmall),
                                      child: const Text('Forgot password?'))),
                              Center(
                                  child: TextButton(
                                      onPressed: () {
                                        auth.clearError();
                                        Navigator.pushReplacementNamed(
                                            context, AppRoutes.signUp);
                                      },
                                      child: Text(
                                          'New to Noted? Create an account',
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant)))),
                            ]))))));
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
          padding: EdgeInsets.fromLTRB(AppSpacing.sheetGutter, 0,
              AppSpacing.sheetGutter, 24 + MediaQuery.viewInsetsOf(context).bottom),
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
                    const SizedBox(height: 8),
                    Text(switch (widget.failure) {
                      null => 'We’ll send a password reset link to your email.',
                      AuthLinkFailure.expired =>
                        'It may have expired, been used already or been replaced by a newer one. To reset your password, request a new link.',
                      AuthLinkFailure.otherDevice =>
                        'It may have been used already, or requested on another device. To reset your password here, request a new link.',
                      AuthLinkFailure.connection =>
                        'Noted couldn’t reach the server. To reset your password, check your connection and request a new link.',
                    }),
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
