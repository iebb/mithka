//
//  sticker_catalog_cache.dart
//
//  An account-neutral, on-disk catalogue of sticker and custom-emoji sets for
//  the sticker & emoji finder. Sets are global on Telegram, so what one
//  account learned about a set — its title, size and first items — saves
//  every other account (and every reopen) the getStickerSet round trip.
//
//  Layout, under <appSupport>/sticker-catalog-v1/:
//    log/<writer>.jsonl   one JSON record per line, appended only by the cache
//                         instance that created the file. Both desktop
//                         engines (main window and utility window) can write
//                         at once without ever touching each other's file, so
//                         neither loses entries; readers merge every file,
//                         and a reader that meets a half-written tail line
//                         stops before it and picks it up on the next load.
//                         Lines that do not parse are skipped.
//                         A writer idle for a few minutes (or whose file is
//                         gone) moves on to a new file name rather than
//                         appending to one another engine may be compacting.
//    log/<x>.merging      a log being folded into a compacted snapshot; still
//                         read, so a crash mid-compaction loses nothing.
//    thumbs/<sha256>      small static preview thumbnails, keyed by a hash
//                         of TDLib's remote unique_id (stable across accounts;
//                         hashed so case-insensitive file systems cannot mix
//                         two ids up), written aside and renamed into place.
//
//  Only global facts are stored: set name/title/type/size, preview
//  descriptors (emoji, format, size, custom_emoji_id, remote ids and unique
//  ids — never per-account file ids), custom_emoji_id → set id, and
//  negative answers. Installed/archived state, scan progress and senders
//  stay per account (ChatPackScanStore and TDLib itself).
//
//  Freshness policy:
//    * Set details are used immediately whatever their age. Older than
//      [setTtl] (7 days) they are also queued for a low-priority background
//      refresh that runs only after every uncached set has been looked up.
//    * custom_emoji_id → set id never changes and never expires.
//    * Negative answers (an emoji id with no sticker, a set Telegram says is
//      gone) are trusted for [negativeTtl] (1 day), then asked again.
//    * Thumbnails are content-addressed and never stale; the folder is kept
//      under [thumbByteCap] by deleting the least recently used files. Only
//      image thumbnails (WEBP/JPEG/PNG/GIF) are kept, never TGS/WEBM/MPEG4.
//    * Size: compaction keeps sets fetched within [setRetention] (180 days;
//      any set the finder shows is refetched weekly, so only sets nobody has
//      seen for months go), at most [maxSnapshotSets] of them, newest first,
//      and the emoji mappings of the sets it keeps. A preview stores the
//      sticker's own file ids only when it has no image thumbnail.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import '../../tdlib/json_helpers.dart';

/// One of the first items of a set, enough to paint its static preview in
/// any account. The file ids are this session's account only and are never
/// written to disk.
class StickerCatalogPreview {
  const StickerCatalogPreview({
    required this.emoji,
    required this.format,
    this.width = 512,
    this.height = 512,
    this.customEmojiId = 0,
    this.stickerRemoteId,
    this.stickerUniqueId,
    this.thumbRemoteId,
    this.thumbUniqueId,
    this.thumbFormat,
    this.stickerFileId,
    this.thumbFileId,
  });

  final String emoji;

  /// TDLib's sticker format: stickerFormatWebp, stickerFormatTgs or
  /// stickerFormatWebm.
  final String format;
  final int width;
  final int height;
  final int customEmojiId;
  final String? stickerRemoteId;
  final String? stickerUniqueId;
  final String? thumbRemoteId;
  final String? thumbUniqueId;

  /// TDLib's thumbnail format (thumbnailFormatWebp, …), when known.
  final String? thumbFormat;

  /// Session-only: the current account's TDLib file ids.
  final int? stickerFileId;
  final int? thumbFileId;

  bool get isAnimated => format == 'stickerFormatTgs';
  bool get isVideo => format == 'stickerFormatWebm';

