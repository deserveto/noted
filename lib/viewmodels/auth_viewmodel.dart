import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/user_model.dart';
import '../repositories/auth_repository.dart';
import '../repositories/profile_repository.dart';
import '../services/media_url_resolver.dart';
import '../services/password_recovery_store.dart';
import '../utils/error_messages.dart';

enum SignUpStatus { signedIn, verificationRequired, failed }

class AuthViewModel extends ChangeNotifier {
  AuthViewModel(this._repository);

  final AuthRepository _repository;
  final _recoveryStore = PasswordRecoveryStore();
  StreamSubscription<String?>? _authSubscription;
  StreamSubscription<bool>? _recoverySubscription;
  StreamSubscription<AuthLinkFailure>? _linkFailureSubscription;

  UserModel? _user;
  bool _isInitializing = true;
  bool _isLoading = false;
  bool _isPasswordRecovery = false;
  String? _recoveryUid;
  int _recoveryRevision = 0;
  AuthLinkFailure? _linkFailure;
  bool _isLoadingProfile = false;
  bool _needsEmailVerification = false;
  String? _pendingVerificationEmail;
  String? _errorMessage;
  int _syncGeneration = 0;
  int _sessionEpoch = 0;
  String? _sessionUid;
  bool _disposed = false;

  bool _canApplyUser(int epoch, UserModel user) =>
      !_disposed &&
      epoch == _sessionEpoch &&
      (_sessionUid == null || _sessionUid == user.uid);

  void _clearVerificationState() {
    _needsEmailVerification = false;
    _pendingVerificationEmail = null;
  }

  UserModel? get user => _user;
  bool get isInitializing => _isInitializing;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _user != null;
  bool get isPasswordRecovery => _isPasswordRecovery;

  /// False while the profile loads, because the sign-in that follows clears
  /// every open route. A failed load still allows the password to be changed.
  bool get canPromptPasswordRecovery =>
      _isPasswordRecovery &&
      _sessionUid != null &&
      (_user != null || !_isLoadingProfile);
  AuthLinkFailure? get linkFailure => _linkFailure;
  bool get needsEmailVerification => _needsEmailVerification;
  String? get pendingVerificationEmail => _pendingVerificationEmail;
  String? get errorMessage => _errorMessage;

  Future<void> initialize() async {
    _authSubscription = _repository.authUidChanges().listen(_syncUser);
    _recoverySubscription =
        _repository.passwordRecoveryChanges().listen((recovering) {
      if (!recovering) return;
      final uid = _repository.currentUserId ?? _sessionUid;
      _beginRecovery(uid);
      if (uid != null) unawaited(_recoveryStore.save(uid));
    });
    _linkFailureSubscription =
        _repository.authLinkFailures().listen((failure) {
      if (_isPasswordRecovery) return;
      _linkFailure = failure;
      notifyListeners();
    });
  }

  void _beginRecovery(String? uid) {
    _recoveryRevision++;
    _recoveryUid = uid;
    _isPasswordRecovery = true;
    _linkFailure = null;
    notifyListeners();
  }

  void _endRecovery() {
    _recoveryRevision++;
    _recoveryUid = null;
    _isPasswordRecovery = false;
    unawaited(_recoveryStore.clear());
  }

  /// Brings the prompt back if the app closed before a password was chosen.
  Future<void> _restoreRecovery(String uid) async {
    final revision = _recoveryRevision;
    final pending = await _recoveryStore.isPendingFor(uid);
    if (!pending ||
        _disposed ||
        revision != _recoveryRevision ||
        _sessionUid != uid) {
      return;
    }
    _beginRecovery(uid);
  }

