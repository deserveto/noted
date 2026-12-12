import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

class _CachedSignedUrl {
  const _CachedSignedUrl({required this.url, required this.expiresAt});
  final String url;
  final DateTime expiresAt;

  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);
}

typedef _ObjectPath = (String bucket, String path);

class _SigningScope {
  _SigningScope(Session? session)
      : _session = session == null ? null : WeakReference(session);

  final WeakReference<Session>? _session;
  final cached = <_ObjectPath, _CachedSignedUrl>{};
  final pending = <_ObjectPath, Future<String?>>{};

  bool matches(Session? session) =>
      session == null ? _session == null : identical(_session?.target, session);
}

/// Resolves private Supabase Storage references (`noted-media://<bucket>/<path>`
/// or raw object paths) into short-lived signed URLs with a per-session TTL cache.
///
/// Signed URLs expire on the server after 60 minutes (`signedUrlTtlSeconds = 3600`);
/// the client refreshes cached entries after 50 minutes and clears all entries and
/// in-flight signing work on sign-out or account switch.
class MediaUrlResolver {
  MediaUrlResolver._();

  static const int signedUrlTtlSeconds = 3600;
  static const Duration _cacheValidDuration = Duration(minutes: 50);
  static const String schemePrefix = 'noted-media://';
  static const String roomMediaBucket = 'room-media';
  static const String noteMediaBucket = 'note-media';
  static const String avatarsBucket = 'avatars';

  static var _scopes = Expando<_SigningScope>();
  static DateTime Function() _clock = DateTime.now;
  static Future<String> Function(String bucket, String path)? _signerOverride;

  static void setSignerForTesting(
    Future<String> Function(String bucket, String path)? signer,
  ) {
    _signerOverride = signer;
  }

  static void setClockForTesting(DateTime Function()? clock) {
    _clock = clock ?? DateTime.now;
  }

  static void clearCache() {
    _scopes = Expando<_SigningScope>();
  }

  /// Drops cached signed URLs for a single organization room immediately when
  /// membership is revoked or the room is archived.
  static void clearRoomMedia(String roomId, {SupabaseClient? clientOverride}) {
    final cleanRoom = roomId.trim();
    if (cleanRoom.isEmpty) return;
    final signer = _signerOverride;
    final client =
        signer == null ? (clientOverride ?? SupabaseService.maybeClient) : null;
    final scope = _signingScope(signer, client);
    if (scope == null) return;
    final prefix = '$cleanRoom/';
    scope.cached.removeWhere(
      (key, _) => key.$1 == roomMediaBucket && key.$2.startsWith(prefix),
    );
  }

  static _SigningScope? _signingScope(
    Future<String> Function(String, String)? signer,
    SupabaseClient? client,
  ) {
    final owner = signer ?? client;
    if (owner == null) return null;
    final session = client?.auth.currentSession;
    if (client != null && session == null) {
      _scopes[owner] = null;
      return null;
    }
    final scope = _scopes[owner];
    if (scope != null && scope.matches(session)) return scope;
    return _scopes[owner] = _SigningScope(session);
  }

  static String? _cachedUrl(_SigningScope scope, _ObjectPath key) {
    final cached = scope.cached[key];
    if (cached == null) return null;
    if (cached.isFreshAt(_clock())) return cached.url;
    scope.cached.remove(key);
    return null;
  }

  static String canonicalUri(String bucket, String path) {
    final clean = path.replaceFirst(RegExp(r'^/+'), '');
    return '$schemePrefix$bucket/$clean';
  }

