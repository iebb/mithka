//
//  playlist_folder_visibility.dart
//
//  功能: whether the chat list shows the folder the music library stores its
//  playlists in.
//
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Visibility of the music library's `_Playlist` folder in the chat list.
///
/// Every playlist is a Telegram chat, and the library keeps them all inside one
/// dedicated folder. That folder is plumbing the reader never asked for, so it
/// is hidden from the tab strip by default; the switch in Features brings it
/// back for anyone who wants to reach the playlists from there.
///
/// A store rather than a field on the theme controller: the chat list model
/// builds its tabs outside the widget tree and has to hear about the change to
/// rebuild them, the same way it hears about the local folder order.
class PlaylistFolderVisibility extends ChangeNotifier {
  PlaylistFolderVisibility();

  /// The app-wide store; the chat list model and the settings page share it.
  static final PlaylistFolderVisibility shared = PlaylistFolderVisibility();

  static const String key = 'hidePlaylistFolder';

  SharedPreferences? _prefs;
  bool _hidden = true;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    final value = prefs.getBool(key) ?? true;
    if (_hidden == value) return;
    _hidden = value;
    // Changed in another window.
    notifyListeners();
  }

  bool get hidden => _hidden;

  set hidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    _prefs?.setBool(key, value);
    notifyListeners();
  }
}
