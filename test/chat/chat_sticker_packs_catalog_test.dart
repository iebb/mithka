//
//  chat_sticker_packs_catalog_test.dart
//
//  The sticker & emoji finder shares what it learns about sets across
//  accounts through StickerCatalogCache: a second account (or a reopen)
//  shows cached titles and previews with no getStickerSet or
//  getCustomEmojiStickers round trip, while whether a set is added stays the
//  account's own. Also covers freshness, negative answers, the old
//  per-account v2 save, and the cost of prioritising on-screen rows.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/chat_sticker_packs_service.dart';
import 'package:mithka/chat/stickers/chat_sticker_packs_view.dart';
import 'package:mithka/chat/stickers/sticker_catalog_cache.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A 1×1 PNG, so a cached thumbnail decodes like a real one.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

const _chatId = 42;

/// A minimal TDLib for one account: one chat's history, sticker sets with
/// account-specific file ids, and the account's installed sets.
class _FakeAccount {
  _FakeAccount({
    required this.fileBase,
    this.installed = const {},
    this.installedEmoji = const {},
    this.userId = 1,
  });

  final int fileBase;
  final Set<int> installed;
  final Set<int> installedEmoji;
  final int userId;
  final List<Map<String, dynamic>> requests = [];

  /// Sticker set ids used by the chat's messages, newest first.
  List<int> stickerUses = [];

  /// custom_emoji_ids used in message text, newest first.
  List<int> emojiUses = [];

  /// custom_emoji_id → set id; ids missing here have no sticker.
  Map<int, int> emojiSets = {};
  Set<int> goneSets = {};
  Map<int, String> titles = {};

  /// getStickerSet waits on this when set.
  Completer<void>? setGate;
  // Lives as long as the fake account; tests end with it.
  // ignore: close_sinks
  final StreamController<Map<String, dynamic>> updates =
      StreamController.broadcast();

  int count(String type) => requests.where((r) => r['@type'] == type).length;

  List<int> setLookups() => [
    for (final r in requests)
      if (r['@type'] == 'getStickerSet') r['set_id'] as int,
  ];

  late final List<Map<String, dynamic>> _messages = _buildMessages();

  List<Map<String, dynamic>> _buildMessages() {
    final out = <Map<String, dynamic>>[];
    var id = 100000;
    var date = 2000000;
    for (final setId in stickerUses) {
      out.add({
        'id': id--,
        'date': date--,
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 7},
        'content': {
          '@type': 'messageSticker',
          'sticker': {
            'set_id': setId,
            'full_type': {'@type': 'stickerFullTypeRegular'},
          },
        },
      });
    }
    for (final emojiId in emojiUses) {
      out.add({
        'id': id--,
        'date': date--,
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 8},
        'content': {
          '@type': 'messageText',
          'text': {
            'text': 'x',
            'entities': [
              {
                'type': {
                  '@type': 'textEntityTypeCustomEmoji',
                  'custom_emoji_id': emojiId,
                },
              },
            ],
          },
        },
      });
    }
    return out;
  }

  Map<String, dynamic> _sticker(int setId, int index, {int emojiId = 0}) => {
    '@type': 'sticker',
    'set_id': setId,
    'emoji': '😀',
    'width': 512,
    'height': 512,
    'format': {'@type': 'stickerFormatTgs'},
    'full_type': emojiId == 0
        ? {'@type': 'stickerFullTypeRegular'}
        : {'@type': 'stickerFullTypeCustomEmoji', 'custom_emoji_id': emojiId},
    'thumbnail': {
      'format': {'@type': 'thumbnailFormatWebp'},
      'file': {
        'id': fileBase + setId * 100 + index * 2 + 1,
        'remote': {
          'id': 'remote-thumb-$setId-$index-acct$fileBase',
          'unique_id': 'uthumb_${setId}_$index',
        },
      },
    },
    'sticker': {
      'id': fileBase + setId * 100 + index * 2,
      'remote': {
        'id': 'remote-sticker-$setId-$index-acct$fileBase',
        'unique_id': 'usticker_${setId}_$index',
      },
    },
  };

  Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
    requests.add(request);
    switch (request['@type']) {
      case 'getMe':
        return {'@type': 'user', 'id': userId};
      case 'getInstalledStickerSets':
        final type = (request['sticker_type'] as Map)['@type'];
        final ids = switch (type) {
          'stickerTypeRegular' => installed,
          'stickerTypeCustomEmoji' => installedEmoji,
          _ => const <int>{},
        };
        return {
          '@type': 'stickerSets',
          'sets': [
            for (final id in ids) {'@type': 'stickerSetInfo', 'id': id},
          ],
        };
      case 'getChatHistory':
        final from = request['from_message_id'] as int;
        final limit = request['limit'] as int;
        return {
          '@type': 'messages',
          'messages': _messages
              .where((m) => from == 0 || (m['id'] as int) < from)
              .take(limit)
              .toList(),
        };
      case 'getCustomEmojiStickers':
        final ids = (request['custom_emoji_ids'] as List)
            .map((e) => int.parse('$e'))
            .toList();
        return {
          '@type': 'stickers',
          'stickers': [
            for (final id in ids)
              if (emojiSets.containsKey(id))
                _sticker(emojiSets[id]!, 0, emojiId: id),
          ],
        };
      case 'getStickerSet':
        await setGate?.future;
        final id = request['set_id'] as int;
        if (goneSets.contains(id)) {
          throw TdError({'code': 400, 'message': 'STICKERSET_INVALID'});
        }
        final isEmoji = emojiSets.containsValue(id);
        return {
          '@type': 'stickerSet',
          'id': id,
          'title': titles[id] ?? 'Set $id',
          'name': 'set$id',
          'is_installed': installed.contains(id) || installedEmoji.contains(id),
          'sticker_type': {
            '@type': isEmoji ? 'stickerTypeCustomEmoji' : 'stickerTypeRegular',
          },
          'stickers': [for (var i = 0; i < 20; i++) _sticker(id, i)],
        };
      case 'getRemoteFile':
        return {
          '@type': 'file',
          'id': 900000 + requests.length,
          'remote': {'id': request['remote_file_id']},
        };
    }
    throw TdError({'code': 400, 'message': 'unexpected ${request['@type']}'});
  }
}

