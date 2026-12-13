//
//  chat_sticker_packs_catalog_test.dart
//
//  The sticker & emoji finder shares what it learns about sets across
//  accounts through StickerCatalogCache: a second account (or a reopen)
//  shows cached titles and previews with no getStickerSet or
//  getCustomEmojiStickers round trip, while whether a set is added stays the
//  account's own. Also covers freshness, negative answers, the old
//  per-account v2 save, the cost of prioritising on-screen rows, added
//  state while the installed lists are changing or unknown, a finder pinned
//  to one account, and that a thumbnail is shared only under the unique id
//  TDLib vouches for.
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
import 'package:mithka/chat/stickers/sticker_preview.dart';
import 'package:mithka/chat/stickers/sticker_set_detail_view.dart';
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
  Map<String, int> namedSets = {};
  Set<int> emptySets = {};
  bool requireNameForInstall = false;
  String format = 'stickerFormatTgs';
  Map<int, String> titles = {};

  /// getStickerSet waits on this when set.
  Completer<void>? setGate;

  /// getInstalledStickerSets waits on this when set.
  Completer<void>? installedGate;

  /// getInstalledStickerSets fails, as when offline.
  bool installedFails = false;

  /// getStickerSet fails (not a 400) for these sets.
  Set<int> failingSets = {};

  /// getStickerSet is rate limited this many times per set first.
  Map<int, int> rateLimits = {};

  /// File ids getRemoteFile handed out, with the unique id it reported.
  final Map<int, String> remoteFiles = {};

  /// Overrides the unique id getRemoteFile / getFile report.
  String Function(String remoteId)? remoteUnique;
  String Function(int fileId)? fileUnique;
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
    'format': {'@type': format},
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
        await installedGate?.future;
        if (installedFails) {
          throw TdError({'code': 500, 'message': 'offline'});
        }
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
      case 'getChats':
        return {'@type': 'chats', 'chat_ids': <int>[]};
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
      case 'searchStickerSet':
        await setGate?.future;
        final byName = request['@type'] == 'searchStickerSet';
        final id = byName
            ? namedSets[request['name']]
            : request['set_id'] as int;
        if (id == null || (!byName && goneSets.contains(id))) {
          throw TdError({'code': 400, 'message': 'STICKERSET_INVALID'});
        }
        if (failingSets.contains(id)) {
          throw TdError({'code': 500, 'message': 'timeout'});
        }
        final limits = rateLimits[id] ?? 0;
        if (limits > 0) {
          rateLimits[id] = limits - 1;
          throw TdError({
            'code': 429,
            'message': 'Too Many Requests: retry after 0',
          });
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
          'stickers': [
            if (byName || !emptySets.contains(id))
              for (var i = 0; i < 20; i++) _sticker(id, i),
          ],
        };
      case 'getRemoteFile':
        final remote = request['remote_file_id'] as String;
        final id = 900000 + requests.length;
        final unique = remoteUnique?.call(remote) ?? _uniqueOfRemote(remote);
        remoteFiles[id] = unique;
        return {
          '@type': 'file',
          'id': id,
          'remote': {'id': remote, 'unique_id': unique},
        };
      case 'getFile':
        final id = request['file_id'] as int;
        return {
          '@type': 'file',
          'id': id,
          'remote': {
            'unique_id':
                fileUnique?.call(id) ?? remoteFiles[id] ?? _uniqueOfFile(id),
          },
        };
      case 'changeStickerSet':
        if (requireNameForInstall && count('searchStickerSet') == 0) {
          throw TdError({'code': 400, 'message': 'Sticker set not found'});
        }
        return {'@type': 'ok'};
    }
    throw TdError({'code': 400, 'message': 'unexpected ${request['@type']}'});
  }

  /// remote-thumb-S-I-acctX → uthumb_S_I, as [_sticker] names them.
  static String _uniqueOfRemote(String remote) {
    final parts = remote.split('-');
    return 'u${parts[1]}_${parts[2]}_${parts[3]}';
  }

  /// This account's file ids, as [_sticker] numbers them.
  String _uniqueOfFile(int id) {
    final local = id - fileBase;
    final setId = local ~/ 100;
    final index = (local % 100) ~/ 2;
    return local.isOdd ? 'uthumb_${setId}_$index' : 'usticker_${setId}_$index';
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

  /// Sets [ids] in [cache] as another account found them.
  void putSets(StickerCatalogCache cache, Iterable<int> ids) {
    for (final id in ids) {
      cache.putSet(
        StickerCatalogSet(
          id: id,
          name: 'set$id',
          title: 'Set $id',
          stickerType: 'stickerTypeRegular',
          itemCount: 20,
          fetchedAt: clock,
        ),
      );
    }
  }

  Future<void> pumpFinder(WidgetTester tester, Widget view) async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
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

  // Background saves (helper-isolate writes, temp-file renames) can still
  // land just after a test ends, so retry until the folder is gone.
  tearDown(() => _deleteTempDir(support));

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

  test('a fresh account sees all discoveries before its first scan, '
      'without inheriting history, file ids or installs', () async {
    await finish(await scan(service(accountA())));
    final b = _FakeAccount(fileBase: 5000000, userId: 2, installedEmoji: {30})
      ..installedGate = Completer<void>();
    final finder = service(b);
    final scanner = await finder.openGlobalScanner();
    expect(scanner.scannedMessages, 0);
    expect(
      scanner.stickers.map((p) => p.title),
      unorderedEquals(['Cats', 'Dogs']),
    );
    expect(scanner.emoji.single.title, 'Faces');
    for (final pack in [...scanner.stickers, ...scanner.emoji]) {
      expect((pack.uses, pack.users, pack.lastUsed), (0, 0, 0));
      expect(pack.previews.first.thumbFileId, isNull);
      expect(pack.installedKnown, isFalse);
    }
    b.installedGate!.complete();
    await scanner.loadMore();
    expect(scanner.exhausted, isTrue);
    expect(scanner.emoji.single.installed, isTrue);
    expect(scanner.stickers.every((p) => p.addable), isTrue);
    expect(scanner.toJson()['packs'], isEmpty);
    expect(b.setLookups(), isEmpty);
    await scanner.save(force: true);
    await finish(scanner);

    final reopened = await service(b).openGlobalScanner();
    expect(reopened.emoji.single.title, 'Faces');
    expect(reopened.stickers, hasLength(2));
    reopened.close();

    final chat = await scan(finder);
    expect(chat.stickers, isEmpty);
    expect(chat.emoji, isEmpty);
    chat.close();
  });

  test(
    'unknown ids and empty results recover by name on the finder account',
    () async {
      await finish(await scan(service(accountA())));
      final b = accountB()
        ..goneSets = {30}
        ..emptySets = {10}
        ..namedSets = {'set30': 30, 'set10': 10};
      final cache = catalog();
      final finder = service(b, cache: cache);
      final scanner = await finder.openGlobalScanner();
      final raw = await finder.loadDetail(30);
      expect(raw['title'], 'Faces');
      expect(raw['stickers'], hasLength(20));
      expect(
        ((raw['stickers'] as List).first['sticker'] as Map)['id'],
        b.fileBase + 3000,
      );
      expect(b.requests.last['name'], 'set30');
      expect(cache.set(30)!.previews.first.stickerFileId, isNull);
      scanner.requestRefresh(10);
      await scanner.settle();
      expect(
        scanner.stickers
            .firstWhere((p) => p.id == 10)
            .previews
            .first
            .thumbFileId,
        b.fileBase + 1001,
      );
      expect(b.count('searchStickerSet'), 2);
      await finish(scanner);
    },
  );

  test(
    'a failed refresh or reassigned name cannot erase or replace a pack',
    () async {
      await finish(await scan(service(accountA())));
      clock += 8 * 86400;
      final b = accountB()..goneSets = {30};
      final finder = service(b);
      final scanner = await finder.openGlobalScanner();
      scanner.requestPack(30);
      await scanner.settle();
      expect(b.setLookups(), [30]);
      expect(scanner.emoji.single.title, 'Faces');
      b.namedSets = {'set30': 10};
      await expectLater(finder.loadDetail(30), throwsStateError);
      await finish(scanner);
      final reopened = await service(accountA()).openGlobalScanner();
      expect(reopened.emoji.single.title, 'Faces');
      expect(reopened.emoji.single.previews, isNotEmpty);
      reopened.close();
    },
  );

  test(
    'install retries an unknown id only after a matching name lookup',
    () async {
      await finish(await scan(service(accountA())));
      for (final match in [false, true]) {
        final b = _FakeAccount(fileBase: 5000000, userId: 2)
          ..requireNameForInstall = true
          ..namedSets = {'set30': match ? 30 : 10};
        final finder = service(b);
        final scanner = await finder.openGlobalScanner();
        await scanner.resolveKnown();
        final pack = scanner.emoji.single;
        expect(await finder.install(pack), match);
        expect(pack.installed, match);
        expect(b.count('changeStickerSet'), match ? 2 : 1);
        scanner.close();
      }
    },
  );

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
    // B downloads the file its own TDLib resolved the remote id to.
    expect(downloads, hasLength(1));
    expect(b.remoteFiles[downloads.single], 'uthumb_10_0');
    // getRemoteFile already said which file it is.
    expect(b.count('getFile'), 0);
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
    expect(cached, isNotNull);
    expect(
      scannerC.isSharedThumb(scannerC.stickers.single.previews[0], cached!),
      isTrue,
    );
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

  test('without the installed lists, catalogue rows are listed with no '
      'added state until a lookup or the lists say', () async {
    final cache = catalog();
    putSets(cache, [1, 2, 3, 4, 5, 6]);
    final b = _FakeAccount(fileBase: 5000000, installed: {1, 5})
      ..stickerUses = [1, 2, 3, 4, 5, 6]
      ..installedFails = true
      ..setGate = Completer<void>();
    final scanner = service(b, cache: cache).chatScanner(_chatId);
    await scanner.loadMore();
    expect(scanner.tracksInstalled, isFalse);
    // Every row is listed, but none offers "Add", or passes the "not
    // added" filter, on a guess.
    expect(scanner.stickers.map((p) => p.id).toSet(), {1, 2, 3, 4, 5, 6});
    expect(scanner.stickers.where((p) => p.installedKnown), isEmpty);
    expect(scanner.stickers.where((p) => p.addable), isEmpty);
    expect(filterPacks(scanner.stickers, onlyMissing: true), isEmpty);
    // So each is looked up, a batch at a time.
    expect(b.setLookups(), hasLength(4));

    // Updates complete the lists while that batch is in flight.
    for (final (type, ids) in [
      ('stickerTypeRegular', [1, 5]),
      ('stickerTypeMask', <int>[]),
      ('stickerTypeCustomEmoji', <int>[]),
    ]) {
      b.updates.add({
        '@type': 'updateInstalledStickerSets',
        'sticker_type': {'@type': type},
        'sticker_set_ids': ids,
      });
    }
    await Future<void>.delayed(Duration.zero);
    expect(scanner.tracksInstalled, isTrue);
    expect(
      {for (final p in scanner.stickers) p.id: p.installed},
      {1: true, 2: false, 3: false, 4: false, 5: true, 6: false},
    );
    b.setGate!.complete();
    await scanner.settle();
    // The rest needed no lookup once the lists were known, and a row shown
    // now does not fall back to one.
    scanner.requestPack(5);
    scanner.requestPack(6);
    await scanner.settle();
    expect(b.setLookups(), hasLength(4));
    expect(filterPacks(scanner.stickers, onlyMissing: true).map((p) => p.id), [
      2,
      3,
      4,
      6,
    ]);
    scanner.close();
  });

  test('when neither the lists nor the lookups answer, rows stay listed '
      'but are not offered for adding', () async {
    final cache = catalog();
    putSets(cache, [1, 2]);
    final b = _FakeAccount(fileBase: 5000000, installed: {1})
      ..stickerUses = [1, 2]
      ..installedFails = true
      ..failingSets = {1, 2};
    final finder = service(b, cache: cache);
    final scanner = await scan(finder);
    expect(scanner.tracksInstalled, isFalse);
    // Each lookup was tried again, then given up for this session.
    expect(b.setLookups().where((id) => id == 1), hasLength(3));
    expect(b.setLookups().where((id) => id == 2), hasLength(3));
    final rows = scanner.stickers;
    expect(rows.map((p) => p.id).toSet(), {1, 2});
    expect(rows.where((p) => p.installedKnown || p.addable), isEmpty);
    expect(filterPacks(rows, onlyMissing: true), isEmpty);
    expect(await finder.installAll(rows), 0);
    expect(b.count('changeStickerSet'), 0);
    scanner.close();
  });

  test('a rate-limited lookup of a row with no added state is asked '
      'again', () async {
    final cache = catalog();
    putSets(cache, [1, 2]);
    final b = _FakeAccount(fileBase: 5000000, installed: {1})
      ..stickerUses = [1, 2]
      ..installedFails = true
      ..rateLimits = {1: 1, 2: 2};
    final scanner = await scan(service(b, cache: cache));
    expect(b.setLookups().where((id) => id == 1), hasLength(2));
    expect(b.setLookups().where((id) => id == 2), hasLength(3));
    expect(
      {for (final p in scanner.stickers) p.id: (p.installedKnown, p.installed)},
      {1: (true, true), 2: (true, false)},
    );
    expect(filterPacks(scanner.stickers, onlyMissing: true).map((p) => p.id), [
      2,
    ]);
    scanner.close();
  });

  test('an add made here survives an installed-list read that predates '
      'it, until TDLib updates that list', () async {
    final a = accountA();
    final finder = service(a);
    final first = await scan(finder);
    final dogs = first.stickers.firstWhere((p) => p.id == 20);
    expect(dogs.installed, isFalse);
    // A second finder page asks for the lists; they answer after the add,
    // from before it.
    a.installedGate = Completer<void>();
    final second = finder.chatScanner(_chatId);
    await Future<void>.delayed(Duration.zero);
    expect(await finder.install(dogs), isTrue);
    a.installedGate!.complete();
    while (!second.exhausted) {
      await second.loadMore();
    }
    await second.settle();
    expect(second.tracksInstalled, isTrue);
    expect(second.stickers.firstWhere((p) => p.id == 20).installed, isTrue);
    expect(
      filterPacks(second.stickers, onlyMissing: true).map((p) => p.id),
      isEmpty,
    );
    // TDLib's own list for the type replaces the local add: here the set
    // was removed again elsewhere.
    a.updates.add({
      '@type': 'updateInstalledStickerSets',
      'sticker_type': {'@type': 'stickerTypeRegular'},
      'sticker_set_ids': [10],
    });
    await Future<void>.delayed(Duration.zero);
    expect(second.stickers.firstWhere((p) => p.id == 20).installed, isFalse);
    first.close();
    second.close();
  });

  test('a finder pinned to an account follows only that account, and '
      'mirrors a detail page change', () async {
    final a = accountA();
    // Every account's updates, as TdClient fans them in.
    final all = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(all.close);
    final finder = ChatStickerPacksService.pinned(
      slot: 2,
      query: a.query,
      allInstalledUpdates: () => all.stream,
      slotForClient: (clientId) => const {10: 2, 11: 3}[clientId],
      filePath: (_) async => null,
      store: ChatPackScanStore(supportDirectory: () async => support),
      catalog: catalog(),
      now: () => clock,
      knownUserId: () => null,
    );
    expect(finder.accountSlot, 2);
    final scanner = await scan(finder);
    bool added(int id) =>
        scanner.stickers.firstWhere((p) => p.id == id).installed;
    expect(added(20), isFalse);
    Map<String, dynamic> update(int? clientId) => {
      '@type': 'updateInstalledStickerSets',
      '@client_id': ?clientId,
      'sticker_type': {'@type': 'stickerTypeRegular'},
      'sticker_set_ids': [10, 20],
    };
    // Another account's update, and one that does not say whose it is.
    all
      ..add(update(11))
      ..add(update(null));
    await Future<void>.delayed(Duration.zero);
    expect(added(20), isFalse);
    all.add(update(10));
    await Future<void>.delayed(Duration.zero);
    expect(added(20), isTrue);

    // Cats was removed on its detail page: asked on this finder's account.
    a.installed.remove(10);
    final cats = scanner.stickers.firstWhere((p) => p.id == 10);
    final lookups = a.setLookups().length;
    expect(await finder.refreshInstalled(cats), isTrue);
    expect(a.setLookups(), hasLength(lookups + 1));
    expect(added(10), isFalse);
    expect(filterPacks(scanner.stickers, onlyMissing: true).map((p) => p.id), [
      10,
    ]);
    expect(await finder.refreshInstalled(cats), isFalse);
    scanner.close();
  });

  test('a refreshed preview does not join a pending fetch by another '
      'account remote id', () async {
    final a = accountA();
    await finish(await scan(service(a)));

    final tdFiles = Directory('${support.path}/tdlib')..createSync();
    final remoteGate = Completer<void>();
    final downloads = <int>[];
    final b = accountB();
    Future<String?> download(int fileId) async {
      downloads.add(fileId);
      // Files getRemoteFile handed out wait; B's own do not.
      if (b.remoteFiles.containsKey(fileId)) await remoteGate.future;
      final file = File('${tdFiles.path}/$fileId.webp')
        ..writeAsBytesSync(List.filled(64, 1));
      return file.path;
    }

    final scanner = await scan(service(b, filePath: download));
    final stale = scanner.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(stale.thumbFileId, isNull);
    final byRemote = scanner.resolveThumb(stale, 10);
    await Future<void>.delayed(Duration.zero);
    // The set is looked up again; its preview has B's own file id.
    scanner.requestRefresh(10);
    await scanner.settle();
    final fresh = scanner.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(fresh.imageUniqueId, stale.imageUniqueId);
    expect(fresh.thumbFileId, 5000000 + 10 * 100 + 1);
    expect(await scanner.resolveThumb(fresh, 10), isNotNull);
    expect(downloads, contains(fresh.thumbFileId));
    remoteGate.complete();
    expect(await byRemote, isNotNull);
    scanner.close();
  });

  test('a lookup answer in flight when the lists changed does not override '
      'them', () async {
    final a = accountA()..setGate = Completer<void>();
    final scanner = service(a).chatScanner(_chatId);
    await scanner.loadMore();
    expect(a.setLookups()..sort(), [10, 20, 30]);
    // Dogs is added in another app; getStickerSet already answered "no".
    a.updates.add({
      '@type': 'updateInstalledStickerSets',
      'sticker_type': {'@type': 'stickerTypeRegular'},
      'sticker_set_ids': [10, 20],
    });
    await Future<void>.delayed(Duration.zero);
    a.setGate!.complete();
    await scanner.settle();
    expect(
      {for (final p in scanner.stickers) p.id: p.installed},
      {10: true, 20: true},
    );
    scanner.close();
  });

  test('an add made here survives updates for other sticker types', () async {
    final a = accountA();
    final finder = service(a);
    final scanner = await scan(finder);
    final dogs = scanner.stickers.firstWhere((p) => p.id == 20);
    expect(dogs.installed, isFalse);
    expect(await finder.install(dogs), isTrue);
    for (final type in ['stickerTypeMask', 'stickerTypeCustomEmoji']) {
      a.updates.add({
        '@type': 'updateInstalledStickerSets',
        'sticker_type': {'@type': type},
        'sticker_set_ids': <int>[],
      });
    }
    await Future<void>.delayed(Duration.zero);
    expect(scanner.stickers.firstWhere((p) => p.id == 20).installed, isTrue);
    expect(
      filterPacks(scanner.stickers, onlyMissing: true).map((p) => p.id),
      isEmpty,
    );
    scanner.close();
  });

  test('a remote id that resolves but does not download asks for the set '
      'again, once', () async {
    final a = accountA();
    await finish(await scan(service(a)));

    final b = accountB();
    final downloads = <int>[];
    final scanner = await scan(
      service(
        b,
        filePath: (fileId) async {
          downloads.add(fileId);
          return null;
        },
      ),
    );
    expect(b.count('getStickerSet'), 0);
    final preview = scanner.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(await scanner.resolveThumb(preview, 10), isNull);
    expect(b.remoteFiles.keys, contains(downloads.single));
    await scanner.settle();
    expect(b.setLookups(), [10]);
    // The new answer carries B's own file ids; failing again asks no more.
    final fresh = scanner.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(fresh.thumbFileId, 5000000 + 10 * 100 + 1);
    expect(await scanner.resolveThumb(fresh, 10), isNull);
    await scanner.settle();
    expect(b.setLookups(), [10]);
    scanner.close();
  });

  test('a set that keeps failing is not asked for again by previews', () async {
    final a = accountA();
    await finish(await scan(service(a)));

    final b = accountB()..failingSets = {10};
    final scanner = await scan(service(b));
    for (var i = 0; i < 5; i++) {
      scanner.requestRefresh(10);
      await scanner.settle();
    }
    expect(b.setLookups(), [10, 10, 10]);
    scanner.close();
  });

  test('a thumbnail is shared only under the unique id TDLib reports for '
      'the downloaded file', () async {
    final tdFiles = Directory('${support.path}/tdlib')..createSync();
    Future<String?> download(int fileId) async {
      final file = File('${tdFiles.path}/$fileId.webp')
        ..writeAsBytesSync(List.filled(64, 1));
      return file.path;
    }

    Future<String?> shared(String uniqueId) async {
      for (var i = 0; i < 20; i++) {
        final path = await catalog().thumbPath(uniqueId);
        if (path != null) return path;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return null;
    }

    // This account's own file: TDLib now says it is another file.
    final a = accountA()..fileUnique = (_) => 'not_it';
    final scannerA = await scan(service(a, filePath: download));
    final own = scannerA.stickers.firstWhere((p) => p.id == 10).previews[0];
    expect(own.thumbFileId, isNotNull);
    expect(await scannerA.resolveThumb(own, 10), isNotNull);
    expect(await shared('uthumb_10_0'), isNull);
    expect(a.requests.last, {'@type': 'getFile', 'file_id': own.thumbFileId});
    // Once TDLib vouches for it, it is shared.
    a.fileUnique = null;
    expect(await scannerA.resolveThumb(own, 10), isNotNull);
    expect(await shared('uthumb_10_0'), isNotNull);
    await finish(scannerA);

    // Another account's remote id resolves to a different file.
    final b = accountB()..remoteUnique = (_) => 'someone_else';
    final scannerB = await scan(service(b, filePath: download));
    final other = scannerB.stickers.firstWhere((p) => p.id == 10).previews[1];
    expect(other.thumbFileId, isNull);
    // Neither paint nor share the wrong file. Ask for B's own references.
    expect(await scannerB.resolveThumb(other, 10), isNull);
    await scannerB.settle();
    expect(b.count('getRemoteFile'), 1);
    expect(b.setLookups(), [10]);
    expect(await shared('uthumb_10_1'), isNull);
    scannerB.close();
  });

  test(
    'a legacy scan miss cannot mask a discovery from another account',
    () async {
      await finish(await scan(service(accountA())));
      final store = ChatPackScanStore(supportDirectory: () async => support);
      await store.write(2, {
        'version': 2,
        'top': clock,
        'walks': [],
        'scannedMessages': 4,
        'refs': {
          'customEmoji': {'501': 4},
        },
        'unresolvableSets': [30],
        'unresolvableEmoji': [501],
      });
      final b = _FakeAccount(fileBase: 5000000, userId: 2);
      final scanner = await service(b).openGlobalScanner();
      expect(scanner.exhausted, isTrue);
      expect(scanner.emoji.single.uses, 4);
      expect(b.count('getCustomEmojiStickers'), 0);
      expect(b.setLookups(), isEmpty);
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

  testWidgets(
    'opening a shared emoji pack offline keeps its cached grid and retry',
    (tester) async {
      await tester.runAsync(() async {
        final cache = catalog();
        final a = accountA()
          ..stickerUses = []
          ..format = 'stickerFormatWebp';
        await finish(await scan(service(a)));
        final source = File('${support.path}/a.png')..writeAsBytesSync(_png);
        await cache.load();
        for (final item in cache.set(30)!.previews) {
          await cache.storeThumb(item.imageUniqueId!, source.path);
        }
      });
      final b = _FakeAccount(fileBase: 5000000, userId: 2)
        ..goneSets = {30}
        ..emojiSets = {501: 30}
        ..format = 'stickerFormatWebp';
      await pumpFinder(tester, ChatStickerPacksView(service: service(b)));
      expect(find.text('Faces'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-sticker-pack-30')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(b.count('searchStickerSet'), 1);
      expect(find.byKey(const ValueKey('sticker-set-retry')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(StickerSetDetailView),
          matching: find.text('Faces'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(StickerSetDetailView),
          matching: find.byType(Image),
        ),
        findsWidgets,
      );
      expect(b.count('getRemoteFile'), 0);
      b.namedSets = {'set30': 30};
      await tester.tap(find.byKey(const ValueKey('sticker-set-retry')));
      await tester.pump();
      await tester.pump();
      expect(b.count('searchStickerSet'), 2);
      expect(find.byKey(const ValueKey('sticker-set-retry')), findsNothing);
      expect(find.text('Set 30'), findsOneWidget);
      final preview = tester.widget<StickerPreview>(
        find.byType(StickerPreview).first,
      );
      expect(preview.item.id, b.fileBase + 3000);
      expect(
        find.descendant(
          of: find.byType(StickerPreview),
          matching: find.byType(Image),
        ),
        findsWidgets,
      );
      expect(b.count('getRemoteFile'), 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a row whose added state is unknown shows no add button', (
    tester,
  ) async {
    final cache = catalog();
    putSets(cache, [1, 2]);
    final b = _FakeAccount(fileBase: 5000000, installed: {1})
      ..stickerUses = [1, 2]
      ..installedFails = true
      ..failingSets = {1, 2};
    await pumpFinder(
      tester,
      ChatStickerPacksView(
        chatId: _chatId,
        service: service(b, cache: cache),
      ),
    );
    expect(find.text('Set 1'), findsOneWidget);
    expect(find.text('Set 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-sticker-pack-add-1')), findsNothing);
    expect(find.byKey(const ValueKey('chat-sticker-pack-add-2')), findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.chatStickerPacksAdded)),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('chat-sticker-packs-add-all')),
      findsNothing,
    );
    expect(b.count('changeStickerSet'), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the finder paints another account rows from the catalogue '
      'and the shared thumbnail cache', (tester) async {
    final b = accountB();
    late String thumb;
    await tester.runAsync(() async {
      await finish(await scan(service(accountA())));
      final source = File('${support.path}/a.png')..writeAsBytesSync(_png);
      thumb = (await catalog().storeThumb('uthumb_10_0', source.path))!;
    });
    // The other previews download through B's TDLib (a download that fails
    // would rightly ask for the set again).
    final tdFiles = Directory('${support.path}/tdlib')..createSync();
    Future<String?> download(int fileId) async {
      final file = File('${tdFiles.path}/$fileId.png')..writeAsBytesSync(_png);
      return file.path;
    }

    await pumpFinder(
      tester,
      ChatStickerPacksView(
        chatId: _chatId,
        service: service(b, filePath: download),
      ),
    );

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

Future<void> _deleteTempDir(Directory dir) async {
  for (var attempt = 0; ; attempt++) {
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt >= 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}
