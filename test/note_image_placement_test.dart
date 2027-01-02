import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/attachment_service.dart';
import 'package:noted/services/media_url_resolver.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/utils/document_codec.dart';
import 'package:noted/utils/note_image_document.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:noted/widgets/note_attachments.dart';
import 'package:noted/widgets/note_photo.dart';
import 'package:noted/widgets/rich_note_embed.dart';

import 'support/draft_attachment_cases.dart';

const _imageRef = 'noted-media://note-media/users/owner/notes/note/1_photo.png';

String _richContent(List<Map<String, dynamic>> ops) =>
    DocumentCodec.encode(quill.Document.fromJson(ops));

String _twoParagraphs() => _richContent([
      {'insert': 'First paragraph\n'},
      {'insert': 'Second paragraph\n'},
    ]);

class _Repo extends Fake implements NoteRepository {
  _Repo(this.note);
  final NoteModel note;
  final updates = StreamController<NoteModel?>.broadcast();
  final saved = <NoteModel>[];
  Object? saveError;
  int savedCount = 0;

  @override
  Stream<NoteModel?> watchNote(String id) => updates.stream;

  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async {
    savedCount++;
    if (saveError != null) throw saveError!;
    final result = local.copyWith(
      revision: base.revision + 1,
      updatedAt: DateTime.now(),
    );
    saved.add(result);
    return result;
  }

  @override
  Future<String> createNote(NoteModel note) async {
    savedCount++;
    if (saveError != null) throw saveError!;
    saved.add(note);
    return 'note';
  }
}

class _AuthRepo extends Fake implements AuthRepository {}

class _Auth extends AuthViewModel {
  _Auth() : super(_AuthRepo());
  @override
  UserModel get user => UserModel(
      uid: 'owner',
      name: 'Alex',
      email: 'alex@example.test',
      createdAt: DateTime(2026));
}

class _Settings extends SettingsViewModel {
  _Settings() : super(SettingsRepository());
  @override
  SettingsModel get settings => const SettingsModel(reduceMotion: true);
}

class _FakeAttachments extends AttachmentService {
  final uploads = <String>[];
  final removed = <String>[];
  Completer<Map<String, dynamic>>? pending;
  Object? error;

  @override
  Future<Map<String, dynamic>> upload({
    required String noteId,
    required Uint8List bytes,
    required String type,
    required String name,
    required String contentType,
    int? duration,
  }) async {
    uploads.add(type);
    if (error != null) throw error!;
    if (pending != null) return pending!.future;
    return {
      'type': type,
      'name': name,
      'path': 'users/owner/notes/$noteId/1_photo.png',
      'url': _imageRef,
    };
  }

  @override
  Future<void> remove(String objectPath) async {
    removed.add(objectPath);
  }
}

class _Picker {
  XFile? file;
  Completer<XFile?>? pending;
  int calls = 0;

  Future<XFile?> call() {
    calls++;
    if (pending != null) return pending!.future;
    return Future.value(file);
  }
}

class _Harness {
  _Harness({
    required this.auth,
    required this.notes,
    required this.settings,
    required this.repo,
    required this.attachments,
  });

  final _Auth auth;
  final NoteViewModel notes;
  final _Settings settings;
  final _Repo repo;
  final _FakeAttachments attachments;
  final _Picker picker = _Picker();

  void dispose() {
    auth.dispose();
    notes.dispose();
    settings.dispose();
    repo.updates.close();
  }
}

_Harness _harness(NoteModel note) {
  final repo = _Repo(note);
  final attachments = _FakeAttachments();
  return _Harness(
    auth: _Auth(),
    notes: NoteViewModel(repo),
    settings: _Settings(),
    repo: repo,
    attachments: attachments,
  );
}

