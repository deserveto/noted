import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the last theme Noted showed on this device.
///
/// Account settings load asynchronously after sign-in, so the first frame
/// reads this value instead of a hard-coded default. On Android 12+ the
/// choice is also handed to the platform, which then draws the system splash
/// in the same mode on the next cold start.
class ThemePreferenceStore {
  const ThemePreferenceStore();

  static const _key = 'noted.theme.lastApplied';
  static const _channel = MethodChannel('com.noted.app/device');
  static const values = {'light', 'dark', 'system'};

  Future<String> load() async {
    try {
      final value = (await SharedPreferences.getInstance()).getString(_key);
      return values.contains(value) ? value! : 'system';
    } catch (_) {
      return 'system';
    }
  }

  Future<void> save(String theme) async {
    if (!values.contains(theme)) return;
    try {
      await (await SharedPreferences.getInstance()).setString(_key, theme);
    } catch (_) {}
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('setNightMode', theme);
    } on MissingPluginException {
      // Widget tests and older embeddings have no native handler.
    } on PlatformException {
      // The in-app theme still applies; only the system splash keeps its mode.
    }
  }
}
