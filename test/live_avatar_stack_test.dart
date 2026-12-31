import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/profile_repository.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/widgets/note_card.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:provider/provider.dart';

class _Auth extends ChangeNotifier implements AuthViewModel {
  _Auth(this._user);
  final UserModel _user;
  @override
  UserModel? get user => _user;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Presence extends Fake implements NoteRepository {
  final watched = <String>[];
  @override
  Stream<List<Map<String, dynamic>>> watchPresence(String noteId) {
    watched.add(noteId);
    return Stream.value([
      {'userId': 'collaborator', 'expiresAt': null},
    ]);
  }
}

class _Profiles extends ProfileRepository {
  final loaded = <String>[];
  @override
  Future<UserModel?> load(String uid) async {
    loaded.add(uid);
    return UserModel(
        uid: uid, name: 'Rina Hart', email: '', createdAt: DateTime(2026));
  }
}

void main() {
  testWidgets('LiveAvatarStack reads presence and profiles it is given',
      (tester) async {
    final presence = _Presence();
    final profiles = _Profiles();
    final created = DateTime(2026, 12, 1);
    final note = NoteModel(
      noteId: 'note-1',
      userId: 'me',
      ownerName: 'Me',
      ownerEmail: '',
      title: 'Launch review',
      content: '',
      category: 'Work',
      isFavorite: false,
      sharedWithUserIds: const [],
      pendingSharedWithUserIds: const [],
      createdAt: created,
      updatedAt: created,
      liveMemberIds: const ['collaborator'],
    );
    await tester.pumpWidget(ChangeNotifierProvider<AuthViewModel>(
      create: (_) => _Auth(
          UserModel(uid: 'me', name: 'Me', email: '', createdAt: created)),
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: LiveAvatarStack(
              note: note,
              noteRepository: presence,
              profileRepository: profiles),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final stack = tester.getRect(find.byType(LiveAvatarStack));
    final avatar = tester.getRect(find.byType(NotedAvatar));
    expect(avatar.right, lessThanOrEqualTo(stack.right),
        reason: 'The last avatar must not be cut off');
    await tester.pump();

    expect(presence.watched, ['note-1']);
    expect(profiles.loaded, ['collaborator']);
    expect(find.byTooltip('Rina Hart · online'), findsOneWidget);
  });
}
