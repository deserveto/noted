import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

class _CachedSignedUrl {
  const _CachedSignedUrl({required this.url, required this.expiresAt});
  final String url;
  final DateTime expiresAt;

  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);
}

class _PendingSign {
  const _PendingSign({
    required this.epoch,
    required this.signer,
    required this.client,
    required this.future,
  });

  final int epoch;
  final Future<String> Function(String bucket, String path)? signer;
  final SupabaseClient? client;
  final Future<String?> future;

  bool isEligible({
    required int epoch,
    required Future<String> Function(String bucket, String path)? signer,
    required SupabaseClient? client,
  }) {
    if (this.epoch != epoch) return false;
    if (signer != null || this.signer != null) {
      return identical(this.signer, signer);
    }
    return identical(this.client, client);
  }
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
  static const String noteMediaBucket = 'note-media';
  static const String avatarsBucket = 'avatars';

  static final Map<String, _CachedSignedUrl> _cache = {};
  static final Map<(String, Object), _PendingSign> _inFlight = {};
  static int _cacheEpoch = 0;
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
    _cacheEpoch++;
    _cache.clear();
    _inFlight.clear();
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

    final candidatePath = (fallbackPath != null && fallbackPath.trim().isNotEmpty)
        ? fallbackPath.trim()
        : (!trimmed.startsWith('http://') &&
                !trimmed.startsWith('https://') &&
                trimmed.startsWith('users/'))
            ? trimmed
            : '';

    if (candidatePath.isNotEmpty) {
      final clean = candidatePath.replaceFirst(RegExp(r'^/+'), '');
      final bucket = clean.contains('/notes/') ? noteMediaBucket : defaultBucket;
      return (bucket: bucket, path: clean);
    }

    return null;
  }

  /// Synchronous lookup if a fresh signed URL or direct external `https://` URL is ready.
  static String? peekResolved(
    String reference, {
    String? fallbackPath,
    String defaultBucket = noteMediaBucket,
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

    final key = '${parsed.bucket}/${parsed.path}';
    final cached = _cache[key];
    if (cached != null) {
      if (cached.isFreshAt(_clock())) {
        return cached.url;
      }
      _cache.remove(key);
    }
    return null;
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

    final key = '${parsed.bucket}/${parsed.path}';
    final cached = _cache[key];
    if (cached != null) {
      if (cached.isFreshAt(_clock())) {
        return cached.url;
      }
      _cache.remove(key);
    }

    final activeSigner = _signerOverride;
    final client = activeSigner == null
        ? (clientOverride ?? SupabaseService.maybeClient)
        : null;
    if (activeSigner == null && client == null) return null;

    final epoch = _cacheEpoch;
    final sessionUserId = client?.auth.currentUser?.id;
    final inFlightKey = (key, (activeSigner ?? client)!);
    final existing = _inFlight[inFlightKey];
    if (existing != null &&
        existing.isEligible(
          epoch: epoch,
          signer: activeSigner,
          client: client,
        )) {
      return existing.future;
    }

    final completer = Completer<String?>();
    final pending = _PendingSign(
      epoch: epoch,
      signer: activeSigner,
      client: client,
      future: completer.future,
    );
    _inFlight[inFlightKey] = pending;

    () async {
      String? result;
      try {
        final String signed;
        if (activeSigner != null) {
          signed = await activeSigner(parsed.bucket, parsed.path);
        } else {
          signed = await client!.storage
              .from(parsed.bucket)
              .createSignedUrl(parsed.path, signedUrlTtlSeconds);
        }

        final trimmedSigned = signed.trim();
        final isStale = epoch != _cacheEpoch ||
            (activeSigner != null &&
                !identical(_signerOverride, activeSigner)) ||
            (client != null && client.auth.currentUser?.id != sessionUserId);
        if (trimmedSigned.isNotEmpty && !isStale) {
          _cache[key] = _CachedSignedUrl(
            url: trimmedSigned,
            expiresAt: _clock().add(_cacheValidDuration),
          );
          result = trimmedSigned;
        }
      } catch (_) {
        result = null;
      } finally {
        if (identical(_inFlight[inFlightKey], pending)) {
          _inFlight.remove(inFlightKey);
        }
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      }
    }();

    return completer.future;
  }
}
