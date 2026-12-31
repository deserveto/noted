import 'organization_scope.dart';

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

/// A channel or room invitation as listed on the organization Members page.
class AreaInvitation {
  AreaInvitation.fromMap(Map<String, dynamic> row)
      : id = row['id'] as String,
        email = row['email'] as String,
        role = ScopeRole.values.byName(row['scope_role'] as String),
        status = row['status'] as String,
        channelName = row['channel_name'] as String,
        roomName = row['room_name'] as String?,
        areaArchived = row['area_archived'] == true;

  final String id;
  final String email;
  final ScopeRole role;
  final String status;
  final String channelName;
  final String? roomName;
  final bool areaArchived;

  String area({required bool showChannel}) => showChannel
      ? [channelName, if (roomName != null) roomName!].join(' / ')
      : roomName ?? 'All rooms';
}

enum InvitationDelivery {
  direct('Direct', 'Appears in their Noted Activity. You get a code to share.'),
  email('Email', 'Noted emails the code to this address.');

  const InvitationDelivery(this.label, this.description);

  final String label;
  final String description;
}

/// What the backend did with a new invitation.
class InvitationReceipt {
  InvitationReceipt.fromMap(Map<String, dynamic> row)
      : code = row['code'] as String?,
        // An older backend returns only the ID, and only after sending email.
        emailSent = row['emailSent'] as bool? ?? true;

  /// Returned once. Noted stores only a hash of it.
  final String? code;
  final bool emailSent;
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
    this.showsChannels = true,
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
        showsChannels: row['shows_channels'] as bool? ?? true,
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

  /// Whether the organization has more than one channel to tell apart.
  final bool showsChannels;
}
