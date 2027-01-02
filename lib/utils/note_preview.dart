import 'dart:convert';

import '../models/note_model.dart';
import 'markdown_formatter.dart';

/// What a card shows of a note: its photo, its open checklist or its first
/// words.
class NotePreview {
  const NotePreview._(
      {required this.text,
      required this.todos,
      required this.openItems,
      required this.photo,
      required this.voice});

  final String text;
  final List<({String text, bool done})> todos;

  /// How many checklist items are not done, also beyond the ones shown.
  final int openItems;

  /// The reference of the first photo or drawing.
  final String? photo;
  final bool voice;

  static final _known = Expando<NotePreview>();

  /// Prepared once per note instance.
  static NotePreview of(NoteModel note) => _known[note] ??= _read(note);

  static final _todo = RegExp(r'^\s*- \[([ xX])\]\s?(.*)$');

  static NotePreview _read(NoteModel note) {
    final todos = <({String text, bool done})>[];
    final words = <String>[], headings = <String>[];
    String? photo;
    void add(String line, Object? list, bool heading) {
      final text = line.trim();
      if (text.isEmpty) return;
      if (list == 'checked' || list == 'unchecked') {
        todos.add((text: text, done: list == 'checked'));
      } else {
        (heading ? headings : words).add(text);
      }
    }

    List<dynamic>? ops;
    if (note.content.startsWith('{"notedDocument":1,')) {
      try {
        ops = (jsonDecode(note.content) as Map<String, dynamic>)['ops']
            as List<dynamic>?;
      } on FormatException {
        // Shown as plain text below.
      }
    }
    if (ops != null) {
      var line = '';
      for (final op in ops.whereType<Map<String, dynamic>>()) {
        final insert = op['insert'];
        if (insert is Map) {
          final image = insert['image'];
          if (image is String && image.isNotEmpty) photo ??= image;
        } else if (insert is String) {
          final style = op['attributes'];
          final parts = insert.split('\n');
          for (final (i, part) in parts.indexed) {
            line += part;
            if (i == parts.length - 1) break;
            add(line, style is Map ? style['list'] : null,
                style is Map && style['header'] != null);
            line = '';
          }
        }
      }
      add(line, null, false);
    } else {
      for (final line in note.content.split('\n')) {
        final todo = _todo.firstMatch(line);
        if (todo != null) {
          add(MarkdownFormatter.toPlainText(todo[2]!),
              todo[1] == ' ' ? 'unchecked' : 'checked', false);
        } else {
          add(
              MarkdownFormatter.toPlainText(line)
                  .replaceFirst(RegExp(r'^\s*(>|[-*•]|\d+\.)\s+'), ''),
              null,
              line.startsWith('#'));
        }
      }
    }
    for (final attachment in note.attachments) {
      final url = attachment['url'];
      if (attachment['type'] != 'audio' && url is String && url.isNotEmpty) {
        photo ??= url;
      }
    }
    final text = (words.isEmpty ? headings : words).join('\n');
    return NotePreview._(
        text: text.length > 400 ? text.substring(0, 400) : text,
        // What is still open says more about a note than what is done.
        todos: [
          ...todos.where((todo) => !todo.done),
          ...todos.where((todo) => todo.done),
        ].take(3).toList(),
        openItems: todos.where((todo) => !todo.done).length,
        photo: photo,
        voice: note.attachments.any((a) => a['type'] == 'audio'));
  }
}
