import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

TextStyle noteTextStyle(quill.Attribute<dynamic> attribute) {
  final key = attribute.key;
  if (key == quill.Attribute.font.key ||
      key == quill.Attribute.inlineCode.key ||
      key == quill.Attribute.codeBlock.key) {
    return const TextStyle(fontFamily: 'DM Sans');
  }
  // A finished item is crossed out.
  if (key == quill.Attribute.list.key && attribute.value == 'checked') {
    return const TextStyle(decoration: TextDecoration.lineThrough);
  }
  return const TextStyle();
}

/// How headings, text, lists and quotes look in an open note, and in the
/// preview of one.
quill.DefaultStyles noteBlockStyles(BuildContext context, double textSize) {
  final scheme = Theme.of(context).colorScheme;
  // h1/h2 sizes and negative tracking follow h3's existing -0.01 * size
  // ratio so the editor's block scale stays consistent with itself.
  return quill.DefaultStyles(
    h1: quill.DefaultTextBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: 28,
            fontWeight: FontWeight.w600,
            letterSpacing: -.28,
            color: scheme.onSurface),
        const quill.HorizontalSpacing(0, 0),
        const quill.VerticalSpacing(6, 10),
        const quill.VerticalSpacing(0, 0),
        null),
    h2: quill.DefaultTextBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: 23,
            fontWeight: FontWeight.w600,
            letterSpacing: -.23,
            color: scheme.onSurface),
        const quill.HorizontalSpacing(0, 0),
        const quill.VerticalSpacing(4, 9),
        const quill.VerticalSpacing(0, 0),
        null),
    h3: quill.DefaultTextBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: 19,
            fontWeight: FontWeight.w600,
            letterSpacing: -.19,
            color: scheme.onSurface),
        const quill.HorizontalSpacing(0, 0),
        const quill.VerticalSpacing(0, 9),
        const quill.VerticalSpacing(0, 0),
        null),
    quote: quill.DefaultTextBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: 17,
            height: 1.7,
            color: scheme.onSurfaceVariant),
        const quill.HorizontalSpacing(14, 0),
        const quill.VerticalSpacing(0, 9),
        const quill.VerticalSpacing(0, 0),
        BoxDecoration(
            border: Border(left: BorderSide(color: scheme.primary, width: 3)))),
    paragraph: quill.DefaultTextBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: textSize,
            height: 1.7,
            color: scheme.onSurface),
        const quill.HorizontalSpacing(0, 0),
        const quill.VerticalSpacing(0, 9),
        const quill.VerticalSpacing(0, 0),
        null),
    lists: quill.DefaultListBlockStyle(
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: textSize,
            height: 1.5,
            color: scheme.onSurface),
        const quill.HorizontalSpacing(0, 0),
        const quill.VerticalSpacing(2, 12),
        const quill.VerticalSpacing(4, 5),
        null,
        null),
  );
}
