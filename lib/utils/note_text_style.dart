import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;

TextStyle noteTextStyle(quill.Attribute<dynamic> attribute) {
  final key = attribute.key;
  if (key == quill.Attribute.font.key ||
      key == quill.Attribute.inlineCode.key ||
      key == quill.Attribute.codeBlock.key) {
    return const TextStyle(fontFamily: 'DM Sans');
  }
  return const TextStyle();
}
