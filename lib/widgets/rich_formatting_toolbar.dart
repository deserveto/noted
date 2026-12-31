import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'reference_icon.dart';
import 'text_controller_scope.dart';

class RichFormattingToolbar extends StatelessWidget {
  const RichFormattingToolbar(
      {required this.controller,
      required this.focusNode,
      required this.onClose,
      super.key});
  final q.QuillController controller;
  final FocusNode focusNode;
  final VoidCallback onClose;
  void _toggle(q.Attribute attribute) {
    final current = controller.getSelectionStyle().attributes[attribute.key];
    controller.formatSelection(current?.value == attribute.value
        ? q.Attribute.clone(attribute, null)
        : attribute);
    focusNode.requestFocus();
  }

  void _size(int direction) {
    final current = controller.getSelectionStyle().attributes['size']?.value;
    final size = double.tryParse('$current') ?? 16;
    controller.formatSelection(
        q.SizeAttribute((size + direction * 2).clamp(10, 36).toString()));
    focusNode.requestFocus();
  }

  void _undo() {
    controller.undo();
    focusNode.requestFocus();
  }

  void _redo() {
    controller.redo();
    focusNode.requestFocus();
  }

  Future<void> _link(BuildContext context) async {
    final selection = controller.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    final current = controller
        .getSelectionStyle()
        .attributes['link']
        ?.value
        ?.toString();
    final url = await showDialog<String>(
        context: context,
        builder: (_) => TextControllerScope(
            text: current ?? '',
            builder: (context, edit) => AlertDialog(
                title: const Text('Add link'),
                content: TextField(
                    controller: edit,
                    autofocus: true,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        labelText: 'Link address',
                        hintText: 'https://example.com')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, ''),
                      child: const Text('Remove link')),
                  FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, edit.text.trim()),
                      child: const Text('Apply'))
                ])));
    if (url == null) return;
    final normalized = url.trim();
    if (normalized.isEmpty) {
      controller.formatSelection(const q.LinkAttribute(null));
    } else {
      final parsed = Uri.tryParse(normalized);
      final link = parsed != null && parsed.hasScheme
          ? normalized
          : 'https://$normalized';
      controller.formatSelection(q.LinkAttribute(link));
    }
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final scheme = Theme.of(context).colorScheme;
        final background = Theme.of(context).scaffoldBackgroundColor;
        final attrs = controller.getSelectionStyle().attributes;

        Widget tool(String label, Widget icon, VoidCallback? action,
            {bool selected = false}) {
          final disabled = action == null;
          final foreground = disabled
              ? scheme.onSurface.withValues(alpha: .34)
              : selected
                  ? background
                  : scheme.onSurface;
          return IconButton(
            tooltip: label,
            isSelected: selected,
            onPressed: action,
            style: IconButton.styleFrom(
                minimumSize: const Size(44, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor:
                    selected ? scheme.onSurface : Colors.transparent,
                foregroundColor: foreground,
                disabledForegroundColor: foreground),
            icon: DefaultTextStyle.merge(
                style: TextStyle(color: foreground), child: icon),
          );
        }

        // A group stays on one line when it fits and wraps on very narrow
        // screens instead of overflowing.
        Widget group(List<Widget> tools) => Wrap(
            crossAxisAlignment: WrapCrossAlignment.center, children: tools);

        Widget divider() => Container(
            height: 24,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            color: Theme.of(context).dividerColor);

        // Two fixed groups: text (history and inline style) and block
        // (lists, alignment, size). Phones show two rows, wide screens one.
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Theme.of(context).dividerColor)),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 0,
            runSpacing: 2,
            children: [
              group([
                tool('Close formatting', const ReferenceIcon('x', size: 18),
                    onClose),
                divider(),
                tool('Undo', const ReferenceIcon('undo', size: 19),
                    controller.hasUndo ? _undo : null),
                tool(
                    'Redo',
                    Transform.flip(
                        flipX: true,
                        child: const ReferenceIcon('undo', size: 19)),
                    controller.hasRedo ? _redo : null),
                divider(),
                tool(
                    'Bold',
                    const Text('B',
                        style: TextStyle(
                            fontFamily: 'DM Sans',
                            fontSize: 16,
                            fontWeight: FontWeight.w700)),
                    () => _toggle(q.Attribute.bold),
                    selected: attrs['bold']?.value == true),
                tool(
                    'Italic',
                    const Text('I',
                        style: TextStyle(
                            fontFamily: 'DM Sans',
                            fontStyle: FontStyle.italic,
                            fontSize: 18)),
                    () => _toggle(q.Attribute.italic),
                    selected: attrs['italic']?.value == true),
                tool(
                    'Underline',
                    const Text('U',
                        style: TextStyle(
                            fontFamily: 'DM Sans',
                            decoration: TextDecoration.underline)),
                    () => _toggle(q.Attribute.underline),
                    selected: attrs['underline']?.value == true),
                PopupMenuButton<String>(
                    tooltip: 'Text style',
                    onSelected: (value) {
                      switch (value) {
                        case 'heading':
                          _toggle(const q.HeaderAttribute(level: 2));
                        case 'quote':
                          _toggle(q.Attribute.blockQuote);
                        case 'link':
                          _link(context);
                      }
                    },
                    itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'heading',
                              child: Text(attrs['header']?.value == 2
                                  ? 'Remove heading'
                                  : 'Heading')),
                          PopupMenuItem(
                              value: 'quote',
                              child: Text(attrs['blockquote']?.value == true
                                  ? 'Remove quote'
                                  : 'Quote')),
                          PopupMenuItem(
                              value: 'link',
                              enabled: !controller.selection.isCollapsed,
                              child: const Text('Link…'))
                        ],
                    icon: const ReferenceIcon('type', size: 19)),
              ]),
              group([
                tool('Bullets', const ReferenceIcon('bullets', size: 19),
                    () => _toggle(q.Attribute.ul),
                    selected: attrs['list']?.value == 'bullet'),
                tool('Numbering', const ReferenceIcon('numbered', size: 19),
                    () => _toggle(q.Attribute.ol),
                    selected: attrs['list']?.value == 'ordered'),
                tool('Align center', const ReferenceIcon('alignC', size: 19),
                    () => _toggle(q.Attribute.centerAlignment),
                    selected: attrs['align']?.value == 'center'),
                tool('Align right', const ReferenceIcon('alignR', size: 19),
                    () => _toggle(q.Attribute.rightAlignment),
                    selected: attrs['align']?.value == 'right'),
                divider(),
                tool('Highlight', const ReferenceIcon('marker', size: 19),
                    () => _toggle(const q.BackgroundAttribute('#ffd66b')),
                    selected: attrs['background']?.value == '#ffd66b'),
                tool(
                    'Decrease font size',
                    const Text('A⁻',
                        style: TextStyle(fontFamily: 'DM Sans', fontSize: 13)),
                    () => _size(-1)),
                tool(
                    'Increase font size',
                    const Text('A⁺',
                        style: TextStyle(fontFamily: 'DM Sans', fontSize: 16)),
                    () => _size(1)),
              ]),
            ],
          ),
        );
      });
}
