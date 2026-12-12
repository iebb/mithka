//
//  sticker_catalog_cache_test.dart
//
//  The finder's account-neutral catalogue on disk: what one instance writes
//  another reads, two engines writing at once both keep their entries,
//  damaged files cost nothing but their own lines, negative answers expire,
//  compaction never loses a line another writer appends and keeps the
//  catalogue bounded, and the thumbnail folder stays under its byte cap.
//

import 'dart:convert';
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

  StickerCatalogCache cache({
    int thumbByteCap = 1 << 20,
    int maxSnapshotSets = StickerCatalogCache.defaultMaxSnapshotSets,
  }) => StickerCatalogCache(
    supportDirectory: () async => support,
    now: () => clock,
    thumbByteCap: thumbByteCap,
    maxSnapshotSets: maxSnapshotSets,
  );

  Directory logDir() => Directory('${support.path}/sticker-catalog-v1/log');

  List<File> logs() => logDir().listSync().whereType<File>().toList();

  /// Ages every log past the compaction threshold.
  void ageLogs() {
    final old = DateTime.now().subtract(const Duration(hours: 1));
    for (final file in logs()) {
      file.setLastModifiedSync(old);
    }
  }

  /// [count] logs of other writers, one set each from [firstId] on.
  Future<void> writeLogs(int count, {int firstId = 300}) async {
    for (var i = 0; i < count; i++) {
      final writer = cache()..putSet(_set(firstId + i));
      await writer.flush();
    }
  }

  setUp(() {
    clock = 1000;
    support = Directory.systemTemp.createTempSync('sticker_catalog');
  });

  // Background saves (helper-isolate writes, temp-file renames) can still
  // land just after a test ends, so retry until the folder is gone.
  tearDown(() => _deleteTempDir(support));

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
    final records = [
      for (final file in logs())
        for (final line in const LineSplitter().convert(
          file.readAsStringSync(),
        ))
          jsonDecode(line) as Map<String, dynamic>,
    ];
    expect(records, hasLength(4));
    final set10 = records.singleWhere((r) => r['k'] == 's');
    // Set name, title, type, size, fetch time and previews; no added state.
    expect(set10.keys.toSet(), {'k', 'id', 'n', 't', 'y', 'c', 'f', 'p'});
    // The preview keeps remote and unique ids only. The sticker's own ids
    // are left out too: it has an image thumbnail, which is what is shown.
    expect(set10['p'], [
      [
        '🙂',
        'stickerFormatTgs',
        512,
        512,
        0,
        null,
        null,
        'remote-thumb',
        'unique-thumb',
        null,
      ],
    ]);
    for (final record in records.where((r) => r['k'] != 's')) {
      expect(
        record.keys.toSet(),
        anyOf({'k', 'id', 't'}, {'k', 'e', 's'}, {'k', 'e', 't'}),
      );
    }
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

  test(
    'legacy misses and empty sets never hide a valid entry in either order',
    () async {
      final log = File('${logDir().path}/legacy.jsonl')
        ..createSync(recursive: true);
      final lines = <String>[];
      for (final id in [1, 2]) {
        final records = [
          jsonEncode(_set(id).toJson()),
          jsonEncode({'k': 'g', 'id': id, 't': clock + 1}),
          jsonEncode(_set(id, fetchedAt: clock + 2).toJson()..['c'] = 0),
        ];
        lines.addAll(id == 1 ? records : records.reversed);
      }
      log.writeAsStringSync('${lines.join('\n')}\n');
      final reader = cache();
      await reader.load();
      expect(reader.sets.map((s) => s.itemCount), [3, 3]);
      expect(reader.isGone(1), isFalse);
      expect(reader.isGone(2), isFalse);
    },
  );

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
    await writeLogs(14);
    ageLogs();
    final compactor = cache();
    await compactor.load();
    final files = logs();
    expect(files, hasLength(1));
    expect(files.single.path, endsWith('.jsonl'));

    final reader = cache();
    await reader.load();
    expect(reader.setCount, 14);
  });

  test('an idle writer starts a new log rather than append to its old '
      'one', () async {
    final writer = cache()..putSet(_set(1));
    await writer.flush();
    writer.putSet(_set(2));
    await writer.flush();
    final first = logs().single;
    final before = first.readAsStringSync();

    writer.debugIdle(const Duration(minutes: 6));
    writer.putSet(_set(3));
    await writer.flush();
    expect(logs(), hasLength(2));
    expect(first.readAsStringSync(), before);
    final reader = cache();
    await reader.load();
    expect(reader.setCount, 3);
  });

  test('a writer whose log another engine compacted away appends to a new '
      'log, so nothing is lost or written into the merged file', () async {
    final writer = cache()..putSet(_set(1));
    await writer.flush();
    final live = logs().single;
    await writeLogs(12, firstId: 100);
    ageLogs();
    // The other engine compacts while this writer sits idle.
    writer.debugIdle(const Duration(minutes: 11));
    final compactor = cache();
    await compactor.load();
    expect(live.existsSync(), isFalse);
    expect(logs().where((f) => f.path.endsWith('.merging')), isEmpty);

    writer.putSet(_set(2));
    await writer.flush();
    // Not recreated under the compacted name.
    expect(live.existsSync(), isFalse);
    final reader = cache();
    await reader.load();
    expect(reader.set(1), isNotNull);
    expect(reader.set(2), isNotNull);
    expect(reader.setCount, 14);
    // The writer reads back the merged snapshot without losing its own.
    await writer.load();
    expect(writer.setCount, 14);
  });

  test('two engines compacting at once keep every entry', () async {
    await writeLogs(14);
    ageLogs();
    final a = cache();
    final b = cache();
    await Future.wait([a.load(), b.load()]);
    expect(logs().where((f) => !f.path.endsWith('.jsonl')), isEmpty);
    expect(logs().length, lessThanOrEqualTo(2));

    final reader = cache();
    await reader.load();
    expect(reader.setCount, 14);
    // A log the other engine renamed mid-read is picked up on the next load.
    await Future.wait([a.load(), b.load()]);
    expect(a.setCount, 14);
    expect(b.setCount, 14);
  });

  test('a log left mid-compaction by a crash is still read, then folded '
      'in', () async {
    logDir().createSync(recursive: true);
    File('${logDir().path}/crashed.jsonl.merging').writeAsStringSync(
      '${jsonEncode(_set(9, title: 'Recovered').toJson())}\n'
      '${jsonEncode({'k': 'e', 'e': 901, 's': 9})}\n',
    );
    final first = cache();
    await first.load();
    expect(first.set(9)?.title, 'Recovered');
    expect(first.setForEmoji(901), 9);

    await writeLogs(12);
    ageLogs();
    final compactor = cache();
    await compactor.load();
    expect(logs(), hasLength(1));
    expect(logs().single.path, isNot(endsWith('.merging')));
    final reader = cache();
    await reader.load();
    expect(reader.set(9)?.title, 'Recovered');
    expect(reader.setForEmoji(901), 9);
    expect(reader.setCount, 13);
  });

  test('compaction keeps recent sets, at most the newest maxSnapshotSets, '
      'and drops what went with the rest', () async {
    clock = 30000000;
    const retention = 180 * 24 * 3600;
    final writer = cache();
    // Two sets nobody has fetched for longer than the retention.
    writer
      ..putSet(_set(1, fetchedAt: clock - retention - 10))
      ..putSet(_set(2, fetchedAt: clock - retention - 20))
      ..putEmoji(701, 1)
      ..putEmoji(702, 50)
      // Mapped to a set not looked up yet: kept.
      ..putEmoji(703, 999);
    for (var i = 0; i < 8; i++) {
      writer.putSet(_set(50 + i, fetchedAt: clock - i));
    }
    writer.putGone(60);
    clock += 2 * 24 * 3600;
    writer
      ..putGone(61)
      ..putUnresolvableEmoji(704);
    await writer.flush();
    await writeLogs(12, firstId: 400);
    // The writer's log too: it is idle.
    ageLogs();

    clock += 1;
    final compactor = cache(maxSnapshotSets: 5);
    await compactor.load();
    expect(logs(), hasLength(1));

    final reader = cache();
    await reader.load();
    expect(reader.setCount, 5);
    // The twelve one-set logs were fetched at 1000: past the retention.
    expect(reader.set(400), isNull);
    expect(reader.set(1), isNull);
    expect(reader.set(2), isNull);
    expect(
      [for (var i = 0; i < 8; i++) reader.set(50 + i) != null],
      [true, true, true, true, true, false, false, false],
    );
    expect(reader.setForEmoji(701), isNull);
    expect(reader.setForEmoji(702), 50);
    expect(reader.setForEmoji(703), 999);
    // Expired negatives are dropped, fresh ones kept.
    expect(reader.isGone(61), isTrue);
    expect(reader.isUnresolvableEmoji(704), isTrue);
    final text = logs().single.readAsStringSync();
    expect(text, isNot(contains('"id":60')));
  });

  test('only still-image thumbnails are used, and a sticker keeps its own '
      'ids only when it has none', () {
    Map<String, dynamic> sticker(String format, String? thumbFormat) => {
      '@type': 'sticker',
      'emoji': '🙂',
      'format': {'@type': format},
      if (thumbFormat != null)
        'thumbnail': {
          'format': {'@type': thumbFormat},
          'file': {
            'id': 5,
            'remote': {'id': 'rt', 'unique_id': 'ut'},
          },
        },
      'sticker': {
        'id': 4,
        'remote': {'id': 'rs', 'unique_id': 'us'},
      },
    };
    StickerCatalogPreview parse(String format, String? thumbFormat) =>
        StickerCatalogPreview.fromSticker(sticker(format, thumbFormat))!;
    StickerCatalogPreview roundTrip(StickerCatalogPreview p) =>
        StickerCatalogPreview.fromJson(jsonDecode(jsonEncode(p.toJson())))!;

    final webpThumb = parse('stickerFormatTgs', 'thumbnailFormatWebp');
    expect(webpThumb.hasStaticImage, isTrue);
    expect(webpThumb.imageUniqueId, 'ut');
    expect(webpThumb.imageFileId, 5);
    final stored = roundTrip(webpThumb);
    expect(stored.thumbFormat, 'thumbnailFormatWebp');
    expect(stored.imageUniqueId, 'ut');
    expect(stored.stickerUniqueId, isNull);
    expect(stored.stickerRemoteId, isNull);

    for (final format in [
      'thumbnailFormatTgs',
      'thumbnailFormatWebm',
      'thumbnailFormatMpeg4',
    ]) {
      // An animated or video sticker with only an animated thumbnail draws
      // its emoji.
      expect(parse('stickerFormatTgs', format).hasStaticImage, isFalse);
      expect(parse('stickerFormatWebm', format).hasStaticImage, isFalse);
      // A still sticker paints its own file, whose ids are kept.
      final still = roundTrip(parse('stickerFormatWebp', format));
      expect(still.hasStaticImage, isTrue);
      expect(still.imageUniqueId, 'us');
      expect(still.imageRemoteId, 'rs');
    }
    // An entry from before formats were stored is taken as an image.
    final legacy = StickerCatalogPreview.fromJson([
      '🙂',
      'stickerFormatTgs',
      512,
      512,
      0,
      'rs',
      'us',
      'rt',
      'ut',
    ])!;
    expect(legacy.imageUniqueId, 'ut');

    // A thumbnail known only by this session's file id is not stored, so
    // the sticker keeps its own ids to be painted from.
    const localThumb = StickerCatalogPreview(
      emoji: '🙂',
      format: 'stickerFormatWebp',
      stickerRemoteId: 'rs',
      stickerUniqueId: 'us',
      thumbFormat: 'thumbnailFormatWebp',
      stickerFileId: 4,
      thumbFileId: 5,
    );
    expect(localThumb.imageFileId, 5);
    final kept = roundTrip(localThumb);
    expect(kept.stickerRemoteId, 'rs');
    expect(kept.stickerUniqueId, 'us');
    expect(kept.hasStaticImage, isTrue);
    expect(kept.imageUniqueId, 'us');
    expect(kept.imageRemoteId, 'rs');
  });

  test('thumbnail names are hashed: no unique id escapes the folder or '
      'collides with another by case', () async {
    final source = Directory('${support.path}/tdlib')..createSync();
    final catalog = cache();
    await catalog.load();
    final thumbs = '${support.path}/sticker-catalog-v1/thumbs/';
    final stored = <String, String>{};
    for (final (i, id) in ['../x', 'Ab', 'aB', '/abs/path', '..'].indexed) {
      final file = File('${source.path}/$i.webp')
        ..writeAsBytesSync(List.filled(16, i + 1));
      final path = (await catalog.storeThumb(id, file.path))!;
      expect(path, startsWith(thumbs));
      expect(path.substring(thumbs.length), matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(catalog.isThumbPath(id, path), isTrue);
      stored[id] = path;
    }
    expect(stored.values.toSet(), hasLength(5));
    expect(File(stored['Ab']!).readAsBytesSync().first, 2);
    expect(File(stored['aB']!).readAsBytesSync().first, 3);
    expect(catalog.isThumbPath('Ab', stored['aB']!), isFalse);
    expect(File('${support.path}/sticker-catalog-v1/x').existsSync(), isFalse);
    final other = cache();
    expect(await other.thumbPath('aB'), stored['aB']);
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
