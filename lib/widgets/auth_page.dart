import 'package:flutter/material.dart';

import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import 'pen_line.dart';
import 'reference_icon.dart';

/// The page behind sign in, sign up and email verification: a sheet of note
/// paper in [color]. The form sits low, within reach of the thumb and the
/// keyboard, and a pen line draws itself as [progress] grows.
class AuthPage extends StatelessWidget {
  const AuthPage({
    super.key,
    required this.color,
    required this.title,
    required this.progress,
    required this.children,
    this.message,
    this.footer,
    this.onBack,
  });

  /// One of [AppColors.colorKeys].
  final String color;
  final String title;
  final String? message;
  final double progress;
  final List<Widget> children;
  final Widget? footer;

  /// Null disables Back, for example while a request is running.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paper = AppColors.paperTint(theme.brightness, color);
    // Read above the Scaffold, which hides the inset from its body.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      backgroundColor: paper,
      body: Stack(children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: AnimatedOpacity(
              opacity: typing ? 0 : 1,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppMotion.quick,
              child: _BigMark(AppColors.noteColor(theme.brightness, color)),
            ),
          ),
        ),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, 8, AppSpacing.gutter, 8),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 16)
                            .clamp(0, double.infinity)),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Transform.translate(
                            offset: const Offset(-12, 0),
                            child: IconButton(
                                tooltip: 'Back',
                                onPressed: onBack,
                                icon: const ReferenceIcon('back')),
                          ),
                          const SizedBox(height: 8),
                          const Spacer(),
                          Semantics(
                            header: true,
                            child: Text(title,
                                style: theme.textTheme.headlineLarge),
                          ),
                          const SizedBox(height: 10),
                          PenLine(value: progress),
                          if (message != null) ...[
                            const SizedBox(height: 14),
                            Text(message!, style: theme.textTheme.bodyLarge),
                          ],
                          const SizedBox(height: 24),
                          ...children,
                          // The link to the other form gives its room to the
                          // keyboard while someone is typing.
                          if (footer != null && !typing) ...[
                            const SizedBox(height: 8),
                            Center(child: footer!),
                          ],
                          SizedBox(height: typing ? 4 : 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The logo written large across the top of the page in its own note colour.
class _BigMark extends StatelessWidget {
  const _BigMark(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 900),
        curve: Curves.easeInOutSine,
        builder: (context, t, _) =>
            CustomPaint(painter: _BigMarkPainter(t, color)),
      );
}

class _BigMarkPainter extends CustomPainter {
  const _BigMarkPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width.clamp(0, 620) * .98;
    canvas.clipRect(Offset.zero & size);
    drawPen(
        canvas,
        notedMarkPath(
            left: size.width - width * .86, top: 74, width: width.toDouble()),
        t,
        color,
        width * 10.5 / 82.5);
  }

  @override
  bool shouldRepaint(_BigMarkPainter old) => old.t != t || old.color != color;
}

/// "Question? Action" link at the bottom of an [AuthPage].
class AuthSwitch extends StatelessWidget {
  const AuthSwitch(
      {super.key,
      required this.question,
      required this.action,
      required this.onPressed});
  final String question, action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TextButton(
      onPressed: onPressed,
      child: Text.rich(
        TextSpan(
          text: '$question ',
          style: TextStyle(
              fontWeight: FontWeight.w400, color: theme.colorScheme.onSurface),
          children: [
            TextSpan(
                text: action,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}
