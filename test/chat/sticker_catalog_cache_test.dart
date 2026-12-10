//
//  sticker_catalog_cache_test.dart
//
//  The finder's account-neutral catalogue on disk: what one instance writes
//  another reads, two engines writing at once both keep their entries,
//  damaged files cost nothing but their own lines, negative answers expire,
//  and the thumbnail folder stays under its byte cap.
//

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/sticker_catalog_cache.dart';

StickerCatalogSet _set(int id, {String? title, int fetchedAt = 1000}) =>
    StickerCatalogSet(
      id: id,
      name: 'set$id',
      title: title ?? 'Set $id',
      stickerType: 'stickerTypeRegular',
      itemCount: 3,
      fetchedAt: fetchedAt,
      previews: const [
        StickerCatalogPreview(
          emoji: '🙂',
          format: 'stickerFormatTgs',
          stickerRemoteId: 'remote-sticker',
          stickerUniqueId: 'unique-sticker',
          thumbRemoteId: 'remote-thumb',
          thumbUniqueId: 'unique-thumb',
          stickerFileId: 77,
          thumbFileId: 78,
        ),
      ],
    );

void main() {
  late Directory support;
  var clock = 1000;

  StickerCatalogCache cache({int thumbByteCap = 1 << 20}) =>
      StickerCatalogCache(
        supportDirectory: () async => support,
        now: () => clock,
        thumbByteCap: thumbByteCap,
      );

  Directory logDir() => Directory('${support.path}/sticker-catalog-v1/log');

  setUp(() {
    clock = 1000;
    support = Directory.systemTemp.createTempSync('sticker_catalog');
  });

  tearDown(() {
    if (support.existsSync()) support.deleteSync(recursive: true);
  });

  test('entries persist across instances without account file ids', () async {
    final first = cache();
    await first.load();
    first
      ..putSet(_set(10))
      ..putEmoji(501, 10)
      ..putUnresolvableEmoji(502)
      ..putGone(30);
    await first.flush();

    final second = cache();
    await second.load();
    final set = second.set(10)!;
    expect(set.title, 'Set 10');
    expect(set.previews.single.thumbUniqueId, 'unique-thumb');
    expect(set.previews.single.thumbRemoteId, 'remote-thumb');
    // File ids belong to one account's TDLib; they never reach the disk.
    expect(set.previews.single.thumbFileId, isNull);
    expect(set.previews.single.stickerFileId, isNull);
    expect(second.setForEmoji(501), 10);
    expect(second.isUnresolvableEmoji(502), isTrue);
    expect(second.isGone(30), isTrue);
    final text = logDir()
        .listSync()
        .whereType<File>()
        .map((f) => f.readAsStringSync())
        .join();
    expect(text, isNot(contains('installed')));
    expect(text, isNot(contains('78')));
  });

  test('two instances writing at once both keep their entries', () async {
    final main = cache();
    final utility = cache();
    await Future.wait([main.load(), utility.load()]);
    for (var i = 0; i < 50; i++) {
      main.putSet(_set(1000 + i));
      utility.putSet(_set(2000 + i));
    }
    await Future.wait([main.flush(), utility.flush()]);
    for (var i = 50; i < 60; i++) {
      main.putSet(_set(1000 + i));
      utility.putSet(_set(2000 + i));
    }
    await Future.wait([main.flush(), utility.flush()]);

    // Each sees the other's entries on its next load.
    await Future.wait([main.load(), utility.load()]);
    expect(main.set(2059)?.title, 'Set 2059');
    expect(utility.set(1059)?.title, 'Set 1059');

    final reader = cache();
    await reader.load();
    expect(reader.setCount, 120);
  });

  test('damaged and half-written lines are skipped, not fatal', () async {
    final dir = logDir()..createSync(recursive: true);
    final good = StickerCatalogCache(
      supportDirectory: () async => support,
      now: () => clock,
    )..putSet(_set(7));
    await good.flush();
    final bad = File('${dir.path}/broken.jsonl');
    bad.writeAsStringSync(
      'not json at all\n'
      '{"k":"s","id":"oops"}\n'
      '{"k":"e","e":600,"s":7}\n'
      '\u0000\u0001garbage\n'
      '{"k":"e","e":601,"s"',
    );

    final reader = cache();
    await reader.load();
    expect(reader.set(7)?.title, 'Set 7');
    expect(reader.setForEmoji(600), 7);
    // The writer has not finished this line yet.
    expect(reader.setForEmoji(601), isNull);

    bad.writeAsStringSync(':8}\n', mode: FileMode.append);
    await reader.load();
    expect(reader.setForEmoji(601), 8);
  });

  test('a newer answer about a set wins, whichever file it is in', () async {
    final a = cache()..putSet(_set(5, title: 'Old', fetchedAt: 100));
    await a.flush();
    final b = cache()..putSet(_set(5, title: 'New', fetchedAt: 200));
    await b.flush();
    final c = cache()..putSet(_set(5, title: 'Older', fetchedAt: 50));
    await c.flush();
    final reader = cache();
    await reader.load();
    expect(reader.set(5)?.title, 'New');
  });

  test(
    'negative answers expire after a day; sets go stale after a week',
    () async {
      final catalog = cache();
      await catalog.load();
      catalog
        ..putGone(40)
        ..putUnresolvableEmoji(900)
        ..putSet(_set(41, fetchedAt: clock));
      clock += const Duration(hours: 23).inSeconds;
      expect(catalog.isGone(40), isTrue);
      expect(catalog.isUnresolvableEmoji(900), isTrue);
      expect(catalog.isStale(catalog.set(41)!), isFalse);
      clock += const Duration(hours: 2).inSeconds;
      expect(catalog.isGone(40), isFalse);
      expect(catalog.isUnresolvableEmoji(900), isFalse);
      clock += const Duration(days: 7).inSeconds;
      expect(catalog.isStale(catalog.set(41)!), isTrue);
      // A stale set is still served.
      expect(catalog.set(41)?.title, 'Set 41');
    },
  );

  test('many old logs fold into one snapshot that keeps every entry', () async {
    for (var i = 0; i < 14; i++) {
      final writer = cache()..putSet(_set(300 + i));
      await writer.flush();
    }
    final old = DateTime.now().subtract(const Duration(hours: 1));
    for (final file in logDir().listSync().whereType<File>()) {
      file.setLastModifiedSync(old);
    }
    final compactor = cache();
    await compactor.load();
    final files = logDir().listSync().whereType<File>().toList();
    expect(files, hasLength(1));
    expect(files.single.path, endsWith('.jsonl'));

    final reader = cache();
    await reader.load();
    expect(reader.setCount, 14);
  });

  test('thumbnails are shared and evicted oldest first past the cap', () async {
    final source = Directory('${support.path}/tdlib')..createSync();
    final catalog = cache(thumbByteCap: 1000);
    await catalog.load();
    final paths = <String>[];
    for (var i = 0; i < 5; i++) {
      final file = File('${source.path}/thumb$i.webp')
        ..writeAsBytesSync(List.filled(300, i));
      final stored = await catalog.storeThumb('thumb_$i', file.path);
      expect(stored, isNotNull);
      File(
        stored!,
      ).setLastModifiedSync(DateTime.now().subtract(Duration(minutes: 10 - i)));
      paths.add(stored);
    }
    expect(catalog.knownThumbPath('thumb_4'), paths[4]);

    // Another instance (the other engine) finds them on disk.
    final other = cache(thumbByteCap: 1000);
    expect(await other.thumbPath('thumb_2'), isNotNull);

    await catalog.evictThumbsForTesting();
    final left = Directory('${support.path}/sticker-catalog-v1/thumbs')
        .listSync()
        .whereType<File>()
        .fold<int>(0, (sum, f) => sum + f.lengthSync());
    expect(left, lessThanOrEqualTo(900));
    expect(File(paths[0]).existsSync(), isFalse);
    expect(File(paths[4]).existsSync(), isTrue);
    expect(catalog.knownThumbPath('thumb_0'), isNull);
  });
}