  static const Set<String> _imageThumbFormats = {
    'thumbnailFormatWebp',
    'thumbnailFormatJpeg',
    'thumbnailFormatPng',
    'thumbnailFormatGif',
  };

  /// A thumbnail exists and is a still image the finder can decode; a
  /// TGS/WEBM/MPEG4 thumbnail counts as none.
  bool get _hasThumb =>
      (thumbUniqueId != null || thumbRemoteId != null || thumbFileId != null) &&
      (thumbFormat == null || _imageThumbFormats.contains(thumbFormat));

  /// The static image the finder paints: the thumbnail, or a static
  /// sticker's own file when it has none. Null means draw the emoji instead
  /// (an animated or video sticker without a thumbnail).
  bool get hasStaticImage => _hasThumb || (!isAnimated && !isVideo);

  String? get imageUniqueId => _hasThumb ? thumbUniqueId : stickerUniqueId;
  String? get imageRemoteId => _hasThumb ? thumbRemoteId : stickerRemoteId;
  int? get imageFileId => _hasThumb ? thumbFileId : stickerFileId;

  /// An image thumbnail another account can fetch: the sticker's own ids
  /// are then never painted.
  bool get _sharesThumb =>
      _hasThumb && (thumbRemoteId != null || thumbUniqueId != null);

  /// The sticker's own ids are only kept when the preview paints them.
  List<Object?> toJson() => [
    emoji,
    format,
    width,
    height,
    customEmojiId,
    _sharesThumb ? null : stickerRemoteId,
    _sharesThumb ? null : stickerUniqueId,
    thumbRemoteId,
    thumbUniqueId,
    thumbFormat,
  ];

  static StickerCatalogPreview? fromJson(Object? json) {
    if (json is! List || json.length < 9) return null;
    final emoji = json[0];
    final format = json[1];
    if (emoji is! String || format is! String) return null;
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    return StickerCatalogPreview(
      emoji: emoji,
      format: format,
      width: json[2] is int ? json[2] as int : 512,
      height: json[3] is int ? json[3] as int : 512,
      customEmojiId: json[4] is int ? json[4] as int : 0,
      stickerRemoteId: text(json[5]),
      stickerUniqueId: text(json[6]),
      thumbRemoteId: text(json[7]),
      thumbUniqueId: text(json[8]),
      thumbFormat: json.length > 9 ? text(json[9]) : null,
    );
  }

  /// Parses one TDLib `sticker` object.
  static StickerCatalogPreview? fromSticker(Map<String, dynamic> sticker) {
    final file = sticker.obj('sticker');
    if (file == null) return null;
    final thumbnail = sticker.obj('thumbnail');
    final thumbFile = thumbnail?.obj('file');
    String? text(String? v) => v != null && v.isNotEmpty ? v : null;
    return StickerCatalogPreview(
      emoji: sticker.str('emoji') ?? '',
      format: sticker.obj('format')?.type ?? 'stickerFormatWebp',
      width: sticker.integer('width') ?? 512,
      height: sticker.integer('height') ?? 512,
      customEmojiId: sticker.obj('full_type')?.int64('custom_emoji_id') ?? 0,
      stickerRemoteId: text(file.obj('remote')?.str('id')),
      stickerUniqueId: text(file.obj('remote')?.str('unique_id')),
      thumbRemoteId: text(thumbFile?.obj('remote')?.str('id')),
      thumbUniqueId: text(thumbFile?.obj('remote')?.str('unique_id')),
      thumbFormat: thumbFile == null ? null : thumbnail?.obj('format')?.type,
      stickerFileId: file.integer('id'),
      thumbFileId: thumbFile?.integer('id'),
    );
  }
}

/// What the catalogue knows about one set.
class StickerCatalogSet {
  const StickerCatalogSet({
    required this.id,
    required this.name,
    required this.title,
    required this.stickerType,
    required this.itemCount,
    required this.fetchedAt,
    this.previews = const [],
  });

