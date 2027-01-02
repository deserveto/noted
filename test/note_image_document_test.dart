import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';

import 'package:noted/utils/document_codec.dart';
import 'package:noted/utils/note_image_document.dart';

quill.Document _document(String value) => DocumentCodec.decode(value);

String _content(List<Map<String, dynamic>> ops) =>
    DocumentCodec.encode(quill.Document.fromJson(ops));

String _paragraphs() => _content([
      {'insert': 'Alpha\n'},
      {'insert': 'Beta\n'},
      {'insert': 'Gamma\n'},
    ]);

void main() {
  test('image insertion before, between and after paragraphs is exact', () {
    for (final (offset, expected) in [
      (
        0,
        [
          {
            'insert': {'image': 'private://image'}
          },
          {'insert': 'Alpha\nBeta\nGamma\n'},
        ]
      ),
      (
        6,
        [
          {'insert': 'Alpha\n'},
          {
            'insert': {'image': 'private://image'}
          },
          {'insert': 'Beta\nGamma\n'},
        ]
      ),
      (
        11,
        [
          {'insert': 'Alpha\nBeta\n'},
          {
            'insert': {'image': 'private://image'}
          },
          {'insert': 'Gamma\n'},
        ]
      ),
      (
        16,
        [
          {'insert': 'Alpha\nBeta\nGamma'},
          {
            'insert': {'image': 'private://image'}
          },
          {'insert': '\n'},
        ]
      ),
    ]) {
      final controller = quill.QuillController(
        document: _document(_paragraphs()),
        selection: TextSelection.collapsed(offset: offset),
      );
      expect(
        NoteImageDocument.insertImage(controller, offset, 'private://image'),
        isTrue,
      );
      expect(controller.document.toDelta().toJson(), expected);
      expect(
          NoteImageDocument.images(controller.document).single.index, offset);
      expect(controller.selection.baseOffset, offset + 1);
      controller.dispose();
    }
  });

  quill.QuillController open(List<Map<String, dynamic>> ops) =>
      quill.QuillController(
          document: quill.Document.fromJson(ops),
          selection: const TextSelection.collapsed(offset: 0));
  const photo = {
    'insert': {'image': 'private://image'},
    'attributes': {'width': '1200', 'height': '800'},
  };
  List<dynamic> ops(quill.QuillController controller) =>
      controller.document.toDelta().toJson();

  test('moving an image is one change that keeps its size and undoes', () {
    final controller = open([
      photo,
      {'insert': 'Alpha\nBeta\nGamma\n'},
    ]);
    addTearDown(controller.dispose);
    final original = ops(controller);

    // Out of a line it shared with text, to a line of its own before Gamma.
    final undo = NoteImageDocument.moveToLine(controller, from: 0, line: 2)!;
    expect(ops(controller), [
      {'insert': 'Alpha\nBeta\n'},
      photo,
      {'insert': '\nGamma\n'},
    ]);
    controller.undo();
    expect(ops(controller), original);
    controller.redo();
    expect(NoteImageDocument.images(controller.document).single.index, 11);

    // The message's Undo also works after more typing.
    controller.replaceText(0, 0, 'New ', null);
    undo.apply(controller);
    expect(ops(controller), [
      {'insert': 'New '},
      photo,
      {'insert': 'Alpha\nBeta\nGamma\n'},
    ]);
  });

  test('an image moves through every line and back without changing text', () {
    final start = [
      photo,
      {'insert': '\nTitle'},
      {
        'insert': '\n',
        'attributes': {'header': 1}
      },
      {'insert': 'One'},
      {
        'insert': '\n',
        'attributes': {'list': 'ordered'}
      },
      {
        'insert': 'Two',
        'attributes': {'bold': true}
      },
      {
        'insert': '\n',
        'attributes': {'list': 'ordered'}
      },
      {'insert': '\nEnd\n'},
    ];
    final controller = open(start);
    addTearDown(controller.dispose);
    final positions = <int>[];
    int at() => NoteImageDocument.images(controller.document).single.index;
    while (true) {
      positions.add(at());
      final line = NoteImageDocument.lineBelow(controller.document, at());
      if (line == null) break;
      NoteImageDocument.moveToLine(controller, from: at(), line: line);
    }
    // Under the title, each list item, and the last line; the blank line is
    // passed over so that each step shows.
    expect(positions, [0, 6, 10, 14, 19]);
    while (NoteImageDocument.lineAbove(controller.document, at()) != null) {
      NoteImageDocument.moveToLine(controller,
          from: at(),
          line: NoteImageDocument.lineAbove(controller.document, at())!);
    }
    expect(ops(controller), start);
  });

  test('any move in any document keeps the text and can be undone', () {
    final random = Random(7);
    const styles = [
      null,
      {'header': 2},
      {'list': 'bullet'},
      {'list': 'checked'},
      {'blockquote': true},
    ];
    for (var round = 0; round < 400; round++) {
      final lines = 1 + random.nextInt(6);
      final home = random.nextInt(lines);
      final start = <Map<String, dynamic>>[];
      for (var line = 0; line < lines; line++) {
        final text = ['', 'same', 'same', 'x$line'][random.nextInt(4)];
        if (text.isNotEmpty) start.add({'insert': text});
        if (line == home) start.add(photo);
        final style = styles[random.nextInt(styles.length)];
        start.add({
          'insert': '\n',
          if (style != null) 'attributes': style,
        });
      }
      final controller = open(start);
      final before = ops(controller);
      String text() =>
          controller.document.toPlainText().replaceAll(RegExp('[\uFFFC\n]'), '');
      final words = text();
      final from = NoteImageDocument.images(controller.document).single.index;
      final undo = NoteImageDocument.moveToLine(controller,
          from: from, line: random.nextInt(lines + 1));
      expect(text(), words, reason: '$start');
      final moved = NoteImageDocument.images(controller.document).single;
      expect(moved.size, const Size(1200, 800));
      if (undo != null) {
        final after = ops(controller);
        controller.undo();
        expect(ops(controller), before, reason: '$start');
        controller.redo();
        expect(ops(controller), after, reason: '$start');
        undo.apply(controller);
        expect(ops(controller), before, reason: '$start');
      }
      controller.dispose();
    }
  });

  test('dropping an image where it is does nothing', () {
    final controller = open([
      {'insert': 'A\n'},
      photo,
      {'insert': '\nB\n\n'},
    ]);
    addTearDown(controller.dispose);
    for (final line in [1, 2]) {
      expect(NoteImageDocument.moveToLine(controller, from: 2, line: line),
          isNull);
    }
    // Past the end it stays above the empty last line, leaving room to write.
    NoteImageDocument.moveToLine(controller, from: 2, line: 99);
    expect(ops(controller), [
      {'insert': 'A\nB\n'},
      photo,
      {'insert': '\n\n'},
    ]);
  });

  test('an uploading photo is never encoded and never in the undo history',
      () {
    final controller = open([
      {'insert': 'Hello world\n'},
    ]);
    addTearDown(controller.dispose);
    final clean = DocumentCodec.encode(controller.document);
    NoteImageDocument.insertLocalPhoto(controller, 5);
    expect(NoteImageDocument.localPhotoIndex(controller.document), 5);
    expect(DocumentCodec.encode(controller.document), clean);
    expect(NoteImageDocument.images(controller.document), isEmpty);
    expect(controller.document.hasUndo, isFalse);

    // Typed after the preview; Undo finds it once the preview has gone.
    controller.replaceText(12, 0, '!', null);
    NoteImageDocument.removeLocalPhotos(controller);
    expect(controller.document.toPlainText(), 'Hello world!\n');
    controller.undo();
    expect(DocumentCodec.encode(controller.document), clean);
  });

  test('insertion anchor follows local edits and remote document replacement',
      () {
    var document = _document(_paragraphs());
    final anchor = DocumentInsertionAnchor(document: document, offset: 6);

    document.replace(0, 0, 'Intro ');
    anchor.update(document);
    expect(anchor.offset, 12);

    // Text typed exactly at the anchor keeps the original insertion intent.
    document.replace(anchor.offset, 0, 'typed ');
    anchor.update(document);
    expect(anchor.offset, 12);

    // Remote replacement shifts the anchor by the inserted prefix.
    document = _document(_content([
      {'insert': 'Remote\n'},
      {'insert': 'Intro Alpha\n'},
      {'insert': 'Beta\n'},
      {'insert': 'Gamma\n'},
    ]));
    anchor.update(document);
    expect(anchor.offset, 19);
    expect(anchor.offset, inInclusiveRange(0, document.length - 1));
    expect(document.toPlainText().substring(anchor.offset).startsWith('Beta'),
        isTrue);
  });

  test('image source anchor follows shifts and becomes invalid after deletion',
      () {
    var document = _document(_paragraphs());
    NoteImageDocument.insertImage(
      quill.QuillController(
        document: document,
        selection: const TextSelection.collapsed(offset: 0),
      ),
      0,
      'private://image',
    );
    final imageIndex = NoteImageDocument.images(document).single.index;
    final anchor = DocumentImageAnchor(
      document: document,
      reference: 'private://image',
      index: imageIndex,
    );
    expect(anchor.isValid, isTrue);

    document.replace(0, 0, 'Intro ');
    anchor.update(document);
    expect(anchor.index, 6);
    expect(anchor.isValid, isTrue);

    document.replace(anchor.index, 1, '');
    anchor.update(document);
    expect(anchor.isValid, isFalse);
  });
}
