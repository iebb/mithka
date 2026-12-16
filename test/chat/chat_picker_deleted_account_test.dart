//
//  chat_picker_deleted_account_test.dart
//
//  A forward/share picker leaves out chats whose peer is a deleted account:
//  nothing can be sent to them, so the reference client keeps them out of its
//  pickers too.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_picker_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _liveChatId = 42;
const _deletedChatId = 45;

Map<String, dynamic> _chatJson(int chatId) => {
  '@type': 'chat',
  'id': chatId,
  'title': chatId == _deletedChatId ? '' : 'Inbox friend',
  'type': {'@type': 'chatTypePrivate', 'user_id': chatId},
  'permissions': {'can_send_basic_messages': true},
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': '${999999 - chatId}',
      'is_pinned': false,
    },
  ],
};

class _FakeBindings implements TdBindings {
  int _nextClientId = 300;

  @override
  int createClientId() => _nextClientId++;

  @override
  void send(int clientId, String request) {
    jsonDecode(request);
  }

  @override
  void importSessionString(String sessionString, String destinationPath) {
    File(destinationPath).writeAsBytesSync(Uint8List.fromList(const [1]));
  }

  @override
  bool get supportsSessionStringBackup => false;

  @override
  bool get supportsTransferBoost => false;

  @override
  String? receive(double timeout) => throw UnimplementedError();

  @override
  Object? receiveJson(double timeout) => throw UnimplementedError();

  @override
  String? execute(String request) => throw UnimplementedError();

  @override
  String exportSessionString(
    String sourcePath, {
    required int apiId,
    required bool testMode,
    required int userId,
  }) => throw UnimplementedError();

  @override
  void configureTransferBoost({
    required int downloadChunkSize,
    required int downloadParallelism,
    required int uploadChunkSize,
    required int uploadParallelism,
  }) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late TdClient client;
  late int slot;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('mithka-picker-deleted');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    client = TdClient.shared;
    client.prepareForTesting(
      prefs: prefs,
      supportDir: supportDir.path,
      bindings: _FakeBindings(),
      queryOverride: (request, _) async {
        switch (request['@type']) {
          case 'loadChats':
            return {'@type': 'ok'};
          case 'getChats':
            return {
              '@type': 'chats',
              'total_count': 2,
              'chat_ids': const [_liveChatId, _deletedChatId],
            };
          case 'getChat':
            return _chatJson(request['chat_id'] as int);
          case 'getContacts':
            return {
              '@type': 'users',
              'total_count': 0,
              'user_ids': const <int>[],
            };
          default:
            return {'@type': 'ok'};
        }
      },
    );
    slot = client.addSlot();
    client.setActive(slot);
  });

  tearDownAll(() async {
    await client.closeProxy();
    await supportDir.delete(recursive: true);
  });

  late ThemeController theme;
  late TranslationController translation;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    theme = ThemeController(await SharedPreferences.getInstance());
    translation = TranslationController(await SharedPreferences.getInstance());
    client.clearChatFoldersForTesting();
  });

  tearDown(() {
    theme.dispose();
    translation.dispose();
  });

  testWidgets('the picker leaves out a deleted account chat', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<TranslationController>.value(
            value: translation,
          ),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(
            extensions: [AppColors.light],
            platform: TargetPlatform.iOS,
          ),
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SizedBox.shrink(),
        ),
      ),
    );
    unawaited(
      navigatorKey.currentState!.push<Object?>(
        MaterialPageRoute(builder: (_) => ChatPickerView(accountSlot: slot)),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Inbox friend'), findsOneWidget);
    expect(find.text('Deleted Account'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  });
}
