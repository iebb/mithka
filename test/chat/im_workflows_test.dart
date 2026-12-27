import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mithka/chat/chat_view_model.dart';
import 'package:mithka/chat/links_search/chat_message_search_controller.dart';
import 'package:mithka/chat/links_search/chat_search_query.dart';
import 'package:mithka/chat/media/screenshot_stitch.dart';
import 'package:mithka/chat/messages/forward_options.dart';
import 'package:mithka/notifications/notification_settings_payload.dart';
import 'package:mithka/platform/image_text_recognition.dart';
import 'package:mithka/tdlib/td_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('photo, video and combined media have separate TDLib filters', () {
    for (final entry in {
      'photo': 'Photo',
      'image': 'Photo',
      'video': 'Video',
      'media': 'PhotoAndVideo',
    }.entries) {
      expect(
        parseChatSearchQuery('has:${entry.key}').filter?.tdlibFilter,
        'searchMessagesFilter${entry.value}',
      );
    }
  });
  test('date bounds use local midnight and reject impossible dates', () {
    final date = MessageDateQuery.parse(
      'hello after:2024-02-29 before:2024-03-01',
    );
    expect(date.text, 'hello');
    expect(date.minDate, DateTime(2024, 2, 29).millisecondsSinceEpoch ~/ 1000);
    expect(date.maxDate, DateTime(2024, 3).millisecondsSinceEpoch ~/ 1000 - 1);
    expect(date.contains(date.minDate), isTrue);
    expect(date.contains(date.maxDate + 1), isFalse);
    expect(
      MessageDateQuery.parse('before:2025-02-29').text,
      'before:2025-02-29',
    );
    expect(
      MessageDateQuery.parse('before:2026-02-03 after:2026-02-04').emptyRange,
      isTrue,
    );
  });

  test(
    'OCR combines words on one line before classifying sensitive regions',
    () {
      final lines = ImageTextRecognition.parseTsv(
        '5\t1\t1\t1\t1\t1\t5\t10\t20\t20\t95\t+81\n'
        '5\t1\t1\t1\t1\t2\t25\t10\t55\t20\t94\t90-1234-5678\n'
        '5\t1\t1\t1\t2\t1\t8\t40\t22\t10\t92\tHello',
        100,
        100,
      );
      expect(lines, hasLength(2));
      expect(lines.first.bounds, const Rect.fromLTRB(.05, .1, .8, .3));
      expect(ImageTextRecognition.isSensitive(lines.first.text), isTrue);
      expect(ImageTextRecognition.isSensitive(lines.last.text), isFalse);
      expect(
        ImageTextRecognition.isSensitive('mail name+work@example.org'),
        isTrue,
      );
      expect(ImageTextRecognition.isSensitive('１２３４５６７８９'), isTrue);
    },
  );
  test('long screenshot preserves every row and rejects flat seams', () {
    final dir = Directory.systemTemp.createTempSync('mithka-stitch-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final paths = <String>[];
    for (final start in [0, 37, 74]) {
      final frame = img.Image(width: 96, height: 64);
      for (final p in frame) {
        p.setRgb(p.y + start, p.x, 11);
      }
      final file = File('${dir.path}/$start.png')
        ..writeAsBytesSync(img.encodePng(frame));
      paths.add(file.path);
    }
    final output = File('${dir.path}/out.png');
    stitchScreenshots((sources: paths, output: output.path));
    final joined = img.decodePng(output.readAsBytesSync())!;
    expect(joined.height, 138);
    for (final p in joined) {
      expect(p.r, p.y);
    }
    final blank = img.Image(width: 96, height: 64);
    expect(screenshotOverlap(blank, blank), 0);
    expect(
      () => stitchScreenshots((
        sources: paths.reversed.toList(),
        output: output.path,
      )),
      throwsFormatException,
    );
  });
  test(
    'muting preserves sound and changing sound preserves mute and preview settings',
    () async {
      var settings = <String, dynamic>{
        '@type': 'chatNotificationSettings',
        'use_default_sound': false,
        'sound_id': 27,
        'show_preview': false,
      };
      Future<Map<String, dynamic>> query(Map<String, dynamic> req) async {
        if (req['@type'] == 'getChat') {
          return {'notification_settings': settings};
        }
        settings = req['notification_settings'] as Map<String, dynamic>;
        return {'@type': 'ok'};
      }

      await patchChatNotifications(query, 23, muteFor: 90);
      expect(settings['sound_id'], 27);
      await patchChatNotifications(query, 23, soundId: 42);
      expect(settings['mute_for'], 90);
      expect(settings['sound_id'], 42);
      await patchChatNotifications(query, 23, inheritSound: true);
      expect(settings['use_default_sound'], true);
      expect(settings['show_preview'], false);
    },
  );
  group('TDLib calls', () {
    final requests = <Map<String, dynamic>>[];
    var protected = false;
    setUpAll(() {
      TdClient.shared.configureProxy(
        TdClientProxyTransport(
          accountSlot: 0,
          accountUserId: 7,
          query: (request) async {
            requests.add(request);
            return switch (request['@type']) {
              'getMe' => {'@type': 'user', 'id': 7},
              'createPrivateChat' => {'@type': 'chat', 'id': 7},
              'getChat' => {
                '@type': 'chat',
                'has_protected_content': protected,
              },
              'getMessageProperties' => {'can_be_forwarded': true},
              'forwardMessages' => {
                '@type': 'messages',
                'messages': [
                  {'id': 33},
                ],
              },
              'getChatMessageByDate' => {'@type': 'message', 'id': 88},
              'searchChatMessages' => {
                '@type': 'foundChatMessages',
                'messages': [],
              },
              _ => {'@type': 'ok'},
            };
          },
          send: (_) async {},
          updates: const Stream.empty(),
        ),
      );
    });
    tearDownAll(TdClient.shared.closeProxy);
    setUp(() {
      requests.clear();
      protected = false;
    });
    testWidgets('scoped search anchors at the final included second', (
      tester,
    ) async {
      final search = ChatMessageSearchController(chatId: 42);
      addTearDown(search.dispose);
      search.open(initialQuery: 'receipt before:2026-04-02');
      search.setFilter(ChatSearchFilter.videos);
      await tester.pump(const Duration(milliseconds: 320));
      final anchor = requests.firstWhere(
        (r) => r['@type'] == 'getChatMessageByDate',
      );
      expect(
        anchor['date'],
        DateTime(2026, 4, 2).millisecondsSinceEpoch ~/ 1000 - 1,
      );
      final req = requests.firstWhere(
        (r) => r['@type'] == 'searchChatMessages',
      );
      expect(req['from_message_id'], 88);
      expect(req['filter'], {'@type': 'searchMessagesFilterVideo'});
      expect(req['query'], 'receipt');
    });
    test(
      'a reminder is scheduled to self and respects changed protection',
      () async {
        final vm = ChatViewModel(
          chatId: 42,
          title: 'Source',
          markReadOnOpen: false,
        );
        addTearDown(vm.dispose);
        final when = DateTime.now().add(const Duration(hours: 1));
        await vm.scheduleReminder(55, when);
        final sent = requests.singleWhere(
          (r) => r['@type'] == 'forwardMessages',
        );
        expect(sent['chat_id'], 7);
        expect(sent['from_chat_id'], 42);
        expect(sent['message_ids'], [55]);
        expect(
          sent['options']['scheduling_state']['send_date'],
          when.millisecondsSinceEpoch ~/ 1000,
        );
        protected = true;
        await expectLater(
          vm.scheduleReminder(56, when),
          throwsA(isA<ForwardBlockedException>()),
        );
        expect(
          requests.where((r) => r['@type'] == 'forwardMessages'),
          hasLength(1),
        );
      },
    );
  });
}
