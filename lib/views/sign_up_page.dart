import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../utils/app_routes.dart';
import '../utils/note_links.dart';
import '../utils/organization_links.dart';
import '../utils/validators.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/auth_page.dart';
import '../widgets/custom_button.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/noted_ui.dart';
import 'verify_email_page.dart';

class SignUpPage extends StatefulWidget {
  const SignUpPage({super.key});
  @override
  State<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends State<SignUpPage> {
  final _formKey = GlobalKey<FormState>();
  bool _hasSubmitted = false;
  final _name = TextEditingController(),
      _email = TextEditingController(),
      _password = TextEditingController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AuthViewModel>().clearError();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  double get _progress =>
      ((_name.text.trim().isNotEmpty ? 1 : 0) +
          (Validators.email(_email.text) == null ? 1 : 0) +
          (_password.text.length >= 8 ? 1 : 0)) /
      3;

  void _changed(String _) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    return AuthPage(
      color: 'yellow',
      title: 'Create your account',
      progress: _progress,
      onBack: () => Navigator.pop(context),
      footer: AuthSwitch(
        question: 'Have an account?',
        action: 'Sign in',
        onPressed: () {
          auth.clearError();
          Navigator.pushReplacementNamed(context, AppRoutes.signIn);
        },
      ),
      children: [
        AutofillGroup(
          child: Form(
            key: _formKey,
            autovalidateMode: _hasSubmitted
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomTextField(
                    controller: _name,
                    label: 'Name',
                    autofillHints: const [AutofillHints.name],
                    textInputAction: TextInputAction.next,
                    onChanged: _changed,
                    validator: (v) => v?.trim().isNotEmpty == true
                        ? null
                        : 'Tell us what to call you.'),
                const SizedBox(height: 16),
                CustomTextField(
                    controller: _email,
                    label: 'Email',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    textInputAction: TextInputAction.next,
                    onChanged: _changed,
                    validator: Validators.email),
                const SizedBox(height: 16),
                // One password field: the eye button lets people check it, so
                // typing it twice is not needed.
                CustomTextField(
                    controller: _password,
                    label: 'Password',
                    hint: 'At least 8 characters',
                    obscureText: true,
                    autofillHints: const [AutofillHints.newPassword],
                    textInputAction: TextInputAction.done,
                    onChanged: _changed,
                    onFieldSubmitted: (_) => _submit(),
                    validator: (v) => v == null || v.length < 8
                        ? 'Use at least 8 characters.'
                        : null),
                if (auth.errorMessage != null) ...[
                  const SizedBox(height: 16),
                  InlineError(auth.errorMessage!)
                ],
                const SizedBox(height: 24),
                CustomButton(
                    label:
                        auth.isLoading ? 'Creating account…' : 'Create account',
                    isLoading: auth.isLoading,
                    onPressed: _submit),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    final auth = context.read<AuthViewModel>();
    if (auth.isLoading) return;
    if (!_hasSubmitted) {
      setState(() => _hasSubmitted = true);
    }
    if (!_formKey.currentState!.validate()) return;
    final email = _email.text.trim().toLowerCase();
    final name = _name.text.trim();
    final status = await auth.signUp(
      name: name,
      email: email,
      password: _password.text,
    );
    if (!mounted) return;
    if (status == SignUpStatus.verificationRequired) {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => VerifyEmailPage(email: email, name: name),
        ),
      );
      return;
    }
    if (status != SignUpStatus.signedIn) return;
    Navigator.popUntil(
        context,
        (route) =>
            route.isFirst ||
            noteIdFromLink(route.settings.name ?? '') != null ||
            isOrganizationInviteRoute(route.settings.name));
  }
}
