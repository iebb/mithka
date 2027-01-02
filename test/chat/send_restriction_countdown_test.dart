import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/composer/send_restriction_countdown.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = -1009001;
const _supergroupId = 9001;

Map<String, dynamic> _permissions({bool canSend = true}) => {
  '@type': 'chatPermissions',
  'can_send_basic_messages': canSend,
  'can_send_voice_notes': canSend,
  'can_create_topics': false,
};

Map<String, dynamic> _restricted(int untilDate) => {
  '@type': 'chatMemberStatusRestricted',
  'is_member': true,
  'restricted_until_date': untilDate,
  'permissions': _permissions(canSend: false),
};

Map<String, dynamic> _supergroup(Map<String, dynamic> status) => {
  '@type': 'supergroup',
  'id': _supergroupId,
  'is_channel': false,
  'is_forum': false,
  'is_direct_messages_group': false,
  'status': status,
};

int _nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  var basic = false;
  var status = <String, dynamic>{'@type': 'chatMemberStatusMember'};

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppStrings.ensureLoaded(const Locale('en'));
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getChat' => {
            '@type': 'chat',
            'id': _chatId,
            'title': 'Group',
            'type': basic
                ? {'@type': 'chatTypeBasicGroup', 'basic_group_id': 12}
                : {
                    '@type': 'chatTypeSupergroup',
                    'supergroup_id': _supergroupId,
                    'is_channel': false,
                  },
            'permissions': _permissions(),
            'unread_count': 0,
            'last_read_inbox_message_id': 0,
            'last_read_outbox_message_id': 0,
          },
          'getBasicGroup' => {
            '@type': 'basicGroup',
            'id': 12,
            'status': status,
          },
          'getSupergroup' => _supergroup(status),
          'getSupergroupFullInfo' => {
            '@type': 'supergroupFullInfo',
            'member_count': 4,
          },
          'getChatHistory' => {
            '@type': 'messages',
            'total_count': 0,
            'messages': <Map<String, dynamic>>[],
          },
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Me'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  Future<ChatViewModel> openChat() async {
    final vm = ChatViewModel(
      chatId: _chatId,
      title: 'Group',
      markReadOnOpen: false,
    );
    addTearDown(vm.dispose);
    vm.onAppear();
    for (var i = 0; i < 100 && !vm.initialLoaded; i++) {
      await pumpEventQueue();
    }
    expect(vm.initialLoaded, isTrue);
    return vm;
  }

  group('formatSendRestrictionRemaining', () {
    test('counts minutes, hours and days down to the second', () {
      expect(formatSendRestrictionRemaining(-5), '0:00');
      expect(formatSendRestrictionRemaining(9 * 60 + 41), '9:41');
      expect(formatSendRestrictionRemaining(3 * 3600 + 9 * 60 + 41), '3:09:41');
      expect(
        formatSendRestrictionRemaining(2 * 86400 + 3 * 3600 + 5),
        '2d 03:00:05',
      );
    });
  });

  group('send restriction state', () {
    test('a timed mute blocks sending and keeps its end time', () async {
      final until = _nowSeconds() + 600;
      status = _restricted(until);
      final vm = await openChat();

      expect(vm.canSendMessages, isFalse);
      expect(vm.canSendVoiceNotes, isFalse);
      expect(vm.sendRestrictedUntilDate, until);
      expect(vm.sendDisabledReason, 'You are muted');
    });

    test('live supergroup updates mute and unmute the open chat', () async {
      status = {'@type': 'chatMemberStatusMember'};
      final vm = await openChat();
      expect(vm.canSendMessages, isTrue);

      final until = _nowSeconds() + 600;
      updates.add({
        '@type': 'updateSupergroup',
        'supergroup': _supergroup(_restricted(until)),
      });
      await pumpEventQueue();
      expect(vm.canSendMessages, isFalse);
      expect(vm.sendRestrictedUntilDate, until);

      updates.add({
        '@type': 'updateSupergroup',
        'supergroup': _supergroup({'@type': 'chatMemberStatusMember'}),
      });
      await pumpEventQueue();
      expect(vm.canSendMessages, isTrue);
      expect(vm.canSendVoiceNotes, isTrue);
      expect(vm.sendRestrictedUntilDate, 0);
      expect(vm.sendDisabledReason, isEmpty);
    });

    test('chat-wide permission changes apply to an ordinary member', () async {
      status = {'@type': 'chatMemberStatusMember'};
      final vm = await openChat();

      updates.add({
        '@type': 'updateChatPermissions',
        'chat_id': _chatId,
        'permissions': _permissions(canSend: false),
      });
      await pumpEventQueue();
      expect(vm.canSendMessages, isFalse);
      expect(vm.sendRestrictedUntilDate, 0);
      expect(vm.sendDisabledReason, 'All members are muted');

      updates.add({
        '@type': 'updateChatPermissions',
        'chat_id': _chatId,
        'permissions': _permissions(),
      });
      await pumpEventQueue();
      expect(vm.canSendMessages, isTrue);
    });

    test('voice follows the current role across chat refreshes', () async {
      status = {'@type': 'chatMemberStatusAdministrator'};
      final vm = await openChat();
      final noVoice = {..._permissions(), 'can_send_voice_notes': false};
      updates.add({
        '@type': 'updateChatPermissions',
        'chat_id': _chatId,
        'permissions': noVoice,
      });
      await pumpEventQueue();
      expect(vm.canSendVoiceNotes, isTrue);

      Future<void> role(String name) async {
        updates.add({
          '@type': 'updateSupergroup',
          'supergroup': _supergroup({'@type': 'chatMemberStatus$name'}),
        });
        await pumpEventQueue();
      }

      await role('Member');
      expect(vm.canSendMessages, isTrue);
      expect(vm.canSendVoiceNotes, isFalse);
      await role('Creator');
      expect(vm.canSendVoiceNotes, isTrue);
      updates.add({
        '@type': 'updateChat',
        'chat': {'id': _chatId, 'permissions': noVoice},
      });
      await pumpEventQueue();
      expect(vm.canSendVoiceNotes, isTrue);
    });

    test('a basic group promotion restores the microphone', () async {
      basic = true;
      addTearDown(() => basic = false);
      status = {'@type': 'chatMemberStatusMember'};
      final vm = await openChat();
      updates.add({
        '@type': 'updateChatPermissions',
        'chat_id': _chatId,
        'permissions': {..._permissions(), 'can_send_voice_notes': false},
      });
      await pumpEventQueue();
      expect(vm.canSendVoiceNotes, isFalse);
      updates.add({
        '@type': 'updateBasicGroup',
        'basic_group': {
          'id': 12,
          'status': {'@type': 'chatMemberStatusAdministrator'},
        },
      });
      await pumpEventQueue();
      expect(vm.canSendVoiceNotes, isTrue);
    });

    test('channel admins need posting rights to record', () async {
      status = {'@type': 'chatMemberStatusMember'};
      final vm = await openChat();
      vm.isChannel = true;
      for (final allowed in [false, true]) {
        updates.add({
          '@type': 'updateSupergroup',
          'supergroup': {
            ..._supergroup({
              '@type': 'chatMemberStatusAdministrator',
              'rights': {'can_post_messages': allowed},
            }),
            'is_channel': true,
          },
        });
        await pumpEventQueue();
        expect(vm.canSendVoiceNotes, allowed);
      }
    });

    test('chat refresh cannot lift an individual voice restriction', () async {
      status = {
        ..._restricted(0),
        'permissions': {..._permissions(), 'can_send_voice_notes': false},
      };
      final vm = await openChat();
      updates.add({
        '@type': 'updateChat',
        'chat': {'id': _chatId, 'permissions': _permissions()},
      });
      await pumpEventQueue();
      expect(vm.canSendMessages, isTrue);
      expect(vm.canSendVoiceNotes, isFalse);
    });

    test('refreshing after expiry unlocks the composer', () async {
      status = _restricted(_nowSeconds() + 1);
      final vm = await openChat();
      expect(vm.canSendMessages, isFalse);

      status = {'@type': 'chatMemberStatusMember'};
      await vm.refreshSendRestriction();
      expect(vm.canSendMessages, isTrue);
      expect(vm.sendRestrictedUntilDate, 0);
    });
  });

  testWidgets('the countdown ticks and reports its expiry once', (
    tester,
  ) async {
    var now = DateTime.fromMillisecondsSinceEpoch(1000000 * 1000);
    var expiries = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SendRestrictionCountdown(
          reason: 'You are muted',
          untilDate: 1000000 + 581,
          now: () => now,
          onExpired: () => expiries++,
        ),
      ),
    );
    expect(find.text('Muted by admins · 9:41 left'), findsOneWidget);

    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Muted by admins · 9:40 left'), findsOneWidget);

    now = now.add(const Duration(seconds: 580));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('You are muted'), findsOneWidget);
    expect(expiries, 1);

    await tester.pump(const Duration(seconds: 3));
    expect(expiries, 1);
  });
}
