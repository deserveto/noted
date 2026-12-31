import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

/// True when a request failed without an answer from the database. A write that
/// fails this way may still have been applied.
bool isConnectionFailure(Object error) {
  if (error is SocketException ||
      error is HttpException ||
      error is TlsException ||
      error is TimeoutException) {
    return true;
  }
  if (error is PostgrestException) {
    final code = error.code ?? '';
    // PostgREST reports its own connection and schema problems as PGRST000 to
    // PGRST003. A bare HTTP status means a gateway answered, not the database.
    // Database refusals carry a five-character SQLSTATE instead.
    return RegExp(r'^(5\d\d|408|429|PGRST00[0-3])$').hasMatch(code);
  }
  final msg = error.toString().toLowerCase();
  return msg.contains('socketexception') ||
      msg.contains('failed host lookup') ||
      msg.contains('clientexception') ||
      msg.contains('network is unreachable') ||
      msg.contains('connection refused');
}

/// True when the database refused the values themselves. The same write would
/// have been refused before, so no earlier attempt can have been applied.
bool isContentRefusal(Object error) =>
    error is PostgrestException &&
    RegExp(r'^2[23][0-9A-Z]{3}$').hasMatch(error.code ?? '');