  Future<SignUpStatus> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    final epoch = _sessionEpoch;
    var status = SignUpStatus.failed;
    final ok = await _runAuthAction(() async {
      final result = await _repository.signUp(
        name: name,
        email: email,
        password: password,
      );
      if (result.requiresEmailVerification) {
        _pendingVerificationEmail = result.email;
        _needsEmailVerification = false;
        status = SignUpStatus.verificationRequired;
        return;
      }
      _clearVerificationState();
      final user = result.user;
      if (user != null && _canApplyUser(epoch, user)) {
        _user = user;
      }
      status = SignUpStatus.signedIn;
    });
    return ok ? status : SignUpStatus.failed;
  }

  Future<bool> verifySignUpOtp({
    required String email,
    required String token,
    String? name,
  }) {
    final epoch = _sessionEpoch;
    return _runAuthAction(() async {
      final user = await _repository.verifySignUpOtp(
        email: email,
        token: token,
        name: name,
      );
      _clearVerificationState();
      if (_canApplyUser(epoch, user)) _user = user;
    });
  }

  Future<bool> resendSignUpOtp(String email) => _runAuthAction(
        () => _repository.resendSignUpOtp(email),
        showLoading: false,
      );

  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    final epoch = _sessionEpoch;
    return _runAuthAction(() async {
      try {
        final user = await _repository.signIn(email: email, password: password);
        _clearVerificationState();
        if (_canApplyUser(epoch, user)) _user = user;
      } on EmailNotConfirmedException {
        if (!_disposed && epoch == _sessionEpoch) {
          _pendingVerificationEmail = email.trim().toLowerCase();
        }
        rethrow;
      }
    });
  }

  Future<void> signOut({bool removeDownloadedNotes = false}) async {
    final uid = _user?.uid ?? _sessionUid;
    final epoch = ++_sessionEpoch;
    _syncGeneration++;
    _isLoading = true;
    notifyListeners();
    try {
      await _repository.signOut(removeDownloadedNotes: removeDownloadedNotes);
    } catch (_) {
      if (!_disposed && epoch == _sessionEpoch) {
        _isLoading = false;
        notifyListeners();
      }
      rethrow;
    }
    if (_disposed ||
        (_sessionUid != null &&
            (_sessionUid != uid || epoch != _sessionEpoch))) {
      return;
    }
    ProfileRepository.clearCache();
    MediaUrlResolver.clearCache();
    _user = null;
    _endRecovery();
    _clearVerificationState();
    _isLoading = false;
    notifyListeners();
  }

  Future<bool> resetPassword(String email) =>
      _runAuthAction(() => _repository.resetPassword(email));

  Future<String> uploadAvatar(Uint8List bytes) async {
    final current = _user;
    if (current == null) {
      throw const AuthException('Sign in to update your profile photo.');
    }
    return _repository.uploadAvatar(uid: current.uid, bytes: bytes);
  }

  Future<bool> updateProfile({
    required String name,
    required String fieldOfStudy,
    String? avatarUrl,
  }) {
    final epoch = _sessionEpoch;
    return _runAuthAction(() async {
      final user = await _repository.updateProfile(
        name: name,
        fieldOfStudy: fieldOfStudy,
        avatarUrl: avatarUrl,
      );
      if (_canApplyUser(epoch, user)) {
        _user = user;
        ProfileRepository.clearCache();
      }
    });
  }

  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) =>
      _runAuthAction(() => _repository.changePassword(
            currentPassword: currentPassword,
            newPassword: newPassword,
          ));

  Future<bool> completePasswordRecovery(String newPassword) =>
      _runAuthAction(() async {
        final uid = _sessionUid;
        await _repository.completePasswordRecovery(newPassword);
        if (_sessionUid == uid) _endRecovery();
      });

  void dismissPasswordRecovery() {
    if (!_isPasswordRecovery) return;
    _endRecovery();
    notifyListeners();
  }

  void clearLinkFailure() {
    if (_linkFailure == null) return;
    _linkFailure = null;
    notifyListeners();
  }

  Future<bool> deleteAccount(String password) {
    final uid = _user?.uid ?? _sessionUid;
    final epoch = ++_sessionEpoch;
    _syncGeneration++;
    return _runAuthAction(() async {
      await _repository.deleteAccount(password);
      if (_disposed ||
          (_sessionUid != null &&
              (_sessionUid != uid || epoch != _sessionEpoch))) {
        return;
      }
      ProfileRepository.clearCache();
      MediaUrlResolver.clearCache();
      _user = null;
      _endRecovery();
      _clearVerificationState();
    });
  }

  void clearError() {
    _errorMessage = null;
    _needsEmailVerification = false;
    notifyListeners();
  }

  Future<bool> _runAuthAction(
    Future<void> Function() action, {
    bool showLoading = true,
  }) async {
    final epoch = _sessionEpoch;
    if (showLoading) _isLoading = true;
    _errorMessage = null;
    _needsEmailVerification = false;
    notifyListeners();

    try {
      await action();
      if (_disposed || epoch != _sessionEpoch) return false;
      if (showLoading) _isLoading = false;
      notifyListeners();
      return true;
    } on EmailNotConfirmedException catch (error) {
      if (_disposed || epoch != _sessionEpoch) return false;
      _needsEmailVerification = true;
      _errorMessage = error.message;
    } on AuthException catch (error) {
      if (_disposed || epoch != _sessionEpoch) return false;
      _errorMessage = error.message;
    } catch (error) {
      if (_disposed || epoch != _sessionEpoch) return false;
      _errorMessage = friendlyError(error, fallback: "Couldn't sign you in.");
    }

    if (showLoading) _isLoading = false;
    notifyListeners();
    return false;
  }

  Future<void> _syncUser(String? uid) async {
    final generation = ++_syncGeneration;
    final sessionChanged = _sessionUid != null && _sessionUid != uid;
    if (sessionChanged) {
      _sessionEpoch++;
      if (_recoveryUid != uid) _isPasswordRecovery = false;
      _clearVerificationState();
      _isLoading = false;
    }
    final newSession = _sessionUid != uid;
    _sessionUid = uid;
    _isLoadingProfile = uid != null;
    if (uid == null) {
      _endRecovery();
      if (_user != null || sessionChanged) {
        ProfileRepository.clearCache();
        MediaUrlResolver.clearCache();
      }
      _user = null;
      _isInitializing = false;
      notifyListeners();
      return;
    }

    if (newSession) unawaited(_restoreRecovery(uid));

    if (sessionChanged || (_user != null && _user!.uid != uid)) {
      ProfileRepository.clearCache();
      MediaUrlResolver.clearCache();
      _user = null;
      _isInitializing = true;
      notifyListeners();
    }

    try {
      final user = await _repository.loadCurrentUser();
      if (_disposed || generation != _syncGeneration || _sessionUid != uid) {
        return;
      }
      if (user != null && user.uid != uid) return;
      _user = user;
    } catch (error) {
      if (_disposed || generation != _syncGeneration || _sessionUid != uid) {
        return;
      }
      _errorMessage =
          friendlyError(error, fallback: "Couldn't load your account.");
    }
    _isInitializing = false;
    _isLoadingProfile = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncGeneration++;
    _sessionEpoch++;
    _authSubscription?.cancel();
    _recoverySubscription?.cancel();
    _linkFailureSubscription?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }
}
