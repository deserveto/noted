class AppRoutes {
  static const welcome = '/';
  static const signIn = '/sign-in';
  static const signUp = '/sign-up';
  static const main = '/main';
  static const authCallback = '/auth-callback';

  /// Sign-in and reset links carry a one-time code that supabase_flutter
  /// exchanges itself, so they must never become a route or an error message.
  static bool isAuthCallback(String route) =>
      Uri.tryParse(route)?.path == authCallback;
}