  final int id;
  final String name;
  final String title;

  /// TDLib's sticker type: stickerTypeRegular, stickerTypeMask or
  /// stickerTypeCustomEmoji.
  final String stickerType;
  final int itemCount;

  /// Unix seconds of the getStickerSet answer this came from.
  final int fetchedAt;
  final List<StickerCatalogPreview> previews;

  bool get isCustomEmoji => stickerType == 'stickerTypeCustomEmoji';

  /// Parses a TDLib `stickerSet`; null when it has no title.
  static StickerCatalogSet? fromStickerSet(
    int id,
    Map<String, dynamic> set, {
    required int fetchedAt,
    int previewCount = 16,
  }) {
    final title = set.str('title');
    if (title == null) return null;
    final stickers = set.objects('stickers') ?? const [];
    final previews = <StickerCatalogPreview>[];
    var count = 0;
    for (final sticker in stickers) {
      final preview = StickerCatalogPreview.fromSticker(sticker);
      if (preview == null) continue;
      count += 1;
      if (previews.length < previewCount) previews.add(preview);
    }
    return StickerCatalogSet(
      id: id,
      name: set.str('name') ?? '',
      title: title,
      stickerType: set.obj('sticker_type')?.type ?? 'stickerTypeRegular',
      itemCount: count,
      fetchedAt: fetchedAt,
      previews: List.unmodifiable(previews),
    );
  }

  Map<String, Object?> toJson() => {
    'k': 's',
    'id': id,
    'n': name,
    't': title,
    'y': stickerType,
    'c': itemCount,
    'f': fetchedAt,
    'p': [for (final p in previews) p.toJson()],
  };

  static StickerCatalogSet? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['t'];
    final type = json['y'];
    final count = json['c'];
    final fetched = json['f'];
    if (id is! int || title is! String || type is! String) return null;
    if (count is! int || fetched is! int) return null;
    final previews = json['p'];
    return StickerCatalogSet(
      id: id,
      name: json['n'] is String ? json['n'] as String : '',
      title: title,
      stickerType: type,
      itemCount: count,
      fetchedAt: fetched,
      previews: List.unmodifiable(
        previews is List
            ? previews
                  .map(StickerCatalogPreview.fromJson)
                  .whereType<StickerCatalogPreview>()
            : const <StickerCatalogPreview>[],
      ),
    );
  }
}

/// Everything read from the logs, merged.
class _CatalogData {
  final Map<int, StickerCatalogSet> sets = {};

  /// Set id → when Telegram said it does not exist.
  final Map<int, int> goneSets = {};
  final Map<int, int> emojiSets = {};

  /// custom_emoji_id → when Telegram had no sticker for it.
  final Map<int, int> unresolvableEmoji = {};

  /// Prefer the latest successful lookup. Older writers recorded account-local
  /// lookup failures as global deletions, even for sets another client knows.
  void apply(Object? record) {
    if (record is! Map<String, dynamic>) return;
    switch (record['k']) {
      case 's':
        final set = StickerCatalogSet.fromJson(record);
        if (set != null) applySet(set);
      case 'g':
        final id = record['id'];
        final at = record['t'];
        if (id is int && at is int) applyGone(id, at);
      case 'e':
        final emoji = record['e'];
        final set = record['s'];
        if (emoji is int && set is int) applyEmoji(emoji, set);
      case 'u':
        final emoji = record['e'];
        final at = record['t'];
        if (emoji is int && at is int) applyUnresolvable(emoji, at);
    }
  }

  void applySet(StickerCatalogSet set) {
    final known = sets[set.id];
    if (known != null && known.fetchedAt > set.fetchedAt) return;
    if (set.itemCount <= 0) return;
    sets[set.id] = set;
    goneSets.remove(set.id);
  }

