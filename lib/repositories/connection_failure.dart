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
    return const {'502', '503', '504'}.contains(error.code);
  }
  final msg = error.toString().toLowerCase();
  return msg.contains('socketexception') ||
      msg.contains('failed host lookup') ||
      msg.contains('clientexception') ||
      msg.contains('network is unreachable') ||
      msg.contains('connection refused');
}
