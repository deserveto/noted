import '../models/note_model.dart';

abstract interface class NoteEditorStore {
  Future<String> createNote(NoteModel note);
  Future<NoteModel> saveCollaborative(NoteModel local, NoteModel base);
  Stream<NoteModel?> watchNote(String noteId);
  Future<void> deleteNote(String noteId);
  Future<void> restoreNote(String noteId);
}
