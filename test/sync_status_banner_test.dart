import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/widgets/sync_status_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OfflineNoteStore.pendingWrites.value = const {};
    OfflineNoteStore.pendingNotes.value = const {};
    OfflineNoteStore.rejectedWrites.value = const {};
  });

  testWidgets('shows queued writes for the signed-in account only',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: SyncStatusBanner(uid: 'alice'))));
    expect(find.textContaining('waiting to sync'), findsNothing);

    const store = OfflineNoteStore();
    final op = PendingNoteOperation(
        opId: 'op-1',
        kind: PendingNoteOpKind.create,
        noteId: 'n1',
        queuedAt: DateTime(2026, 12, 13),
        local: NoteModel.empty('alice').copyWith(noteId: 'n1'));
    await tester.runAsync(() async {
      await store.enqueue('alice', op);
      await store.enqueue('bob', op);
    });
    await tester.pump();
    expect(find.textContaining('1 change saved on this device'), findsOneWidget);

    await tester.runAsync(() => store.removeOp('alice', 'op-1'));
    await tester.pump();
    expect(find.textContaining('waiting to sync'), findsNothing);
    expect(OfflineNoteStore.pendingWrites.value['bob'], 1);
  });

  testWidgets('a rejected write says it needs attention', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: SyncStatusBanner(uid: 'alice'))));
    const store = OfflineNoteStore();
    await tester.runAsync(() async {
      await store.enqueue(
          'alice',
          PendingNoteOperation(
              opId: 'op-1',
              kind: PendingNoteOpKind.saveCollaborative,
              noteId: 'n1',
              queuedAt: DateTime(2026, 12, 13),
              local: NoteModel.empty('alice').copyWith(noteId: 'n1')));
      await store.markRejected('alice', 'op-1', 'Server rejected this change.');
    });
    await tester.pump();

    expect(find.textContaining('1 change needs attention'), findsOneWidget);
    expect(find.textContaining('waiting to sync'), findsNothing);
  });
}
