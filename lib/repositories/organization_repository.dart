import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_membership.dart';
import '../models/organization_model.dart';
import '../services/supabase_service.dart';
import 'paginated_query.dart';

class OrganizationRepository {
  OrganizationRepository({SupabaseClient? client}) : _override = client;

  final SupabaseClient? _override;
  static const _columns = 'id, owner_id, name, description, archived_at';

  SupabaseClient? get _maybeClient => _override ?? SupabaseService.maybeClient;
  SupabaseClient get _client => _override ?? SupabaseService.client;
  String? get userId => _maybeClient?.auth.currentUser?.id;
  Stream<AuthState>? get authChanges => _maybeClient?.auth.onAuthStateChange;

  Future<List<Organization>> list() async {
    final uid = _requireUser();
    final rows = await fetchAllPages<Map<String, dynamic>>((start, end) =>
        _client
            .from('organizations')
            .select(_columns)
            .order('name')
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
    await _call('delete_archived_organization', {'p_organization_id': id});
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

  Future<void> invite(String id, String email, OrganizationRole role) async {
    final uid = _requireUser();
    await SupabaseService.invokeFunction(
      'organization-invitations',
      {'organizationId': id, 'email': email.trim(), 'role': role.name},
      clientOverride: _client,
    );
    _checkUser(uid);
  }

  Future<void> respondToInvitation(String code, {required bool accept}) async {
    await _call('respond_to_organization_invitation', {
      'p_token': code.trim().toLowerCase(),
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

  Future<dynamic> _call(String rpc, Map<String, dynamic> params) async {
    final uid = _requireUser();
    final value = await _client.rpc(rpc, params: params);
    _checkUser(uid);
    return value;
  }

  String _requireUser() => userId ?? (throw StateError('Sign in required.'));

  void _checkUser(String uid) {
    if (uid != userId) throw StateError('The active account changed.');
  }
}
