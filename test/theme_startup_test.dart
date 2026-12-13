import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/services/theme_preference_store.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/viewmodels/theme_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingStore extends ThemePreferenceStore {
  final saved = <String>[];
  @override
  Future<void> save(String theme) async => saved.add(theme);
}

class _SlowSettings extends SettingsRepository {
  _SlowSettings({this.cachedValue});
  final SettingsModel? cachedValue;
  final remote = StreamController<SettingsModel>();

  @override
  Future<SettingsModel?> cachedOrNull(String uid) async => cachedValue;

  @override
  Stream<SettingsModel> watch(String uid) => remote.stream;

  @override
  Future<void> cache(String uid, SettingsModel settings) async {}
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cold start keeps the device theme while account settings load',
      () async {
    final store = _RecordingStore();
    final repository = _SlowSettings();
    final settings = SettingsViewModel(repository);
    final theme = ThemeViewModel(initialTheme: 'dark', store: store)
      ..bindSettings(settings);

    expect(theme.themeMode, ThemeMode.dark);
    settings.bindUser('user-1');
    await _settle();
    // Placeholder defaults are visible on SettingsViewModel but never applied.
    expect(settings.hasResolvedSettings, isFalse);
    expect(theme.themeMode, ThemeMode.dark);
    expect(store.saved, isEmpty);

    repository.remote.add(const SettingsModel(theme: 'light'));
    await _settle();
    expect(theme.themeMode, ThemeMode.light);
    expect(store.saved, ['light']);
    await repository.remote.close();
  });

  test('a cached account theme applies without waiting for the network',
      () async {
    final store = _RecordingStore();
    final repository =
        _SlowSettings(cachedValue: const SettingsModel(theme: 'dark'));
    final settings = SettingsViewModel(repository);
    final theme = ThemeViewModel(initialTheme: 'dark', store: store)
      ..bindSettings(settings);

    settings.bindUser('user-1');
    await _settle();
    expect(settings.hasResolvedSettings, isTrue);
    expect(theme.themeMode, ThemeMode.dark);
    expect(store.saved, isEmpty, reason: 'unchanged theme is not rewritten');
    await repository.remote.close();
  });

  test('signing out keeps the last theme instead of resetting it', () async {
    final store = _RecordingStore();
    final repository = _SlowSettings();
    final settings = SettingsViewModel(repository);
    final theme = ThemeViewModel(initialTheme: 'light', store: store)
      ..bindSettings(settings);
    settings.bindUser('user-1');
    repository.remote.add(const SettingsModel(theme: 'dark'));
    await _settle();
    expect(theme.themeMode, ThemeMode.dark);

    settings.bindUser(null);
    await _settle();
    expect(theme.themeMode, ThemeMode.dark);
    await repository.remote.close();
  });

  test('the device store defaults to system and round-trips a choice',
      () async {
    const store = ThemePreferenceStore();
    expect(await store.load(), 'system');
    await store.save('dark');
    expect(await store.load(), 'dark');
    await store.save('not-a-theme');
    expect(await store.load(), 'dark');
  });

  test('new accounts follow the system theme by default', () {
    expect(const SettingsModel().theme, 'system');
    expect(SettingsModel.fromMap(const {}).theme, 'system');
  });
}
