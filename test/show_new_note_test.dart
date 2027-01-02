import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/utils/note_navigation.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';

import 'support/fonts.dart';

class _Auth extends ChangeNotifier implements AuthViewModel {
  @override
  UserModel get user => UserModel(
      uid: 'fixture',
      name: 'Fixture',
      email: 'fixture@example.com',
      fieldOfStudy: '',
      createdAt: DateTime(2026));
  @override
  bool get isLoading => false;
  @override
  String? get errorMessage => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notes extends ChangeNotifier implements NoteViewModel {
  bool cleared = false;
  @override
  final List<NoteModel> notes = [
    NoteModel.empty('fixture')
        .copyWith(noteId: 'saved-id', title: 'New from filter'),
  ];
  @override
  List<NoteModel> get filteredNotes => notes;
  @override
  int get totalNotes => notes.length;
  @override
  bool get hasActiveFilters => true;
  @override
  void updateSearch(String query) {}

  @override
  void clearFilters() {
    cleared = true;
    notifyListeners();
  }

  @override
  bool matchesActiveFilters(NoteModel note) => false;
  @override
  String? workspaceNameFor(String noteId) => null;
  @override
  DateTime? get dateFilter => null;
  @override
  void updateDateFilter(DateTime? value, {bool edited = false}) {}
  @override
  int workspaceNoteCount(String workspaceId) => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Settings extends SettingsViewModel {
  _Settings() : super(SettingsRepository());
  @override
  SettingsModel get settings => const SettingsModel();
}

/// Stands in for the editor returning the id of the saved note.
class _ReturnSavedId extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name != '/notes/new') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = route.navigator;
      if (navigator != null && navigator.mounted) navigator.pop('saved-id');
    });
  }
}

void main() {
  setUpAll(loadNotedFonts);

  testWidgets('a new note hidden by filters offers Show new note', (tester) async {
    final notes = _Notes();
    final observer = _ReturnSavedId();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>(create: (_) => _Auth()),
        ChangeNotifierProvider<NoteViewModel>.value(value: notes),
        ChangeNotifierProvider<SettingsViewModel>(create: (_) => _Settings()),
      ],
      child: MaterialApp(
        navigatorObservers: [observer],
        home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                  onPressed: () => createNote(context),
                  child: const Text('Create'))),
        ),
      ),
    ));
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(
        find.text('The new note is hidden by your filters.'),
        findsOneWidget);
    expect(notes.cleared, isFalse);

    await tester.tap(find.text('Show note'));
    await tester.pumpAndSettle();
    expect(notes.cleared, isTrue);
  });
}
