import 'package:flutter/material.dart';

import 'reference_icon.dart';

class CustomTextField extends StatefulWidget {
  const CustomTextField(
      {required this.controller,
      required this.label,
      this.hint,
      this.icon,
      this.keyboardType,
      this.obscureText = false,
      this.maxLines = 1,
      this.validator,
      this.onChanged,
      this.autofillHints,
      this.textInputAction,
      this.onFieldSubmitted,
      this.labelAction,
      this.helper,
      super.key});
  final TextEditingController controller;
  final String label;
  final String? hint, helper;

  /// Sits at the end of the label line, such as "Forgot password?".
  final Widget? labelAction;
  final IconData? icon;
  final TextInputType? keyboardType;
  final bool obscureText;
  final int maxLines;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged, onFieldSubmitted;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;

  @override
  State<CustomTextField> createState() => _CustomTextFieldState();
}

class _CustomTextFieldState extends State<CustomTextField> {
  late bool _obscured = widget.obscureText;

  @override
  void didUpdateWidget(covariant CustomTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.obscureText != oldWidget.obscureText) {
      _obscured = widget.obscureText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
            child: ExcludeSemantics(
                child: Text(widget.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.onSurface)))),
        if (widget.labelAction != null)
          // Aligns the action's text, not its tap area, with the field edge.
          Transform.translate(
              offset: const Offset(12, 0), child: widget.labelAction),
      ]),
      SizedBox(height: widget.labelAction == null ? 6 : 0),
      Semantics(
          label: widget.label,
          child: TextFormField(
              controller: widget.controller,
              keyboardType: widget.keyboardType,
              obscureText: _obscured,
              enableSuggestions: !widget.obscureText,
              autocorrect: !widget.obscureText,
              maxLines: widget.obscureText ? 1 : widget.maxLines,
              validator: widget.validator,
              onChanged: widget.onChanged,
              autofillHints: widget.autofillHints,
              textInputAction: widget.textInputAction,
              onFieldSubmitted: widget.onFieldSubmitted,
              style: theme.textTheme.bodyLarge,
              decoration: InputDecoration(
                  hintText: widget.hint,
                  helperText: widget.helper,
                  prefixIcon:
                      widget.icon == null ? null : Icon(widget.icon, size: 20),
                  suffixIcon: !widget.obscureText
                      ? null
                      : IconButton(
                          tooltip:
                              _obscured ? 'Show password' : 'Hide password',
                          constraints:
                              const BoxConstraints(minWidth: 44, minHeight: 44),
                          onPressed: () =>
                              setState(() => _obscured = !_obscured),
                          icon: ReferenceIcon(
                            _obscured ? 'eye' : 'eyeOff',
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          )))))
    ]);
  }
}
