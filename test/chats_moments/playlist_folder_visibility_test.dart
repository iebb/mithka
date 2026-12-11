//
//  playlist_folder_visibility_test.dart
//
//  The music library keeps every playlist in a dedicated `_Playlist` folder.
//  That folder is plumbing: hidden from the chat list's tabs by default, and
//  brought back by the switch in Features without waiting for a server update.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:mithka/chats/playlist_folder_visibility.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:mithka/settings/privacy_security/safety_notice_controller.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _foldersUpdate() => {
  '@type': 'updateChatFolders',
  'chat_folders': [
    {'id': 7, 'title': 'Work'},
    {'id': 8, 'title': '_Playlist'},
    {'id': 9, 'title': 'Family'},
  ],
  'main_chat_list_position': 0,
};

/// A playlist chat moving inside its folder — the update that used to
/// resurrect the hidden tab between snapshots.
Map<String, dynamic> _positionUpdate(int chatId, int folderId) => {
  '@type': 'updateChatPosition',
  'chat_id': chatId,
  'position': {
    'list': {'@type': 'chatListFolder', 'chat_folder_id': folderId},
    'order': 100,
    'is_pinned': false,
  },
};

Future<ChatListViewModel> _model() async {
  final model = ChatListViewModel(selectFirstFilterOnLoad: true);
  addTearDown(model.dispose);
  model.applyUpdateForTesting(_foldersUpdate());
  await Future<void>.delayed(const Duration(milliseconds: 80));
  return model;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
    PlaylistFolderVisibility.shared.hidden = true;
  });

  test('a fresh install hides the playlist folder', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = PlaylistFolderVisibility()..initialize(prefs);
    expect(store.hidden, isTrue);
  });

  test('the tab strip drops the playlist folder while it is hidden', () async {
    final model = await _model();
    expect(model.filters.map((f) => f.title), isNot(contains('_Playlist')));
    expect(model.filters.map((f) => f.title), contains('Work'));
    expect(model.filters.map((f) => f.title), contains('Family'));
  });

  test('turning the switch off brings the folder back', () async {
    final prefs = await SharedPreferences.getInstance();
    PlaylistFolderVisibility.shared.initialize(prefs);
    final model = await _model();
    expect(model.filters.map((f) => f.title), isNot(contains('_Playlist')));

    PlaylistFolderVisibility.shared.hidden = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      model.filters.map((f) => f.title),
      contains('_Playlist'),
      reason: 'the strip rebuilds from the cached update, not a new snapshot',
    );
    expect(prefs.getBool(PlaylistFolderVisibility.key), isFalse);

    PlaylistFolderVisibility.shared.hidden = true;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(model.filters.map((f) => f.title), isNot(contains('_Playlist')));
  });

  test('a stored choice survives a restart', () async {
    SharedPreferences.setMockInitialValues({
      PlaylistFolderVisibility.key: false,
    });
    final prefs = await SharedPreferences.getInstance();
    final store = PlaylistFolderVisibility()..initialize(prefs);
    expect(store.hidden, isFalse);
  });

  test(
    'a position update cannot resurrect the hidden playlist folder',
    () async {
      final queries = <Map<String, dynamic>>[];
      final model = ChatListViewModel(
        selectFirstFilterOnLoad: true,
        queryForTesting: (request) async {
          queries.add(request);
          if (request['@type'] == 'getChatFolder') {
            return {'@type': 'chatFolder', 'id': 8, 'title': '_Playlist'};
          }
          return {'@type': 'ok'};
        },
      );
      addTearDown(model.dispose);
      model.applyUpdateForTesting(_foldersUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.filters.map((f) => f.folderId), isNot(contains(8)));

      // Every playlist chat that moves sends this update; none of them may put
      // the tab back, and a classified id needs no getChatFolder round trip.
      model.applyUpdateForTesting(_positionUpdate(555, 8));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(
        model.filters.map((f) => f.folderId),
        isNot(contains(8)),
        reason: 'the hidden tab must not come back between snapshots',
      );
      expect(queries.where((q) => q['@type'] == 'getChatFolder'), isEmpty);
    },
  );

  test(
    'a placeholder resolved as the playlist folder is taken back down',
    () async {
      final model = ChatListViewModel(
        selectFirstFilterOnLoad: true,
        queryForTesting: (request) async {
          if (request['@type'] == 'getChatFolder') {
            return {'@type': 'chatFolder', 'id': 8, 'title': '_Playlist'};
          }
          return {'@type': 'ok'};
        },
      );
      addTearDown(model.dispose);
      // No snapshot has classified the folder yet: the position update raises a
      // placeholder, and the resolution must remove it instead of naming it.
      model.applyUpdateForTesting(_positionUpdate(555, 8));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.filters.map((f) => f.folderId), isNot(contains(8)));

      model.applyUpdateForTesting(_foldersUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.filters.map((f) => f.folderId), isNot(contains(8)));
    },
  );

  test(
    'with the switch off a position update still names the folder',
    () async {
      PlaylistFolderVisibility.shared.hidden = false;
      final model = ChatListViewModel(
        selectFirstFilterOnLoad: true,
        queryForTesting: (request) async {
          if (request['@type'] == 'getChatFolder') {
            return {'@type': 'chatFolder', 'id': 8, 'title': '_Playlist'};
          }
          return {'@type': 'ok'};
        },
      );
      addTearDown(model.dispose);
      model.applyUpdateForTesting(_positionUpdate(555, 8));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.filters.map((f) => f.title), contains('_Playlist'));
    },
  );

  testWidgets('the folder-settings switch reads and writes the store', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    final safety = SafetyNoticeController(prefs);
    final store = PlaylistFolderVisibility()..initialize(prefs);
    addTearDown(theme.dispose);
    addTearDown(safety.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<SafetyNoticeController>.value(value: safety),
          ChangeNotifierProvider<PlaylistFolderVisibility>.value(value: store),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const ChatListAppearanceSettingsView(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = AppStrings.t(AppStringKeys.featureHidePlaylistFolder);
    final row = find.ancestor(
      of: find.text(title),
      matching: find.byType(SettingsSwitchRow),
    );
    final toggle = find.descendant(of: row, matching: find.byType(AppSwitch));
    expect(find.text(title), findsOneWidget);
    expect(tester.widget<AppSwitch>(toggle).value, isTrue);

    // The row is the press surface; the switch itself is decoration.
    await tester.ensureVisible(find.text(title));
    await tester.pumpAndSettle();
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(store.hidden, isFalse);
    expect(prefs.getBool(PlaylistFolderVisibility.key), isFalse);
    expect(tester.widget<AppSwitch>(toggle).value, isFalse);
  });
}
