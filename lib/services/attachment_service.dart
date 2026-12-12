import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'media_url_resolver.dart';
import 'supabase_service.dart';

/// Stores attachments inside the private `note-media` bucket so only authorized
/// note members can mint short-lived signed URLs.
class AttachmentService {
  AttachmentService({SupabaseClient? client, this.roomId})
      : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  final String? roomId;

  String get bucket => roomId == null
      ? MediaUrlResolver.noteMediaBucket
      : MediaUrlResolver.roomMediaBucket;

  SupabaseClient get _client => _clientOverride ?? SupabaseService.client;

  Future<Map<String, dynamic>> upload({
    required String noteId,
    required Uint8List bytes,
    required String type,
    required String name,
    required String contentType,
    int? duration,
  }) async {
    if (bytes.length > 20 * 1024 * 1024) {
      throw StateError('Attachments must be smaller than 20 MB.');
    }
    final uid = _client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      throw StateError('Sign in to attach files.');
    }

    final safeName = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final objectPath = roomId == null
        ? 'users/$uid/notes/$noteId/${DateTime.now().microsecondsSinceEpoch}_$safeName'
        : '$roomId/$noteId/${_roomObjectName(safeName)}';

    await _client.storage.from(bucket).uploadBinary(
          objectPath,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType,
            upsert: false,
          ),
        );

    final canonicalUri = MediaUrlResolver.canonicalUri(
      bucket,
      objectPath,
    );
    // The room signer waits until a saved note references the upload.
    if (roomId == null) {
      await MediaUrlResolver.resolve(
        canonicalUri,
        fallbackPath: objectPath,
        clientOverride: _clientOverride,
      );
    }

    return {
      'type': type,
      'name': name,
      'path': objectPath,
      'url': canonicalUri,
      if (duration != null) 'duration': duration,
    };
  }

  String _roomObjectName(String name) {
    final random = Random.secure();
    final token = List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    return '${token}_${name.length > 150 ? name.substring(name.length - 150) : name}';
  }

  /// Removes an uploaded object that was never referenced by a note document.
  Future<void> remove(String objectPath) async {
    final clean = objectPath.trim().replaceFirst(RegExp(r'^/+'), '');
    if (clean.isEmpty) return;
    await _client.storage.from(bucket).remove([clean]);
  }
}
