import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/media_url_resolver.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:noted/services/room_draft_store.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthRepo extends Fake implements AuthRepository {}

class _TestAuth extends AuthViewModel {
  _TestAuth(this._uid) : super(_FakeAuthRepo());
  final String _uid;
  @override
  UserModel get user => UserModel(
        uid: _uid,
        name: 'Maya Chen',
        email: 'maya@example.com',
        createdAt: DateTime(2026),
      );
}

class _TestSettings extends SettingsViewModel {
  _TestSettings() : super(SettingsRepository());
  @override
  SettingsModel get settings => const SettingsModel(reduceMotion: true);
}

class _FakeRoomRepo extends Fake implements RoomNoteRepository {
  _FakeRoomRepo(this.roomId, {this.canEdit = true});

  @override
  final String roomId;

  @override
  bool sameAccount = true;
  @override
  RoomNoteSave? unansweredSave(String noteId,
          {required NoteModel? editorBase}) =>
      null;
  @override
  void resume(RoomNoteSave save, {required NoteModel? editorBase}) {}

  @override
  bool canEdit;

  @override
  bool canArchive(NoteModel note) => false;

  final events = StreamController<NoteModel?>.broadcast();
  final saved = <NoteModel>[];

  @override
  Stream<NoteModel?> watchNote(String noteId) => events.stream;

