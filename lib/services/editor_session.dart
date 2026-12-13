/// Counts open note editors so sign-out can avoid discarding unsaved work.
class EditorSession {
  EditorSession._();
  static int active = 0;

  /// Called once when the last editor closes, so a sign-out can finish its
  /// navigation after an open draft has been saved or deliberately discarded.
  static void Function()? onIdle;

  static void leave() {
    if (active > 0) active--;
    if (active == 0) {
      final callback = onIdle;
      onIdle = null;
      callback?.call();
    }
  }
}
