class Organization {
  const Organization({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.description,
    required this.archivedAt,
  });

  final String id;
  final String ownerId;
  final String name;
  final String description;
  final DateTime? archivedAt;

  bool get isArchived => archivedAt != null;

  factory Organization.fromMap(Map<String, dynamic> row) => Organization(
        id: row['id'] as String,
        ownerId: row['owner_id'] as String,
        name: row['name'] as String,
        description: row['description'] as String,
        archivedAt: DateTime.tryParse(row['archived_at'] as String? ?? ''),
      );
}
