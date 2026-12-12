import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../utils/app_colors.dart';
import '../utils/note_links.dart';
import '../utils/organization_links.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/custom_button.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';

class VerifyEmailPage extends StatefulWidget {
  const VerifyEmailPage({
    required this.email,
    this.name,
    this.allowImmediateResend = false,
    super.key,
  });

  final String email;
  final String? name;
  final bool allowImmediateResend;

  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> {
  static const int _codeLength = 6;
  static const int _resendCooldownSeconds = 60;

  final _codeController = TextEditingController();
  final _focusNode = FocusNode();
  Timer? _cooldownTimer;
  int _cooldownSeconds = _resendCooldownSeconds;
  bool _resending = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
    if (widget.allowImmediateResend) {
      _cooldownSeconds = 0;
    } else {
      _startCooldown();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AuthViewModel>().clearError();
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (mounted) setState(() {});
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = _resendCooldownSeconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  Future<void> _submit() async {
    final auth = context.read<AuthViewModel>();
    if (auth.isLoading) return;
    final code = _codeController.text.trim();
    if (code.length != _codeLength) {
      setState(() => _localError = 'Enter all 6 digits from your email.');
      _focusNode.requestFocus();
      return;
    }
    setState(() => _localError = null);
    final ok = await auth.verifySignUpOtp(
      email: widget.email,
      token: code,
      name: widget.name,
    );
    if (!mounted || !ok) return;
    Navigator.popUntil(
      context,
      (route) =>
          route.isFirst ||
          noteIdFromLink(route.settings.name ?? '') != null ||
          isOrganizationInviteRoute(route.settings.name),
    );
  }

  Future<void> _resendCode() async {
    if (_resending || _cooldownSeconds > 0) return;

    setState(() {
      _resending = true;
      _localError = null;
    });
    final auth = context.read<AuthViewModel>();
    final ok = await auth.resendSignUpOtp(widget.email);
    if (!mounted) return;
    setState(() => _resending = false);
    if (ok) {
      _startCooldown();
      notedToast(context, 'Verification code sent. Check your email.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final code = _codeController.text;
    final errorMessage = _localError ?? auth.errorMessage;
    final idleBorderColor =
        isDark ? AppColors.darkControlOutline : AppColors.controlOutline;

    return PopScope(
      canPop: !auth.isLoading,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
                  child: ConstrainedBox(
                    constraints:
                        BoxConstraints(minHeight: constraints.maxHeight - 36),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Transform.translate(
                          offset: const Offset(-12, 0),
                          child: IconButton(
                            tooltip: 'Back',
                            onPressed: auth.isLoading
                                ? null
                                : () => Navigator.pop(context),
                            icon: const ReferenceIcon('back'),
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Verify your email',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.75,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Enter the 6-digit code sent to ${widget.email}.',
                          style: TextStyle(
                            fontSize: 15,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 32),
                        const ExcludeSemantics(
                          child: Text(
                            'Verification code',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            ExcludeSemantics(
                              child: IgnorePointer(
                                child: Row(
                                  children: [
                                    for (var i = 0; i < _codeLength; i++) ...[
                                      if (i > 0) const SizedBox(width: 8),
                                      Expanded(
                                        child: _OtpDigitBox(
                                          digit: i < code.length ? code[i] : '',
                                          isActive: _focusNode.hasFocus &&
                                              (i == code.length ||
                                                  (code.length == _codeLength &&
                                                      i == _codeLength - 1)),
                                          hasError: errorMessage != null,
                                          idleBorderColor: idleBorderColor,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: Semantics(
                                label: '6-digit verification code',
                                child: Opacity(
                                  opacity: 0.01,
                                  child: TextField(
                                    key: const ValueKey(
                                        'verify_email_otp_input'),
                                    controller: _codeController,
                                    focusNode: _focusNode,
                                    autofocus: true,
                                    keyboardType: TextInputType.number,
                                    textInputAction: TextInputAction.done,
                                    autofillHints: const [
                                      AutofillHints.oneTimeCode,
                                    ],
                                    showCursor: false,
                                    enableInteractiveSelection: true,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(
                                          _codeLength),
                                    ],
                                    onTap: () {
                                      if (_codeController
                                          .selection.isCollapsed) {
                                        _codeController.selection =
                                            TextSelection.collapsed(
                                          offset: _codeController.text.length,
                                        );
                                      }
                                    },
                                    onChanged: (value) {
                                      setState(() {
                                        if (_localError != null) {
                                          _localError = null;
                                        }
                                      });
                                      if (auth.errorMessage != null) {
                                        auth.clearError();
                                      }
                                    },
                                    onSubmitted: (_) => _submit(),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (errorMessage != null) ...[
                          const SizedBox(height: 16),
                          InlineError(errorMessage),
                        ],
                        const SizedBox(height: 24),
                        CustomButton(
                          label: auth.isLoading ? 'Verifying…' : 'Verify email',
                          isLoading: auth.isLoading,
                          onPressed: _submit,
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: SizedBox(
                            height: 44,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                disabledForegroundColor:
                                    theme.colorScheme.onSurfaceVariant,
                              ),
                              onPressed: (_cooldownSeconds > 0 ||
                                      _resending ||
                                      auth.isLoading)
                                  ? null
                                  : _resendCode,
                              child: Text(
                                _resending
                                    ? 'Sending code…'
                                    : _cooldownSeconds > 0
                                        ? 'Resend code in ${_cooldownSeconds}s'
                                        : 'Resend code',
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OtpDigitBox extends StatelessWidget {
  const _OtpDigitBox({
    required this.digit,
    required this.isActive,
    required this.hasError,
    required this.idleBorderColor,
  });

  final String digit;
  final bool isActive;
  final bool hasError;
  final Color idleBorderColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = hasError
        ? theme.colorScheme.error
        : isActive
            ? theme.colorScheme.primary
            : digit.isNotEmpty
                ? theme.colorScheme.onSurface.withValues(alpha: 0.65)
                : idleBorderColor;
    final borderWidth = isActive || hasError ? 2.0 : 1.2;

    return Container(
      height: 54,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: Text(
        digit,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
