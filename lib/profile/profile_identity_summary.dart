import 'dart:convert';

enum ProfileIdentityKind { phoneNumber, telegramId, username }

typedef ProfileIdentityLine = ({
  ProfileIdentityKind kind,
  String text,
  String copyText,
});

/// The identity rows under a name on a profile page.
///
/// [text] is what the row shows, [copyText] what the clipboard gets when it is
/// tapped: the same value without its on-screen decoration, because a grouped
/// phone number or a `ID:` prefix is not what a phone field, a bot command or
/// a mention wants. [rawPhone] is TDLib's undecorated number and only feeds the
/// copy value — [formattedPhone] stays the displayed one.
List<ProfileIdentityLine> fullProfileIdentityLines({
  required String formattedPhone,
  required List<String> usernames,
  required int userId,
  String rawPhone = '',
  bool hidePhone = false,
  bool showPhone = true,
  int dc = 0,
}) => [
  if (showPhone && !hidePhone && formattedPhone.isNotEmpty)
    (
      kind: ProfileIdentityKind.phoneNumber,
      text: formattedPhone,
      copyText: e164PhoneNumber(rawPhone) ?? formattedPhone,
    ),
  if (userId > 0)
    (
      kind: ProfileIdentityKind.telegramId,
      // The datacenter rides along for display only beside the avatar — the
      // clipboard still gets the bare id. The info card's Telegram ID row
      // carries no DC.
      text: dc > 0 ? 'ID: $userId · DC $dc' : 'ID: $userId',
      copyText: '$userId',
    ),
  for (final username in usernames)
    (
      kind: ProfileIdentityKind.username,
      text: '@$username',
      copyText: '@$username',
    ),
];

/// The datacenter id encoded in a TDLib remote file id, or null when it cannot
/// be read. TDLib does not expose a photo's `dc_id` field, but the remote id
/// serializes the full remote location: a 4-byte type, then the datacenter as a
/// little-endian int32, the whole run zero-encoded and base64url-wrapped. This
/// mirrors the reference client reading `user.photo.dc_id` directly.
int? dcIdFromRemoteFileId(String? remoteId) {
  if (remoteId == null || remoteId.isEmpty) return null;
  try {
    final bytes = base64Url.decode(remoteId + '=' * (-remoteId.length % 4));
    final out = <int>[];
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] == 0) {
        i++;
        if (i < bytes.length) out.addAll(List<int>.filled(bytes[i], 0));
      } else {
        out.add(bytes[i]);
      }
    }
    if (out.length < 8) return null;
    final dc = out[4] | (out[5] << 8) | (out[6] << 16) | (out[7] << 24);
    return dc > 0 && dc < 1000 ? dc : null;
  } catch (_) {
    return null;
  }
}

/// `+<digits>` for a pastable phone number, or null when [raw] has no digits.
String? e164PhoneNumber(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  return digits.isEmpty ? null : '+$digits';
}
