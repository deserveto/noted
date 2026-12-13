import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Widget tests that mount the editor touch the per-account offline cache.
/// Give every test an in-memory preference store instead of a platform channel.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  SharedPreferences.setMockInitialValues({});
  await testMain();
}
