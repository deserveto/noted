import 'package:flutter/widgets.dart';

/// Owns the text controller of a dialog or sheet. The route's future completes
/// before its closing animation ends, so its caller cannot dispose it safely.
class TextControllerScope extends StatefulWidget {
  const TextControllerScope({super.key, this.text = '', required this.builder});

  final String text;
  final Widget Function(BuildContext context, TextEditingController controller)
      builder;

  @override
  State<TextControllerScope> createState() => _TextControllerScopeState();
}

class _TextControllerScopeState extends State<TextControllerScope> {
  late final _controller = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
