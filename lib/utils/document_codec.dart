import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill_delta_from_html/flutter_quill_delta_from_html.dart';
import 'package:markdown/markdown.dart' as markdown;

/// Versioned, lossless rich documents coexist with existing Markdown strings.
/// Opening a legacy note does not rewrite it. The editor writes this envelope
/// only after an actual rich document edit.
class DocumentCodec {
  static quill.Document fromDelta(List<dynamic> operations) =>
      quill.Document.fromJson(operations);
  static bool isRich(String value) => value.startsWith('{"notedDocument":1,');

  /// Marks a photo that is still uploading. It exists only in the open editor:
  /// [encode] leaves it out, so it is never saved or sent to anyone.
  static const localPhoto = 'noted-local-photo';

  static bool isLocalPhoto(Operation operation) {
    final data = operation.data;
    return data is Map && data.containsKey(localPhoto);
  }

  static String encode(quill.Document document) {
    var delta = document.toDelta();
    if (delta.operations.any(isLocalPhoto)) {
      final shared = Delta();
      for (final operation in delta.operations) {
        if (!isLocalPhoto(operation)) shared.push(operation);
      }
      delta = shared;
    }
    return jsonEncode({'notedDocument': 1, 'ops': delta.toJson()});
  }

  static quill.Document decode(String value) {
    if (isRich(value)) {
      final map = jsonDecode(value) as Map<String, dynamic>;
      return quill.Document.fromJson(map['ops'] as List<dynamic>);
    }
    return fromMarkdown(value);
  }

  static quill.Document fromMarkdown(String value) {
    if (value.isEmpty) return quill.Document();
    final html = markdown
        .markdownToHtml(value,
            extensionSet: markdown.ExtensionSet.gitHubFlavored)
        .replaceAllMapped(
          RegExp(r'<li([^>]*)>\s*<input([^>]*)>'),
          (match) =>
              '<li${match.group(1)} data-checked="${RegExp(r"\bchecked\b").hasMatch(match.group(2)!) ? 'true' : 'false'}">',
        );
    final delta = HtmlToDelta().convert(html);
    return quill.Document.fromJson(delta.toJson());
  }

  /// A note's content with [value] added below it.
  static String append(String content, String value) =>
      encode(quill.Document.fromJson([
        ...decode(content).toDelta().toJson(),
        ...fromMarkdown(value).toDelta().toJson(),
      ]));

  static String toPlainText(String value) {
    if (!isRich(value)) return fromMarkdown(value).toPlainText().trimRight();
    final map = jsonDecode(value) as Map<String, dynamic>;
    return (map['ops'] as List)
        .map((op) => op['insert'] is String ? op['insert'] as String : '')
        .join()
        .trimRight();
  }

  /// Portable HTML export, including inline styles and block/list semantics.
  static String toHtml(String value) {
    if (!isRich(value)) {
      return markdown.markdownToHtml(value,
          extensionSet: markdown.ExtensionSet.gitHubFlavored);
    }
    const escape = HtmlEscape(HtmlEscapeMode.element);
    const attributeEscape = HtmlEscape(HtmlEscapeMode.attribute);
    final document = decode(value);
    final output = StringBuffer();
    var line = StringBuffer();
    String? openList;

    void setList(String? tag) {
      if (openList == tag) return;
      if (openList != null) output.write('</$openList>');
      openList = tag;
      if (tag != null) output.write('<$tag>');
    }

    for (final op in document.toDelta().toJson()) {
      final insert = op['insert'];
      if (insert is Map) {
        final image = insert['image'];
        if (image is String && image.trim().isNotEmpty) {
          line.write(
              '<img src="${attributeEscape.convert(image.trim())}" alt="Note image">');
        }
        continue;
      }
      if (insert is! String) continue;
      final attributes =
          Map<String, dynamic>.from(op['attributes'] as Map? ?? {});
      final pieces = insert.split('\n');
      for (var i = 0; i < pieces.length; i++) {
        if (pieces[i].isNotEmpty) {
          var text = escape.convert(pieces[i]);
          if (attributes['bold'] == true) text = '<strong>$text</strong>';
          if (attributes['italic'] == true) text = '<em>$text</em>';
          if (attributes['underline'] == true) text = '<u>$text</u>';
          if (attributes['strike'] == true) text = '<s>$text</s>';
          if (attributes['background'] != null) text = '<mark>$text</mark>';
          final size = attributes['size'];
          if (size != null && RegExp(r'^\d+(\.\d+)?$').hasMatch('$size')) {
            text =
                '<span style="font-size:${escape.convert('$size')}px">$text</span>';
          }
          final link = Uri.tryParse('${attributes['link'] ?? ''}'.trim());
          if (link != null &&
              const ['http', 'https', 'mailto', 'tel'].contains(link.scheme)) {
            text = '<a href="${attributeEscape.convert('$link')}">$text</a>';
          }
          line.write(text);
        }
        if (i < pieces.length - 1) {
          var body = line.toString();
          var tag = 'p';
          if (attributes['header'] is int) {
            tag = 'h${(attributes['header'] as int).clamp(1, 6)}';
          }
          if (attributes['blockquote'] == true) tag = 'blockquote';
          final list = attributes['list'];
          setList(switch (list) {
            'bullet' => 'ul',
            'ordered' => 'ol',
            _ => null,
          });
          if (openList != null) {
            output.write('<li>$body</li>');
          } else if (list == 'checked' || list == 'unchecked') {
            output.write(
                '<p><label><input type="checkbox" disabled${list == 'checked' ? ' checked' : ''}> $body</label></p>');
          } else {
            final alignment = attributes['align'];
            final align = ['center', 'right', 'justify'].contains(alignment)
                ? ' style="text-align:$alignment"'
                : '';
            if (body.isEmpty) body = '<br>';
            output.write('<$tag$align>$body</$tag>');
          }
          line = StringBuffer();
        }
      }
    }
    setList(null);
    return output.toString();
  }
}
