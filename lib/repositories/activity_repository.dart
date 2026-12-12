import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/supabase_service.dart';

class OrganizationActivityDestination {
  OrganizationActivityDestination.fromRow(Map<String, dynamic> row)
      : organizationId = row['organization_id'] as String,
        channelId = row['channel_id'] as String?,
        roomId = row['room_id'] as String?,
        entityId = row['entity_id'] as String,
        event = row['event'] as String;

  final String organizationId;
  final String? channelId;
  final String? roomId;
  final String entityId;
  final String event;
}

class ActivityRepository {
  ActivityRepository({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;

  SupabaseClient? get _maybeClient =>
      _clientOverride ?? SupabaseService.maybeClient;

  static bool _realtimeSupported(SupabaseClient client) {
    final endpoint = client.realtime.endPoint;
    if (endpoint.isEmpty) return false;
    return Uri.tryParse(endpoint)?.host.endsWith('.invalid') != true;
  }

  Stream<bool> watchHasUnread(String uid) {
    final client = _maybeClient;
    if (client == null || uid.isEmpty) {
      return Stream<bool>.value(false);
    }

    late final StreamController<bool> controller;
    RealtimeChannel? channel;
    Timer? recheck;

    Future<void> refresh() async {
      if (client.auth.currentUser?.id != uid || controller.isClosed) return;
      try {
        final rows = await client
            .from('notifications')
            .select('id, type')
            .eq('user_id', uid)
            .eq('read', false)
            .limit(1);
        if (!controller.isClosed && client.auth.currentUser?.id == uid) {
          if (rows.any((row) => row['type'] == 'organization')) {
            recheck ??=
                Timer.periodic(const Duration(seconds: 20), (_) => refresh());
          } else {
            recheck?.cancel();
            recheck = null;
          }
          controller.add(rows.isNotEmpty);
        }
      } catch (_) {
        if (!controller.isClosed) {
          controller.add(false);
        }
      }
    }

    controller = StreamController<bool>(
      onListen: () {
        refresh();
        if (!_realtimeSupported(client)) return;
        channel = client
            .channel('activity-bell-$uid-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notifications',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: uid,
              ),
              callback: (_) => refresh(),
            )
            .subscribe();
      },
      onCancel: () async {
        recheck?.cancel();
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  Stream<List<Map<String, dynamic>>> watchNotifications(
    String uid, {
    int limit = 100,
    String? organizationId,
  }) {
    final client = _maybeClient;
    if (client == null || uid.isEmpty) {
      return Stream<List<Map<String, dynamic>>>.value(const []);
    }

    late final StreamController<List<Map<String, dynamic>>> controller;
    RealtimeChannel? channel;
    Timer? recheck;

    Future<void> refresh() async {
      if (client.auth.currentUser?.id != uid || controller.isClosed) return;
      try {
        final query = client.from('notifications').select().eq('user_id', uid);
        final scoped = organizationId == null
            ? query
            : query.eq('organization_id', organizationId);
        final rows =
            await scoped.order('created_at', ascending: false).limit(limit);
        if (!controller.isClosed && client.auth.currentUser?.id == uid) {
          if (rows.any((row) => row['type'] == 'organization')) {
            recheck ??=
                Timer.periodic(const Duration(seconds: 20), (_) => refresh());
          } else {
            recheck?.cancel();
            recheck = null;
          }
          controller.add(
            rows.map((raw) {
              final r = Map<String, dynamic>.from(raw);
              return {
                ...r,
                'id': r['id']?.toString() ?? '',
                'noteId': r['note_id'],
                'actorId': r['actor_id'],
                'actorName': r['actor_name'],
                'createdAt': DateTime.tryParse(
                  r['created_at']?.toString() ?? '',
                ),
              };
            }).toList(),
          );
        }
      } catch (err) {
        if (!controller.isClosed) {
          controller.addError(err);
        }
      }
    }

    controller = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        refresh();
        if (!_realtimeSupported(client)) return;
        channel = client
            .channel('activity-feed-$uid-${identityHashCode(controller)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notifications',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: uid,
              ),
              callback: (_) => refresh(),
            )
            .subscribe();
      },
      onCancel: () async {
        recheck?.cancel();
        if (channel != null) {
          await client.removeChannel(channel!);
        }
      },
    );

    return controller.stream;
  }

  bool ownsCurrentSession(String uid) =>
      _maybeClient?.auth.currentUser?.id == uid;

  Future<OrganizationActivityDestination?> organizationDestination(
      String uid, String id) async {
    final client = _maybeClient;
    if (client == null || client.auth.currentUser?.id != uid || id.isEmpty) {
      return null;
    }
    final row = await client
        .rpc('organization_activity_destination', params: {'p_id': id});
    if (client.auth.currentUser?.id != uid || row is! Map<String, dynamic>) {
      return null;
    }
    return OrganizationActivityDestination.fromRow(row);
  }

  Future<void> markAsRead(String uid, List<String> notificationIds) async {
    final client = _maybeClient;
    if (client == null || uid.isEmpty || notificationIds.isEmpty) return;
    await client
        .from('notifications')
        .update({'read': true})
        .eq('user_id', uid)
        .inFilter('id', notificationIds);
  }
}
