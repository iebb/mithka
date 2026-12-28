//
//  message_filter_settings.dart
//
//  Local message-filter policy. showFilteredMessages is the groundwork flag
//  for keeping filtered messages visible as placeholder bubbles (the display
//  itself is a separate surface); the two exemptions decide which chats skip
//  keyword/rule-pack TEXT filtering. Sender blocks and HiddenSenderStore are
//  deliberate per-person actions and are NOT gated by these exemptions.
//

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/build_flags.dart';
import '../../tdlib/td_models.dart';

class MessageFilterSettings extends ChangeNotifier {
  MessageFilterSettings();

  static final MessageFilterSettings shared = MessageFilterSettings();

  static const _showFilteredKey = 'messageFilter.showFiltered';
  static const _exemptPrivateKey = 'messageFilter.exemptPrivate';
  static const _exemptManagedKey = 'messageFilter.exemptManaged';

  SharedPreferences? _prefs;
  bool _showFilteredMessages = false;
  bool _exemptPrivateChats = true;
  bool _exemptManagedChats = true;

  bool get showFilteredMessages =>
      allowTelegramTosViolations && _showFilteredMessages;
  bool get exemptPrivateChats => _exemptPrivateChats;
  bool get exemptManagedChats => _exemptManagedChats;

  void initialize(SharedPreferences prefs) {
    if (!allowTelegramTosViolations) return;
    _prefs = prefs;
    _showFilteredMessages = prefs.getBool(_showFilteredKey) ?? false;
    _exemptPrivateChats = prefs.getBool(_exemptPrivateKey) ?? true;
    _exemptManagedChats = prefs.getBool(_exemptManagedKey) ?? true;
    notifyListeners();
  }

  void setShowFilteredMessages(bool value) {
    if (!allowTelegramTosViolations) return;
    if (_showFilteredMessages == value) return;
    _showFilteredMessages = value;
    _prefs?.setBool(_showFilteredKey, value);
    notifyListeners();
  }

  void setExemptPrivateChats(bool value) {
    if (!allowTelegramTosViolations) return;
    if (_exemptPrivateChats == value) return;
    _exemptPrivateChats = value;
    _prefs?.setBool(_exemptPrivateKey, value);
    notifyListeners();
  }

  void setExemptManagedChats(bool value) {
    if (!allowTelegramTosViolations) return;
    if (_exemptManagedChats == value) return;
    _exemptManagedChats = value;
    _prefs?.setBool(_exemptManagedKey, value);
    notifyListeners();
  }

  /// A private conversation: 1:1 chats, bots and secret chats all count.
  static bool isPrivateKind(ChatKind? kind) =>
      kind == ChatKind.privateChat ||
      kind == ChatKind.bot ||
      kind == ChatKind.secret;

  /// The ONE policy for keyword/rule-pack TEXT filtering, consulted by the
  /// transcript, the chat-list preview and notifications. [isManaged] means
  /// the account is creator or administrator of the chat. Sender blocks and
  /// hidden-sender entries are deliberately NOT gated here.
  bool textFilterApplies({ChatKind? kind, bool isManaged = false}) {
    if (!allowTelegramTosViolations) return true;
    if (_exemptPrivateChats && isPrivateKind(kind)) return false;
    if (_exemptManagedChats && isManaged) return false;
    return true;
  }
}
