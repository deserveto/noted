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

final RegExp _inviteTokenInText =
    RegExp(r'(?<![0-9a-fA-F])[0-9a-fA-F]{64}(?![0-9a-fA-F])');

/// The message an inviter shares. It never includes a web link, because Noted
/// has no web address that opens invitations yet.
String organizationInviteMessage({
  required String area,
  required String email,
  required String code,
}) =>
    '''
You’re invited to $area on Noted.

Sign in to Noted as $email, then open Activity on Home. You can also go to Teams > Organizations > Enter invitation code.

Code: $code
Open on Android: ${organizationInviteLink(code)}

This invitation expires in seven days.''';

/// Extracts a normalized 64-character hex invitation token from a deep link,
/// path route, or (when [allowRawCode] is true) pasted text holding one code.
String? organizationInviteTokenFromLink(
  String value, {
  bool allowRawCode = false,
}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (allowRawCode) {
    final codes = {
      for (final match in _inviteTokenInText.allMatches(trimmed))
        match[0]!.toLowerCase(),
    };
    return codes.length == 1 ? codes.single : null;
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
