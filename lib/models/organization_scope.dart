enum ScopeRole {
  manager('Manager'),
  member('Member'),
  viewer('Viewer');

  const ScopeRole(this.label);

  final String label;
}

class OrganizationScope {
  OrganizationScope.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        name = row['name'] as String,
        archived = row['archived_at'] != null;

  final String id;
  final String name;
  final bool archived;
}

enum ScopeAction { save, archive, restore, delete }

class ScopeInvitation {
  ScopeInvitation.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        email = row['email'] as String,
        role = ScopeRole.values.byName(row['scope_role'] as String),
        status = row['status'] as String;

  final String id;
  final String email;
  final ScopeRole role;
  final String status;
}
