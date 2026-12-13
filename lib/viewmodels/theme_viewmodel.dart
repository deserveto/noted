import 'package:flutter/material.dart';

import '../services/theme_preference_store.dart';
import 'settings_viewmodel.dart';

/// Resolves the app's [ThemeMode].
///
/// Starts from the last theme applied on this device so a cold start paints
/// the right mode immediately. Account settings replace it only once they are
/// actually loaded; the transient defaults used while signing in or loading
/// never flash the other theme.
class ThemeViewModel extends ChangeNotifier {
  ThemeViewModel({
    String initialTheme = 'system',
    ThemePreferenceStore store = const ThemePreferenceStore(),
  })  : _store = store,
        _theme = _normalize(initialTheme);

  final ThemePreferenceStore _store;
  SettingsViewModel? _settings;
  String _theme;

  ThemeMode get themeMode => _modeFor(_theme);
  bool get isDarkMode => themeMode == ThemeMode.dark;
  String get theme => _theme;

  void bindSettings(SettingsViewModel settings) {
    if (identical(settings, _settings)) return;
    _settings?.removeListener(_sync);
    _settings = settings;
    settings.addListener(_sync);
    _sync();
  }

  void _sync() {
    final settings = _settings;
    if (settings == null || !settings.hasResolvedSettings) return;
    _apply(settings.settings.theme);
  }

  void setTheme(String value) {
    final settings = _settings;
    if (settings != null && settings.hasResolvedSettings) {
      settings.update({'theme': value});
    } else {
      _apply(value);
    }
  }

  void _apply(String value) {
    final next = _normalize(value);
    if (next == _theme) return;
    _theme = next;
    notifyListeners();
    _store.save(next);
  }

  static String _normalize(String? value) =>
      ThemePreferenceStore.values.contains(value) ? value! : 'system';

  static ThemeMode _modeFor(String theme) => switch (theme) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      };

  @override
  void dispose() {
    _settings?.removeListener(_sync);
    super.dispose();
  }
}
