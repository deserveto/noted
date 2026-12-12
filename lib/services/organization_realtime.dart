import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

typedef RealtimeTableWatch = ({
  String table,
  String? filterColumn,
  String? filterValue,
});

/// Subscribes to Supabase Realtime postgres change events as authorization-safe
/// invalidation signals with built-in debouncing and clean teardown.
class OrganizationRealtimeSubscription {
  OrganizationRealtimeSubscription({
    required String channelName,
    required List<RealtimeTableWatch> watches,
    required VoidCallback onInvalidate,
    SupabaseClient? client,
    Duration debounce = const Duration(milliseconds: 350),
  })  : _client = client ?? SupabaseService.maybeClient,
        _onInvalidate = onInvalidate,
        _debounceDuration = debounce {
    final activeClient = _client;
    if (activeClient == null || watches.isEmpty) return;
    final endpoint = activeClient.realtime.endPoint;
    if (endpoint.isEmpty ||
        Uri.tryParse(endpoint)?.host.endsWith('.invalid') == true) {
      return;
    }
    try {
      var channel =
          activeClient.channel('$channelName-${identityHashCode(this)}');
      for (final watch in watches) {
        final filter = watch.filterColumn != null && watch.filterValue != null
            ? PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: watch.filterColumn!,
                value: watch.filterValue!,
              )
            : null;
        channel = channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: watch.table,
          filter: filter,
          callback: (_) => _scheduleInvalidation(),
        );
      }
      _channel = channel.subscribe();
    } catch (_) {
      _channel = null;
    }
  }

  final SupabaseClient? _client;
  final VoidCallback _onInvalidate;
  final Duration _debounceDuration;
  RealtimeChannel? _channel;
  Timer? _debounce;
  bool _disposed = false;

  void _scheduleInvalidation() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(_debounceDuration, () {
      if (!_disposed) _onInvalidate();
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    _debounce?.cancel();
    _debounce = null;
    final channel = _channel;
    _channel = null;
    final activeClient = _client;
    if (channel != null && activeClient != null) {
      try {
        await activeClient.removeChannel(channel);
      } catch (_) {}
    }
  }
}
