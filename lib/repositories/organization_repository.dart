import 'package:supabase_flutter/supabase_flutter.dart';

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
      (await _mutate('create_organization', {
        'p_name': name.trim(),
        'p_description': description.trim(),
      })) as String;

  Future<void> update(String id, String name, String description) async {
    await _mutate('update_organization', {
      'p_organization_id': id,
      'p_name': name.trim(),
      'p_description': description.trim(),
    });
  }

  Future<void> setArchived(String id, {required bool archived}) async {
    await _mutate('set_organization_archived', {
      'p_organization_id': id,
      'p_archived': archived,
    });
  }

  Future<void> deleteArchived(String id) async {
    await _mutate('delete_archived_organization', {'p_organization_id': id});
  }

  Future<dynamic> _mutate(String rpc, Map<String, dynamic> params) async {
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
