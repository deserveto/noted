const String organizationInviteRouteName = '/org-invite';

final RegExp _inviteTokenPattern = RegExp(r'^[0-9a-fA-F]{64}$');

/// Native invitation link handled by Noted's Android route handler.
String organizationInviteLink(String token) => Uri(
      scheme: 'noted',
      host: 'app',
      pathSegments: ['org-invite', token.trim().toLowerCase()],
    ).toString();

bool isOrganizationInviteRoute(String? routeName) =>
    routeName == organizationInviteRouteName;

/// Extracts a normalized 64-character hex invitation token from a deep link,
/// path route, or (when [allowRawCode] is true) a manually pasted code.
String? organizationInviteTokenFromLink(
  String value, {
  bool allowRawCode = false,
}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (allowRawCode && _inviteTokenPattern.hasMatch(trimmed)) {
    return trimmed.toLowerCase();
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.hasScheme) {
    final isNative = uri.scheme == 'noted' && uri.host == 'app';
    final isHttps = uri.scheme == 'https' && uri.host.isNotEmpty;
    if (!isNative && !isHttps) return null;
  }
  final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (parts.length != 2 || parts.first != 'org-invite') return null;
  final token = parts.last;
  return _inviteTokenPattern.hasMatch(token) ? token.toLowerCase() : null;
}