  void applyGone(int id, int at) {
    if (sets.containsKey(id)) return;
    goneSets[id] = math.max(goneSets[id] ?? 0, at);
  }

  void applyEmoji(int emoji, int set) {
    emojiSets[emoji] = set;
    unresolvableEmoji.remove(emoji);
  }

  void applyUnresolvable(int emoji, int at) {
    if (emojiSets.containsKey(emoji)) return;
    unresolvableEmoji[emoji] = math.max(unresolvableEmoji[emoji] ?? 0, at);
  }

  void merge(_CatalogData other) {
    other.sets.forEach((_, set) => applySet(set));
    other.goneSets.forEach(applyGone);
    other.emojiSets.forEach(applyEmoji);
    other.unresolvableEmoji.forEach(applyUnresolvable);
  }

  /// Drops what a compaction no longer keeps: sets older than
  /// [keepSetsSince] or past the newest [maxSets], their emoji mappings,
  /// and expired negative answers.
  void trim({
    required int keepSetsSince,
    required int maxSets,
    required int dropNegativesBefore,
  }) {
    final dropped = <int>{
      for (final set in sets.values)
        if (set.fetchedAt < keepSetsSince) set.id,
    };
    sets.removeWhere((id, _) => dropped.contains(id));
    if (sets.length > maxSets) {
      final newest = sets.values.toList()
        ..sort((a, b) => b.fetchedAt.compareTo(a.fetchedAt));
      for (final set in newest.skip(maxSets)) {
        sets.remove(set.id);
        dropped.add(set.id);
      }
    }
    // A mapping to a set still being looked up stays.
    emojiSets.removeWhere((_, setId) => dropped.contains(setId));
    goneSets.removeWhere((_, at) => at < dropNegativesBefore);
    unresolvableEmoji.removeWhere((_, at) => at < dropNegativesBefore);
  }

  /// Every record, one JSON object per line.
  String snapshot() {
    final out = StringBuffer();
    for (final set in sets.values) {
      out.writeln(jsonEncode(set.toJson()));
    }
    goneSets.forEach((id, at) {
      out.writeln(jsonEncode({'k': 'g', 'id': id, 't': at}));
    });
    emojiSets.forEach(
      (e, s) => out.writeln(jsonEncode({'k': 'e', 'e': e, 's': s})),
    );
    unresolvableEmoji.forEach((e, at) {
      out.writeln(jsonEncode({'k': 'u', 'e': e, 't': at}));
    });
    return out.toString();
  }
}

/// Encodes and writes a compaction snapshot on a helper isolate.
Future<void> _writeSnapshotOffThread(_CatalogData data, String path) =>
    Isolate.run(() {
      File(path).writeAsStringSync(data.snapshot(), flush: true);
    });

/// The complete lines a log gained since [_LogRead.offset] was last
/// committed, or a failed read.
class _LogRead {
  const _LogRead(this.text, this.offset) : failed = false;
  const _LogRead.failed() : text = null, offset = 0, failed = true;

  /// Null when nothing new (or failed).
  final String? text;

  /// Where the next read starts once [text] is merged.
  final int offset;
  final bool failed;
}

/// Parses big reads on a helper isolate; the result moves back uncopied.
Future<_CatalogData> _parseOffThread(List<String> chunks) =>
    Isolate.run(() => _parseLines(chunks));

/// Parses complete log lines.
_CatalogData _parseLines(List<String> chunks) {
  final data = _CatalogData();
  for (final chunk in chunks) {
    for (final line in const LineSplitter().convert(chunk)) {
      if (line.isEmpty) continue;
      try {
        data.apply(jsonDecode(line));
      } catch (_) {
        // A damaged line costs one cache entry, nothing more.
      }
    }
  }
  return data;
}

