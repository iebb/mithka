import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/custom_emoji.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/vip_badge.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/moments/moments_view.dart';
import 'package:mithka/profile/profile_header_background.dart';
import 'package:mithka/tdlib/td_bindings.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

const _channelId = -1000000000500;

Map<String, dynamic> _text(int id, int date, String text) => {
  '@type': 'message',
  'id': id,
  'chat_id': _channelId,
  'date': date,
  'is_outgoing': false,
  'is_channel_post': true,
  'sender_id': {'@type': 'messageSenderChat', 'chat_id': _channelId},
  'content': {
    '@type': 'messageText',
    'text': {
      '@type': 'formattedText',
      'text': text,
      'entities': <Map<String, dynamic>>[],
    },
  },
};

Map<String, dynamic> _photo(int id, int date) => {
  '@type': 'message',
  'id': id,
  'chat_id': _channelId,
  'date': date,
  'is_outgoing': false,
  'is_channel_post': true,
  'media_album_id': 77,
  'sender_id': {'@type': 'messageSenderChat', 'chat_id': _channelId},
  'content': {
    '@type': 'messagePhoto',
    'photo': {
      '@type': 'photo',
      'sizes': [
        {
          '@type': 'photoSize',
          'type': 'x',
          'width': 800,
          'height': 600,
          'photo': {'@type': 'file', 'id': 900 + id, 'size': 0},
        },
      ],
    },
    'caption': {
      '@type': 'formattedText',
      'text': '',
      'entities': <Map<String, dynamic>>[],
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late List<Map<String, dynamic>> requests;
  late List<Map<String, dynamic>> history;
  late Map<String, dynamic> me;
  var firstPageServed = false;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>, int)? report;
  Iterable<Map<String, dynamic>> reads() =>
      requests.where((r) => r['@type'] == 'readMithkaNewsFeed');
  Future<Map<String, dynamic>> Function(Map<String, dynamic>, int)? news;
  Future<Map<String, dynamic>> Function(int)? lookup;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>, int)?
  historyOverride;
  Future<Map<String, dynamic>> Function(int)? recommendedOverride;

  setUpAll(() async {
    final visibility = VisibilityDetectorController.instance;
    final interval = visibility.updateInterval;
    visibility.updateInterval = Duration.zero;
    addTearDown(() => visibility.updateInterval = interval);
    supportDir = await Directory.systemTemp.createTemp('mithka-channel-feed');
    addTearDown(() {
      if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
    });
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final bindings = _FakeBindings();
    TdClient.shared.prepareForTesting(
      prefs: prefs,
      supportDir: supportDir.path,
      bindings: bindings,
      queryOverride: (request, clientId) async {
        requests.add(Map<String, dynamic>.from(request));
        switch (request['@type']) {
          case 'readMithkaNewsFeed':
            return report?.call(request, clientId) ??
                Future.value({'@type': 'ok'});
          case 'getMithkaNewsFeed':
            return news?.call(request, clientId) ??
                Future.value({
                  '@type': 'mithkaNewsFeed',
                  'messages': [],
                  'next_offset': '',
                });
          case 'getRecommendedChats':
            return recommendedOverride?.call(clientId) ??
                Future.value({'@type': 'chats', 'chat_ids': const <int>[]});
          case 'getChat':
            if (lookup != null) return lookup!(request['chat_id'] as int);
            return {
              '@type': 'chat',
              'id': request['chat_id'],
              'title': 'Bakery Oven',
              'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
            };
          case 'getChatHistory':
            if (historyOverride != null) {
              return historyOverride!(request, clientId);
            }
            final from = request['from_message_id'] as int;
            final newestFirst = history.reversed.toList();
            // An uncached channel: TDLib's first page is the last message.
            if (!firstPageServed) {
              firstPageServed = true;
              return {
                '@type': 'messages',
                'messages': newestFirst.take(1).toList(),
              };
            }
            return {
              '@type': 'messages',
              'messages': newestFirst
                  .where((m) => from == 0 || (m['id'] as int) <= from)
                  .take(request['limit'] as int)
                  .toList(),
            };
          case 'getMe':
            return me;
          case 'getChatMember':
            return {
              '@type': 'chatMember',
              'status': {'@type': 'chatMemberStatusMember'},
            };
          case 'getMessageProperties':
            return {
              '@type': 'messageProperties',
              'can_get_message_thread': false,
            };
        }
        return {'@type': 'ok'};
      },
    );
    final slot = TdClient.shared.addSlot();
    final clientId = TdClient.shared.clientId(slot);
    TdClient.shared.debugSetActiveAccountForTesting(slot, clientId ?? 0);
  });

  setUp(() {
    requests = [];
    lookup = null;
    news = null;
    report = null;
    historyOverride = null;
    recommendedOverride = null;
    me = {'@type': 'user', 'id': 42, 'first_name': 'Me'};
    firstPageServed = false;
    history = [
      _text(1, 1000, 'Recent meals'),
      for (var id = 2; id <= 5; id++) _photo(id, 1001),
      _text(6, 2000, 'Tonight'),
    ];
  });

  Future<void> openFeed(
    WidgetTester tester, {
    required bool forYou,
    double height = 4000,
    ValueNotifier<bool>? visible,
    PageStorageBucket? storage,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = Size(800, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: visible == null
              ? ChannelMomentsView(forYou: forYou, historyStorage: storage)
              : ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, on, child) => Offstage(
                    offstage: !on,
                    child: TickerMode(enabled: on, child: child!),
                  ),
                  child: ChannelMomentsView(
                    forYou: forYou,
                    historyStorage: storage,
                  ),
                ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  const missingId = _channelId - 1;
  Map<String, dynamic> chat(int id) => {
    '@type': 'chat',
    'id': id,
    'title': 'Channel',
    'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
  };
  Map<String, dynamic> missing(int id) => {
    ..._text(id, 100, 'Missing $id'),
    'chat_id': '$missingId',
    'sender_id': {'@type': 'messageSenderChat', 'chat_id': missingId},
  };
  Iterable<int> shown(WidgetTester tester) => tester
      .widgetList<ChannelPostRow>(find.byType(ChannelPostRow))
      .map((row) => row.post.message.id);

  for (final forYou in [false, true]) {
    final feed = forYou ? 'For You' : 'Following';
    testWidgets(
      '$feed keeps healthy posts and retries only missing chats',
      (tester) async {
        var failed = true;
        final ids = <int>[];
        lookup = (id) async {
          ids.add(id);
          if (id == missingId && failed) {
            return {'@type': 'error', 'code': 404, 'message': 'private detail'};
          }
          return chat(id);
        };
        var pages = 0;
        news = (request, _) async {
          return {
            '@type': 'mithkaNewsFeed',
            'messages': ++pages == 1
                ? [missing(3), _text(1, 200, 'Healthy'), missing(2)]
                : [],
          };
        };
        await openFeed(tester, forYou: forYou);
        expect(
          find.byKey(const ValueKey('moments-composer-header')),
          forYou ? findsNothing : findsOneWidget,
        );
        expect(shown(tester), [1]);
        expect(find.textContaining('Retry'), findsOneWidget);
        expect(ids.where((id) => id == missingId), hasLength(1));
        failed = false;
        await tester.tap(find.textContaining('Retry'));
        await tester.pumpAndSettle();
        expect(shown(tester), [3, 1, 2]);
        expect(find.textContaining('Retry'), findsNothing);
        expect(ids.where((id) => id == missingId), hasLength(2));
        expect(ids.where((id) => id == _channelId), hasLength(1));
        expect(pages, forYou ? 2 : 1);
        final calls = requests.where((r) => r['@type'] == 'getMithkaNewsFeed');
        expect(
          calls.every(
            (r) =>
                r['for_you'] == forYou && r['offset'] == '' && r['limit'] == 30,
          ),
          isTrue,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 5));
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.windows,
      }),
    );

    testWidgets('$feed refresh repairs retained posts from the same channel', (
      tester,
    ) async {
      var refreshed = false;
      var page = 0;
      var lookups = 0;
      lookup = (id) async {
        if (id == missingId) {
          lookups++;
          if (!refreshed) throw TimeoutException('offline');
        }
        return chat(id);
      };
      news = (request, _) async {
        final head = _text(4, 400, 'Overlap');
        if (refreshed) {
          return {
            'messages': page++ == 0 ? [missing(5), head] : [],
            'next_offset': forYou ? '' : 'older',
          };
        }
        if (page++ == 0) {
          return {
            'messages': [head],
            'next_offset': forYou ? '' : 'older',
          };
        }
        return {
          'messages': page == 2 ? [missing(2)] : [],
        };
      };
      await openFeed(tester, forYou: forYou);
      expect(shown(tester), [4]);
      expect(find.textContaining('Retry'), findsOneWidget);
      refreshed = true;
      page = 0;
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      await tester.pumpAndSettle();
      expect(shown(tester), [5, 4, 2]);
      expect(find.textContaining('Retry'), findsNothing);
      expect(lookups, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });

    testWidgets('$feed distinguishes offline, empty and pull-to-refresh', (
      tester,
    ) async {
      var pages = 0;
      news = (_, _) async {
        if (++pages == 1) throw TimeoutException('offline');
        return {
          'messages': pages == 3 ? [_text(9, 90, 'Recovered')] : [],
        };
      };
      await openFeed(tester, forYou: forYou, height: 850);
      expect(find.textContaining('Retry'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.tap(find.textContaining('Retry'));
      await tester.pumpAndSettle();
      expect(shown(tester), isEmpty);
      expect(find.textContaining('Retry'), findsNothing);
      await tester.drag(find.byType(ListView).first, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(shown(tester), [9]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  testWidgets('Following preserves the cursor and pending order across pages', (
    tester,
  ) async {
    var attempts = 0;
    lookup = (id) async {
      if (id == missingId && ++attempts == 1) {
        throw TimeoutException('offline');
      }
      return chat(id);
    };
    news = (request, _) async => request['offset'] == ''
        ? {
            'messages': [_text(4, 400, 'First'), missing(3)],
            'next_offset': 'older',
          }
        : {
            'messages': [missing(2), _text(1, 10, 'Last')],
          };
    await openFeed(tester, forYou: false);
    expect(shown(tester), [4, 1]);
    expect(attempts, 1);
    await tester.tap(find.textContaining('Retry'));
    await tester.pumpAndSettle();
    expect(shown(tester), [4, 3, 2, 1]);
    expect(attempts, 2);
    final calls = requests.where((r) => r['@type'] == 'getMithkaNewsFeed');
    expect(calls.map((r) => r['offset']), ['', 'older']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('a deletion during metadata retry cannot resurrect a post', (
    tester,
  ) async {
    final slow = Completer<Map<String, dynamic>>();
    var attempts = 0;
    lookup = (id) async {
      if (id != missingId) return chat(id);
      if (++attempts == 1) throw TimeoutException('offline');
      return slow.future;
    };
    news = (_, _) async => {
      'messages': [missing(2), _text(1, 1, 'Retained')],
    };
    await openFeed(tester, forYou: false);
    await tester.tap(find.textContaining('Retry'));
    await tester.pump();
    expect(attempts, 2);
    TdClient.shared.routeUpdateForTesting({
      '@type': 'updateDeleteMessages',
      '@client_id': TdClient.shared.activeClientId,
      'chat_id': missingId,
      'message_ids': [2],
    });
    await tester.pump();
    slow.complete(chat(missingId));
    await tester.pumpAndSettle();
    expect(shown(tester), [1]);
    expect(find.textContaining('Retry'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('switching accounts cancels an in-flight channel retry', (
    tester,
  ) async {
    final client = TdClient.shared;
    final oldSlot = client.activeSlot, oldId = client.activeClientId;
    final slow = Completer<Map<String, dynamic>>();
    var attempts = 0;
    lookup = (id) async {
      if (id != missingId) return chat(id);
      if (++attempts == 1) throw TimeoutException('offline');
      return slow.future;
    };
    news = (_, id) async => {
      'messages': id == oldId ? [missing(2)] : [_text(5, 5, 'New account')],
    };
    await openFeed(tester, forYou: true, storage: PageStorageBucket());
    await tester.tap(find.textContaining('Retry'));
    await tester.pump();
    expect(attempts, 2);
    final next = client.addSlot();
    client.debugSetActiveAccountForTesting(next, client.clientId(next)!);
    await tester.pumpAndSettle();
    slow.complete(chat(missingId));
    await tester.pumpAndSettle();
    expect(shown(tester), [5]);
    expect(find.textContaining('Retry'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    client.debugSetActiveAccountForTesting(oldSlot, oldId);
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets(
    'invalid chat metadata stays retryable without losing the batch',
    (tester) async {
      var calls = 0;
      lookup = (id) async => ++calls == 1 ? chat(id + 10) : chat(id);
      var pages = 0;
      news = (_, _) async => {
        'messages': ++pages == 1 ? [missing(7)] : [],
      };
      await openFeed(tester, forYou: true);
      expect(shown(tester), isEmpty);
      expect(find.textContaining('Retry'), findsOneWidget);
      await tester.tap(find.textContaining('Retry'));
      await tester.pumpAndSettle();
      expect(shown(tester), [7]);
      expect(find.textContaining('Retry'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets('Following rejects malformed pages without replacing good rows', (
    tester,
  ) async {
    var malformed = false;
    news = (_, _) async => {
      'messages': malformed
          ? [
              {'chat_id': _channelId},
            ]
          : [_text(8, 80, 'OK')],
    };
    await openFeed(tester, forYou: false);
    malformed = true;
    await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
    await tester.pumpAndSettle();
    expect(shown(tester), [8]);
    expect(find.textContaining('Retry'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets(
    'For You keeps the server ranking across albums and duplicate batches',
    (tester) async {
      news = (request, _) async => {
        '@type': 'mithkaNewsFeed',
        'messages': [
          _photo(3, 300),
          _photo(4, 300),
          _text(1, 100, 'First recommendation'),
          _text(2, 1000, 'Newest'),
        ],
        'next_offset': '',
      };
      await openFeed(tester, forYou: true);
      final rows = tester.widgetList<ChannelPostRow>(
        find.byType(ChannelPostRow),
      );
      expect(rows.map((r) => r.post.messages.map((m) => m.id).toList()), [
        [3, 4],
        [1],
        [2],
      ]);
      final reads = requests.where((r) => r['@type'] == 'getMithkaNewsFeed');
      expect(reads, hasLength(2));
      expect(
        reads.every((r) => r['for_you'] == true && r['offset'] == ''),
        isTrue,
      );
      expect(requests.any((r) => r['@type'] == 'getChatHistory'), isFalse);
      expect(requests.any((r) => r['@type'] == 'readMithkaNewsFeed'), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'Following retries the same native cursor and keeps earlier posts',
    (tester) async {
      var failed = false;
      news = (request, _) async {
        if (request['offset'] == '') {
          return {
            'messages': [_text(10, 100, 'First')],
            'next_offset': 'opaque',
          };
        }
        if (!failed) {
          failed = true;
          throw StateError('offline');
        }
        return {
          'messages': [_text(9, 90, 'Second')],
          'next_offset': '',
        };
      };
      await openFeed(tester, forYou: false);
      expect(find.text('First', findRichText: true), findsOneWidget);
      await tester.tap(find.textContaining('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Second', findRichText: true), findsOneWidget);
      final reads = requests.where((r) => r['@type'] == 'getMithkaNewsFeed');
      expect(reads.map((r) => r['offset']), ['', 'opaque', 'opaque']);
      expect(reads.every((r) => r['for_you'] == false), isTrue);
      expect(requests.any((r) => r['@type'] == 'getChatHistory'), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'Following refresh reconnects to loaded history and revalidates cached pages on reopen',
    (tester) async {
      final storage = PageStorageBucket();
      var version = 0;
      news = (request, _) async {
        final cursor = request['offset'];
        if (version == 0) {
          return cursor == ''
              ? {
                  'messages': [_text(3, 30, 'Original head')],
                  'next_offset': 'older',
                }
              : {
                  'messages': [
                    _text(2, 20, 'Will be deleted'),
                    _text(1, 10, 'History'),
                  ],
                };
        }
        if (cursor == '') {
          return {
            'messages': [_text(4, 40, 'New head')],
            'next_offset': 'overlap',
          };
        }
        if (cursor == 'overlap') {
          return {
            'messages': [_text(3, 30, 'Edited head')],
            'next_offset': 'recheck-tail',
          };
        }
        return {
          'messages': [_text(1, 10, 'Edited history')],
        };
      };
      await openFeed(tester, forYou: false, storage: storage);
      version++;
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      await tester.pumpAndSettle();
      expect(find.text('New head', findRichText: true), findsOneWidget);
      expect(find.text('Edited head', findRichText: true), findsOneWidget);
      expect(find.text('History', findRichText: true), findsOneWidget);
      expect(requests.where((r) => r['offset'] == 'recheck-tail'), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await openFeed(tester, forYou: false, storage: storage);
      expect(find.text('Edited history', findRichText: true), findsOneWidget);
      expect(find.text('Will be deleted', findRichText: true), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'Following keeps the visible post when new pages precede its scroll anchor',
    (tester) async {
      var refresh = false;
      news = (request, _) async {
        final cursor = request['offset'];
        final top = cursor == 'older'
            ? 30
            : refresh && cursor == ''
            ? 90
            : 60;
        return {
          'messages': [
            for (var i = top; i > top - 30; i--) _text(i, i, 'Anchor $i'),
          ],
          'next_offset': top == 90
              ? 'middle'
              : top == 60
              ? 'older'
              : '',
        };
      };
      await openFeed(tester, forYou: false, height: 800);
      await tester.scrollUntilVisible(
        find.text('Anchor 18', findRichText: true),
        600,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final anchor = find.text('Anchor 18', findRichText: true);
      final before = tester.getTopLeft(anchor).dy;
      refresh = true;
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, closeTo(before, 1));
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets('For You refreshes the ranked head when reopened', (
    tester,
  ) async {
    final storage = PageStorageBucket();
    var version = 1;
    news = (_, _) async => {
      'messages': [_text(version, version, 'Ranked $version')],
    };
    await openFeed(tester, forYou: true, storage: storage);
    expect(find.text('Ranked 1', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    version++;
    await openFeed(tester, forYou: true, storage: storage);
    expect(find.text('Ranked 1', findRichText: true), findsNothing);
    expect(find.text('Ranked 2', findRichText: true), findsOneWidget);
    expect(reads(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets(
    'Following applies live channel mute settings to retained posts',
    (tester) async {
      news = (_, _) async => {
        'messages': [_text(1, 1, 'Mutable channel')],
      };
      await openFeed(tester, forYou: false);
      await tester.tap(find.byIcon(HeroAppIcons.bell.data));
      await tester.pump();
      expect(find.text('Mutable channel', findRichText: true), findsOneWidget);
      final client = TdClient.shared;
      final mute = {
        '@type': 'chatNotificationSettings',
        'use_default_mute_for': false,
        'mute_for': 999,
      };
      client.routeUpdateForTesting({
        '@type': 'updateNewChat',
        '@client_id': client.activeClientId,
        'chat': {
          '@type': 'chat',
          'id': _channelId,
          'title': 'Bakery Oven',
          'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
          'notification_settings': mute,
          'positions': [
            {
              '@type': 'chatPosition',
              'list': {'@type': 'chatListMain'},
              'order': 100,
            },
          ],
          'last_message': _text(1, 1, 'Mutable channel'),
        },
      });
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('Mutable channel', findRichText: true), findsNothing);
      client.routeUpdateForTesting({
        '@type': 'updateChatNotificationSettings',
        '@client_id': client.activeClientId,
        'chat_id': _channelId,
        'notification_settings': {...mute, 'mute_for': 0},
      });
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('Mutable channel', findRichText: true), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'Following reports the newest visible album tile and restores the acknowledgement',
    (tester) async {
      final storage = PageStorageBucket();
      news = (_, _) async => {
        'messages': [
          _text(30 << 20, 100, 'Older'),
          for (var i = 1; i <= 10; i++) _photo(i << 20, 300),
        ],
      };
      await openFeed(tester, forYou: false, storage: storage);
      // Every album member is its own visible tile, so the tenth is reported.
      expect(reads().single['position'], {
        '@type': 'mithkaFeedPosition',
        'date': 300,
        'chat_id': _channelId,
        'message_id': 10 << 20,
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
      await openFeed(tester, forYou: false, storage: storage);
      expect(reads(), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'Following respects the highest server position across refreshes',
    (tester) async {
      var first = true;
      news = (_, _) async {
        final date = first ? 400 : 100;
        first = false;
        return {
          'messages': [_text(12 << 20, 200, 'Already read')],
          'read_position': {
            'date': date,
            'chat_id': _channelId,
            'message_id': 10 << 20,
          },
        };
      };
      await openFeed(tester, forYou: false);
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(reads(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('Following respects a live read update from another device', (
    tester,
  ) async {
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    news = (_, _) async => {
      'messages': [_text(11 << 20, 100, 'Read elsewhere')],
    };
    await openFeed(tester, forYou: false, visible: visible);
    TdClient.shared.routeUpdateForTesting({
      '@type': 'updateMithkaNewsFeedRead',
      '@client_id': TdClient.shared.activeClientId,
      'position': {'date': 100, 'chat_id': _channelId, 'message_id': 12 << 20},
    });
    await tester.pump();
    visible.value = true;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(reads(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets(
    'Following skips hidden and prefetched posts and resumes after a failed report',
    (tester) async {
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      news = (_, _) async => {
        'messages': [
          for (var i = 1; i <= 30; i++) _text(i << 20, i, 'Post $i'),
        ],
      };
      var failed = false;
      report = (_, _) async {
        if (!failed) {
          failed = true;
          throw StateError('offline');
        }
        return {'@type': 'ok'};
      };
      await openFeed(tester, forYou: false, height: 800, visible: visible);
      expect(reads(), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      visible.value = true;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(reads(), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final visiblePosts = tester
          .widgetList<ChannelPostRow>(find.byType(ChannelPostRow).hitTestable())
          .map((r) => r.post.message.date);
      expect(visiblePosts, isNotEmpty);
      final first = reads().single['position'] as Map;
      expect(first['date'], lessThan(30));
      expect(first['date'], greaterThanOrEqualTo(visiblePosts.last));
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(reads().map((r) => r['position']), [first, first]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets(
    'Following serializes updates and waits for a covering route to close',
    (tester) async {
      var date = 1;
      news = (_, _) async => {
        'messages': [_text(date << 20, date, 'Visible $date')],
      };
      final first = Completer<Map<String, dynamic>>();
      report = (_, _) =>
          reads().length == 1 ? first.future : Future.value({'@type': 'ok'});
      await openFeed(tester, forYou: false);
      date = 2;
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(reads(), hasLength(1));
      final navigator = Navigator.of(
        tester.element(find.byType(ChannelMomentsView)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const SizedBox.expand()),
        ),
      );
      await tester.pumpAndSettle();
      first.complete({'@type': 'ok'});
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(reads(), hasLength(1));
      navigator.pop();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(reads().map((r) => r['position']['date']), [1, 2]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('switching accounts cancels a pending Following report', (
    tester,
  ) async {
    final client = TdClient.shared;
    final oldSlot = client.activeSlot, oldId = client.activeClientId;
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    final reportedClients = <int>[];
    news = (_, id) async => {
      'messages': [_text(id << 20, 100, 'Account $id')],
    };
    report = (_, id) async {
      reportedClients.add(id);
      return {'@type': 'ok'};
    };
    await openFeed(tester, forYou: false, visible: visible);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final next = client.addSlot(), nextId = client.clientId(next)!;
    client.debugSetActiveAccountForTesting(next, nextId);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(reportedClients, [nextId]);
    expect(reads().single['position']['message_id'], nextId << 20);
    await tester.pumpWidget(const SizedBox());
    client.debugSetActiveAccountForTesting(oldSlot, oldId);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('switching accounts discards an in-flight recommendation page', (
    tester,
  ) async {
    final client = TdClient.shared;
    final oldSlot = client.activeSlot, oldId = client.activeClientId;
    final slow = Completer<Map<String, dynamic>>();
    news = (request, id) async => id == oldId
        ? slow.future
        : {
            'messages': [_text(20, 100, 'New account')],
            'next_offset': '',
          };
    await openFeed(tester, forYou: true);
    final next = client.addSlot();
    client.debugSetActiveAccountForTesting(next, client.clientId(next)!);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    slow.complete({
      'messages': [_text(19, 90, 'Previous account')],
      'next_offset': '',
    });
    await tester.pump();
    expect(find.text('Previous account', findRichText: true), findsNothing);
    expect(find.text('New account', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    client.debugSetActiveAccountForTesting(oldSlot, oldId);
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets(
    "a channel's feed shows the album TDLib left off the first page",
    (tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final channel = ChatSummary(
        id: _channelId,
        title: 'Bakery Oven',
        lastMessage: '',
        lastMessageId: 6,
        date: 2000,
        unreadCount: 0,
        order: 0,
        isMuted: true,
        kind: ChatKind.channel,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            locale: const Locale('en'),
            localizationsDelegates: const [AppLocalizations.delegate],
            supportedLocales: AppLocalizations.supportedLocales,
            home: ChannelMomentsView(channel: channel),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(minutes: 2));
      }

      expect(find.text('Tonight', findRichText: true), findsOneWidget);
      expect(find.text('Recent meals', findRichText: true), findsOneWidget);
      for (var id = 2; id <= 5; id++) {
        expect(find.byKey(ValueKey('moments-media-$id')), findsOneWidget);
      }

      final historyReads = requests.where(
        (request) => request['@type'] == 'getChatHistory',
      );
      expect(historyReads, isNotEmpty);
      expect(reads(), isEmpty);
      expect(historyReads.map((request) => request['chat_id']).toSet(), {
        _channelId,
      });
      // One channel never loads the whole chat list.
      expect(
        requests.map((request) => request['@type']),
        isNot(contains('loadChats')),
      );

      await tester.pumpWidget(const SizedBox());
      // The album tiles' image loads wait up to 25 s for a download update
      // the fake client never sends.
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('Moments uses profile colors and keeps profile icons in sync', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    me = {
      ...me,
      'accent_color_id': 2,
      'profile_accent_color_id': 19,
      'profile_background_custom_emoji_id': '812',
      'is_premium': true,
      'emoji_status': {
        '@type': 'emojiStatus',
        'type': {
          '@type': 'emojiStatusTypeCustomEmoji',
          'custom_emoji_id': '813',
        },
      },
    };
    final client = TdClient.shared;
    client.routeUpdateForTesting({
      '@type': 'updateProfileAccentColors',
      '@client_id': client.activeClientId,
      'colors': [
        {
          'id': 19,
          'light_theme_colors': {
            'background_colors': [0xA34F74, 0x874060],
          },
        },
      ],
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          locale: const Locale('en'),
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ChannelMomentsView(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final header = tester.widget<ProfileHeaderBackground>(
      find.byType(ProfileHeaderBackground),
    );
    expect(header.colors, [const Color(0xFFA34F74), const Color(0xFF874060)]);
    expect(header.patternEmojiId, 812);
    expect(find.byType(VipBadge), findsOneWidget);
    expect(
      tester.widget<StatusEmojiView>(find.byType(StatusEmojiView)).id,
      813,
    );
    expect(
      requests.map((request) => request['@type']),
      isNot(contains('getCurrentState')),
    );

    // A profile edit updates the pattern and status without reopening Moments.
    client.routeUpdateForTesting({
      '@type': 'updateUser',
      '@client_id': client.activeClientId,
      'user': {
        ...me,
        'profile_background_custom_emoji_id': '814',
        'is_premium': false,
        'emoji_status': null,
      },
    });
    await tester.pump();
    expect(
      tester
          .widget<ProfileHeaderBackground>(find.byType(ProfileHeaderBackground))
          .patternEmojiId,
      814,
    );
    expect(find.byType(StatusEmojiView), findsNothing);
    expect(find.byType(VipBadge), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  test(
    'isNativeMomentsFeedUnavailable matches only server access/method denials',
    () {
      TdError tdError(int code, String message) =>
          TdError({'@type': 'error', 'code': code, 'message': message});

      expect(
        isNativeMomentsFeedUnavailable(tdError(403, 'ACCESS_DENIED')),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(
          tdError(400, 'PREMIUM_ACCOUNT_REQUIRED'),
        ),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(tdError(400, 'METHOD_INVALID')),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(
          tdError(400, 'Unknown class "getMithkaNewsFeed"'),
        ),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(tdError(400, 'METHOD_NOT_FOUND')),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(tdError(400, 'UNKNOWN METHOD')),
        isTrue,
      );
      expect(
        isNativeMomentsFeedUnavailable(tdError(400, 'METHOD NOT FOUND')),
        isTrue,
      );
      expect(isNativeMomentsFeedUnavailable(tdError(500, 'INTERNAL')), isFalse);
      expect(
        isNativeMomentsFeedUnavailable(tdError(429, 'TOO_MANY_REQUESTS')),
        isFalse,
      );
      expect(
        isNativeMomentsFeedUnavailable(TimeoutException('offline')),
        isFalse,
      );
      expect(
        isNativeMomentsFeedUnavailable(const FormatException('bad payload')),
        isFalse,
      );
    },
  );

  testWidgets(
    'Following falls back to joined channel history on 403 ACCESS_DENIED',
    (tester) async {
      const channelA = _channelId - 10;
      const channelB = _channelId - 11;
      const brokenChannel = _channelId - 12;
      final storage = PageStorageBucket();
      var refreshed = false;
      var brokenAttempts = 0;

      news = (_, _) async => {
        '@type': 'error',
        'code': 403,
        'message': 'ACCESS_DENIED',
      };
      historyOverride = (request, _) async {
        final chatId = request['chat_id'] as int;
        final from = request['from_message_id'] as int;
        if (chatId == brokenChannel) {
          brokenAttempts++;
          return {'@type': 'error', 'code': 400, 'message': 'CHANNEL_PRIVATE'};
        }
        final items = switch (chatId) {
          channelA => [
            if (refreshed)
              {
                ..._text(30, 3000, 'Fresh from A'),
                'chat_id': channelA,
                'sender_id': {
                  '@type': 'messageSenderChat',
                  'chat_id': channelA,
                },
              },
            {
              ..._text(20, 2000, 'Post A'),
              'chat_id': channelA,
              'sender_id': {'@type': 'messageSenderChat', 'chat_id': channelA},
            },
          ],
          channelB => [
            {
              ..._text(25, 2500, 'Post B'),
              'chat_id': channelB,
              'sender_id': {'@type': 'messageSenderChat', 'chat_id': channelB},
            },
          ],
          _ => const <Map<String, dynamic>>[],
        };
        return {
          '@type': 'messages',
          'messages': items
              .where((m) => from == 0 || (m['id'] as int) < from)
              .take(request['limit'] as int)
              .toList(),
        };
      };

      await openFeed(tester, forYou: false, storage: storage);
      // Channels arrive asynchronously from ChatListViewModel after the 403.
      final client = TdClient.shared;
      for (final (id, title, date) in [
        (channelA, 'Alpha Channel', 2000),
        (channelB, 'Beta Channel', 2500),
        (brokenChannel, 'Broken Channel', 2400),
      ]) {
        client.routeUpdateForTesting({
          '@type': 'updateNewChat',
          '@client_id': client.activeClientId,
          'chat': {
            '@type': 'chat',
            'id': id,
            'title': title,
            'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
            'positions': [
              {
                '@type': 'chatPosition',
                'list': {'@type': 'chatListMain'},
                'order': date,
              },
            ],
            'last_message': {
              ..._text(1, date, 'Last'),
              'chat_id': id,
              'sender_id': {'@type': 'messageSenderChat', 'chat_id': id},
            },
          },
        });
      }
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      // Sorted by date descending across channels; broken channel does not block feed
      // and is not repeatedly retried by automatic pagination.
      expect(shown(tester), [25, 20]);
      expect(brokenAttempts, 1);
      expect(find.textContaining('Retry'), findsNothing);
      expect(reads(), isEmpty);

      // Refresh picks up newer posts without hitting getMithkaNewsFeed again.
      final nativeCallsBeforeRefresh = requests
          .where((r) => r['@type'] == 'getMithkaNewsFeed')
          .length;
      expect(nativeCallsBeforeRefresh, 1);
      refreshed = true;
      await tester.tap(find.byKey(const ValueKey('moments-refresh-latest')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(shown(tester), [30, 25, 20]);
      expect(brokenAttempts, 2);
      expect(
        requests.where((r) => r['@type'] == 'getMithkaNewsFeed'),
        hasLength(1),
      );
      expect(reads(), isEmpty);

      // Reopening with the same PageStorageBucket preserves fallback mode.
      await tester.pumpWidget(const SizedBox());
      await openFeed(tester, forYou: false, storage: storage);
      expect(shown(tester), [30, 25, 20]);
      expect(
        requests.where((r) => r['@type'] == 'getMithkaNewsFeed'),
        hasLength(1),
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets(
    'For You falls back to recommended channel history on 403 ACCESS_DENIED',
    (tester) async {
      const recA = _channelId - 20;
      const recB = _channelId - 21;
      final storage = PageStorageBucket();
      news = (_, _) async => {
        '@type': 'error',
        'code': 403,
        'message': 'ACCESS_DENIED',
      };
      recommendedOverride = (_) async => {
        '@type': 'chats',
        'chat_ids': [recA, recB],
      };
      lookup = (id) async => chat(id);
      historyOverride = (request, _) async {
        final chatId = request['chat_id'] as int;
        final from = request['from_message_id'] as int;
        final items = switch (chatId) {
          recA => [
            {
              ..._text(40, 4000, 'Recommended A'),
              'chat_id': recA,
              'sender_id': {'@type': 'messageSenderChat', 'chat_id': recA},
            },
          ],
          recB => [
            {
              ..._text(45, 4500, 'Recommended B'),
              'chat_id': recB,
              'sender_id': {'@type': 'messageSenderChat', 'chat_id': recB},
            },
          ],
          _ => const <Map<String, dynamic>>[],
        };
        return {
          '@type': 'messages',
          'messages': items
              .where((m) => from == 0 || (m['id'] as int) < from)
              .take(request['limit'] as int)
              .toList(),
        };
      };

      await openFeed(tester, forYou: true, storage: storage);
      expect(shown(tester), [45, 40]);
      expect(find.textContaining('Retry'), findsNothing);
      expect(
        requests.where((r) => r['@type'] == 'getRecommendedChats'),
        hasLength(1),
      );
      expect(reads(), isEmpty);

      // Reopening with the same storage stays on the fallback feed without hitting 403 again.
      await tester.pumpWidget(const SizedBox());
      await openFeed(tester, forYou: true, storage: storage);
      expect(shown(tester), [45, 40]);
      expect(
        requests.where((r) => r['@type'] == 'getMithkaNewsFeed'),
        hasLength(1),
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets('For You shows retry when recommended fallback fails after 403', (
    tester,
  ) async {
    news = (_, _) async => {
      '@type': 'error',
      'code': 403,
      'message': 'ACCESS_DENIED',
    };
    recommendedOverride = (_) => throw TimeoutException('offline');
    await openFeed(tester, forYou: true);
    expect(shown(tester), isEmpty);
    expect(find.textContaining('Retry'), findsOneWidget);
    expect(reads(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });
}

/// Synthetic tdjson bindings: lets [TdClient.prepareForTesting] register a
/// client without loading the shared library.
class _FakeBindings implements TdBindings {
  int _nextClientId = 300;

  @override
  int createClientId() => _nextClientId++;

  // Every query the feed sends is answered by the query override.
  @override
  void send(int clientId, String request) {}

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
