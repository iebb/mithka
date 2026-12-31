import 'json_helpers.dart';

/// What Telegram says about an account, group or channel.
enum PeerTrust {
  none,
  verified,
  scam,
  fake;

  /// Telegram's own warning that this peer deceives people.
  bool get isWarning => this == scam || this == fake;

  /// Reads `verification_status` of a TDLib user or supergroup.
  static PeerTrust of(Map<String, dynamic>? peer) {
    final status = peer?.obj('verification_status');
    if (status == null) return none;
    if (status.boolean('is_scam') ?? false) return scam;
    if (status.boolean('is_fake') ?? false) return fake;
    return status.boolean('is_verified') ?? false ? verified : none;
  }
}
