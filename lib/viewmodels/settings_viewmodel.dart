import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/settings_model.dart';
import '../repositories/settings_repository.dart';
import '../utils/error_messages.dart';

class SettingsViewModel extends ChangeNotifier {
  SettingsViewModel(this._repository);
  final SettingsRepository _repository;
  StreamSubscription<SettingsModel>? _subscription;
  SettingsModel _settings = const SettingsModel();
  String? _uid;
  String? _errorMessage;
  int _generation = 0, _revision = 0;
  int _aiHistoryEpoch = 0;
  int get aiHistoryEpoch => _aiHistoryEpoch;
  void invalidateAiHistory() {
    _aiHistoryEpoch++;
    notifyListeners();
  }

  bool _isLoading = false;
  bool _resolved = false;
  bool _synced = false;
  bool get isLoading => _isLoading;

  /// True once a signed-in account's settings came from the device cache or
  /// the server. Before that, [settings] holds placeholder defaults.
  bool get hasResolvedSettings => _uid != null && _resolved;
  SettingsModel get settings => _settings;
  String? get errorMessage => _errorMessage;
  void bindUser(String? uid) {
    if (uid == _uid) return;
    _uid = uid;
    _generation++;
    _isLoading = uid != null;
    _subscription?.cancel();
    _settings = const SettingsModel();
    _resolved = false;
    _synced = false;
    _errorMessage = null;
    notifyListeners();
    if (uid == null) return;
    final generation = _generation;
    var received = false;
    final initialRevision = _revision;
    _repository.cachedOrNull(uid).then((value) {
      if (generation != _generation || received) return;
      if (value == null) return;
      if (initialRevision == _revision) _settings = value;
      _resolved = true;
      _isLoading = false;
      notifyListeners();
    });
    _subscription = _repository.watch(uid).listen((value) {
      if (generation != _generation) return;
      received = true;
      _synced = true;
      _resolved = true;
      _isLoading = false;
      _settings = value;
      _errorMessage = null;
      unawaited(_repository.cache(uid, value));
      notifyListeners();
    }, onError: (Object error) {
      if (generation != _generation) return;
      _isLoading = false;
      _errorMessage =
          friendlyError(error, fallback: 'Couldn’t load your settings.');
      notifyListeners();
    });
  }

  Future<bool> update(Map<String, dynamic> changes) async {
    final uid = _uid;
    if (uid == null) return false;
    final generation = _generation;
    // Changing live-note emails must not also change organization emails. An
    // opt-in is recorded only from server values, never from local defaults.
    if (changes.containsKey('nLive') &&
        !changes.containsKey('nOrganizations') &&
        _settings.nOrganizations == null &&
        (_synced || !_settings.nLive)) {
      changes = {...changes, 'nOrganizations': _settings.nLive};
    }
    _revision++;
    _settings = _settings.merge(changes);
    _resolved = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _repository.save(uid, _settings, changes: changes);
      return true;
    } catch (error) {
      if (generation != _generation) return false;
      _errorMessage =
          'Couldn’t save settings. Your preferences are kept on this device.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> reset() => update({
        ...const SettingsModel().toMap(),
        if (_settings.nOrganizations != null) 'nOrganizations': true,
      });
  @override
  void dispose() {
    _generation++;
    _subscription?.cancel();
    super.dispose();
  }
}
