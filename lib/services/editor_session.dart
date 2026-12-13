/// Counts open note editors so sign-out can avoid discarding unsaved work.
class EditorSession {
  EditorSession._();
  static int active = 0;
}
