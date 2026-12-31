import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import '../repositories/ai_repository.dart' show AiServiceException;
import '../repositories/auth_repository.dart' as app_auth show AuthException;
import '../repositories/connection_repository.dart' show ConnectionException;
import '../repositories/note_repository.dart' show OfflineSyncException;
import '../services/supabase_service.dart'
    show BackendFunctionException, BackendNotConfiguredException;

const _offline =
    "You're offline or the connection dropped. Check your connection and try again.";

/// Turns an exception into a sentence a person can act on.
///
/// Noted's own exceptions already carry user-facing copy and pass through.
/// Platform and SDK exceptions (sockets, Postgrest, Storage) never reach the
/// UI verbatim; [fallback] says what failed, for example
/// "Couldn't load your notes."
String friendlyError(Object error,
    {String fallback = 'Something went wrong.'}) {
  final retry = '${_sentence(fallback)} Try again in a moment.';
  switch (error) {
    case ConnectionException(:final message):
    case app_auth.AuthException(:final message):
    case AiServiceException(:final message):
    case BackendFunctionException(:final message):
      return _clean(message) ?? retry;
    case OfflineSyncException():
      return error.toString();
    case BackendNotConfiguredException():
      return "This build of Noted can't reach its server.";
    case SocketException() || TimeoutException() || HttpException():
      return _offline;
    case supabase.AuthException(:final message):
      return _clean(message) ??
          'Your session needs attention. Sign in again and retry.';
    case supabase.PostgrestException(:final code):
      if (code == '42501' || code == 'PGRST301') {
        return "You don't have access to this anymore.";
      }
      return retry;
    case supabase.StorageException():
      return retry;
    case StateError(:final message):
      return _clean(message) ?? retry;
  }
  final text = error.toString();
  if (text.contains('SocketException') ||
      text.contains('Failed host lookup') ||
      text.contains('ClientException')) {
    return _offline;
  }
  return retry;
}

/// Whether the backend does not have the RPC (or the parameter) yet, which
/// happens when the app is newer than the deployed database.
bool isMissingRpc(Object error) =>
    error is supabase.PostgrestException && error.code == 'PGRST202';

/// Returns [message] as a sentence, or null when it reads like a stack
/// fragment rather than copy written for people.
String? _clean(String message) {
  final trimmed = message.trim();
  if (trimmed.isEmpty ||
      trimmed.contains('Exception') ||
      trimmed.contains('statusCode') ||
      trimmed.contains('{') ||
      trimmed.length > 200) {
    return null;
  }
  return _sentence(trimmed);
}

String _sentence(String message) {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return trimmed;
  final first = trimmed[0].toUpperCase() + trimmed.substring(1);
  return RegExp(r'[.!?…]$').hasMatch(first) ? first : '$first.';
}
