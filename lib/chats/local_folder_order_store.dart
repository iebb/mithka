//
//  local_folder_order_store.dart
//
//  The "All chats" tab position on this device.
//
//  `reorderChatFolders.main_chat_list_position` is a Premium-only server
//  field: TDLib clamps it to 0 for every account it does not consider
//  Premium, so a non-Premium account's choice has to live in this app's
//  preference store instead. The store is keyed by the stable Telegram user
//  id, because folder ids are account-scoped, and it is what makes the tab
//  strip order work for every account — no build flag or local-premium
//  switch involved.
//
//  A server-Premium account still saves the position on Telegram's side; the
//  chat list ignores the local copy for it so a move made on another device
//  is not shadowed here.
//

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalFolderOrderStore extends ChangeNotifier {
  LocalFolderOrderStore();

  /// The app-wide store; the chat list model, the order sheet and the
  /// settings page all read the same positions.
  static final LocalFolderOrderStore shared = LocalFolderOrderStore();

  static const String _prefix = 'mithka.folderOrder.mainPosition.v1.user';

  SharedPreferences? _prefs;
  final Map<int, int> _positions = {};

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
  }

  /// The locally chosen position for [userId], or null when this account has
  /// never moved the main list on this device.
  int? positionFor(int? userId) {
    if (userId == null) return null;
    final cached = _positions[userId];
    if (cached != null) return cached;
    final stored = _prefs?.getInt('$_prefix$userId');
    if (stored != null) _positions[userId] = stored;
    return stored;
  }

  /// Remembers [position] for this account.
  Future<void> setPosition(int? userId, int position) async {
    if (userId == null) return;
    if (_positions[userId] == position) return;
    _positions[userId] = position;
    notifyListeners();
    await _prefs?.setInt('$_prefix$userId', position);
  }

  /// Drops an override, e.g. when its folder no longer exists.
  Future<void> clearPosition(int? userId) async {
    if (userId == null) return;
    final hadMemory = _positions.remove(userId) != null;
    final key = '$_prefix$userId';
    final hadPreference = _prefs?.containsKey(key) ?? false;
    if (!hadMemory && !hadPreference) return;
    notifyListeners();
    await _prefs?.remove(key);
  }

  @visibleForTesting
  void clearForTesting() {
    _positions.clear();
  }
}