  static ({String bucket, String path})? parsePrivateRef(
    String reference, {
    String? fallbackPath,
    String defaultBucket = noteMediaBucket,
  }) {
    final trimmed = reference.trim();
    if (trimmed.startsWith(schemePrefix)) {
      final rest = trimmed.substring(schemePrefix.length);
      final slash = rest.indexOf('/');
      if (slash > 0 && slash < rest.length - 1) {
        return (
          bucket: rest.substring(0, slash),
          path: rest.substring(slash + 1),
        );
      }
    }

    final candidatePath =
        (fallbackPath != null && fallbackPath.trim().isNotEmpty)
            ? fallbackPath.trim()
            : (!trimmed.startsWith('http://') &&
                    !trimmed.startsWith('https://') &&
                    trimmed.startsWith('users/'))
                ? trimmed
                : '';

    if (candidatePath.isNotEmpty) {
      final clean = candidatePath.replaceFirst(RegExp(r'^/+'), '');
      final bucket =
          clean.contains('/notes/') ? noteMediaBucket : defaultBucket;
      return (bucket: bucket, path: clean);
    }

    return null;
  }

  /// Synchronous lookup if a fresh signed URL or direct external `https://` URL is ready.
  static String? peekResolved(
    String reference, {
    String? fallbackPath,
    String defaultBucket = noteMediaBucket,
    SupabaseClient? clientOverride,
  }) {
    final parsed = parsePrivateRef(
      reference,
      fallbackPath: fallbackPath,
      defaultBucket: defaultBucket,
    );
    if (parsed == null) {
      final trimmed = reference.trim();
      if (trimmed.isEmpty || trimmed.startsWith(schemePrefix)) {
        return null;
      }
      return trimmed;
    }

    final signer = _signerOverride;
    final client =
        signer == null ? (clientOverride ?? SupabaseService.maybeClient) : null;
    final scope = _signingScope(signer, client);
    return scope == null
        ? null
        : _cachedUrl(scope, (parsed.bucket, parsed.path));
  }

  static Future<String?> resolve(
    String reference, {
    String? fallbackPath,
    String defaultBucket = noteMediaBucket,
    SupabaseClient? clientOverride,
  }) async {
    final parsed = parsePrivateRef(
      reference,
      fallbackPath: fallbackPath,
      defaultBucket: defaultBucket,
    );
    if (parsed == null) {
      final trimmed = reference.trim();
      if (trimmed.isEmpty || trimmed.startsWith(schemePrefix)) {
        return null;
      }
      return trimmed;
    }

    final signer = _signerOverride;
    final client =
        signer == null ? (clientOverride ?? SupabaseService.maybeClient) : null;
    final scope = _signingScope(signer, client);
    if (scope == null) return null;

    final key = (parsed.bucket, parsed.path);
    final cached = _cachedUrl(scope, key);
    if (cached != null) return cached;
    final pending = scope.pending[key];
    if (pending != null) return pending;

    final completer = Completer<String?>();
    scope.pending[key] = completer.future;

    unawaited(() async {
      String? result;
      try {
        final signed = signer != null
            ? await signer(parsed.bucket, parsed.path)
            : parsed.bucket == roomMediaBucket
                ? await _signRoomObject(client!, parsed.path)
                : await client!.storage
                    .from(parsed.bucket)
                    .createSignedUrl(parsed.path, signedUrlTtlSeconds);
        final trimmed = signed.trim();
        final currentSigner = _signerOverride;
        final currentClient = currentSigner == null
            ? (clientOverride ?? SupabaseService.maybeClient)
            : null;
        if (trimmed.isNotEmpty &&
            identical(scope, _signingScope(currentSigner, currentClient))) {
          scope.cached[key] = _CachedSignedUrl(
            url: trimmed,
            expiresAt: _clock().add(parsed.bucket == roomMediaBucket
                ? const Duration(minutes: 4)
                : _cacheValidDuration),
          );
          result = trimmed;
        }
      } catch (_) {
        result = null;
      } finally {
        scope.pending.remove(key);
        completer.complete(result);
      }
    }());

    return completer.future;
  }

  static Future<String> _signRoomObject(
      SupabaseClient client, String path) async {
    final response = await SupabaseService.invokeFunction(
      'organization-media',
      {'path': path},
      clientOverride: client,
    );
    final signed = Uri.parse(response['url'] as String);
    return Uri.parse(client.storage.url)
        .resolveUri(Uri(path: signed.path, query: signed.query))
        .toString();
  }
}
