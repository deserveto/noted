enum OrganizationRole {
  owner('Owner'),
  admin('Admin'),
  member('Member'),
  viewer('Viewer');

  const OrganizationRole(this.label);

  final String label;

  bool get managesMembers => this == owner || this == admin;

  List<OrganizationRole> get assignable => [
        if (this == owner) admin,
        member,
        viewer,
      ];
}

class OrganizationMember {
  OrganizationMember.fromMap(Map<String, dynamic> row)
      : userId = row['user_id'] as String,
        name = row['display_name'] as String,
        role = OrganizationRole.values.byName(row['role'] as String);

  final String userId;
  final String name;
  final OrganizationRole role;
}

class OrganizationInvitation {
  OrganizationInvitation.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        email = row['email'] as String,
        role = OrganizationRole.values.byName(row['role'] as String),
        status = row['status'] as String;

  final String id;
  final String email;
  final OrganizationRole role;
  final String status;
}
