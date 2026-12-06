//
//  last_folder_launch_test.dart
//
//  The list only reopens the folder the reader left when the reader turned
//  "open last folder on launch" on; otherwise every cold launch lands on the
//  first tab, while a rebuild inside one session still keeps the choice.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/chat_list_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _slotKey = 'mithka.chatListFolder.v1.slot0';
const _epochKey = '$_slotKey.epoch';

Map<String, dynamic> _foldersUpdate({int mainPosition = 0}) => {
  '@type': 'updateChatFolders',
  'chat_folders': [
    {'id': 7, 'title': 'A'},
    {'id': 8, 'title': 'B'},
  ],
  'main_chat_list_position': mainPosition,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the setting is off by default and a cold launch opens the first tab',
    () async {
      SharedPreferences.setMockInitialValues({
        _slotKey: 8,
        // A different process wrote this choice.
        _epochKey: -1,
      });
      final model = ChatListViewModel(selectFirstFilterOnLoad: true);
      addTearDown(model.dispose);
      await model.restoreRememberedFolderForTesting();
      model.applyUpdateForTesting(_foldersUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(model.selectedFilter.isAll, isTrue);
      expect(model.selectedFilter.folderId, isNull);
    },
  );

  test(
    'turning the setting on restores the folder the last session left',
    () async {
      SharedPreferences.setMockInitialValues({
        _slotKey: 8,
        _epochKey: -1,
        'restoreLastFolderOnLaunch': true,
      });
      final model = ChatListViewModel(selectFirstFilterOnLoad: true);
      addTearDown(model.dispose);
      await model.restoreRememberedFolderForTesting();
      model.applyUpdateForTesting(_foldersUpdate());
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(model.selectedFilter.folderId, 8);
    },
  );

  test(
    'choosing All is remembered too, not treated as "nothing saved"',
    () async {
      SharedPreferences.setMockInitialValues({
        // -1 records the explicit All choice; folder ids are positive.
        _slotKey: -1,
        _epochKey: -1,
        'restoreLastFolderOnLaunch': true,
      });
      final model = ChatListViewModel(selectFirstFilterOnLoad: true);
      addTearDown(model.dispose);
      await model.restoreRememberedFolderForTesting();
      // All sits after the two folders, so "first tab" would be folder 7.
      model.applyUpdateForTesting(_foldersUpdate(mainPosition: 2));
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(model.selectedFilter.isAll, isTrue);
    },
  );

  test('a folder picked in this session survives a rebuilt list', () async {
    SharedPreferences.setMockInitialValues(const {});
    final first = ChatListViewModel(selectFirstFilterOnLoad: true);
    addTearDown(first.dispose);
    first.applyUpdateForTesting(_foldersUpdate());
    first.selectFilter(first.filters.firstWhere((f) => f.folderId == 8));
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final rebuilt = ChatListViewModel(selectFirstFilterOnLoad: true);
    addTearDown(rebuilt.dispose);
    await rebuilt.restoreRememberedFolderForTesting();
    rebuilt.applyUpdateForTesting(_foldersUpdate());
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(rebuilt.selectedFilter.folderId, 8);
  });
}