Future<void> _pumpEditor(
  WidgetTester tester,
  _Harness harness,
  NoteModel note, {
  ThemeData? theme,
}) async {
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthViewModel>.value(value: harness.auth),
      ChangeNotifierProvider<NoteViewModel>.value(value: harness.notes),
      ChangeNotifierProvider<SettingsViewModel>.value(value: harness.settings),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light,
      localizationsDelegates: const [quill.FlutterQuillLocalizations.delegate],
      home: AddEditNotePage(
        note: note,
        repository: harness.repo,
        attachmentService: harness.attachments,
        pickImage: harness.picker.call,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

quill.QuillController _controller(WidgetTester tester) =>
    tester.widget<quill.QuillEditor>(find.byType(quill.QuillEditor)).controller;

Future<void> _focusEditor(WidgetTester tester, quill.QuillController controller,
    {int offset = 0}) async {
  final editor =
      tester.widget<quill.QuillEditor>(find.byType(quill.QuillEditor));
  editor.focusNode.requestFocus();
  controller.updateSelection(
      TextSelection.collapsed(offset: offset), quill.ChangeSource.local);
  await tester.pump();
}

Future<void> _addImage(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Add image'));
  await tester.pump();
  await tester.pumpAndSettle();
}

/// A real 60 x 40 picture, so its size is known.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAADwAAAAoCAIAAAAt2Q6oAAAAXElEQVR4nNXOQREAIAzAsFL1aEELovCwD9coyNrnUiNBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEiRBEuTvwMQD3jwCTibBDM4AAAAASUVORK5CYII=');

XFile _file() => XFile.fromData(
      Uint8List.fromList([1, 2, 3]),
      name: 'photo.png',
      mimeType: 'image/png',
    );

void main() {
  setUp(() {
    MediaUrlResolver.clearCache();
    MediaUrlResolver.setSignerForTesting(
        (bucket, path) async => 'https://example.test/$bucket/$path');
  });

  tearDown(() {
    MediaUrlResolver.setSignerForTesting(null);
    MediaUrlResolver.clearCache();
  });

  testWidgets('image inserts before, between and after paragraphs',
      (tester) async {
    for (final (label, offset, expectedIndex) in [
      ('before', 0, 0),
      ('between', 'First paragraph\n'.length, 'First paragraph\n'.length),
      (
        'after',
        'First paragraph\nSecond paragraph'.length,
        'First paragraph\nSecond paragraph'.length
      ),
    ]) {
      final note = NoteModel.empty('owner')
          .copyWith(noteId: 'note', content: _twoParagraphs());
      final harness = _harness(note);
      harness.picker.file = _file();
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      await _focusEditor(tester, controller, offset: offset);
      await _addImage(tester);

      final images = NoteImageDocument.images(controller.document);
      expect(images, hasLength(1), reason: label);
      expect(images.single.index, expectedIndex, reason: label);
      expect(images.single.reference, _imageRef, reason: label);
      expect(controller.document.toPlainText().replaceAll('\uFFFC', '').trim(),
          'First paragraph\nSecond paragraph',
          reason: label);
      expect(find.byType(NoteImageEmbed), findsOneWidget, reason: label);
      Finder paragraph(String text) => find.byWidgetPredicate((widget) =>
          widget is RichText && widget.text.toPlainText().contains(text));
      final imageOrigin = tester.getTopLeft(find.byType(NoteImageEmbed));
      final firstOrigin = tester.getTopLeft(paragraph('First paragraph'));
      final secondOrigin = tester.getTopLeft(paragraph('Second paragraph'));
      switch (label) {
        case 'before':
          expect(imageOrigin.dy, lessThanOrEqualTo(firstOrigin.dy + 1));
          expect(imageOrigin.dx, lessThanOrEqualTo(firstOrigin.dx));
        case 'between':
          expect(imageOrigin.dy, greaterThan(firstOrigin.dy));
          expect(imageOrigin.dy, lessThanOrEqualTo(secondOrigin.dy + 1));
        case 'after':
          expect(imageOrigin.dy, greaterThanOrEqualTo(secondOrigin.dy - 1));
          expect(imageOrigin.dx, greaterThan(secondOrigin.dx));
      }
      expect(harness.attachments.uploads, ['image'], reason: label);
      expect(harness.repo.saved.last.content, contains('"image"'),
          reason: label);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('legacy trailing image moves inline and undo restores it',
      (tester) async {
    final note = NoteModel.empty('owner').copyWith(
      noteId: 'note',
      content: _twoParagraphs(),
      attachments: [
        {
          'type': 'image',
          'name': 'photo.png',
          'path': 'users/owner/notes/note/1_photo.png',
          'url': _imageRef,
        }
      ],
    );
    final harness = _harness(note);
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    final controller = _controller(tester);
    expect(find.byType(NoteAttachment), findsOneWidget);

    await tester.tap(find.byTooltip('Place image in the text'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    expect(NoteImageDocument.images(controller.document), hasLength(1));
    expect(find.byType(NoteImageEmbed), findsOneWidget);
    expect(find.byType(NoteAttachment), findsNothing);
    expect(harness.repo.saved.last.attachments, hasLength(1));

    controller.undo();
    await tester.pump();
    expect(NoteImageDocument.images(controller.document), isEmpty);
    expect(find.byType(NoteAttachment), findsOneWidget);
    expect(find.byType(NoteImageEmbed), findsNothing);

    controller.redo();
    await tester.pump();
    expect(NoteImageDocument.images(controller.document), hasLength(1));
    expect(find.byType(NoteImageEmbed), findsOneWidget);
    expect(find.byType(NoteAttachment), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('typing before and at the anchor keeps the insertion position',
      (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());
    final harness = _harness(note);
    final attachments = harness.attachments..pending = Completer();
    harness.picker.file = _file();
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    final controller = _controller(tester);
    await _focusEditor(tester, controller, offset: 'First paragraph\n'.length);
    await tester.tap(find.byTooltip('Add image'));
    await tester.pump();
    await tester.pump();
    expect(attachments.uploads, ['image']);
    expect(find.byType(LinearProgressIndicator), findsWidgets);

    // Text typed before the anchor shifts it right. Text typed exactly at the
    // anchor stays after the intended insertion point.
    controller.replaceText(
        0, 0, 'Intro ', const TextSelection.collapsed(offset: 6));
    controller.updateSelection(
        const TextSelection.collapsed(offset: 22), quill.ChangeSource.local);
    await tester.pump();
    attachments.pending!.complete({
      'type': 'image',
      'name': 'photo.png',
      'path': 'users/owner/notes/note/1_photo.png',
      'url': _imageRef,
    });
    await tester.pumpAndSettle();

    final images = NoteImageDocument.images(controller.document);
    expect(images, hasLength(1));
    expect(
        controller.document.toPlainText(), contains('Intro First paragraph'));
    expect(images.single.index, 'Intro First paragraph\n'.length);
    expect(controller.document.toPlainText().replaceAll('\uFFFC', '').trim(),
        'Intro First paragraph\nSecond paragraph');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('remote edit during upload rebases the insertion point',
      (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());
    final harness = _harness(note);
    final attachments = harness.attachments..pending = Completer();
    final picker = harness.picker..pending = Completer();
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    final controller = _controller(tester);
    await _focusEditor(tester, controller, offset: 'First paragraph\n'.length);
    await tester.tap(find.byTooltip('Add image'));
    await tester.pump();
    expect(picker.calls, 1);

    harness.repo.updates.add(note.copyWith(
      revision: 1,
      content: _richContent([
        {'insert': 'Remote intro\n'},
        {'insert': 'First paragraph\n'},
        {'insert': 'Second paragraph\n'},
      ]),
    ));
    await tester.pumpAndSettle();
    expect(controller.document.toPlainText(), contains('Remote intro'));
    expect(attachments.uploads, isEmpty);
    picker.pending!.complete(_file());
    await tester.pump();
    await tester.pump();
    attachments.pending!.complete({
      'type': 'image',
      'name': 'photo.png',
      'path': 'users/owner/notes/note/1_photo.png',
      'url': _imageRef,
    });
    await tester.pumpAndSettle();

    final images = NoteImageDocument.images(controller.document);
    expect(images, hasLength(1));
    expect(images.single.index, 'Remote intro\nFirst paragraph\n'.length);
    expect(controller.document.toPlainText().replaceAll('\uFFFC', '').trim(),
        'Remote intro\nFirst paragraph\nSecond paragraph');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scenario in draftAttachmentCases) {
    testWidgets('incoming revision reconciles ${scenario.name}',
        (tester) async {
      final note = NoteModel.empty('owner').copyWith(
        noteId: 'note',
        content: 'Original',
        attachments: scenario.base,
        revision: 3,
      );
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);

      final replacesAttachment =
          scenario.local != scenario.base && scenario.local.isNotEmpty;
      if (replacesAttachment) {
        final upload = harness.attachments.pending = Completer();
        await _focusEditor(tester, controller);
        await tester.tap(find.byTooltip('Doodle'));
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byType(DoodleSheet)))
            .pop(Uint8List(1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(harness.attachments.uploads, ['doodle']);
        if (scenario.base.isNotEmpty) {
          await tester.tap(find.byTooltip('Remove attachment'));
        }
        // Keep the local attachment draft open until the stream delivers the revision.
        harness.repo.saveError = StateError('Save temporarily unavailable');
        upload.complete(scenario.local.single);
        await tester.pumpAndSettle();
        expect(harness.repo.savedCount, 1);
        harness.repo.saveError = null;
      } else if (scenario.local.isEmpty) {
        await tester.tap(find.byTooltip('Remove attachment'));
      }
      await tester.pump();

      Iterable<Map<String, dynamic>> displayedAttachments() => tester
          .widgetList<NoteAttachment>(find.byType(NoteAttachment))
          .map((widget) => widget.attachment);
      expect(displayedAttachments(), scenario.local);
      controller.replaceText(
          8, 0, ' draft', const TextSelection.collapsed(offset: 14));
      final writesBeforeRevision = harness.repo.savedCount;
      harness.repo.updates.add(note.copyWith(
        revision: 4,
        attachments: scenario.remote,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      expect(controller.document.toPlainText().trimRight(), 'Original draft');
      if (scenario.merged == null) {
        expect(find.widgetWithText(TextButton, 'Review'), findsOneWidget);
        expect(harness.repo.savedCount, writesBeforeRevision);
        expect(displayedAttachments(), scenario.local);
      } else {
        expect(find.widgetWithText(TextButton, 'Review'), findsNothing);
        expect(harness.repo.savedCount, writesBeforeRevision + 1);
        expect(harness.repo.saved.single.attachments, scenario.merged);
        expect(harness.repo.saved.single.revision, 5);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('canceled picker, upload error and save error add nothing',
      (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());

    // Canceled picker.
    var harness = _harness(note);
    final picker = harness.picker;
    await _pumpEditor(tester, harness, note);
    var controller = _controller(tester);
    await _focusEditor(tester, controller);
    await _addImage(tester);
    expect(picker.calls, 1);
    expect(harness.attachments.uploads, isEmpty);
    expect(NoteImageDocument.images(controller.document), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    harness.dispose();

    // Upload error.
    harness = _harness(note);
    harness.attachments.error = StateError('upload failed');
    harness.picker.file = _file();
    await _pumpEditor(tester, harness, note);
    controller = _controller(tester);
    await _focusEditor(tester, controller);
    await _addImage(tester);
    expect(NoteImageDocument.images(controller.document), isEmpty);
    expect(find.text('Could not upload the image.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    harness.dispose();

    // Save error before upload. A new note must be created before its media
    // can be uploaded, so the failed create cancels the upload.
    final draft = NoteModel.empty('owner').copyWith(
      content: _twoParagraphs(),
    );
    harness = _harness(draft);
    harness.repo.saveError = StateError('save failed');
    harness.picker.file = _file();
    await _pumpEditor(tester, harness, draft);
    controller = _controller(tester);
    await _focusEditor(tester, controller);
    await _addImage(tester);
    expect(harness.attachments.uploads, isEmpty);
    expect(NoteImageDocument.images(controller.document), isEmpty);
    expect(find.text('Needs attention'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    harness.dispose();
  });

  testWidgets(
      'retry after a failed image upload reuses the picked bytes without reopening the picker',
      (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());
    final harness = _harness(note);
    harness.attachments.error = StateError('upload failed');
    harness.picker.file = _file();
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    final controller = _controller(tester);
    await _focusEditor(tester, controller);
    await _addImage(tester);
    expect(harness.picker.calls, 1);
    expect(harness.attachments.uploads, ['image']);
    expect(find.text('Could not upload the image.'), findsOneWidget);
    expect(NoteImageDocument.images(controller.document), isEmpty);

    harness.attachments.error = null;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    await tester.pumpAndSettle();

    // The picker was not reopened: the originally picked bytes were reused.
    expect(harness.picker.calls, 1);
    expect(harness.attachments.uploads, ['image', 'image']);
    expect(find.text('Could not upload the image.'), findsNothing);
    expect(NoteImageDocument.images(controller.document), isNotEmpty);
  });

  testWidgets('disposing during upload writes no image and removes the blob',
      (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());
    final harness = _harness(note);
    final attachments = harness.attachments..pending = Completer();
    harness.picker.file = _file();
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    final controller = _controller(tester);
    await _focusEditor(tester, controller);
    await tester.tap(find.byTooltip('Add image'));
    await tester.pump();
    await tester.pump();
    expect(attachments.uploads, ['image']);
    final savesBefore = harness.repo.saved.length;

    await tester.pumpWidget(const SizedBox.shrink());
    attachments.pending!.complete({
      'type': 'image',
      'name': 'photo.png',
      'path': 'users/owner/notes/note/1_photo.png',
      'url': _imageRef,
    });
    await tester.pump();
    await tester.pump();
    expect(attachments.removed, ['users/owner/notes/note/1_photo.png']);
    expect(harness.repo.saved.length, savesBefore);
    expect(controller.document.toPlainText(), isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('denied or revoked private media renders an unavailable image',
      (tester) async {
    MediaUrlResolver.setSignerForTesting((bucket, path) async {
      throw StateError('permission denied');
    });
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NoteImageEmbed(
          reference: _imageRef,
          type: 'image',
          index: 0,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Image unavailable'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved image reopens at its document position', (tester) async {
    final note = NoteModel.empty('owner')
        .copyWith(noteId: 'note', content: _twoParagraphs());
    final harness = _harness(note);
    harness.picker.file = _file();
    addTearDown(harness.dispose);
    await _pumpEditor(tester, harness, note);
    var controller = _controller(tester);
    await _focusEditor(tester, controller, offset: 8);
    await _addImage(tester);
    final saved = harness.repo.saved.last;
    expect(NoteImageDocument.images(controller.document).single.index, 8);
    await tester.pumpWidget(const SizedBox.shrink());

    final reopened = _harness(saved);
    addTearDown(reopened.dispose);
    await _pumpEditor(tester, reopened, saved);
    controller = _controller(tester);
    expect(NoteImageDocument.images(controller.document).single.index, 8);
    expect(find.byType(NoteImageEmbed), findsOneWidget);
    expect(controller.document.toPlainText().replaceAll('\uFFFC', '').trim(),
        'First paragraph\nSecond paragraph');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('undo for inline images', () {
    const attached = {
      'type': 'image',
      'name': 'photo.png',
      'path': 'users/owner/notes/note/1_photo.png',
      'url': _imageRef,
    };
    NoteModel withImage({bool entry = false}) =>
        NoteModel.empty('owner').copyWith(
          noteId: 'note',
          revision: 1,
          content: _richContent([
            {'insert': 'First\n'},
            {
              'insert': {'image': _imageRef}
            },
            {'insert': '\nSecond\n'},
          ]),
          attachments: [if (entry) attached],
        );
    Future<void> choose(WidgetTester tester, String action) async {
      await tester.tap(find.byType(NoteImageEmbed));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    for (final entry in [false, true]) {
      testWidgets(
          'removing an image ${entry ? 'with' : 'without'} an attachment entry can be undone after more typing',
          (tester) async {
        final note = withImage(entry: entry);
        final harness = _harness(note);
        addTearDown(harness.dispose);
        await _pumpEditor(tester, harness, note);
        final controller = _controller(tester);

        await choose(tester, 'Remove image');
        expect(NoteImageDocument.images(controller.document), isEmpty);
        expect(find.text('Image removed'), findsOneWidget);
        expect(harness.attachments.removed, isEmpty);

        controller.replaceText(0, 0, 'New ', null);
        await tester.pump();
        await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
        await tester.pump();
        final images = NoteImageDocument.images(controller.document);
        expect(images.single.index, 'New First\n'.length);
        expect(controller.document.toPlainText(), startsWith('New First\n'));
        await tester.pump(const Duration(seconds: 1));
        expect(harness.repo.saved.last.attachments, entry ? [attached] : isEmpty);
        expect(harness.repo.saved.last.content, contains(_imageRef));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('undo restores the image after a remote edit', (tester) async {
      final note = withImage();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      await choose(tester, 'Remove image');
      await tester.pump(const Duration(seconds: 1));
      harness.repo.updates.add(harness.repo.saved.last.copyWith(
          revision: 9,
          content: _richContent([
            {'insert': 'Remote\nFirst\n\nSecond\n'}
          ])));
      await tester.pump();
      await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
      await tester.pump();
      expect(NoteImageDocument.images(controller.document).single.index,
          'Remote\nFirst\n'.length);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('replacing an image can be undone', (tester) async {
      final note = withImage();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      const other =
          'noted-media://note-media/users/owner/notes/note/2_new.png';
      harness.attachments.pending = Completer()
        ..complete({
          'type': 'image',
          'path': 'users/owner/notes/note/2_new.png',
          'url': other
        });
      harness.picker.file = _file();
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      await tester.tap(find.byType(NoteImageEmbed));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace image'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      await tester.pumpAndSettle();
      expect(NoteImageDocument.images(controller.document).single.reference,
          other);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
      await tester.pump();
      expect(NoteImageDocument.images(controller.document).single.reference,
          _imageRef);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('Move up and Move down step through the text and undo',
        (tester) async {
      final note = withImage();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      int at() => NoteImageDocument.images(controller.document).single.index;
      await choose(tester, 'Move up');
      expect(at(), 0);

      // At the top there is no Move up to offer.
      await tester.tap(find.byType(NoteImageEmbed));
      await tester.pumpAndSettle();
      expect(find.text('Move up'), findsNothing);
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();
      expect(at(), 'First\n'.length);

      await choose(tester, 'Move down');
      expect(at(), 'First\nSecond\n'.length);
      controller.replaceText(
          0, 0, 'typed ', const TextSelection.collapsed(offset: 6));
      await tester.pump();
      await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
      await tester.pumpAndSettle();
      expect(at(), 'typed First\n'.length);
      expect(controller.document.toPlainText(), startsWith('typed First\n'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('Undo is reachable without opening formatting', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final note = withImage();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      IconButton button() => tester.widget<IconButton>(find.ancestor(
          of: find.byTooltip('Undo'), matching: find.byType(IconButton)));
      expect(button().onPressed, isNull);
      controller.replaceText(0, 0, 'Oops ', null);
      await tester.pump();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(controller.document.toPlainText(), startsWith('First'));
      await tester.tap(find.byTooltip('Formatting'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Undo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('photos in the text', () {
    const sized = {
      'insert': {'image': _imageRef},
      'attributes': {'width': '1200', 'height': '900'},
    };
    NoteModel noteWith(List<Map<String, dynamic>> ops) => NoteModel.empty('owner')
        .copyWith(noteId: 'note', revision: 1, content: _richContent(ops));
    Finder line(String text) => find.byWidgetPredicate((widget) =>
        widget is RichText && widget.text.toPlainText().contains(text));
    void phone(WidgetTester tester) {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    }

    Future<Completer<Map<String, dynamic>>> startUpload(
        WidgetTester tester, _Harness harness, NoteModel note,
        {required int offset}) async {
      final upload = harness.attachments.pending = Completer();
      harness.picker.file =
          XFile.fromData(_png, name: 'photo.png', mimeType: 'image/png');
      await _pumpEditor(tester, harness, note);
      await _focusEditor(tester, _controller(tester), offset: offset);
      await tester.tap(find.byTooltip('Add image'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      return upload;
    }

    const uploaded = {
      'type': 'image',
      'path': 'users/owner/notes/note/1_photo.png',
      'url': _imageRef,
    };
    NoteModel plain() => noteWith([
          {'insert': 'First\nSecond\n'}
        ]);

    testWidgets('a picked photo shows at once and nothing moves when it is done',
        (tester) async {
      final note = plain();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      final upload =
          await startUpload(tester, harness, note, offset: 'First\n'.length);
      final controller = _controller(tester);

      expect(find.byType(PhotoUploadPreview), findsOneWidget);
      expect(tester.getSize(find.byType(LocalPhoto)).height, 40);
      final second = tester.getTopLeft(line('Second'));

      // Writing goes on during the upload, and what is saved has no trace of
      // the unfinished photo.
      final end = controller.document.length - 1;
      controller.replaceText(
          end, 0, ' more', TextSelection.collapsed(offset: end + 5));
      await tester.pump(const Duration(seconds: 1));
      expect(harness.repo.saved.last.content, contains('Second more'));
      expect(harness.repo.saved.last.content, isNot(contains('image')));
      expect(harness.repo.saved.last.content, isNot(contains('local')));
      expect(
          tester
              .widget<IconButton>(find.ancestor(
                  of: find.byTooltip('Formatting'),
                  matching: find.byType(IconButton)))
              .onPressed,
          isNotNull);

      final caret = controller.selection;
      upload.complete(uploaded);
      await tester.pumpAndSettle();
      expect(find.byType(PhotoUploadPreview), findsNothing);
      expect(tester.getTopLeft(line('Second more')), second);
      expect(controller.selection, caret);
      final image = NoteImageDocument.images(controller.document).single;
      expect(image.size, const Size(60, 40));
      expect(harness.repo.saved.last.content, contains('"width":"60"'));

      // One Undo takes the photo out and leaves the writing.
      controller.undo();
      await tester.pump();
      expect(controller.document.toPlainText(), 'First\nSecond more\n');
      await leave(tester);
    });

    testWidgets('someone else writing during the upload keeps the preview',
        (tester) async {
      final note = plain();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      final upload =
          await startUpload(tester, harness, note, offset: 'First\n'.length);
      harness.repo.updates.add(note.copyWith(
          revision: 2,
          content: _richContent([
            {'insert': 'Theirs\nFirst\nSecond\n'}
          ])));
      await tester.pump();
      await tester.pump();
      final controller = _controller(tester);
      expect(find.byType(PhotoUploadPreview), findsOneWidget);
      expect(NoteImageDocument.localPhotoIndex(controller.document),
          'Theirs\nFirst\n'.length);
      upload.complete(uploaded);
      await tester.pumpAndSettle();
      expect(NoteImageDocument.images(controller.document).single.index,
          'Theirs\nFirst\n'.length);
      await leave(tester);
    });

    testWidgets('deleting the preview cancels the photo', (tester) async {
      final note = plain();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      final upload = await startUpload(tester, harness, note, offset: 0);
      final controller = _controller(tester);
      controller.replaceText(0, 1, '', const TextSelection.collapsed(offset: 0));
      await tester.pump();
      expect(find.byType(PhotoUploadPreview), findsNothing);
      upload.complete(uploaded);
      await tester.pumpAndSettle();
      expect(NoteImageDocument.images(controller.document), isEmpty);
      expect(harness.attachments.removed, [uploaded['path']]);
      await leave(tester);
    });

    testWidgets('a failed photo stays, says so, and can be sent again',
        (tester) async {
      final note = plain();
      final harness = _harness(note);
      addTearDown(harness.dispose);
      final upload = await startUpload(tester, harness, note, offset: 0);
      upload.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Not uploaded'), findsOneWidget);

      // Leaving would lose it, so the app asks.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave without this image?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Not uploaded'), findsOneWidget);

      harness.attachments.pending = null;
      await tester.tap(find.text('Not uploaded'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Retry'));
      await tester.pumpAndSettle();
      expect(harness.picker.calls, 1);
      expect(find.text('Could not upload the image.'), findsNothing);
      expect(NoteImageDocument.images(_controller(tester).document).single.index,
          0);
      await leave(tester);
    });

    testWidgets('a stored photo keeps its space before it has loaded',
        (tester) async {
      final signed = Completer<String>();
      MediaUrlResolver.setSignerForTesting((_, __) => signed.future);
      final note = noteWith([
        {'insert': 'First\n'},
        sized,
        {'insert': '\nSecond\n'},
      ]);
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final before = tester.getTopLeft(line('Second'));
      signed.complete('https://example.test/photo.png');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(line('Second')), before);
      expect(
          tester
              .getSize(find.descendant(
                  of: find.byType(PhotoFrame), matching: find.byType(Image)))
              .height,
          PhotoFrame.maxHeight);
      await leave(tester);
    });

    testWidgets('holding a photo drags it to where the line shows',
        (tester) async {
      phone(tester);
      final note = noteWith([
        {'insert': 'First\n'},
        sized,
        {'insert': '\nSecond\nThird\n'},
      ]);
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final controller = _controller(tester);
      final dropLine = find.byKey(const ValueKey('photo-drop-line'));
      int at() => NoteImageDocument.images(controller.document).single.index;

      final drag = await tester
          .startGesture(tester.getCenter(find.byType(NoteImageEmbed)));
      await tester.pump(const Duration(milliseconds: 400));
      // Over itself nothing would change, so no line shows.
      await drag.moveBy(const Offset(0, 5));
      await tester.pump();
      expect(dropLine, findsNothing);

      final first = tester.getRect(line('First'));
      await drag.moveTo(first.topLeft + const Offset(30, 2));
      await tester.pump();
      expect(dropLine, findsOneWidget);
      expect(tester.getCenter(dropLine).dy, lessThan(first.center.dy));

      // Someone else adds a line above during the drag.
      harness.repo.updates.add(note.copyWith(
          revision: 2,
          content: _richContent([
            {'insert': 'Theirs\nFirst\n'},
            sized,
            {'insert': '\nSecond\nThird\n'},
          ])));
      await tester.pump();
      await tester.pump();
      final third = tester.getRect(line('Third'));
      await drag.moveTo(third.bottomLeft + const Offset(30, -2));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(at(), 'Theirs\nFirst\nSecond\nThird\n'.length);
      expect(dropLine, findsNothing);
      expect(NoteImageDocument.images(controller.document).single.size,
          const Size(1200, 900));
      expect(tester.takeException(), isNull);
      await leave(tester);
    });

    testWidgets('dropping outside the note leaves the photo alone',
        (tester) async {
      phone(tester);
      final note = noteWith([
        {'insert': 'First\n'},
        sized,
        {'insert': '\nSecond\n'},
      ]);
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final drag = await tester
          .startGesture(tester.getCenter(find.byType(NoteImageEmbed)));
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(const Offset(40, 4));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(
          NoteImageDocument.images(_controller(tester).document).single.index,
          'First\n'.length);
      expect(find.text('Image moved'), findsNothing);
      await leave(tester);
    });

    testWidgets('a photo can be dropped between list items', (tester) async {
      phone(tester);
      final note = noteWith([
        sized,
        {'insert': '\nOne'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'}
        },
        {'insert': 'Two'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'}
        },
      ]);
      final harness = _harness(note);
      addTearDown(harness.dispose);
      await _pumpEditor(tester, harness, note);
      final drag = await tester
          .startGesture(tester.getCenter(find.byType(NoteImageEmbed)));
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(
          tester.getRect(line('Two')).topLeft + const Offset(10, 2));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(_controller(tester).document.toPlainText(), 'One\n\uFFFC\nTwo\n');
      await leave(tester);
    });
  });
}