  @override
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base) async {
    saved.add(local);
    return local.copyWith(revision: base.revision + 1);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RoomDraftStore.setClockForTesting(null);
    MediaUrlResolver.setSignerForTesting(null);
    MediaUrlResolver.clearCache();
  });

  tearDown(() {
    RoomDraftStore.setClockForTesting(null);
    MediaUrlResolver.setSignerForTesting(null);
    MediaUrlResolver.clearCache();
  });

  test(
      'room drafts are strictly scoped by user/room/note, expire after 24h, and never touch personal OfflineNoteStore',
      () async {
    const store = RoomDraftStore();
    final baseTime = DateTime.utc(2026, 12, 12, 10, 0);
    RoomDraftStore.setClockForTesting(() => baseTime);

    await store.saveDraft(RoomNoteDraft(
      userId: 'user-a',
      roomId: 'room-1',
      noteId: 'note-1',
      title: 'Private Room Draft',
      content: 'Body',
      category: 'General',
      color: 'blue',
      baseRevision: 2,
      savedAt: baseTime,
    ));

    // Isolated from other users, other rooms, and personal OfflineNoteStore.
    expect(
      await store.loadDraft(uid: 'user-b', roomId: 'room-1', noteId: 'note-1'),
      isNull,
    );
    expect(
      await store.loadDraft(uid: 'user-a', roomId: 'room-2', noteId: 'note-1'),
      isNull,
    );
    expect(await const OfflineNoteStore().loadOutbox('user-a'), isEmpty);
    expect(await const OfflineNoteStore().loadCachedNotes('user-a'), isEmpty);

    final loaded = await store.loadDraft(
      uid: 'user-a',
      roomId: 'room-1',
      noteId: 'note-1',
    );
    expect(loaded?.title, 'Private Room Draft');

    // TTL expiry drops stale drafts automatically.
    RoomDraftStore.setClockForTesting(
      () => baseTime.add(const Duration(hours: 25)),
    );
    expect(
      await store.loadDraft(uid: 'user-a', roomId: 'room-1', noteId: 'note-1'),
      isNull,
    );
  });

  test('clearRoomMedia evicts only the revoked room signed URLs', () async {
    var calls = 0;
    MediaUrlResolver.setSignerForTesting((bucket, path) async {
      calls++;
      return 'https://signed.example/$bucket/$path?v=$calls';
    });

    final u1 = await MediaUrlResolver.resolve(
        'noted-media://room-media/room-1/note-1/a.png');
    final u2 = await MediaUrlResolver.resolve(
        'noted-media://room-media/room-2/note-2/b.png');
    final u3 = await MediaUrlResolver.resolve(
        'noted-media://note-media/users/u/notes/n/c.png');
    expect(u1, contains('v=1'));
    expect(u2, contains('v=2'));
    expect(u3, contains('v=3'));

    MediaUrlResolver.clearRoomMedia('room-1');
    expect(
      MediaUrlResolver.peekResolved(
          'noted-media://room-media/room-1/note-1/a.png'),
      isNull,
    );
    expect(
      MediaUrlResolver.peekResolved(
          'noted-media://room-media/room-2/note-2/b.png'),
      u2,
    );
    expect(
      MediaUrlResolver.peekResolved(
          'noted-media://note-media/users/u/notes/n/c.png'),
      u3,
    );
  });

  testWidgets(
      'editor stays visible on transient poll failure, persists draft locally, and recovers after reopen',
      (tester) async {
    final note = NoteModel.empty('user-a')
        .copyWith(noteId: 'note-1', title: 'Server Title', revision: 1);
    final room = _FakeRoomRepo('room-1');
    addTearDown(room.events.close);

    final auth = _TestAuth('user-a');
    final settings = _TestSettings();
    addTearDown(auth.dispose);
    addTearDown(settings.dispose);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<SettingsViewModel>.value(value: settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: AddEditNotePage(
          note: note,
          roomNotes: room,
          roomLabel: 'North Studio / Design',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Room · North Studio / Design'), findsOneWidget);

    // Transient poll failure keeps the editor open and shows Retry banner.
    room.events.addError(StateError('network error'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Offline Draft');
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Offline Draft'), findsOneWidget);
    expect(find.textContaining('Connection interrupted'), findsOneWidget);
    expect(find.text('Offline draft'), findsOneWidget);

    final persisted = await const RoomDraftStore().loadDraft(
      uid: 'user-a',
      roomId: 'room-1',
      noteId: 'note-1',
    );
    expect(persisted?.title, 'Offline Draft');

    // Simulate reopening after force-close once server access is verified.
    final room2 = _FakeRoomRepo('room-1');
    addTearDown(room2.events.close);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<SettingsViewModel>.value(value: settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: AddEditNotePage(
          key: const ValueKey('reopened'),
          note: note,
          roomNotes: room2,
          roomLabel: 'North Studio / Design',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Recovered an unsaved draft'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(room2.saved.single.title, 'Offline Draft');
    expect(
      await const RoomDraftStore().loadDraft(
        uid: 'user-a',
        roomId: 'room-1',
        noteId: 'note-1',
      ),
      isNull,
    );
  });

  testWidgets(
      'revocation drops local persisted room draft and hides content immediately',
      (tester) async {
    final note = NoteModel.empty('user-a')
        .copyWith(noteId: 'note-1', title: 'Server Title', revision: 1);
    final room = _FakeRoomRepo('room-1');
    addTearDown(room.events.close);

    final auth = _TestAuth('user-a');
    final settings = _TestSettings();
    addTearDown(auth.dispose);
    addTearDown(settings.dispose);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<SettingsViewModel>.value(value: settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: AddEditNotePage(note: note, roomNotes: room),
      ),
    ));
    await tester.pumpAndSettle();

    room.events.addError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Secret Draft');
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      await const RoomDraftStore().loadDraft(
        uid: 'user-a',
        roomId: 'room-1',
        noteId: 'note-1',
      ),
      isNotNull,
    );

    // Confirmed revocation removes editor content and clears persisted draft.
    room.events.add(null);
    await tester.pumpAndSettle();

    expect(find.text('Secret Draft'), findsNothing);
    expect(find.text('This room note is unavailable.'), findsOneWidget);
    expect(
      await const RoomDraftStore().loadDraft(
        uid: 'user-a',
        roomId: 'room-1',
        noteId: 'note-1',
      ),
      isNull,
    );
  });

  testWidgets(
      'read-only room viewer displays Read-only badge and ignores stale local drafts',
      (tester) async {
    await const RoomDraftStore().saveDraft(RoomNoteDraft(
      userId: 'user-a',
      roomId: 'room-1',
      noteId: 'note-1',
      title: 'Stale Draft',
      content: 'Body',
      category: 'General',
      color: 'blue',
      baseRevision: 1,
      savedAt: DateTime.now(),
    ));

    final note = NoteModel.empty('user-a')
        .copyWith(noteId: 'note-1', title: 'Server Title', revision: 1);
    final room = _FakeRoomRepo('room-1', canEdit: false);
    addTearDown(room.events.close);

    final auth = _TestAuth('user-a');
    final settings = _TestSettings();
    addTearDown(auth.dispose);
    addTearDown(settings.dispose);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<SettingsViewModel>.value(value: settings),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: AddEditNotePage(
          note: note,
          roomNotes: room,
          roomLabel: 'North Studio / Design',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Read-only'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Recovered an unsaved draft'), findsNothing);
  });
}
