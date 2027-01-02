import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/views/workspaces_page.dart';
import 'package:noted/widgets/rich_formatting_toolbar.dart';
import 'package:provider/provider.dart';

import 'support/close_frames.dart';

class _Notes extends Fake implements NoteRepository {
  _Notes(this.note);
  final NoteModel note;
  @override
  Stream<NoteModel?> watchNote(String id) => Stream.value(note);
  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async =>
      local.copyWith(revision: base.revision + 1);
}

class _AuthRepository extends Fake implements AuthRepository {}

class _Auth extends AuthViewModel {
  _Auth() : super(_AuthRepository());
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
  SettingsModel get settings => const SettingsModel();
}

class _Categories extends NoteViewModel {
  _Categories(super.repository);
  final renamed = <(String, String)>[];
  @override
  List<String> get categories => const ['Work'];
  @override
  Future<void> renameCategory(String from, String to) async =>
      renamed.add((from, to));
}

Future<_Categories> _pump(WidgetTester tester, Widget home) async {
  final notes = _Categories(_Notes(_note));
  await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>(create: (_) => _Auth()),
        ChangeNotifierProvider<NoteViewModel>.value(value: notes),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => _Settings()),
      ],
      child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: const [q.FlutterQuillLocalizations.delegate],
          home: home)));
  await tester.pumpAndSettle();
  return notes;
}

final _note = NoteModel.empty('owner')
    .copyWith(noteId: 'note', title: 'Plan', category: 'Work');

void main() {
  testWidgets('a link is applied and its dialog closes cleanly',
      (tester) async {
    final controller = q.QuillController(
        document: q.Document()..insert(0, 'Read the guide'),
        selection: const TextSelection(baseOffset: 9, extentOffset: 14));
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await _pump(
        tester,
        Scaffold(
            body: RichFormattingToolbar(
                controller: controller, focusNode: focus, onClose: () {})));
    await tester.ensureVisible(find.byTooltip('Text style'));
    await tester.tap(find.byTooltip('Text style'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'example.com');
    await tester.tap(find.text('Apply'));
    await pumpWhileClosing(tester);
    expect(find.text('Add link'), findsNothing);
    expect(controller.getSelectionStyle().attributes['link']?.value,
        'https://example.com');
  });

  testWidgets('the workspace name dialog closes cleanly', (tester) async {
    await _pump(tester, const WorkspacesPage());
    await tester.tap(find.byTooltip('New workspace'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Default');
    await tester.pump();
    expect(find.text('Default is reserved.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Research');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpWhileClosing(tester);
    expect(find.text('Workspace name'), findsNothing);
  });

  testWidgets('renaming a category and closing its sheet both close cleanly',
      (tester) async {
    final notes = await _pump(tester, AddEditNotePage(note: _note, repository: _Notes(_note)));
    await tester.tap(find.widgetWithText(NotedChip, 'Work'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Edit categories'));
    await tester.tap(find.text('Edit categories'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Manage Work'));
    await tester.tap(find.byTooltip('Manage Work'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Work'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Work'), 'Projects');
    await tester.tap(find.text('Save'));
    await pumpWhileClosing(tester);
    expect(notes.renamed, [('Work', 'Projects')]);

    await tester.tap(find.byTooltip('Close'));
    await pumpWhileClosing(tester);
    expect(find.text('Done editing'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });
}
