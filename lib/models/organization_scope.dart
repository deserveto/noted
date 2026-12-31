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
        archived = row['archived_at'] != null,
        channelId = row['channel_id'] as String?;

  final String id;
  final String name;
  final bool archived;

  /// The channel a room belongs to. Null for channels, and for rooms loaded
  /// through a query that already names their channel.
  final String? channelId;
}

/// Channels are optional groups. They are named only when the person can see
/// more than one; otherwise an organization reads as a plain list of rooms.
bool showsChannels(Iterable<OrganizationScope> channels) =>
    channels.where((channel) => !channel.archived).length > 1;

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