class StickerCatalogCache {
  StickerCatalogCache({
    Future<Directory> Function()? supportDirectory,
    int Function()? now,
    this.thumbByteCap = defaultThumbByteCap,
    this.maxSnapshotSets = defaultMaxSnapshotSets,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _now = now ?? _unixNow;

  /// The process-wide catalogue of this engine. The other desktop engine
  /// has its own instance over the same folder.
  static final StickerCatalogCache shared = StickerCatalogCache();

  static const Duration setTtl = Duration(days: 7);
  static const Duration negativeTtl = Duration(days: 1);
  static const Duration setRetention = Duration(days: 180);
  static const int defaultMaxSnapshotSets = 20000;
  static const int defaultThumbByteCap = 64 * 1024 * 1024;

  /// Thumbnails bigger than this are not copied (a sticker without a
  /// thumbnail falls back to its full file).
  static const int maxThumbBytes = 512 * 1024;

  /// Reads past this many bytes are parsed off the UI isolate.
  static const int _isolateParseBytes = 64 * 1024;

  /// Other writers' logs folded into one snapshot once there are this many.
  static const int _compactAt = 12;
  static const Duration _compactAge = Duration(minutes: 10);

  /// A writer idle this long starts a new log instead of appending: its old
  /// one may soon be compacted. Well under [_compactAge].
  static const Duration _rotateAfter = Duration(minutes: 5);

  /// A thumbnail cap check after this many new bytes.
  static const int _evictEveryBytes = 4 * 1024 * 1024;

  final Future<Directory> Function() _supportDirectory;
  final int Function() _now;
  final int thumbByteCap;

  /// Most sets a compacted snapshot keeps, newest first.
  final int maxSnapshotSets;

  static int _unixNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static String _newName() =>
      '${DateTime.now().microsecondsSinceEpoch}-'
      '${math.Random().nextInt(1 << 32).toRadixString(36)}';

  final _CatalogData _data = _CatalogData();

  /// Bytes of each log consumed so far (up to its last complete line).
  final Map<String, int> _offsets = {};
  String _writer = _newName();
  DateTime? _lastAppend;
  final List<String> _pending = [];
  final Set<String> _thumbs = {};
  final Set<String> _touched = {};
  final Map<String, Future<String?>> _storing = {};
  int _storedSinceEvict = 0;
  bool _evictedOnce = false;
  Directory? _root;

  /// Disk work runs one step at a time: a load never reads this instance's
  /// own log while a flush is appending to it.
  Future<void> _lock = Future.value();

  Future<T> _locked<T>(Future<T> Function() body) {
    final result = _lock.then((_) => body());
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Directory> _dir() async => _root ??= Directory(
    '${(await _supportDirectory()).path}/sticker-catalog-v1',
  );

  int get _negativeCutoff => _now() - negativeTtl.inSeconds;

  /// The catalogue's clock, in Unix seconds.
  int now() => _now();

  // ---------------------------------------------------------------- reads

  /// Discoveries from every account, without local file ids or usage data.
  Iterable<StickerCatalogSet> get sets => _data.sets.values;

  StickerCatalogSet? set(int id) => _data.sets[id];

  /// The set needs a background refresh.
  bool isStale(StickerCatalogSet set) =>
      _now() - set.fetchedAt > setTtl.inSeconds;

  /// Telegram recently said this set does not exist.
  bool isGone(int setId) {
    final at = _data.goneSets[setId];
    return at != null && at >= _negativeCutoff;
  }

  int? setForEmoji(int emojiId) => _data.emojiSets[emojiId];

  /// Telegram recently had no sticker for this custom_emoji_id.
  bool isUnresolvableEmoji(int emojiId) {
    final at = _data.unresolvableEmoji[emojiId];
    return at != null && at >= _negativeCutoff;
  }

  @visibleForTesting
  int get setCount => _data.sets.length;

  @visibleForTesting
  void debugIdle(Duration idle) {
    final last = _lastAppend;
    if (last != null) _lastAppend = last.subtract(idle);
  }

  // --------------------------------------------------------------- writes

  void putSet(StickerCatalogSet set) => _put(set.toJson());

  void putGone(int setId) => _put({'k': 'g', 'id': setId, 't': _now()});

  void putEmoji(int emojiId, int setId) {
    if (_data.emojiSets[emojiId] == setId) return;
    _put({'k': 'e', 'e': emojiId, 's': setId});
  }

  void putUnresolvableEmoji(int emojiId) =>
      _put({'k': 'u', 'e': emojiId, 't': _now()});

  void _put(Map<String, Object?> record) {
    _data.apply(record);
    _pending.add(jsonEncode(record));
  }

  /// Appends what was learned since the last flush to this instance's log.
  Future<void> flush() => _locked(() async {
    if (_pending.isEmpty) return;
    final lines = '${_pending.join('\n')}\n';
    _pending.clear();
    try {
      final dir = await _dir();
      final logDir = Directory('${dir.path}/log');
      await logDir.create(recursive: true);
      var log = File('${logDir.path}/$_writer.jsonl');
      final last = _lastAppend;
      // Never append to a file that is gone (compacted) or idle long enough
      // that another engine may be about to compact it: start a new one.
      if (last != null &&
          (DateTime.now().difference(last) > _rotateAfter ||
              !await log.exists())) {
        _writer = _newName();
        log = File('${logDir.path}/$_writer.jsonl');
      }
      final before = await log.exists() ? await log.length() : 0;
      final known = _offsets[log.path] ?? 0;
      await log.writeAsString(lines, mode: FileMode.append, flush: true);
      _lastAppend = DateTime.now();
      // Only this instance writes this file, so it already holds every line
      // in it; a reload need not read them back.
      if (known == before) _offsets[log.path] = await log.length();
    } catch (_) {
      // Not written: keep the lines for the next flush.
      _pending.insert(0, lines.substring(0, lines.length - 1));
    }
  });

  // ---------------------------------------------------------------- loads

  /// Reads whatever the logs gained since the last load — the other
  /// engine's new entries included — and folds other writers' old logs into
  /// one when they pile up. Cheap when nothing changed.
  Future<void> load() => _locked(() async {
    final Directory dir;
    try {
      dir = await _dir();
    } catch (_) {
      return;
    }
    await _loadLogs(dir);
    if (!_evictedOnce) {
      _evictedOnce = true;
      await _indexThumbs(dir);
      unawaited(_evictThumbs());
    }
  });

  Future<void> _loadLogs(Directory dir) async {
    final logDir = Directory('${dir.path}/log');
    final List<File> files;
    try {
      if (!await logDir.exists()) return;
      files = [
        await for (final entry in logDir.list())
          if (entry is File &&
              (entry.path.endsWith('.jsonl') ||
                  entry.path.endsWith('.jsonl.merging')))
            entry,
      ];
    } catch (_) {
      return;
    }
    final present = {for (final f in files) f.path};
    _offsets.removeWhere((path, _) => !present.contains(path));
    final reads = <String, _LogRead>{};
    for (final file in files) {
      final read = await _readNew(file);
      if (read.text != null) reads[file.path] = read;
    }
    if (!await _mergeReads(reads)) return;
    await _compact(dir, files);
  }

  /// Parses [reads] and folds them in; only then are their offsets
  /// committed, so a failed parse is read again next time.
  Future<bool> _mergeReads(Map<String, _LogRead> reads) async {
    if (reads.isEmpty) return true;
    final chunks = [for (final read in reads.values) read.text!];
    final bytes = chunks.fold<int>(0, (sum, c) => sum + c.length);
    try {
      final parsed = bytes > _isolateParseBytes
          ? await _parseOffThread(chunks)
          : _parseLines(chunks);
      _data.merge(parsed);
    } catch (_) {
      return false;
    }
    reads.forEach((path, read) => _offsets[path] = read.offset);
    return true;
  }

  /// The complete lines [file] gained since its committed offset.
  Future<_LogRead> _readNew(File file) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open();
      final length = await raf.length();
      var offset = _offsets[file.path] ?? 0;
      if (offset > length) offset = 0;
      if (offset == length) return _LogRead(null, offset);
      await raf.setPosition(offset);
      final bytes = await raf.read(length - offset);
      // A writer may be mid-line: stop at the last complete one.
      final end = bytes.lastIndexOf(0x0a);
      if (end < 0) return _LogRead(null, offset);
      return _LogRead(
        utf8.decode(bytes.sublist(0, end + 1), allowMalformed: true),
        offset + end + 1,
      );
    } catch (_) {
      return const _LogRead.failed();
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  /// Folds other writers' logs that have not changed for a while into one
  /// snapshot of this instance's merged view. Each log is renamed aside
  /// first; writers never append to a log idle this long (they rotate), so
  /// nothing lands in a file after it was read. A log that cannot be read
  /// is left in place for a later compaction.
  Future<void> _compact(Directory dir, List<File> files) async {
    final own = '${dir.path}/log/$_writer.jsonl';
    final cutoff = DateTime.now().subtract(_compactAge);
    final candidates = <File>[];
    for (final file in files) {
      if (file.path == own) continue;
      try {
        if (file.path.endsWith('.merging') ||
            (await file.lastModified()).isBefore(cutoff)) {
          candidates.add(file);
        }
      } catch (_) {}
    }
    if (candidates.length < _compactAt) return;
    final merging = <File>[];
    for (final file in candidates) {
      if (file.path.endsWith('.merging')) {
        merging.add(file);
        continue;
      }
      try {
        final renamed = await file.rename('${file.path}.merging');
        _offsets[renamed.path] = _offsets.remove(file.path) ?? 0;
        merging.add(renamed);
      } catch (_) {
        // The other engine is compacting it.
      }
    }
    // Pick up anything appended between the last read and the rename.
    final tails = <String, _LogRead>{};
    final readable = <File>[];
    for (final file in merging) {
      final read = await _readNew(file);
      if (read.failed) continue;
      readable.add(file);
      if (read.text != null) tails[file.path] = read;
    }
    if (readable.isEmpty || !await _mergeReads(tails)) return;
    _data.trim(
      keepSetsSince: _now() - setRetention.inSeconds,
      maxSets: maxSnapshotSets,
      dropNegativesBefore: _negativeCutoff,
    );
    final target = File('${dir.path}/log/${_newName()}-c.jsonl');
    final temp = File('${target.path}.tmp');
    try {
      await _writeSnapshotOffThread(_data, temp.path);
      await temp.rename(target.path);
      _offsets[target.path] = await target.length();
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      return;
    }
    for (final file in readable) {
      try {
        await file.delete();
      } catch (_) {}
      _offsets.remove(file.path);
    }
  }

  // ----------------------------------------------------------- thumbnails

  /// Always hashed: unique ids are case-sensitive, and some file systems
  /// are not.
  static String _fileName(String uniqueId) =>
      sha256.convert(utf8.encode(uniqueId)).toString();

  Future<void> _indexThumbs(Directory dir) async {
    try {
      final thumbs = Directory('${dir.path}/thumbs');
      if (!await thumbs.exists()) return;
      await for (final entry in thumbs.list()) {
        if (entry is! File || entry.path.endsWith('.tmp')) continue;
        _thumbs.add(entry.uri.pathSegments.last);
      }
    } catch (_) {}
  }

  /// The cached thumbnail's path when this engine already knows it exists:
  /// synchronous, so a row paints it in its first frame.
  String? knownThumbPath(String uniqueId) {
    final root = _root;
    final name = _fileName(uniqueId);
    if (root == null || !_thumbs.contains(name)) return null;
    final path = '${root.path}/thumbs/$name';
    if (_touched.add(name)) {
      // Used again: move it to the back of the eviction order.
      unawaited(_touch(path));
    }
    return path;
  }

  /// Whether [path] is where this cache keeps [uniqueId]'s thumbnail.
  bool isThumbPath(String uniqueId, String path) {
    final root = _root;
    return root != null && path == '${root.path}/thumbs/${_fileName(uniqueId)}';
  }

  Future<void> _touch(String path) async {
    try {
      await File(path).setLastModified(DateTime.now());
    } catch (_) {}
  }

  /// The cached thumbnail's path, checking the disk (the other engine may
  /// have written it), or null.
  Future<String?> thumbPath(String uniqueId) async {
    final known = knownThumbPath(uniqueId);
    if (known != null) return known;
    try {
      final dir = await _dir();
      final name = _fileName(uniqueId);
      final file = File('${dir.path}/thumbs/$name');
      if (!await file.exists()) return null;
      _thumbs.add(name);
      return knownThumbPath(uniqueId);
    } catch (_) {
      return null;
    }
  }

  /// A cached thumbnail failed to decode: forget it so it is fetched again.
  Future<void> dropThumb(String uniqueId) async {
    final name = _fileName(uniqueId);
    _thumbs.remove(name);
    try {
      final dir = await _dir();
      final file = File('${dir.path}/thumbs/$name');
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Copies a downloaded thumbnail into the cache; returns the cached path.
  /// The caller vouches that [sourcePath] is the file with [uniqueId].
  Future<String?> storeThumb(String uniqueId, String sourcePath) {
    final name = _fileName(uniqueId);
    return _storing[name] ??= _storeThumb(name, sourcePath).whenComplete(() {
      // Not `=> remove(...)`: that returns this very future, and
      // whenComplete would wait on it forever.
      _storing.remove(name);
    });
  }

  Future<String?> _storeThumb(String name, String sourcePath) async {
    try {
      final dir = await _dir();
      final target = File('${dir.path}/thumbs/$name');
      if (_thumbs.contains(name) && await target.exists()) return target.path;
      final source = File(sourcePath);
      final length = await source.length();
      if (length <= 0 || length > maxThumbBytes) return null;
      await target.parent.create(recursive: true);
      final temp = File('${target.path}.${_newName()}.tmp');
      await source.copy(temp.path);
      await temp.rename(target.path);
      _thumbs.add(name);
      _storedSinceEvict += length;
      if (_storedSinceEvict >= _evictEveryBytes) {
        _storedSinceEvict = 0;
        unawaited(_evictThumbs());
      }
      return target.path;
    } catch (_) {
      return null;
    }
  }

  Future<void>? _evicting;

  /// Deletes the least recently used thumbnails until the folder is under
  /// 90% of [thumbByteCap].
  Future<void> _evictThumbs() => _evicting ??= () async {
    try {
      final dir = await _dir();
      final thumbs = Directory('${dir.path}/thumbs');
      if (!await thumbs.exists()) return;
      final entries = <(File, int, DateTime)>[];
      var total = 0;
      await for (final entry in thumbs.list()) {
        if (entry is! File) continue;
        try {
          final stat = await entry.stat();
          if (entry.path.endsWith('.tmp')) {
            // A copy abandoned by a crash.
            if (DateTime.now().difference(stat.modified).inMinutes > 10) {
              await entry.delete();
            }
            continue;
          }
          entries.add((entry, stat.size, stat.modified));
          total += stat.size;
        } catch (_) {}
      }
      if (total <= thumbByteCap) return;
      entries.sort((a, b) => a.$3.compareTo(b.$3));
      final target = thumbByteCap * 9 ~/ 10;
      for (final (file, size, _) in entries) {
        if (total <= target) break;
        try {
          await file.delete();
          _thumbs.remove(file.uri.pathSegments.last);
          total -= size;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _evicting = null;
    }
  }();

  @visibleForTesting
  Future<void> evictThumbsForTesting() => _evictThumbs();
}
