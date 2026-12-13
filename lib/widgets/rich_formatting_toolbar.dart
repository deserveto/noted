import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'reference_icon.dart';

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
                backgroundColor: selected ? scheme.onSurface : Colors.transparent,
                foregroundColor: foreground,
                disabledForegroundColor: foreground),
            icon: DefaultTextStyle.merge(
                style: TextStyle(color: foreground), child: icon),
          );
        }

        Widget group(List<Widget> tools) =>
            Row(mainAxisSize: MainAxisSize.min, children: tools);

        Widget divider() => Container(
            height: 24,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            color: Theme.of(context).dividerColor);

        // Grouped so no single group can overflow a 360dp screen: close and
        // history, then inline style, then lists/align, then size/highlight.
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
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
              ]),
              divider(),
              group([
                tool('Undo', const ReferenceIcon('undo', size: 19),
                    controller.hasUndo ? _undo : null),
                tool(
                    'Redo',
                    Transform.flip(
                        flipX: true, child: const ReferenceIcon('undo', size: 19)),
                    controller.hasRedo ? _redo : null),
              ]),
              divider(),
              group([
                tool(
                    'Bold',
                    const Text('B',
                        style: TextStyle(
                            fontFamily: 'DM Sans',
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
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
              ]),
              divider(),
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
              ]),
              divider(),
              group([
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
