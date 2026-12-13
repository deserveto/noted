import 'package:flutter/material.dart';

/// A full-width primary (or secondary/outlined) action button with a
/// built-in loading state. Styling comes from the app's button theme;
/// this widget only adds the loading spinner and full-width convenience.
class CustomButton extends StatelessWidget {
  const CustomButton(
      {required this.label,
      required this.onPressed,
      this.icon,
      this.isLoading = false,
      this.isSecondary = false,
      super.key});
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading, isSecondary;
  @override
  Widget build(BuildContext context) {
    final busyOrPressed = isLoading ? null : onPressed;
    final content = Builder(builder: (context) {
      final foreground = IconTheme.of(context).color;
      return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (isLoading) ...[
          SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: foreground)),
          const SizedBox(width: 10)
        ] else if (icon != null) ...[
          Icon(icon, size: 20),
          const SizedBox(width: 8)
        ],
        Flexible(
            child:
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis))
      ]);
    });
    return SizedBox(
        width: double.infinity,
        height: 52,
        child: isSecondary
            ? OutlinedButton(onPressed: busyOrPressed, child: content)
            : FilledButton(onPressed: busyOrPressed, child: content));
  }
}
