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

class OrganizationInvitationPreview {
  const OrganizationInvitationPreview({
    required this.organizationId,
    required this.organizationName,
    this.channelId,
    this.channelName,
    this.roomId,
    this.roomName,
    required this.scopeKind,
    required this.role,
    required this.inviterName,
    required this.expiresAt,
    required this.roleConflict,
    this.currentRole,
    required this.alreadyGranted,
  });

  factory OrganizationInvitationPreview.fromMap(Map<String, dynamic> row) =>
      OrganizationInvitationPreview(
        organizationId: row['organization_id'] as String,
        organizationName: row['organization_name'] as String,
        channelId: row['channel_id'] as String?,
        channelName: row['channel_name'] as String?,
        roomId: row['room_id'] as String?,
        roomName: row['room_name'] as String?,
        scopeKind: row['scope_kind'] as String? ?? 'organization',
        role: row['role'] as String,
        inviterName: row['inviter_name'] as String? ?? 'Workspace manager',
        expiresAt: DateTime.tryParse(row['expires_at'] as String? ?? ''),
        roleConflict: row['role_conflict'] as bool? ?? false,
        currentRole: row['current_role'] as String?,
        alreadyGranted: row['already_granted'] as bool? ?? false,
      );

  final String organizationId;
  final String organizationName;
  final String? channelId;
  final String? channelName;
  final String? roomId;
  final String? roomName;
  final String scopeKind;
  final String role;
  final String inviterName;
  final DateTime? expiresAt;
  final bool roleConflict;
  final String? currentRole;
  final bool alreadyGranted;
}
