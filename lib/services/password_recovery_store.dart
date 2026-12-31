import 'package:shared_preferences/shared_preferences.dart';

/// Remembers which account opened a reset link but has not finished with it.
/// Holds only the user ID, never the link, its code or a session token.
class PasswordRecoveryStore {
  static const _key = 'noted.password_recovery.v1';

  // Runs in call order, so a late save cannot undo a newer clear.
  Future<void> _queue = Future<void>.value();

  Future<T> _run<T>(
      T fallback, Future<T> Function(SharedPreferences prefs) action) {
    final result = _queue.then((_) async {
      try {
        return await action(await SharedPreferences.getInstance());
      } catch (_) {
        return fallback;
      }
    });
    _queue = result.then<void>((_) {});
    return result;
  }

  Future<void> save(String uid) =>
      _run<void>(null, (prefs) => prefs.setString(_key, uid));

  Future<void> clear() => _run<void>(null, (prefs) => prefs.remove(_key));

  /// Whether [uid] still has to choose a password. Another account's entry is
  /// dropped, because signing in to a different account ends that recovery.
  Future<bool> isPendingFor(String uid) => _run(false, (prefs) async {
        final saved = prefs.getString(_key);
        if (saved == null) return false;
        if (saved == uid) return true;
        await prefs.remove(_key);
        return false;
      });
}