void main() {
  late Directory support;
  var clock = 1700000000;

  StickerCatalogCache catalog() => StickerCatalogCache(
    supportDirectory: () async => support,
    now: () => clock,
  );

  ChatStickerPacksService service(
    _FakeAccount account, {
    StickerCatalogCache? cache,
    Future<String?> Function(int fileId)? filePath,
    int? knownUserId,
  }) => ChatStickerPacksService(
    query: account.query,
    store: ChatPackScanStore(supportDirectory: () async => support),
    catalog: cache ?? catalog(),
    now: () => clock,
    knownUserId: () => knownUserId,
    installedUpdates: () => account.updates.stream,
    filePath: filePath ?? (_) async => null,
  );

  Future<ChatPackScanner> scan(ChatStickerPacksService service) async {
    final scanner = service.chatScanner(_chatId);
    while (!scanner.exhausted) {
      await scanner.loadMore();
    }
    await scanner.settle();
    return scanner;
  }

  Future<void> finish(ChatPackScanner scanner) async {
    await scanner.flushCatalog();
    scanner.close();
  }

  _FakeAccount accountA() => _FakeAccount(fileBase: 1000000, installed: {10})
    ..stickerUses = [10, 20, 10]
    ..emojiUses = [501, 502, 503]
    ..emojiSets = {501: 30, 502: 30}
    ..titles = {10: 'Cats', 20: 'Dogs', 30: 'Faces'};

  _FakeAccount accountB() =>
      _FakeAccount(fileBase: 5000000, installed: {20}, installedEmoji: {30})
        ..stickerUses = [20, 10]
        ..emojiUses = [502, 501, 503]
        ..emojiSets = {501: 30, 502: 30}
        ..titles = {10: 'Cats', 20: 'Dogs', 30: 'Faces'};

  setUp(() {
    clock = 1700000000;
    support = Directory.systemTemp.createTempSync('sticker_finder_catalog');
  });

  tearDown(() {
    if (support.existsSync()) support.deleteSync(recursive: true);
  });

  test('a second account reuses titles, previews and emoji sets with no '
      'set lookups, and keeps its own added state', () async {
    final a = accountA();
    final scannerA = await scan(service(a));
    await finish(scannerA);
    expect(a.setLookups()..sort(), [10, 20, 30]);
    expect(a.count('getCustomEmojiStickers'), 1);
    expect(
      {for (final p in scannerA.stickers) p.id: p.installed},
      {10: true, 20: false},
    );
    // Account A's packs flushed; a fresh instance (another engine, or the
    // next app run) reads them back.
    final shared = catalog();
    await shared.load();
    expect(shared.set(10)?.title, 'Cats');

    final b = accountB();
    final scannerB = await scan(service(b, cache: shared));
    expect(b.count('getStickerSet'), 0);
    expect(b.count('getCustomEmojiStickers'), 0);
    final stickers = {for (final p in scannerB.stickers) p.id: p};
    expect(stickers.keys.toSet(), {10, 20});
    expect(stickers[10]!.title, 'Cats');
    expect(stickers[10]!.itemCount, 20);
    expect(stickers[10]!.previews, hasLength(ChatPackScanner.previewCount));
    expect(stickers[10]!.previews.first.thumbUniqueId, 'uthumb_10_0');
    // Added state is B's, not A's.
    expect(stickers[10]!.installed, isFalse);
    expect(stickers[20]!.installed, isTrue);
    final emoji = scannerB.emoji.single;
    expect(emoji.id, 30);
    expect(emoji.title, 'Faces');
    expect(emoji.installed, isTrue);
    expect(emoji.uses, 2);
    expect(scannerB.tracksInstalled, isTrue);
    scannerB.close();
  });

  test('a preview from another account is fetched by remote id once, then '
      'served from the shared thumbnail cache', () async {
    final a = accountA();
    await finish(await scan(service(a)));

    final tdFiles = Directory('${support.path}/tdlib')..createSync();
    final downloads = <int>[];
    Future<String?> download(int fileId) async {
      downloads.add(fileId);
      final file = File('${tdFiles.path}/$fileId.webp')
        ..writeAsBytesSync(List.filled(64, 1));
      return file.path;
    }

    final b = accountB();
    final scannerB = await scan(service(b, filePath: download));
    final preview = scannerB.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(scannerB.knownThumb(preview), isNull);
    final path = await scannerB.resolveThumb(preview, 10);
    expect(path, isNotNull);
    final remote = b.requests.where((r) => r['@type'] == 'getRemoteFile');
    expect(remote.single['remote_file_id'], 'remote-thumb-10-0-acct1000000');
    expect(downloads, hasLength(1));
    scannerB.close();
    // The copy lands in the background.
    for (var i = 0; i < 50; i++) {
      final shared = catalog();
      if (await shared.thumbPath('uthumb_10_0') != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    final c = _FakeAccount(fileBase: 9000000)
      ..stickerUses = [10]
      ..titles = {10: 'Cats'};
    final scannerC = await scan(service(c, filePath: download));
    final cached = await scannerC.resolveThumb(
      scannerC.stickers.single.previews[0],
      10,
    );
    expect(cached, endsWith('/sticker-catalog-v1/thumbs/uthumb_10_0'));
    expect(c.count('getRemoteFile'), 0);
    expect(downloads, hasLength(1));
    expect(scannerC.knownThumb(scannerC.stickers.single.previews[0]), cached);
    scannerC.close();
  });

  test(
    'a week-old set shows at once and refreshes in the background',
    () async {
      final a = accountA();
      await finish(await scan(service(a)));

      final fresh = accountB();
      (await scan(service(fresh))).close();
      expect(fresh.count('getStickerSet'), 0);

      clock += const Duration(days: 8).inSeconds;
      final b = accountB()
        ..titles = {10: 'Cats 2', 20: 'Dogs', 30: 'Faces'}
        ..setGate = Completer<void>();
      final cache = catalog();
      final scanner = service(b, cache: cache).chatScanner(_chatId);
      await scanner.loadMore();
      // Served from the catalogue before any lookup lands.
      expect(
        scanner.stickers.map((p) => p.title),
        containsAll(['Cats', 'Dogs']),
      );
      b.setGate!.complete();
      await scanner.settle();
      expect(b.setLookups()..sort(), [10, 20, 30]);
      expect(scanner.stickers.firstWhere((p) => p.id == 10).title, 'Cats 2');
      expect(cache.set(10)?.fetchedAt, clock);
      expect(cache.isStale(cache.set(10)!), isFalse);
      scanner.close();
    },
  );

  test('negative answers are shared for a day, then asked again', () async {
    final a = accountA()
      ..stickerUses = [10, 66]
      ..goneSets = {66};
    await finish(await scan(service(a)));
    expect(a.setLookups(), contains(66));
    expect(
      (a.requests.firstWhere(
            (r) => r['@type'] == 'getCustomEmojiStickers',
          )['custom_emoji_ids']
          as List),
      contains('503'),
    );

    final b = accountB()
      ..stickerUses = [10, 66]
      ..goneSets = {66};
    await finish(await scan(service(b)));
    expect(b.setLookups(), isEmpty);
    expect(b.count('getCustomEmojiStickers'), 0);

    clock += const Duration(days: 2).inSeconds;
    final later = accountB()
      ..stickerUses = [10, 66]
      ..goneSets = {66};
    final scanner = await scan(service(later));
    expect(later.setLookups(), contains(66));
    expect(later.setLookups(), isNot(contains(10)));
    final asked = later.requests
        .where((r) => r['@type'] == 'getCustomEmojiStickers')
        .expand((r) => r['custom_emoji_ids'] as List)
        .toList();
    expect(asked, ['503']);
    expect(scanner.stickers.map((p) => p.id), [10]);
    scanner.close();
  });

  test('added state follows updateInstalledStickerSets', () async {
    final a = accountA();
    final scanner = await scan(service(a));
    var changes = 0;
    scanner.onChanged = () => changes += 1;
    final revision = scanner.revision;
    expect(scanner.stickers.firstWhere((p) => p.id == 20).installed, isFalse);
    a.updates.add({
      '@type': 'updateInstalledStickerSets',
      'sticker_type': {'@type': 'stickerTypeRegular'},
      'sticker_set_ids': [10, 20],
    });
    await Future<void>.delayed(Duration.zero);
    expect(scanner.stickers.firstWhere((p) => p.id == 20).installed, isTrue);
    expect(changes, 1);
    expect(scanner.revision, greaterThan(revision));
    scanner.close();
  });

  test(
    'without the installed lists, shown rows fall back to a lookup',
    () async {
      final a = accountA();
      await finish(await scan(service(a)));

      final b = _FakeAccount(fileBase: 5000000)
        ..stickerUses = [10, 20]
        ..titles = {10: 'Cats', 20: 'Dogs'};
      Future<Map<String, dynamic>> failing(Map<String, dynamic> request) async {
        if (request['@type'] == 'getInstalledStickerSets') {
          b.requests.add(request);
          throw TdError({'code': 500, 'message': 'offline'});
        }
        return b.query(request);
      }

      final scanner = ChatStickerPacksService(
        query: failing,
        store: ChatPackScanStore(supportDirectory: () async => support),
        catalog: catalog(),
        now: () => clock,
        knownUserId: () => null,
        installedUpdates: () => b.updates.stream,
        filePath: (_) async => null,
      ).chatScanner(_chatId);
      await scanner.loadMore();
      await scanner.settle();
      expect(scanner.tracksInstalled, isFalse);
      expect(b.count('getStickerSet'), 0);
      scanner.requestPack(10);
      await scanner.settle();
      expect(b.setLookups(), [10]);
      scanner.close();
    },
  );

  test('an old v2 per-account save still restores, with catalogue '
      'previews and no getMe when the account is known', () async {
    final a = accountA();
    await finish(await scan(service(a)));

    const userId = 4242;
    final owner = ChatPackScanStore(supportDirectory: () async => support);
    final v2 = {
      'version': 2,
      'top': clock - 100,
      'scannedMessages': 12,
      'refs': {
        'stickerSets': {'10': 3, '77': 1},
        'customEmoji': {'501': 2},
        'stickerSetDates': {'10': clock - 200, '77': clock - 300},
        'customEmojiDates': {'501': clock - 150},
        'stickerSetUsers': {
          '10': ['u1', 'u2'],
          '77': ['u1'],
        },
        'customEmojiUsers': {
          '501': ['u3'],
        },
      },
      'read': {
        '$_chatId': [
          [1, 50],
        ],
      },
      'emojiSets': {'501': 30},
      'unresolvableSets': <int>[],
      'unresolvableEmoji': <int>[],
      'packs': {
        '10': {'t': 'Cats (saved)', 'n': 20, 'e': false, 'i': false},
        '30': {'t': 'Faces', 'n': 20, 'e': true, 'i': false},
        '77': {'t': 'Uncached', 'n': 5, 'e': false, 'i': true},
      },
      'walks': <Object>[],
    };
    await owner.write(userId, v2);
    expect(jsonEncode(await owner.read(userId)), jsonEncode(v2));

    final b = _FakeAccount(fileBase: 5000000, installed: {10}, userId: userId);
    final scanner = await service(b, knownUserId: userId).openGlobalScanner();
    await scanner.resolveKnown();
    expect(b.count('getMe'), 0);
    expect(scanner.scannedMessages, 12);
    final stickers = {for (final p in scanner.stickers) p.id: p};
    expect(stickers[10]!.title, 'Cats');
    expect(stickers[10]!.previews, isNotEmpty);
    expect(stickers[10]!.uses, 3);
    expect(stickers[10]!.users, 2);
    expect(stickers[10]!.installed, isTrue);
    expect(stickers[77]!.title, 'Uncached');
    expect(stickers[77]!.previews, isEmpty);
    // Account B's installed list says 77 is not added.
    expect(stickers[77]!.installed, isFalse);
    expect(scanner.emoji.single.uses, 2);
    expect(b.count('getStickerSet'), 0);
    // Only the uncached row needs a lookup when shown.
    scanner
      ..requestPack(10)
      ..requestPack(77);
    await scanner.settle();
    expect(b.setLookups(), [77]);
    scanner.close();
  });

  test('prioritising thousands of on-screen rows stays linear', () async {
    const sets = 3000;
    final a = _FakeAccount(fileBase: 1000000)
      ..stickerUses = [for (var i = 1; i <= sets; i++) 10000 + i]
      ..setGate = Completer<void>();
    final scanner = service(a).chatScanner(_chatId);
    while (!scanner.exhausted) {
      await scanner.loadMore(messages: sets);
    }
    await Future<void>.delayed(Duration.zero);
    // The worker took its first four and is waiting on Telegram.
    expect(a.setLookups(), hasLength(4));
    scanner.debugQueueWork = 0;
    for (var i = 1; i <= sets; i++) {
      scanner.requestPack(10000 + i);
    }
    // The old queue rebuild touched ~sets²/2 = 4.5M entries here.
    expect(scanner.debugQueueWork, lessThan(sets * 4));

    a.setGate!.complete();
    a.setGate = null;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // The rows requested last are looked up first.
    expect(a.setLookups().sublist(4, 8), [
      10000 + sets,
      10000 + sets - 1,
      10000 + sets - 2,
      10000 + sets - 3,
    ]);
    scanner.close();
  });

  testWidgets('the finder paints another account rows from the catalogue '
      'and the shared thumbnail cache', (tester) async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final b = accountB();
    late String thumb;
    await tester.runAsync(() async {
      await finish(await scan(service(accountA())));
      final source = File('${support.path}/a.png')..writeAsBytesSync(_png);
      thumb = (await catalog().storeThumb('uthumb_10_0', source.path))!;
    });

    final view = ChatStickerPacksView(chatId: _chatId, service: service(b));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: view),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Cats'), findsOneWidget);
    expect(find.text('Dogs'), findsOneWidget);
    expect(b.count('getStickerSet'), 0);
    expect(b.count('getCustomEmojiStickers'), 0);
    final cachedImages = tester.widgetList<Image>(find.byType(Image)).where((
      image,
    ) {
      final provider = image.image;
      final file = provider is ResizeImage ? provider.imageProvider : provider;
      return file is FileImage && file.file.path == thumb;
    });
    expect(cachedImages, isNotEmpty);
    expect(
      b.requests.where(
        (r) =>
            r['@type'] == 'getRemoteFile' &&
            r['remote_file_id'] == 'remote-thumb-10-0-acct1000000',
      ),
      isEmpty,
    );

    await tester.pumpWidget(const SizedBox());
  });
}
