import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../models/organization_scope.dart';
import '../services/supabase_service.dart';
import 'organization_task_repository.dart';
import 'paginated_query.dart';
import 'room_note_repository.dart';

/// PostgREST's code for a function the database does not have.
const missingFunctionCode = 'PGRST202';

class OrganizationRepository {
  OrganizationRepository({SupabaseClient? client}) : _override = client;

  final SupabaseClient? _override;
  static const _columns = 'id, owner_id, name, description, archived_at';

  SupabaseClient? get _maybeClient => _override ?? SupabaseService.maybeClient;
  SupabaseClient get _client => _override ?? SupabaseService.client;
  String? get userId => _maybeClient?.auth.currentUser?.id;
  Stream<AuthState>? get authChanges => _maybeClient?.auth.onAuthStateChange;

  /// Task access on the same connection and account as this repository.
  OrganizationTaskRepository tasks() =>
      OrganizationTaskRepository(client: _maybeClient);

  /// Note access for one room, on the same connection and account.
  RoomNoteRepository notes(String roomId) =>
      RoomNoteRepository(roomId, client: _maybeClient);

  Future<List<Organization>> list() async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organizations')
            .select(_columns)
            .order('name', ascending: true)
            .order('id')
            .range(start, end));
    _checkUser(uid);
    return rows.map(Organization.fromMap).toList();
  }

  Future<Organization?> find(String id) async {
    final uid = _requireUser();
    final row = await _client
        .from('organizations')
        .select(_columns)
        .eq('id', id)
        .maybeSingle();
    _checkUser(uid);
    return row == null ? null : Organization.fromMap(row);
  }

  Future<String> create(String name, String description) async =>
      (await _call('create_organization', {
        'p_name': name.trim(),
        'p_description': description.trim(),
      })) as String;

  Future<void> update(String id, String name, String description) async {
    await _call('update_organization', {
      'p_organization_id': id,
      'p_name': name.trim(),
      'p_description': description.trim(),
    });
  }

  Future<void> setArchived(String id, {required bool archived}) async {
    await _call('set_organization_archived', {
      'p_organization_id': id,
      'p_archived': archived,
    });
  }

  Future<void> deleteArchived(String id) async {
    await _call('purge_archived_organization', {'p_organization_id': id});
  }

  Future<OrganizationRole?> role(String id) async {
    final name = await _call('organization_role', {'p_organization_id': id});
    return name == null ? null : OrganizationRole.values.byName(name as String);
  }

  Future<List<OrganizationMember>> members(String id) async => (await _listRows(
          'list_organization_members', id, 'display_name', 'user_id'))
      .map(OrganizationMember.fromMap)
      .toList();

  Future<List<OrganizationInvitation>> invitations(String id) async =>
      (await _listRows('list_organization_invitations', id, 'created_at', 'id'))
          .map(OrganizationInvitation.fromMap)
          .toList();

  Future<List<Map<String, dynamic>>> _listRows(
      String rpc, String id, String orderBy, String tieBreaker) async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .rpc<List<Map<String, dynamic>>>(rpc,
                params: {'p_organization_id': id})
            .order(orderBy, ascending: orderBy != 'created_at')
            .order(tieBreaker)
            .range(start, end));
    _checkUser(uid);
    return rows;
  }

  /// Channel and room invitations. Empty for anyone but an owner or admin.
  Future<List<AreaInvitation>> areaInvitations(String id) async {
    final rows = await _ifDeployed(() =>
        _listRows('list_organization_area_invitations', id, 'created_at', 'id'));
    return [for (final row in rows ?? const []) AreaInvitation.fromMap(row)];
  }

  Future<InvitationReceipt> invite(String id, String email,
          OrganizationRole role, InvitationDelivery delivery) =>
      _sendInvitation(id, email, role.name, delivery);

  Future<InvitationReceipt> inviteToScope(
    String id,
    String channelId,
    String? roomId,
    String email,
    ScopeRole role,
    InvitationDelivery delivery,
  ) =>
      _sendInvitation(id, email, role.name, delivery,
          channelId: channelId, roomId: roomId);

  Future<InvitationReceipt> _sendInvitation(
    String id,
    String email,
    String role,
    InvitationDelivery delivery, {
    String? channelId,
    String? roomId,
  }) async {
    final uid = _requireUser();
    final result = await SupabaseService.invokeFunction(
      'organization-invitations',
      {
        'organizationId': id,
        'email': email.trim(),
        'role': role,
        'delivery': delivery.name,
        if (channelId != null) 'channelId': channelId,
        if (roomId != null) 'roomId': roomId,
      },
      clientOverride: _client,
    );
    _checkUser(uid);
    return InvitationReceipt.fromMap(result);
  }

  Future<OrganizationInvitationPreview> previewInvitation(String code) =>
      _preview('preview_organization_invitation', {
        'p_token': code.trim().toLowerCase(),
      });

  Future<OrganizationInvitationPreview> previewInvitationById(String id) =>
      _preview('preview_organization_invitation_by_id', {
        'p_invitation_id': id,
      });

  Future<OrganizationInvitationPreview> _preview(
      String rpc, Map<String, dynamic> params) async {
    final value = await _call(rpc, params);
    if (value is! Map<String, dynamic>) {
      if (value is Map) {
        return OrganizationInvitationPreview.fromMap(
          Map<String, dynamic>.from(value),
        );
      }
      throw StateError('Invitation preview unavailable.');
    }
    return OrganizationInvitationPreview.fromMap(value);
  }

  Future<void> respondToInvitation(String code, {required bool accept}) async {
    await _call('respond_to_organization_invitation', {
      'p_token': code.trim().toLowerCase(),
      'p_accept': accept,
    });
  }

  Future<void> respondToInvitationById(String id,
      {required bool accept}) async {
    await _call('respond_to_organization_invitation_by_id', {
      'p_invitation_id': id,
      'p_accept': accept,
    });
  }

  Future<void> revokeInvitation(String id, String invitationId) async {
    await _call('revoke_organization_invitation', {
      'p_organization_id': id,
      'p_invitation_id': invitationId,
    });
  }

  Future<void> setMemberRole(
      String id, String userId, OrganizationRole? role) async {
    await _call('set_organization_member_role', {
      'p_organization_id': id,
      'p_user_id': userId,
      'p_role': role?.name,
    });
  }

  Future<void> transferOwnership(String id, String userId) async {
    await _call('transfer_organization_ownership', {
      'p_organization_id': id,
      'p_user_id': userId,
    });
  }

  /// Removes the caller's own membership. The owner must transfer
  /// ownership or delete the organization instead; the backend rejects an
  /// owner's own call with a permission error.
  Future<void> leaveOrganization(String id) async {
    await _call('leave_organization', {'p_organization_id': id});
  }

  Future<List<OrganizationScope>> scopes(String id, {String? channelId}) async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) {
      final query = _scopesQuery(id, isRoom: channelId != null);
      final filtered =
          channelId == null ? query : query.eq('channel_id', channelId);
      return filtered.order('name', ascending: true).order('id').range(start, end);
    });
    _checkUser(uid);
    return rows.map(OrganizationScope.fromMap).toList();
  }

  /// Every room the person can open, whichever channel it is in.
  Future<List<OrganizationScope>> rooms(String id) async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organization_rooms')
            .select('id, name, archived_at, channel_id')
            .eq('organization_id', id)
            .order('name', ascending: true)
            .order('id')
            .range(start, end));
    _checkUser(uid);
    return rows.map(OrganizationScope.fromMap).toList();
  }

  /// Channels where the person is a direct Channel Manager. Owners and admins
  /// manage every channel without a grant, so they are not listed here.
  Future<Set<String>> managedChannels(String id) async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organization_channel_members')
            .select('channel_id')
            .eq('organization_id', id)
            .eq('user_id', uid)
            .eq('role', ScopeRole.manager.name)
            .order('channel_id')
            .range(start, end));
    _checkUser(uid);
    return {for (final row in rows) row['channel_id'] as String};
  }

  /// Creates a room and returns where it is. Without [channelId] the server
  /// uses the organization's only channel, or adds one if there is none.
  Future<({String channelId, String roomId})> createRoom(String id, String name,
      {String? channelId}) async {
    Future<Map<String, dynamic>?> create() => _ifDeployed(() async =>
        await _call('create_organization_room', {
          'p_organization_id': id,
          'p_channel_id': channelId,
          'p_name': name.trim(),
        }) as Map<String, dynamic>?);
    final created = await create() ?? await _createRoomInSteps(id, name, channelId);
    return (
      channelId: created['channel_id'] as String,
      roomId: created['room_id'] as String,
    );
  }

  /// For a database without `create_organization_room`.
  Future<Map<String, dynamic>> _createRoomInSteps(
      String id, String name, String? channelId) async {
    final channel = channelId ??
        await _manageScope(id,
            isRoom: false, action: ScopeAction.save, name: 'General');
    return {
      'channel_id': channel,
      'room_id': await _manageScope(id,
          channelId: channel as String,
          isRoom: true,
          action: ScopeAction.save,
          name: name),
    };
  }

  Future<OrganizationScope?> scope(
      String id, String channelId, String? roomId) async {
    final uid = _requireUser();
    final query =
        _scopesQuery(id, isRoom: roomId != null).eq('id', roomId ?? channelId);
    final filtered = roomId == null ? query : query.eq('channel_id', channelId);
    final row = await filtered.maybeSingle();
    _checkUser(uid);
    return row == null ? null : OrganizationScope.fromMap(row);
  }

  PostgrestFilterBuilder<List<Map<String, dynamic>>> _scopesQuery(String id,
          {required bool isRoom}) =>
      _client
          .from(isRoom ? 'organization_rooms' : 'organization_channels')
          .select('id, name, archived_at')
          .eq('organization_id', id);

  Future<ScopeRole?> scopeRole(String channelId, {String? roomId}) async {
    final value = await _call('organization_scope_role', {
      'p_channel_id': channelId,
      'p_room_id': roomId,
    });
    return value == null ? null : ScopeRole.values.byName(value as String);
  }

  Future<Map<String, ScopeRole>> scopeMembers(String channelId,
      {String? roomId}) async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from(roomId == null
                ? 'organization_channel_members'
                : 'organization_room_members')
            .select('user_id, role')
            .eq(roomId == null ? 'channel_id' : 'room_id', roomId ?? channelId)
            .order('user_id')
            .range(start, end));
    _checkUser(uid);
    return {
      for (final row in rows)
        row['user_id'] as String:
            ScopeRole.values.byName(row['role'] as String),
    };
  }

  /// Roles members have in a room through its channel. Channel grants are
  /// hidden from someone who manages only the room, so the server resolves them.
  Future<Map<String, ScopeRole>> inheritedRoomRoles(
      String channelId, String roomId) async {
    final uid = _requireUser();
    final rows = await _ifDeployed(
        () => fetchAllPages<Map<String, dynamic>>((start, end) => _client
            .rpc<List<Map<String, dynamic>>>(
              'list_organization_room_inherited_access',
              params: {'p_room_id': roomId},
            )
            .order('user_id')
            .range(start, end)));
    _checkUser(uid);
    if (rows == null) return scopeMembers(channelId);
    return {
      for (final row in rows)
        row['user_id'] as String:
            ScopeRole.values.byName(row['role'] as String),
    };
  }

  /// Whether a channel or room still holds content that blocks deletion, or
  /// null when the server cannot say.
  Future<bool?> areaHasContent(String channelId, {String? roomId}) =>
      _ifDeployed(() async => await _call('organization_area_has_content', {
            'p_channel_id': channelId,
            'p_room_id': roomId,
          }) as bool?);

  Future<List<ScopeInvitation>> scopeInvitations(
    String id,
    String channelId,
    String? roomId,
  ) async {
    final uid = _requireUser();
    final rows =
        await fetchAllPages<Map<String, dynamic>>((start, end) => _client
            .rpc<List<Map<String, dynamic>>>(
              'list_organization_scope_invitations',
              params: {
                'p_organization_id': id,
                'p_channel_id': channelId,
                'p_room_id': roomId,
              },
            )
            .order('created_at', ascending: false)
            .order('id')
            .range(start, end));
    _checkUser(uid);
    return rows.map(ScopeInvitation.fromMap).toList();
  }

  Future<void> setScopeMember(
    String id,
    String channelId,
    String? roomId,
    String userId,
    ScopeRole? role,
  ) async {
    await _call('set_organization_scope_member', {
      'p_organization_id': id,
      'p_channel_id': channelId,
      'p_room_id': roomId,
      'p_user_id': userId,
      'p_role': role?.name,
    });
  }

  Future<void> manageScope(
    String id, {
    String? channelId,
    String? roomId,
    required bool isRoom,
    required ScopeAction action,
    String? name,
  }) =>
      _manageScope(id,
          channelId: channelId,
          roomId: roomId,
          isRoom: isRoom,
          action: action,
          name: name);

  Future<dynamic> _manageScope(
    String id, {
    String? channelId,
    String? roomId,
    required bool isRoom,
    required ScopeAction action,
    String? name,
  }) =>
      _call('manage_organization_scope', {
        'p_organization_id': id,
        'p_channel_id': channelId,
        'p_room_id': roomId,
        'p_kind': isRoom ? 'room' : 'channel',
        'p_action': action.name,
        'p_name': name?.trim(),
      });

  Future<dynamic> _call(String rpc, Map<String, dynamic> params) async {
    final uid = _requireUser();
    final value = await _client.rpc(rpc, params: params);
    _checkUser(uid);
    return value;
  }

  /// Null when the database does not have the called function yet.
  Future<T?> _ifDeployed<T>(Future<T?> Function() call) async {
    try {
      return await call();
    } on PostgrestException catch (error) {
      if (error.code == missingFunctionCode) return null;
      rethrow;
    }
  }

  String _requireUser() => userId ?? (throw StateError('Sign in required.'));

  void _checkUser(String uid) {
    if (uid != userId) throw StateError('The active account changed.');
  }
}
