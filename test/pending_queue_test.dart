import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

NoteModel _note(String id, {String title = 'Weekly plan'}) =>
    NoteModel.empty('user-a').copyWith(noteId: id, title: title);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OfflineNoteStore.pendingNotes.value = const {};
    OfflineNoteStore.pendingWrites.value = const {};
    OfflineNoteStore.rejectedWrites.value = const {};
  });

  test('queued operation keeps its rejected state through JSON', () {
    final op = PendingNoteOperation(
      opId: 'op-1',
      kind: PendingNoteOpKind.saveCollaborative,
      noteId: 'note-1',
      queuedAt: DateTime.utc(2026, 12, 13, 10),
      local: _note('note-1'),
      state: PendingNoteOpState.rejected,
      lastError: 'This note changed elsewhere.',
    );

    final restored = PendingNoteOperation.fromJson(op.toJson());

    expect(restored.rejected, isTrue);
    expect(restored.lastError, 'This note changed elsewhere.');
    expect(restored.local?.title, 'Weekly plan');
  });

  test('a rejected write is parked until retry is asked for', () async {
    const store = OfflineNoteStore();
    await store.enqueue(
      'user-a',
      PendingNoteOperation(
        opId: 'op-1',
        kind: PendingNoteOpKind.saveCollaborative,
        noteId: 'note-1',
        queuedAt: DateTime.now(),
        local: _note('note-1'),
      ),
    );

    await store.markRejected('user-a', 'op-1', 'Server rejected this change.');
    expect(OfflineNoteStore.statusFor('user-a', 'note-1'),
        PendingNoteOpState.rejected);
    expect((await store.loadOutbox('user-a')).single.lastError,
        'Server rejected this change.');

    // Reading the queue again must not silently reset the parked state.
    await store.loadOutbox('user-a');
    expect((await store.opsForNote('user-a', 'note-1')).single.rejected, isTrue);

    await store.retryRejected('user-a');
    expect(OfflineNoteStore.statusFor('user-a', 'note-1'),
        PendingNoteOpState.queued);
    expect((await store.loadOutbox('user-a')).single.lastError, isNull);
  });

  test('removing the queued writes clears the note status', () async {
    const store = OfflineNoteStore();
    await store.enqueue(
      'user-a',
      PendingNoteOperation(
        opId: 'op-1',
        kind: PendingNoteOpKind.create,
        noteId: 'note-1',
        queuedAt: DateTime.now(),
        local: _note('note-1'),
      ),
    );

    await store.removeOpsForNote('user-a', 'note-1');

    expect(await store.loadOutbox('user-a'), isEmpty);
    expect(OfflineNoteStore.statusFor('user-a', 'note-1'), isNull);
    expect(OfflineNoteStore.pendingWrites.value['user-a'] ?? 0, 0);
  });

  test('rejected state wins when a note has several queued writes', () async {
    const store = OfflineNoteStore();
    final now = DateTime.now();
    await store.enqueue(
      'user-a',
      PendingNoteOperation(
        opId: 'op-1',
        kind: PendingNoteOpKind.softDelete,
        noteId: 'note-1',
        queuedAt: now,
        local: _note('note-1'),
      ),
    );
    await store.enqueue(
      'user-a',
      PendingNoteOperation(
        opId: 'op-2',
        kind: PendingNoteOpKind.saveCollaborative,
        noteId: 'note-1',
        queuedAt: now,
        local: _note('note-1'),
      ),
    );

    await store.markRejected('user-a', 'op-1', 'Note no longer exists.');
    expect(OfflineNoteStore.statusFor('user-a', 'note-1'),
        PendingNoteOpState.rejected);
  });
}
