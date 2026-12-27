//
//  folder_muted_badge_store.dart
//
//  App-wide "hide muted unread badge" display preference on this device.
//
//  This is a client-side badge preference, NOT Telegram's `exclude_muted`
//  folder flag: `exclude_muted` removes muted chats from the folder entirely,
//  while this switch keeps them visible but stops them counting toward the
//  folder tab's unread-chat badge. It therefore lives in this app's preference
//  store, never in the folder draft sent to TDLib.
//
//  One switch controls every folder tab: muted chats are excluded from all
//  unread badges at once, or counted in all of them. It is not per-account and
//  not per-folder — a single boolean for the whole app.
//

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FolderMutedBadgeStore extends ChangeNotifier {
  FolderMutedBadgeStore();

  /// The app-wide store; the chat list model and the folder management page
  /// share it.
  static final FolderMutedBadgeStore shared = FolderMutedBadgeStore();

  static const String _key = 'mithka.folderBadge.hideMutedUnreadGlobal.v1';

  /// Legacy per-user/per-folder pref keys that the global switch replaces.
  static const String _legacyPrefix =
      'mithka.folderBadge.hideMutedUnread.v1.user';

  SharedPreferences? _prefs;
  bool _value = false;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    // Drop any dead per-folder keys left by the old per-folder toggle. The
    // global key defaults to false (muted chats count), the historical
    // behavior — legacy values are not merged into it.
    final legacy = prefs
        .getKeys()
        .where((key) => key.startsWith(_legacyPrefix))
        .toList();
    for (final key in legacy) {
      prefs.remove(key);
    }
    _value = prefs.getBool(_key) ?? false;
  }

  /// Whether muted chats are excluded from every folder tab's unread-chat
  /// badge. Defaults to false (muted chats count), the historical behavior.
  bool get hidesMutedUnread => _value;

  /// Remembers the choice app-wide and notifies listeners so the chat list
  /// re-counts every folder badge without waiting for a server update.
  Future<void> setHidesMutedUnread(bool value) async {
    if (_value == value) return;
    _value = value;
    notifyListeners();
    if (value) {
      await _prefs?.setBool(_key, true);
    } else {
      await _prefs?.remove(_key);
    }
  }

  @visibleForTesting
  void clearForTesting() {
    _value = false;
    _prefs = null;
  }
}
