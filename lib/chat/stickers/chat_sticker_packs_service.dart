//
//  chat_sticker_packs_service.dart
//
//  Finds sticker and custom-emoji packs in one chat, or across all accounts.
//  The global finder lists every pack in the local catalogue. Scan progress,
//  senders and usage counts stay private to each account.
//  A [ChatPackScanner] walks messages newest first a
//  batch at a time — for the global finder, every chat's history merged into
//  one timeline by date — and the global scan is saved per account, so a
//  reopened finder resumes it and first catches up on newer messages.
//  Each batch collects sticker set ids (sticker messages) and custom_emoji_ids
//  (text/caption entities, single custom-emoji messages, reactions), resolves
//  the new ones to their sets, and dedupes by set id.
//
//  What a set is — title, size, first items, and which set a custom emoji
//  belongs to — is the same for every account, so it comes from the shared
//  StickerCatalogCache when known and only misses (or week-old entries, in
//  the background) go to Telegram. Whether a set is added is per account:
//  it comes from the account's installed lists, read once on open and kept
//  current by updateInstalledStickerSets.
//

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import 'emoji_store.dart';
import 'sticker_catalog_cache.dart';
import 'sticker_store.dart';

typedef TdQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

class ChatUsedPack {
  ChatUsedPack({
    required this.id,
    required this.title,
    required this.isCustomEmoji,
    required this.itemCount,
    required this.uses,
    required this.lastUsed,
    required this.installed,
    this.installedKnown = true,
    this.users = 0,
    this.previews = const [],
  });

  final int id;
  final String title;
  final bool isCustomEmoji;
  final int itemCount;

  /// Uses in the messages scanned so far; grows as the scan goes back.
  int uses;

  /// Distinct senders (users or chats) behind those uses.
  int users;

  /// Unix time of the newest message that used this pack.
  int lastUsed;

  /// The first items of the set, for the row's preview strip.
  final List<StickerCatalogPreview> previews;
  bool installed;

  /// False for a pack from the catalogue while this account's installed
  /// lists are not known and its own lookup has not answered: the row is
  /// listed without an add button, and is left out of "not added" and of
  /// adding all.
  bool installedKnown;

  /// Known not to be added to this account yet.
  bool get addable => installedKnown && !installed;
}

/// Raw set/emoji references pulled out of message JSON, before resolution.
class ChatPackReferences {
  /// Sticker set id → number of uses.
  final Map<int, int> stickerSets = {};

  /// custom_emoji_id → number of uses.
  final Map<int, int> customEmoji = {};

  /// Newest message date per sticker set id / custom_emoji_id.
  final Map<int, int> stickerSetDates = {};
  final Map<int, int> customEmojiDates = {};

  /// Who used each sticker set id / custom_emoji_id, as sender keys.
  final Map<int, Set<String>> stickerSetUsers = {};
  final Map<int, Set<String>> customEmojiUsers = {};

  Map<String, Object> toJson() => {
    'stickerSets': _counts(stickerSets),
    'customEmoji': _counts(customEmoji),
    'stickerSetDates': _counts(stickerSetDates),
    'customEmojiDates': _counts(customEmojiDates),
    'stickerSetUsers': _users(stickerSetUsers),
    'customEmojiUsers': _users(customEmojiUsers),
  };

  void restore(Map<String, dynamic> json) {
    _readCounts(json['stickerSets'], stickerSets);
    _readCounts(json['customEmoji'], customEmoji);
    _readCounts(json['stickerSetDates'], stickerSetDates);
    _readCounts(json['customEmojiDates'], customEmojiDates);
    _readUsers(json['stickerSetUsers'], stickerSetUsers);
    _readUsers(json['customEmojiUsers'], customEmojiUsers);
  }

  static Map<String, int> _counts(Map<int, int> map) => {
    for (final entry in map.entries) '${entry.key}': entry.value,
  };

  static Map<String, List<String>> _users(Map<int, Set<String>> map) => {
    for (final entry in map.entries) '${entry.key}': [...entry.value],
  };

  static void _readCounts(Object? json, Map<int, int> into) {
    if (json is! Map) return;
    json.forEach((key, value) {
      final id = int.tryParse('$key');
      if (id != null && value is int) into[id] = value;
    });
  }

  static void _readUsers(Object? json, Map<int, Set<String>> into) {
    if (json is! Map) return;
    json.forEach((key, value) {
      final id = int.tryParse('$key');
      if (id != null && value is List) {
        into[id] = value.whereType<String>().toSet();
      }
    });
  }

  void addMessage(Map<String, dynamic> message) {
    final date = message.integer('date') ?? 0;
    final senders = [?senderKey(message.obj('sender_id'))];
    final content = message.obj('content');
    switch (content?.type) {
      case 'messageSticker':
        _addSticker(content!.obj('sticker'), date, senders);
      case 'messageAnimatedEmoji':
        // A plain emoji sent alone animates from Telegram's built-in set,
        // which is not a pack anyone can add; only custom emoji count.
        final sticker = content!.obj('animated_emoji')?.obj('sticker');
        _addEmoji(
          sticker?.obj('full_type')?.int64('custom_emoji_id'),
          date,
          senders,
        );
    }
    for (final text in [content?.obj('text'), content?.obj('caption')]) {
      for (final entity
          in text?.objects('entities') ?? const <Map<String, dynamic>>[]) {
        final type = entity.obj('type');
        if (type?.type != 'textEntityTypeCustomEmoji') continue;
        _addEmoji(type!.int64('custom_emoji_id'), date, senders);
      }
    }
    final reactions = message
        .obj('interaction_info')
        ?.obj('reactions')
        ?.objects('reactions');
    for (final reaction in reactions ?? const <Map<String, dynamic>>[]) {
      final type = reaction.obj('type');
      if (type?.type != 'reactionTypeCustomEmoji') continue;
      // Every reactor is a use; TDLib names only the most recent reactors.
      _addEmoji(
        type!.int64('custom_emoji_id'),
        date,
        [
          for (final sender
              in reaction.objects('recent_sender_ids') ??
                  const <Map<String, dynamic>>[])
            ?senderKey(sender),
        ],
        count: math.max(1, reaction.integer('total_count') ?? 1),
      );
    }
  }

  /// A stable key for a message sender, or null when there is none.
  static String? senderKey(Map<String, dynamic>? sender) =>
      switch (sender?.type) {
        'messageSenderUser' => 'u${sender!.int64('user_id')}',
        'messageSenderChat' => 'c${sender!.int64('chat_id')}',
        _ => null,
      };

  void _addSticker(
    Map<String, dynamic>? sticker,
    int date,
    List<String> senders,
  ) {
    if (sticker == null) return;
    final customEmojiId = sticker.obj('full_type')?.int64('custom_emoji_id');
    if (customEmojiId != null && customEmojiId != 0) {
      _addEmoji(customEmojiId, date, senders);
      return;
    }
    _bump(
      stickerSets,
      stickerSetDates,
      stickerSetUsers,
      sticker.int64('set_id'),
      date,
      senders,
    );
  }

  void _addEmoji(int? id, int date, List<String> senders, {int count = 1}) =>
      _bump(
        customEmoji,
        customEmojiDates,
        customEmojiUsers,
        id,
        date,
        senders,
        count: count,
      );

  static void _bump(
    Map<int, int> counts,
    Map<int, int> dates,
    Map<int, Set<String>> users,
    int? id,
    int date,
    List<String> senders, {
    int count = 1,
  }) {
    if (id == null || id == 0) return;
    counts[id] = (counts[id] ?? 0) + count;
    dates[id] = math.max(dates[id] ?? 0, date);
    (users[id] ??= {}).addAll(senders);
  }
}

/// Where the global finder keeps its scan between window openings: one file
/// per Telegram user, so a reused account slot never inherits another
/// account's results.
class ChatPackScanStore {
  ChatPackScanStore({Future<Directory> Function()? supportDirectory})
    : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectory;

  Future<File> _file(int userId) async {
    final support = await _supportDirectory();
    final owner = sha256.convert(utf8.encode('telegram-user:$userId'));
    return File('${support.path}/sticker-finder-v1/$owner.json');
  }

  /// Reads and decodes on a helper isolate: a long scan's state is
  /// megabytes of JSON the UI thread should not parse.
  Future<Map<String, dynamic>?> read(int userId) async {
    try {
      final file = await _file(userId);
      if (!await file.exists()) return null;
      return await _readOffThread(file.path);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(int userId, Map<String, dynamic> state) async {
    try {
      final file = await _file(userId);
      await _writeOffThread(file.path, state);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> _readOffThread(String path) =>
      Isolate.run(() => _readJson(path));

  static Future<void> _writeOffThread(
    String path,
    Map<String, dynamic> state,
  ) => Isolate.run(() => _writeJson(path, state));

  static Map<String, dynamic>? _readJson(String path) {
    final decoded = jsonDecode(File(path).readAsStringSync());
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  static void _writeJson(String path, Map<String, dynamic> state) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    // Write aside, then rename: a crash mid-write never leaves half a file.
    // A unique name, so two writers never share a half-written temp file.
    final temp = File(
      '$path.${DateTime.now().microsecondsSinceEpoch}-'
      '${math.Random().nextInt(1 << 32).toRadixString(36)}.tmp',
    );
    temp.writeAsStringSync(jsonEncode(state), flush: true);
    temp.renameSync(path);
  }
}

class ChatStickerPacksService {
  ChatStickerPacksService({
    TdQuery? query,
    ChatPackScanStore? store,
    StickerCatalogCache? catalog,
    int Function()? now,
    int? Function()? knownUserId,
    Stream<Map<String, dynamic>> Function()? installedUpdates,
    Future<String?> Function(int fileId)? filePath,
  }) : this._(
         query: query,
         store: store,
         catalog: catalog,
         now: now,
         knownUserId: knownUserId,
         installedUpdates: installedUpdates,
         filePath: filePath,
         // File ids, installed lists and the scan belong to the account that
         // was active when the finder opened; a later account switch must
         // not send its requests, or resolve its file ids, elsewhere.
         slot: query == null || installedUpdates == null || filePath == null
             ? TdClient.shared.activeSlot
             : null,
       );

  /// A finder pinned to account [slot], fed every account's
  /// updateInstalledStickerSets by [allInstalledUpdates] and told which
  /// slot a TDLib client id belongs to by [slotForClient].
  @visibleForTesting
  ChatStickerPacksService.pinned({
    required int slot,
    required TdQuery query,
    required Stream<Map<String, dynamic>> Function() allInstalledUpdates,
    required int? Function(int clientId) slotForClient,
    required Future<String?> Function(int fileId) filePath,
    ChatPackScanStore? store,
    StickerCatalogCache? catalog,
    int Function()? now,
    int? Function()? knownUserId,
  }) : this._(
         query: query,
         store: store,
         catalog: catalog,
         now: now,
         knownUserId: knownUserId,
         installedUpdates: _slotInstalledUpdates(
           slot,
           all: allInstalledUpdates,
           slotForClient: slotForClient,
         ),
         filePath: filePath,
         slot: slot,
       );

  ChatStickerPacksService._({
    required TdQuery? query,
    required ChatPackScanStore? store,
    required StickerCatalogCache? catalog,
    required int Function()? now,
    required int? Function()? knownUserId,
    required Stream<Map<String, dynamic>> Function()? installedUpdates,
    required Future<String?> Function(int fileId)? filePath,
    required int? slot,
  }) : _store = store ?? ChatPackScanStore(),
       _now = now ?? _unixNow,
       _knownUserId = knownUserId ?? _proxyUserId,
       accountSlot = slot,
       _env = _ScanEnv(
         query: query ?? _slotQuery(slot!),
         catalog: catalog ?? StickerCatalogCache.shared,
         installedUpdates: installedUpdates ?? _slotInstalledUpdates(slot!),
         filePath: filePath ?? _slotFilePath(slot!),
       );

  /// The account this finder works on, when pinned to one (null when every
  /// TDLib seam was injected).
  final int? accountSlot;

  /// Scanners this service opened that are still open, so an add made here
  /// reaches their installed state at once.
  final Set<ChatPackScanner> _open = {};

  final ChatPackScanStore _store;
  final int Function() _now;
  final int? Function() _knownUserId;
  final _ScanEnv _env;

  TdQuery get _query => _env.query;

  static int _unixNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// A desktop utility window already knows whose window it is.
  static int? _proxyUserId() => TdClient.shared.proxyAccountUserId;

  static TdQuery _slotQuery(int slot) =>
      (request) => TdClient.shared.queryForSlot(request, slot);

  /// [slot]'s installed-list updates. One that does not say which client
  /// sent it is not attributed to any account (a secondary engine's proxy
  /// stamps every update with its client id).
  static Stream<Map<String, dynamic>> Function() _slotInstalledUpdates(
    int slot, {
    Stream<Map<String, dynamic>> Function()? all,
    int? Function(int clientId)? slotForClient,
  }) =>
      () =>
          (all?.call() ??
                  TdClient.shared.updatesOf(
                    'updateInstalledStickerSets',
                    allAccounts: true,
                  ))
              .where((update) {
                final clientId = update.integer('@client_id');
                if (clientId == null) return false;
                final from = (slotForClient ?? TdClient.shared.slotForClient)(
                  clientId,
                );
                return from == slot;
              });

  static Future<String?> Function(int fileId) _slotFilePath(int slot) =>
      (fileId) =>
          TdFileCenter.shared.pathFor(TdFileRef(id: fileId), accountSlot: slot);

  ChatPackScanner _track(ChatPackScanner scanner) {
    _open.add(scanner);
    scanner._onClose = () => _open.remove(scanner);
    return scanner;
  }

  /// One chat's history, newest first. Not kept between openings: a single
  /// chat rescans in moments.
  ChatPackScanner chatScanner(int chatId) =>
      _track(ChatPackScanner._(_env, walks: [_Walk.chat(chatId)]).._prepare());

  /// All cached packs, plus discoveries from the main list and archive.
  ///
  /// Resumes this account's previous scan and puts a new walk in front of
  /// it covering only messages sent since that scan began, so a reopened
  /// finder shows what it found before, counts what arrived since, and
  /// counts nothing twice.
  Future<ChatPackScanner> openGlobalScanner() async {
    // The catalogue loads while this account's scan is read back. Errors
    // are handled now, not when the scanner gets to it.
    final catalogLoad = _env.catalog.load().then((_) {}, onError: (_) {});
    var userId = _knownUserId();
    if (userId == null) {
      try {
        userId = (await _query({'@type': 'getMe'})).int64('id');
      } catch (_) {}
    }
    final saved = userId == null ? null : await _store.read(userId);
    final scanner =
        (saved == null ? null : ChatPackScanner._restore(_env, saved)) ??
        ChatPackScanner._(_env, walks: []);
    _track(scanner)._prepare(catalogLoad: catalogLoad);
    final owner = userId;
    if (owner != null) {
      scanner._persist = (state) => _store.write(owner, state);
    }
    final now = _now();
    if (now > scanner._top) {
      scanner._walks.insert(0, _Walk.global(floor: scanner._top, ceiling: now));
      scanner._top = now;
    }
    await catalogLoad;
    scanner._seedGlobalCatalog();
    return scanner;
  }

  /// Resolve the full set on the same client that owns the finder. Only
  /// account-neutral preview descriptors go back to the shared catalogue.
  Future<Map<String, dynamic>> loadDetail(int id) async {
    final raw = await _env.getSet(id);
    final set = StickerCatalogSet.fromStickerSet(
      id,
      raw,
      fetchedAt: _env.catalog.now(),
    );
    if (set != null) {
      _env.catalog.putSet(set);
      unawaited(_env.catalog.flush());
    }
    return raw;
  }

  Future<void> changeInstalled(int id, {required bool installed}) async {
    Future<void> change() async {
      await _query({
        '@type': 'changeStickerSet',
        'set_id': id,
        'is_installed': installed,
        'is_archived': false,
      });
    }

    try {
      await change();
    } on TdError catch (error) {
      // A shared row may be the first time this client has seen this id.
      if (error.code != 400 ||
          !installed ||
          rateLimitRetryAfter(error) != null) {
        rethrow;
      }
      await _env.searchByName(id);
      await change();
    }
  }

  Future<bool> install(ChatUsedPack pack) async {
    try {
      await changeInstalled(pack.id, installed: true);
      pack
        ..installed = true
        ..installedKnown = true;
      // Until TDLib's updateInstalledStickerSets confirms it, an older
      // installed list must not turn the row back into "Add".
      for (final scanner in _open) {
        scanner._noteInstalled(pack.id, isCustomEmoji: pack.isCustomEmoji);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Re-reads [pack]'s added state on this finder's account, as after the
  /// set's detail page (which can add or remove it), and mirrors it into
  /// the open scanners; true if the row changed.
  Future<bool> refreshInstalled(ChatUsedPack pack) async {
    final bool? installed;
    try {
      final set = await _env.getSet(pack.id);
      installed = set.boolean('is_installed');
    } catch (_) {
      return false;
    }
    if (installed == null) return false;
    final changed = installed != pack.installed || !pack.installedKnown;
    pack
      ..installed = installed
      ..installedKnown = true;
    for (final scanner in _open) {
      if (installed) {
        scanner._noteInstalled(pack.id, isCustomEmoji: pack.isCustomEmoji);
      } else {
        scanner._noteRemoved(pack.id);
      }
    }
    return changed;
  }

  /// Installs every pack known not to be installed; returns how many
  /// succeeded.
  Future<int> installAll(Iterable<ChatUsedPack> packs) async {
    var added = 0;
    for (final pack in packs.where((p) => p.addable).toList()) {
      if (await install(pack)) added += 1;
    }
    if (added > 0) refreshComposerStores();
    return added;
  }

  static void refreshComposerStores() {
    StickerStore.shared.invalidate();
    EmojiStore.shared.invalidate();
  }
}

/// Upper bound for a chat whose newest message date is not known yet.
const int _unknownDate = 1 << 62;

class _ChatCursor {
  _ChatCursor(this.chatId, this.upperBound);

  final int chatId;

  /// No message still to be handed out is newer than this.
  int upperBound;

  /// Where the next page is read from.
  int fromMessageId = 0;

  /// The last message handed out. A restored scan reads from here, so
  /// messages fetched but not yet handed out are read again, not lost.
  int resumeFromId = 0;

  /// Nothing left to fetch.
  bool exhausted = false;

  /// The newest id of the unbroken run this cursor has processed so far, so
  /// each message it hands out extends one index range instead of opening
  /// a new one.
  int? runHigh;
  final Queue<Map<String, dynamic>> buffer = Queue();

  bool get live => buffer.isNotEmpty || !exhausted;
  int get head =>
      buffer.isNotEmpty ? (buffer.first.integer('date') ?? 0) : upperBound;

  Map<String, Object?> toJson() => {
    'chat': chatId,
    'bound': upperBound,
    'from': resumeFromId,
    'run': runHigh,
    'done': exhausted && buffer.isEmpty,
  };

  static _ChatCursor? fromJson(Object? json) {
    if (json is! Map) return null;
    final chat = json['chat'];
    final bound = json['bound'];
    final from = json['from'];
    if (chat is! int || bound is! int || from is! int) return null;
    final run = json['run'];
    return _ChatCursor(chat, bound)
      ..fromMessageId = from
      ..resumeFromId = from
      ..runHigh = run is int ? run : null
      ..exhausted = json['done'] == true;
  }
}

class _ChatListSource {
  _ChatListSource(this.listType);

  /// chatListMain or chatListArchive.
  final String listType;
  int loaded = 0;
  bool exhausted = false;

  /// Every chat not loaded yet had its last message at or before this.
  int boundary = _unknownDate;

  Map<String, dynamic> get chatList => {'@type': listType};

  Map<String, Object> toJson() => {
    'list': listType,
    'loaded': loaded,
    'done': exhausted,
    'boundary': boundary,
  };

  static _ChatListSource? fromJson(Object? json) {
    if (json is! Map) return null;
    final list = json['list'];
    final loaded = json['loaded'];
    final boundary = json['boundary'];
    if (list is! String || loaded is! int || boundary is! int) return null;
    return _ChatListSource(list)
      ..loaded = loaded
      ..boundary = boundary
      ..exhausted = json['done'] == true;
  }
}

/// Message ids already processed, per chat, as inclusive id ranges.
///
/// Every chat is read newest first in unbroken runs, so a chat holds a
/// handful of ranges however many messages it has. A message inside a range
/// is never counted again, and a read that lands in one jumps below it
/// rather than paging through messages already seen.
class _ReadIndex {
  final Map<int, List<(int, int)>> _ranges = {};

  (int, int)? rangeOf(int chatId, int id) {
    for (final range in _ranges[chatId] ?? const <(int, int)>[]) {
      if (range.$1 <= id && id <= range.$2) return range;
    }
    return null;
  }

  void add(int chatId, int low, int high) {
    var merged = (math.min(low, high), math.max(low, high));
    final kept = <(int, int)>[];
    for (final range in _ranges[chatId] ?? const <(int, int)>[]) {
      if (range.$1 <= merged.$2 && merged.$1 <= range.$2) {
        merged = (math.min(range.$1, merged.$1), math.max(range.$2, merged.$2));
      } else {
        kept.add(range);
      }
    }
    _ranges[chatId] = kept..add(merged);
  }

  bool hasRanges(int chatId) => _ranges[chatId]?.isNotEmpty ?? false;

  int get rangeCount =>
      _ranges.values.fold(0, (total, ranges) => total + ranges.length);

  Map<String, List<List<int>>> toJson() => {
    for (final entry in _ranges.entries)
      '${entry.key}': [
        for (final range in entry.value) [range.$1, range.$2],
      ],
  };

  void restore(Object? json) {
    if (json is! Map) return;
    json.forEach((key, value) {
      final chatId = int.tryParse('$key');
      if (chatId == null || value is! List) return;
      for (final range in value) {
        if (range is List &&
            range.length == 2 &&
            range[0] is int &&
            range[1] is int) {
          add(chatId, range[0] as int, range[1] as int);
        }
      }
    });
  }
}

/// Messages fetched past a walk's floor, starting right below [after].
class _Spill {
  const _Spill({
    required this.after,
    required this.messages,
    required this.nextFrom,
    required this.exhausted,
  });

  final int after;
  final List<Map<String, dynamic>> messages;
  final int nextFrom;
  final bool exhausted;
}

/// One newest-first walk over the messages dated in (floor, ceiling].
///
/// A reopened finder adds a walk above the previous one's ceiling, so walks
/// never overlap: each message is counted by exactly one of them.
class _Walk {
  _Walk({
    required this.floor,
    required this.ceiling,
    List<_ChatCursor> cursors = const [],
    List<_ChatListSource> sources = const [],
    Set<int> knownChats = const {},
  }) : cursors = [...cursors],
       sources = [...sources],
       knownChats = {...knownChats, for (final c in cursors) c.chatId};

  factory _Walk.global({required int floor, required int ceiling}) => _Walk(
    floor: floor,
    ceiling: ceiling,
    sources: [
      _ChatListSource('chatListMain'),
      _ChatListSource('chatListArchive'),
    ],
  );

  factory _Walk.chat(int chatId) => _Walk(
    floor: 0,
    ceiling: _unknownDate,
    cursors: [_ChatCursor(chatId, _unknownDate)],
  );

  final int floor;
  final int ceiling;
  final List<_ChatCursor> cursors;
  final List<_ChatListSource> sources;
  final Set<int> knownChats;
  bool exhausted = false;

  Map<String, Object?> toJson() => {
    'floor': floor,
    'ceiling': ceiling,
    'cursors': [for (final c in cursors) c.toJson()],
    'sources': [for (final s in sources) s.toJson()],
    'chats': [...knownChats],
  };

  static _Walk? fromJson(Object? json) {
    if (json is! Map) return null;
    final floor = json['floor'];
    final ceiling = json['ceiling'];
    final cursors = json['cursors'];
    final sources = json['sources'];
    final chats = json['chats'];
    if (floor is! int || ceiling is! int) return null;
    if (cursors is! List || sources is! List || chats is! List) return null;
    return _Walk(
      floor: floor,
      ceiling: ceiling,
      cursors: cursors
          .map(_ChatCursor.fromJson)
          .whereType<_ChatCursor>()
          .toList(),
      sources: sources
          .map(_ChatListSource.fromJson)
          .whereType<_ChatListSource>()
          .toList(),
      knownChats: chats.whereType<int>().toSet(),
    );
  }
}

/// What a scanner talks to: TDLib, the shared catalogue, and where the
/// account's installed-set changes and downloaded files come from.
class _ScanEnv {
  const _ScanEnv({
    required this.query,
    required this.catalog,
    required this.installedUpdates,
    required this.filePath,
  });

  final TdQuery query;
  final StickerCatalogCache catalog;
  final Stream<Map<String, dynamic>> Function() installedUpdates;
  final Future<String?> Function(int fileId) filePath;

  bool _validSet(Map<String, dynamic> raw, int id) =>
      raw.int64('id') == id &&
      (raw.str('title')?.isNotEmpty ?? false) &&
      (raw
              .objects('stickers')
              ?.any((item) => item.obj('sticker')?.integer('id') != null) ??
          false);

  /// A set id alone may be unknown to a fresh TDLib client. Resolve its
  /// short name to obtain this account's file references and access to it.
  Future<Map<String, dynamic>> getSet(int id) async {
    try {
      final raw = await query({'@type': 'getStickerSet', 'set_id': id});
      if (_validSet(raw, id)) return raw;
    } on TdError catch (error) {
      if (error.code != 400 ||
          catalog.set(id) == null ||
          rateLimitRetryAfter(error) != null) {
        rethrow;
      }
    }
    return searchByName(id);
  }

  Future<Map<String, dynamic>> searchByName(int id) async {
    final name = catalog.set(id)?.name.trim() ?? '';
    if (name.isEmpty) throw StateError('No sticker set name for $id');
    final raw = await query({
      '@type': 'searchStickerSet',
      'name': name,
      'ignore_cache': true,
    });
    // Short names can be reassigned. Never display or install a different set.
    if (!_validSet(raw, id)) {
      throw StateError('Could not resolve sticker set $id');
    }
    return raw;
  }
}

/// Walks messages newest first and keeps the packs found so far.
///
/// Pack details come from the shared [StickerCatalogCache] when it has them
/// and otherwise from getStickerSet, which Telegram rate-limits. Misses are
/// looked up by a background worker a few at a time, rows on screen first,
/// then week-old catalogue entries are refreshed last; none of it blocks
/// the scan. A rate limit pauses the worker for as long as Telegram asks;
/// only "this set does not exist" is final.
class ChatPackScanner {
  ChatPackScanner._(this._env, {required List<_Walk> walks})
    : _query = _env.query,
      _walks = [...walks];

  static const int batchSize = 400;
  static const int previewCount = 16;
  static const int _pageSize = 100;
  static const int _chatPage = 50;
  static const int _fetchConcurrency = 6;
  static const int _setConcurrency = 4;
  static const int _emojiBatch = 200;
  static const int _emojiConcurrency = 3;
  static const List<String> _stickerTypes = [
    'stickerTypeRegular',
    'stickerTypeMask',
    'stickerTypeCustomEmoji',
  ];
  static const int _maxAttempts = 3;
  static const int _stateVersion = 2;
  static const Duration _saveInterval = Duration(seconds: 3);
  static const Duration _setTimeout = Duration(seconds: 20);

  /// A download by another account's remote id that takes this long is
  /// treated as a stale reference.
  static const Duration _remoteFileWait = Duration(seconds: 30);

  final _ScanEnv _env;
  final TdQuery _query;

  StickerCatalogCache get _catalog => _env.catalog;

  /// Newest window first.
  final List<_Walk> _walks;
  final ChatPackReferences _refs = ChatPackReferences();
  final _ReadIndex _read = _ReadIndex();

  /// Messages a newer walk fetched below its floor, per chat: exactly the
  /// page an older walk needs next once it reaches the same point, handed
  /// over instead of fetched again.
  final Map<int, _Spill> _spills = {};
  final LinkedHashMap<int, ChatUsedPack> _packs = LinkedHashMap();

  /// Between a batch's first read and its counts landing in [_refs]: a save
  /// now would record cursor positions and index ranges past messages not
  /// yet counted, and a reopened scan would skip them. Saves wait.
  bool _loading = false;
  bool _saveAfterLoad = false;

  /// Packs looked up this session: previews and added state are current.
  /// The rest came from the catalogue or the saved scan.
  final Set<int> _fresh = {};
  final Set<int> _unresolvableSets = {};
  final Map<int, int> _emojiSets = {};

  /// Set ids waiting for getStickerSet, in discovery order.
  final LinkedHashSet<int> _queue = LinkedHashSet();

  /// Rows asked for on screen, most recent last; may hold ids that were
  /// looked up since (skipped when taken) and repeats (compacted when it
  /// grows), so a request is O(1) however long the queue is.
  final List<int> _urgent = [];
  int? _lastRequested;

  /// Catalogue entries past their freshness, refreshed when nothing else
  /// is waiting.
  final LinkedHashSet<int> _refreshQueue = LinkedHashSet();
  final Set<int> _inFlight = {};
  final Map<int, int> _attempts = {};

  /// Queued by [requestRefresh]: looked up even when the catalogue and the
  /// installed lists already cover the row.
  final Set<int> _refreshAsked = {};

  /// Lookups that were in flight when their set was added here: the answer
  /// may predate the add.
  final Set<int> _addedInFlight = {};

  /// Sets added here per sticker type, until TDLib's next installed-list
  /// update for that type (which has them) arrives: an installed-list read
  /// that was already in flight, or no list at all yet, must not undo them.
  final Map<String, Set<int>> _localAdds = {};
  Completer<void>? _worker;
  DateTime? _pausedUntil;
  bool _closed = false;

  /// Called whenever a looked-up pack changes the list.
  void Function()? onChanged;

  /// Lets the service that opened this scanner forget it once closed.
  void Function()? _onClose;

  /// Catalogue read and installed lists fetched; see [_prepare].
  Future<void> _ready = Future.value();

  /// This account's installed set ids per sticker type, once known.
  final Map<String, Set<int>> _installedByType = {};
  bool _installedFailed = false;
  StreamSubscription<Map<String, dynamic>>? _installedSub;
  final Map<String, Future<String?>> _thumbLoads = {};

  /// Bumps whenever a pack is added, replaced, removed or recounted, so
  /// views can reuse lists derived from the packs until it moves.
  int get revision => _revision;
  int _revision = 0;
  int _membershipRevision = -1;
  List<ChatUsedPack> _stickers = const [];
  List<ChatUsedPack> _emoji = const [];

  /// Queue entries touched by [requestPack] and by taking work; a test seam
  /// showing requests stay O(1) however many rows are queued.
  @visibleForTesting
  int debugQueueWork = 0;

  /// The newest ceiling any walk has had; a reopened scan starts above it.
  int _top = 0;
  Future<void> Function(Map<String, dynamic> state)? _persist;
  DateTime? _lastSaved;
  Future<void>? _saving;
  bool _saveAgain = false;

  int scannedMessages = 0;

  @visibleForTesting
  int get readRangeCount => _read.rangeCount;

  /// True once every walk has read its window to the end.
  bool get exhausted => _walks.every((walk) => walk.exhausted);

  /// Packs found so far, in discovery order (newest use first). The same
  /// list instance until the packs change.
  List<ChatUsedPack> get stickers {
    _splitTabs();
    return _stickers;
  }

  List<ChatUsedPack> get emoji {
    _splitTabs();
    return _emoji;
  }

  /// The installed lists are known and kept current by updates, so a
  /// pack's added state needs no lookup of its own.
  bool get tracksInstalled => _installedComplete;

  bool get _installedComplete =>
      _stickerTypes.every(_installedByType.containsKey);

  void _splitTabs() {
    if (_membershipRevision == _revision) return;
    _membershipRevision = _revision;
    _stickers = List.unmodifiable([
      for (final p in _packs.values)
        if (!p.isCustomEmoji) p,
    ]);
    _emoji = List.unmodifiable([
      for (final p in _packs.values)
        if (p.isCustomEmoji) p,
    ]);
  }

  static ChatPackScanner? _restore(_ScanEnv env, Map<String, dynamic> json) {
    final version = json['version'];
    if (version != 1 && version != _stateVersion) return null;
    final walks = json['walks'];
    final refs = json['refs'];
    final top = json['top'];
    if (walks is! List || refs is! Map<String, dynamic> || top is! int) {
      return null;
    }
    final scanner = ChatPackScanner._(
      env,
      walks: walks.map(_Walk.fromJson).whereType<_Walk>().toList(),
    );
    scanner._top = top;
    scanner.scannedMessages = json.integer('scannedMessages') ?? 0;
    scanner._refs.restore(refs);
    scanner._read.restore(json['read']);
    final emojiSets = json['emojiSets'];
    if (emojiSets is Map) {
      emojiSets.forEach((key, value) {
        final emojiId = int.tryParse('$key');
        if (emojiId != null && value is int) {
          scanner._emojiSets[emojiId] = value;
        }
      });
    }
    // Old scans saved misses without timestamps. Let the catalogue's
    // expiring negatives and newer discoveries decide what to retry.
    final packs = json['packs'];
    if (packs is Map) {
      packs.forEach((key, value) {
        final id = int.tryParse('$key');
        if (id == null || value is! Map) return;
        final title = value['t'];
        final count = value['n'];
        if (title is! String || count is! int) return;
        scanner._packs[id] = ChatUsedPack(
          id: id,
          title: title,
          isCustomEmoji: value['e'] == true,
          itemCount: count,
          uses: 0,
          lastUsed: 0,
          installed: value['i'] == true,
        );
      });
    }
    return scanner;
  }

  Map<String, dynamic> toJson() => {
    'version': _stateVersion,
    'top': _top,
    'scannedMessages': scannedMessages,
    'refs': _refs.toJson(),
    'read': _read.toJson(),
    'emojiSets': {
      for (final entry in _emojiSets.entries) '${entry.key}': entry.value,
    },
    // Enough to list, sort and filter a reopened scan with no network; the
    // previews come back as rows are shown. A pack whose added state is not
    // known is left for the reopened scan to work out again.
    'packs': {
      for (final pack in _packs.values)
        if (pack.uses > 0 && pack.installedKnown)
          '${pack.id}': {
            't': pack.title,
            'n': pack.itemCount,
            'e': pack.isCustomEmoji,
            'i': pack.installed,
          },
    },
    // A finished walk only matters through its ceiling, which [_top] keeps.
    'walks': [
      for (final walk in _walks)
        if (!walk.exhausted) walk.toJson(),
    ],
  };

  /// Saves the scan for the next opening, at most every few seconds unless
  /// [force]d. Scanners that are not kept (one chat) do nothing.
  Future<void> save({bool force = false}) async {
    final persist = _persist;
    if (persist == null) return;
    if (_loading) {
      _saveAfterLoad = true;
      return;
    }
    final now = DateTime.now();
    final last = _lastSaved;
    if (!force && last != null && now.difference(last) < _saveInterval) return;
    _lastSaved = now;
    // One write at a time: a save asked for mid-write becomes one more
    // write of the newest state, never two writes racing on the file.
    final running = _saving;
    if (running != null) {
      _saveAgain = true;
      return running;
    }
    final saving = _saving = () async {
      do {
        _saveAgain = false;
        await persist(toJson());
      } while (_saveAgain);
    }();
    try {
      await saving;
    } finally {
      _saving = null;
    }
  }

  /// Reads the catalogue and this account's installed lists, and listens
  /// for installed-list changes, in the background from the start.
  void _prepare({Future<void>? catalogLoad}) {
    _installedSub ??= _env.installedUpdates().listen(_onInstalledUpdate);
    _ready = Future.wait([
      catalogLoad ?? _catalog.load(),
      // Usually answered from TDLib's local copy. A slow answer does not
      // hold the scan: it is mirrored onto the rows when it lands.
      _loadInstalled().timeout(
        _installedWait,
        onTimeout: () {
          if (_installedComplete) return;
          _installedFailed = true;
          _lastRequested = null;
          onChanged?.call();
        },
      ),
    ]).then((_) {}, onError: (_) {});
  }

  static const Duration _installedWait = Duration(seconds: 5);

  Future<void> _loadInstalled() async {
    final results = await Future.wait(
      _stickerTypes.map((type) async {
        try {
          final res = await _query({
            '@type': 'getInstalledStickerSets',
            'sticker_type': {'@type': type},
          });
          return {
            for (final set
                in res.objects('sets') ?? const <Map<String, dynamic>>[])
              ?set.int64('id'),
          };
        } catch (_) {
          return null;
        }
      }),
    );
    for (var i = 0; i < _stickerTypes.length; i++) {
      final ids = results[i];
      if (ids == null) {
        if (!_installedByType.containsKey(_stickerTypes[i])) {
          _installedFailed = true;
        }
        continue;
      }
      // An update that landed meanwhile is newer than this answer.
      _installedByType.putIfAbsent(_stickerTypes[i], () => ids);
    }
    if (_installedComplete) _installedFailed = false;
    final changed = _applyInstalled();
    if (_installedFailed) {
      // Rows fall back to a lookup each: let the shown ones ask again.
      _lastRequested = null;
      onChanged?.call();
    } else if (changed) {
      onChanged?.call();
    }
  }

  void _onInstalledUpdate(Map<String, dynamic> update) {
    final type = update.obj('sticker_type')?.type;
    final ids = update.int64Array('sticker_set_ids');
    if (type == null || ids == null || !_stickerTypes.contains(type)) return;
    _installedByType[type] = ids.toSet();
    // TDLib's own list for this type now includes (or has since dropped)
    // what was added here.
    _localAdds.remove(type);
    // Updates can complete lists an earlier read could not get.
    if (_installedComplete) _installedFailed = false;
    if (_applyInstalled()) onChanged?.call();
  }

  /// [ChatStickerPacksService.install] added set [id]. Kept as a local
  /// add, so an update for another sticker type, an installed-list read
  /// already in flight, or lists not loaded yet do not turn the row back
  /// into "Add"; TDLib's own update for this type replaces it.
  void _noteInstalled(int id, {required bool isCustomEmoji}) {
    final type = isCustomEmoji
        ? 'stickerTypeCustomEmoji'
        : (_catalog.set(id)?.stickerType ?? 'stickerTypeRegular');
    (_localAdds[type] ??= {}).add(id);
    if (_inFlight.contains(id)) _addedInFlight.add(id);
    final pack = _packs[id];
    if (pack != null && (!pack.installed || !pack.installedKnown)) {
      pack
        ..installed = true
        ..installedKnown = true;
      _revision += 1;
    }
  }

  /// Set [id] was removed on this account (seen on its detail page).
  void _noteRemoved(int id) {
    for (final ids in _localAdds.values) {
      ids.remove(id);
    }
    for (final ids in _installedByType.values) {
      ids.remove(id);
    }
    final pack = _packs[id];
    if (pack != null && (pack.installed || !pack.installedKnown)) {
      pack
        ..installed = false
        ..installedKnown = true;
      _revision += 1;
    }
  }

  bool _addedHere(int id) => _localAdds.values.any((ids) => ids.contains(id));

  /// This account's added state for [id], or null while not known.
  bool? _installedOf(int id) {
    if (!_installedComplete) return null;
    for (final ids in _installedByType.values) {
      if (ids.contains(id)) return true;
    }
    return _addedHere(id);
  }

  /// Mirrors the installed lists onto every pack; true if any changed.
  bool _applyInstalled() {
    if (!_installedComplete) return false;
    var changed = false;
    for (final pack in _packs.values) {
      final installed = _installedOf(pack.id)!;
      if (pack.installed != installed || !pack.installedKnown) {
        pack
          ..installed = installed
          ..installedKnown = true;
        changed = true;
      }
    }
    if (changed) _revision += 1;
    return changed;
  }

  /// A pack from the catalogue's details. Its added state comes from the
  /// installed lists, else from [installed] (a saved scan's), else it is
  /// unknown until the lists or a lookup say.
  ChatUsedPack _packFromCatalog(StickerCatalogSet set, {bool? installed}) {
    final tracked = _installedOf(set.id);
    return ChatUsedPack(
      id: set.id,
      title: set.title,
      isCustomEmoji: set.isCustomEmoji,
      itemCount: set.itemCount,
      uses: 0,
      lastUsed: 0,
      installed: tracked ?? installed ?? _addedHere(set.id),
      installedKnown:
          tracked != null || installed != null || _addedHere(set.id),
      previews: set.previews,
    );
  }

  /// The global finder starts with the whole catalogue, even on an account
  /// with no history. Usage and installed state come only from this account.
  void _seedGlobalCatalog() {
    for (final id in _refs.customEmoji.keys) {
      final setId = _catalog.setForEmoji(id);
      if (setId != null) _emojiSets[id] = setId;
    }
    for (final cached in _catalog.sets) {
      final saved = _packs[cached.id];
      _packs[cached.id] = _packFromCatalog(cached, installed: saved?.installed);
      // Don't refresh thousands of another account's packs at startup.
      if (saved != null && _catalog.isStale(cached)) {
        _refreshQueue.add(cached.id);
      }
    }
    _recount();
    _enqueueUnknown();
  }

  /// Wait for the installed lists when the caller needs settled add buttons.
  Future<void> resolveKnown() => _ready;

  /// Scans the next [messages] messages and folds them into the packs.
  Future<void> loadMore({int messages = batchSize}) async {
    final batch = <Map<String, dynamic>>[];
    _loading = true;
    try {
      for (final walk in _walks) {
        if (batch.length >= messages) break;
        if (walk.exhausted) continue;
        batch.addAll(await _next(walk, messages - batch.length));
      }
    } finally {
      for (final message in batch) {
        _refs.addMessage(message);
      }
      scannedMessages += batch.length;
      _loading = false;
      if (_saveAfterLoad) {
        _saveAfterLoad = false;
        unawaited(save(force: true));
      }
    }
    await _ready;
    await _resolveEmoji();
    _enqueueUnknown();
    _recount();
  }

  /// A row for [id] is on screen: look it up next if it has no details yet
  /// (or, when the installed lists could not be read, no current added
  /// state). Rows the catalogue filled need nothing.
  void requestPack(int id) {
    debugQueueWork += 1;
    if (_lastRequested == id) return;
    _lastRequested = id;
    if (!_canLookup(id)) return;
    final cached = _catalog.set(id);
    if (cached != null && !_installedFailed && !_queue.contains(id)) {
      if (_catalog.isStale(cached)) {
        _refreshQueue.add(id);
        _startWorker();
      }
      return;
    }
    _refreshQueue.remove(id);
    // Most recent request first: that is the row the user just scrolled to.
    _queue.add(id);
    _urgent.add(id);
    if (_urgent.length > 4 * _queue.length + 64) _compactUrgent();
    _startWorker();
  }

  /// A preview of [id] could not be fetched from what the catalogue knows:
  /// look the set up again this session for current file references.
  void requestRefresh(int id) {
    if (!_canLookup(id)) return;
    _refreshQueue.remove(id);
    _refreshAsked.add(id);
    _queue.add(id);
    _urgent.add(id);
    _lastRequested = id;
    _startWorker();
  }

  bool _canLookup(int id) =>
      !_closed &&
      !_fresh.contains(id) &&
      !_inFlight.contains(id) &&
      !_unresolvableSets.contains(id) &&
      (_attempts[id] ?? 0) < _maxAttempts;

  /// Whether a queued lookup of [id] is still worth making: not once the
  /// catalogue has its details and the installed lists say whether it is
  /// added, unless a preview asked for current file references.
  bool _stillNeeded(int id) {
    if (_refreshAsked.remove(id)) return true;
    return !(_installedComplete &&
        _packs.containsKey(id) &&
        _catalog.set(id) != null);
  }

  /// Keeps the newest request of each still-queued id, oldest first.
  void _compactUrgent() {
    final seen = <int>{};
    final kept = <int>[];
    for (var i = _urgent.length - 1; i >= 0; i--) {
      final id = _urgent[i];
      if (_queue.contains(id) && seen.add(id)) kept.add(id);
    }
    debugQueueWork += _urgent.length;
    _urgent
      ..clear()
      ..addAll(kept.reversed);
  }

  /// The next lookups: rows on screen (latest first), then misses in
  /// discovery order, then stale catalogue entries.
  List<int> _takeBatch() {
    final batch = <int>[];
    while (batch.length < _setConcurrency && _urgent.isNotEmpty) {
      final id = _urgent.removeLast();
      debugQueueWork += 1;
      if (_queue.remove(id) && _stillNeeded(id)) batch.add(id);
    }
    while (batch.length < _setConcurrency && _queue.isNotEmpty) {
      final id = _queue.first;
      _queue.remove(id);
      if (_stillNeeded(id)) batch.add(id);
    }
    while (batch.length < _setConcurrency && _refreshQueue.isNotEmpty) {
      final id = _refreshQueue.first;
      _refreshQueue.remove(id);
      if (!_fresh.contains(id) && !_unresolvableSets.contains(id)) {
        batch.add(id);
      }
    }
    return batch;
  }

  /// A path to paint [preview] from, when this engine already knows the
  /// shared thumbnail is on disk.
  String? knownThumb(StickerCatalogPreview preview) {
    final key = preview.imageUniqueId;
    return key == null ? null : _catalog.knownThumbPath(key);
  }

  /// Finds a file to paint [preview] from: the shared thumbnail, else this
  /// account's copy (by file id, or by remote id when the details came from
  /// another account), which is then copied into the shared cache once
  /// TDLib confirms it is the file with the preview's unique id. When a
  /// file cannot be had from another account's reference, the set is
  /// looked up again for current references.
  Future<String?> resolveThumb(StickerCatalogPreview preview, int setId) {
    final unique = preview.imageUniqueId;
    final fileId = preview.imageFileId;
    if (unique == null && fileId == null && preview.imageRemoteId == null) {
      if (preview.hasStaticImage) requestRefresh(setId);
      return Future.value();
    }
    // By source too: a refreshed preview with this session's file id must
    // not join a pending fetch by another account's remote id.
    final key =
        '${unique ?? preview.imageRemoteId ?? ''}|${fileId ?? 'remote'}';
    return _thumbLoads[key] ??= _resolveThumb(preview, setId).whenComplete(() {
      _thumbLoads.remove(key);
    });
  }

  Future<String?> _resolveThumb(
    StickerCatalogPreview preview,
    int setId,
  ) async {
    final unique = preview.imageUniqueId;
    if (unique != null) {
      final cached = await _catalog.thumbPath(unique);
      if (cached != null) return cached;
    }
    var fileId = preview.imageFileId;
    final remote = preview.imageRemoteId;
    // The unique id TDLib reports for [fileId], when already known.
    String? reported;
    var byRemote = false;
    if (fileId == null && remote != null) {
      try {
        final file = await _query({
          '@type': 'getRemoteFile',
          'remote_file_id': remote,
        });
        fileId = file.integer('id');
        reported = file.obj('remote')?.str('unique_id');
        if (unique != null && reported != null && reported != unique) {
          requestRefresh(setId);
          return null;
        }
        byRemote = fileId != null;
      } catch (_) {}
    }
    if (fileId == null) {
      requestRefresh(setId);
      return null;
    }
    String? path;
    try {
      final download = _env.filePath(fileId);
      // Another account's reference can be stale; do not wait minutes on
      // it.
      path = byRemote
          ? await download.timeout(_remoteFileWait, onTimeout: () => null)
          : await download;
    } catch (_) {
      path = null;
    }
    if (path == null) {
      if (byRemote) requestRefresh(setId);
      return null;
    }
    if (unique != null) {
      unawaited(_storeThumb(unique, fileId, reported, path));
    }
    return path;
  }

  /// Copies [path] into the shared cache under [unique] only when TDLib
  /// says file [fileId] has that unique id: another account must never be
  /// shown a different image under this name.
  Future<void> _storeThumb(
    String unique,
    int fileId,
    String? reported,
    String path,
  ) async {
    var actual = reported;
    if (actual == null) {
      try {
        final file = await _query({'@type': 'getFile', 'file_id': fileId});
        actual = file.obj('remote')?.str('unique_id');
      } catch (_) {
        return;
      }
    }
    if (actual != unique) return;
    await _catalog.storeThumb(unique, path);
  }

  /// Whether [path] is the shared cache's copy of [preview]'s image rather
  /// than a file of TDLib's.
  bool isSharedThumb(StickerCatalogPreview preview, String path) {
    final key = preview.imageUniqueId;
    return key != null && _catalog.isThumbPath(key, path);
  }

  /// The shared cache's copy of [preview]'s image did not decode.
  void dropThumb(StickerCatalogPreview preview) {
    final key = preview.imageUniqueId;
    if (key != null) unawaited(_catalog.dropThumb(key));
  }

  /// Completes once everything learned so far is on disk.
  @visibleForTesting
  Future<void> flushCatalog() => _catalog.flush();

  /// Completes once every queued lookup has finished.
  Future<void> settle() async {
    while (_worker != null) {
      await _worker!.future;
    }
  }

  /// Stops the lookup worker; the page is gone.
  void close() {
    _closed = true;
    onChanged = null;
    _onClose?.call();
    _onClose = null;
    unawaited(_installedSub?.cancel());
    _installedSub = null;
    unawaited(_catalog.flush());
  }

  /// Gives every set the refs mention but no pack stands for yet a pack
  /// from the catalogue, or queues it for lookup, most used first. A pack
  /// from the catalogue whose added state is not known yet is queued too.
  void _enqueueUnknown() {
    final uses = _setUses();
    final unknown = <int>[];
    var added = false;
    for (final id in uses.keys) {
      if (_packs.containsKey(id) ||
          _inFlight.contains(id) ||
          _queue.contains(id)) {
        continue;
      }
      final cached = _catalog.set(id);
      if (cached != null) {
        final pack = _packs[id] = _packFromCatalog(cached);
        if (_catalog.isStale(cached)) _refreshQueue.add(id);
        // Skipped when taken if the installed lists land first.
        if (!pack.installedKnown) unknown.add(id);
        added = true;
      } else if (_canLookup(id) && !_catalog.isGone(id)) {
        unknown.add(id);
      }
    }
    if (added) _revision += 1;
    unknown.sort((a, b) => uses[b]!.compareTo(uses[a]!));
    _queue.addAll(unknown);
    _startWorker();
  }

  void _startWorker() {
    if (_worker != null ||
        _closed ||
        (_queue.isEmpty && _refreshQueue.isEmpty)) {
      return;
    }
    final worker = _worker = Completer<void>();
    unawaited(
      _work().whenComplete(() {
        _worker = null;
        worker.complete();
      }),
    );
  }

  Future<void> _work() async {
    while (!_closed) {
      final wait = _pausedUntil?.difference(DateTime.now());
      if (wait != null && wait > Duration.zero) await Future.delayed(wait);
      final batch = _takeBatch();
      if (batch.isEmpty) break;
      _inFlight.addAll(batch);
      final results = await Future.wait(batch.map(_loadSet));
      _inFlight.removeAll(batch);
      var changed = false;
      for (var i = 0; i < batch.length; i++) {
        final id = batch[i];
        final addedHere = _addedInFlight.remove(id);
        switch (results[i]) {
          case _SetLoaded(:final pack, :final set):
            _catalog.putSet(set);
            // The installed lists, kept current by updates, are newer than
            // the answer's is_installed; so is an add made while it was in
            // flight.
            pack
              ..installed =
                  _installedOf(id) ??
                  (addedHere || _addedHere(id) || pack.installed)
              ..installedKnown = true;
            final previous = _packs[id];
            if (previous != null) {
              pack
                ..uses = previous.uses
                ..lastUsed = previous.lastUsed
                ..users = previous.users;
            }
            _packs[id] = pack;
            _fresh.add(id);
            changed = true;
          case _SetGone():
            if (!_packs.containsKey(id) && _catalog.set(id) == null) {
              _catalog.putGone(id);
            }
            _unresolvableSets.add(id);
          case _SetRateLimited(:final retryAfter):
            _pausedUntil = DateTime.now().add(retryAfter);
            _requeue(id);
          case _SetFailed():
            final attempts = (_attempts[id] ?? 0) + 1;
            _attempts[id] = attempts;
            // Try again later this session; a saved pack keeps its details.
            if (attempts < _maxAttempts) _requeue(id);
        }
      }
      unawaited(_catalog.flush());
      if (changed) {
        _revision += 1;
        _recount();
        onChanged?.call();
        // Lookups keep landing after the scan is paused or done; keep the
        // saved details up with them.
        unawaited(save());
      }
    }
  }

  /// Puts a lookup that did not land back in line: a background refresh
  /// behind the misses, but a row still missing its details or its added
  /// state with the misses.
  void _requeue(int id) {
    final pack = _packs[id];
    if (_catalog.set(id) != null && pack != null && pack.installedKnown) {
      _refreshQueue.add(id);
    } else {
      _queue.add(id);
    }
  }

  Future<List<Map<String, dynamic>>> _next(_Walk walk, int count) async {
    final out = <Map<String, dynamic>>[];
    while (out.length < count) {
      await _loadChatsIfNeeded(walk);
      final newest = _newest(walk);
      if (newest == null || newest.head <= walk.floor) {
        walk.exhausted = true;
        for (final cursor in walk.cursors) {
          _spill(cursor, cursor.resumeFromId);
        }
        break;
      }
      if (newest.buffer.isEmpty) {
        await _fetchAround(walk, newest);
        continue;
      }
      final message = newest.buffer.removeFirst();
      final date = message.integer('date') ?? 0;
      final id = message.int64('id');
      final above = newest.resumeFromId;
      newest.upperBound = date;
      newest.resumeFromId = id ?? newest.resumeFromId;
      if (date <= walk.floor) {
        // Older than this window: an older walk has it, or had it. Hand
        // what was fetched to the next walk down instead of dropping it.
        newest.buffer.addFirst(message);
        _spill(newest, above);
        newest.exhausted = true;
        newest.runHigh = null;
        continue;
      }
      if (id == null) continue;
      // Already processed, by this walk or another: never counted twice.
      if (_read.rangeOf(newest.chatId, id) != null) {
        _extendRun(newest, id);
        continue;
      }
      // Newer than this window: a newer walk counts it. Not processed yet,
      // so it breaks the run.
      if (date > walk.ceiling) {
        newest.runHigh = null;
        continue;
      }
      _extendRun(newest, id);
      out.add(message);
    }
    return out;
  }

  /// Hands [cursor]'s fetched, unused messages — all below this walk's
  /// floor — to whichever older walk next reads this chat from right below
  /// [after], the last message this walk handed out.
  void _spill(_ChatCursor cursor, int after) {
    if (cursor.buffer.isNotEmpty && after != 0) {
      _spills[cursor.chatId] = _Spill(
        after: after,
        messages: [...cursor.buffer],
        nextFrom: cursor.fromMessageId,
        exhausted: cursor.exhausted,
      );
    }
    cursor.buffer.clear();
  }

  void _extendRun(_ChatCursor cursor, int id) {
    final high = cursor.runHigh ??= id;
    _read.add(cursor.chatId, id, high);
  }

  _ChatCursor? _newest(_Walk walk) {
    _ChatCursor? best;
    for (final cursor in walk.cursors) {
      if (!cursor.live) continue;
      if (best == null || cursor.head > best.head) best = cursor;
    }
    return best;
  }

  /// Loads more of each chat list while an unloaded chat could hold a message
  /// newer than every loaded one, and newer than the walk's floor.
  Future<void> _loadChatsIfNeeded(_Walk walk) async {
    for (final source in walk.sources) {
      while (!source.exhausted &&
          source.boundary > walk.floor &&
          (_newest(walk)?.head ?? -1) < source.boundary) {
        await _loadChats(walk, source);
      }
    }
  }

  Future<void> _loadChats(_Walk walk, _ChatListSource source) async {
    final limit = source.loaded + _chatPage;
    try {
      final res = await _query({
        '@type': 'getChats',
        'chat_list': source.chatList,
        'limit': limit,
      });
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      final grew = ids.length > source.loaded;
      source.loaded = ids.length;
      if (ids.length < limit || !grew) source.exhausted = true;
      // Every id, not just the tail: the list reorders as chats get new
      // messages, and a restored walk must still pick up a chat that moved
      // above the part it had loaded.
      final fresh = [
        for (final id in ids)
          if (!walk.knownChats.contains(id)) id,
      ];
      final latest = await Future.wait(fresh.map(_lastMessage));
      for (var i = 0; i < fresh.length; i++) {
        walk.knownChats.add(fresh[i]);
        final (date, latestId) = latest[i];
        final cursor = _ChatCursor(fresh[i], date);
        if (date <= walk.floor) cursor.exhausted = true;
        // The newest messages were processed already (by a newer walk):
        // start below them instead of reading them again.
        final seen = latestId == 0 ? null : _read.rangeOf(fresh[i], latestId);
        if (seen != null) {
          cursor
            ..fromMessageId = seen.$1
            ..runHigh = seen.$2;
        }
        walk.cursors.add(cursor);
      }
      // Pinned chats lead the list whatever their dates, so the list's tail
      // is the one that bounds the chats still to come.
      if (ids.isNotEmpty) source.boundary = (await _lastMessage(ids.last)).$1;
    } catch (_) {
      source.exhausted = true;
    }
  }

  /// The chat's newest message: (date, id), or zeros when it has none.
  Future<(int, int)> _lastMessage(int chatId) async {
    try {
      final chat = await _query({'@type': 'getChat', 'chat_id': chatId});
      final last = chat.obj('last_message');
      return (last?.integer('date') ?? 0, last?.int64('id') ?? 0);
    } catch (_) {
      return (0, 0);
    }
  }

  /// Fetches the next page for [cursor] and, in parallel, for the other
  /// empty chats likely to be needed next, so a merge does not wait on one
  /// round trip per chat.
  Future<void> _fetchAround(_Walk walk, _ChatCursor cursor) async {
    final waiting =
        walk.cursors
            .where((c) => c != cursor && c.buffer.isEmpty && !c.exhausted)
            .toList()
          ..sort((a, b) => b.head.compareTo(a.head));
    await Future.wait(
      [cursor, ...waiting.take(_fetchConcurrency - 1)].map(_fetch),
    );
  }

  Future<void> _fetch(_ChatCursor cursor) async {
    if (cursor.fromMessageId == 0 && _read.hasRanges(cursor.chatId)) {
      // A restored walk reading this chat from the top: if its newest
      // messages were processed since, start below them without a fetch.
      final (_, latestId) = await _lastMessage(cursor.chatId);
      final seen = latestId == 0
          ? null
          : _read.rangeOf(cursor.chatId, latestId);
      if (seen != null) {
        cursor
          ..fromMessageId = seen.$1
          ..runHigh ??= seen.$2;
      }
    }
    final spill = _spills[cursor.chatId];
    if (spill != null && spill.after == cursor.fromMessageId) {
      _spills.remove(cursor.chatId);
      cursor.buffer.addAll(spill.messages);
      cursor.fromMessageId = spill.nextFrom;
      if (spill.exhausted && spill.messages.isEmpty) cursor.exhausted = true;
      return;
    }
    try {
      final page = await _query({
        '@type': 'getChatHistory',
        'chat_id': cursor.chatId,
        'from_message_id': cursor.fromMessageId,
        'offset': 0,
        'limit': _pageSize,
        'only_local': false,
      });
      final messages =
          page.objects('messages') ?? const <Map<String, dynamic>>[];
      var added = 0;
      int? skipDownTo;
      for (final message in messages) {
        final id = message.int64('id');
        if (id == null) continue;
        // The page can repeat the message it started from.
        if (cursor.fromMessageId != 0 && id >= cursor.fromMessageId) continue;
        // Inside a range already processed: the first one is handed out so
        // the run links up with the range; the rest are not read at all.
        if (skipDownTo != null && id >= skipDownTo) continue;
        final seen = _read.rangeOf(cursor.chatId, id);
        if (seen != null) skipDownTo = seen.$1;
        cursor.buffer.add(message);
        cursor.fromMessageId = seen?.$1 ?? id;
        added += 1;
      }
      if (added == 0) cursor.exhausted = true;
    } catch (_) {
      cursor.exhausted = true;
    }
  }

  /// Maps new custom_emoji_ids to their sets: from the catalogue when it
  /// knows them, the rest from Telegram a few batches at a time.
  Future<void> _resolveEmoji() async {
    final ask = <int>[];
    for (final id in _refs.customEmoji.keys) {
      if (_emojiSets.containsKey(id)) continue;
      final setId = _catalog.setForEmoji(id);
      if (setId != null) {
        _emojiSets[id] = setId;
      } else if (!_catalog.isUnresolvableEmoji(id)) {
        ask.add(id);
      }
    }
    if (ask.isEmpty) return;
    final batches = [
      for (var i = 0; i < ask.length; i += _emojiBatch)
        ask.sublist(i, math.min(i + _emojiBatch, ask.length)),
    ];
    for (var i = 0; i < batches.length; i += _emojiConcurrency) {
      final wave = batches.sublist(
        i,
        math.min(i + _emojiConcurrency, batches.length),
      );
      final answered = await Future.wait(wave.map(_resolveEmojiBatch));
      // Rate limited or offline: the next batch of messages asks again.
      if (answered.contains(false)) break;
    }
    unawaited(_catalog.flush());
  }

  Future<bool> _resolveEmojiBatch(List<int> batch) async {
    try {
      final res = await _query({
        '@type': 'getCustomEmojiStickers',
        'custom_emoji_ids': batch.map((e) => e.toString()).toList(),
      });
      for (final sticker
          in res.objects('stickers') ?? const <Map<String, dynamic>>[]) {
        final setId = sticker.int64('set_id');
        final emojiId = sticker.obj('full_type')?.int64('custom_emoji_id');
        if (setId == null || setId == 0 || emojiId == null) continue;
        _emojiSets[emojiId] = setId;
        _catalog.putEmoji(emojiId, setId);
      }
      // Asked and not answered: these ids have no sticker behind them.
      for (final id in batch) {
        if (!_emojiSets.containsKey(id)) {
          _catalog.putUnresolvableEmoji(id);
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Uses per set id, stickers and resolved custom emoji together.
  Map<int, int> _setUses() {
    final uses = Map<int, int>.of(_refs.stickerSets);
    _refs.customEmoji.forEach((emojiId, count) {
      final setId = _emojiSets[emojiId];
      if (setId != null) uses[setId] = (uses[setId] ?? 0) + count;
    });
    return uses;
  }

  Future<_SetLookup> _loadSet(int id) async {
    try {
      final raw = await _env.getSet(id).timeout(_setTimeout);
      final set = StickerCatalogSet.fromStickerSet(
        id,
        raw,
        fetchedAt: _catalog.now(),
      );
      if (set == null) return const _SetFailed();
      return _SetLoaded(
        set,
        ChatUsedPack(
          id: id,
          title: set.title,
          isCustomEmoji: set.isCustomEmoji,
          itemCount: set.itemCount,
          uses: 0,
          lastUsed: 0,
          installed: raw.boolean('is_installed') ?? false,
          previews: set.previews,
        ),
      );
    } on TdError catch (error) {
      final retryAfter = rateLimitRetryAfter(error);
      if (retryAfter != null) return _SetRateLimited(retryAfter);
      // A generic 400 can just mean this account doesn't know the id.
      return error.code == 400 && error.message == 'STICKERSET_INVALID'
          ? const _SetGone()
          : const _SetFailed();
    } catch (_) {
      return const _SetFailed();
    }
  }

  /// Recomputes every pack's totals from the cumulative references, without
  /// copying the per-set sender sets: only a pack that also has custom
  /// emoji uses needs a union.
  void _recount() {
    final emojiBySet = <int, List<int>>{};
    _refs.customEmoji.forEach((emojiId, _) {
      final setId = _emojiSets[emojiId];
      if (setId != null) (emojiBySet[setId] ??= []).add(emojiId);
    });
    for (final pack in _packs.values) {
      final id = pack.id;
      var uses = _refs.stickerSets[id] ?? 0;
      var lastUsed = _refs.stickerSetDates[id] ?? 0;
      final senders = _refs.stickerSetUsers[id];
      final emojiIds = emojiBySet[id];
      var users = senders?.length ?? 0;
      if (emojiIds != null) {
        final union = <String>{...?senders};
        for (final emojiId in emojiIds) {
          uses += _refs.customEmoji[emojiId] ?? 0;
          lastUsed = math.max(lastUsed, _refs.customEmojiDates[emojiId] ?? 0);
          union.addAll(_refs.customEmojiUsers[emojiId] ?? const {});
        }
        users = union.length;
      }
      pack
        ..uses = uses
        ..lastUsed = lastUsed
        ..users = users;
    }
    _revision += 1;
  }
}

/// How one getStickerSet lookup went.
sealed class _SetLookup {
  const _SetLookup();
}

final class _SetLoaded extends _SetLookup {
  const _SetLoaded(this.set, this.pack);

  /// The account-neutral part, for the catalogue.
  final StickerCatalogSet set;
  final ChatUsedPack pack;
}

/// Telegram says the set does not exist.
final class _SetGone extends _SetLookup {
  const _SetGone();
}

final class _SetRateLimited extends _SetLookup {
  const _SetRateLimited(this.retryAfter);
  final Duration retryAfter;
}

/// Timed out, offline, or another passing failure.
final class _SetFailed extends _SetLookup {
  const _SetFailed();
}

/// How long Telegram asks to wait, if [error] is a rate limit: TDLib reports
/// "Too Many Requests: retry after N" (429) or a FLOOD_WAIT_N message.
Duration? rateLimitRetryAfter(TdError error) {
  final match =
      RegExp(r'retry after (\d+)').firstMatch(error.message) ??
      RegExp(r'FLOOD_WAIT_(\d+)').firstMatch(error.message);
  if (match != null) return Duration(seconds: int.parse(match.group(1)!));
  return error.code == 429 ? const Duration(seconds: 5) : null;
}

enum ChatPackSort { usage, recent, name, size }

/// Stable sort, so equal keys keep their discovery order.
List<ChatUsedPack> sortPacks(
  List<ChatUsedPack> packs,
  ChatPackSort sort, {
  required bool descending,
}) {
  int compare(ChatUsedPack a, ChatUsedPack b) => switch (sort) {
    ChatPackSort.usage => a.uses.compareTo(b.uses),
    ChatPackSort.recent => a.lastUsed.compareTo(b.lastUsed),
    ChatPackSort.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    ChatPackSort.size => a.itemCount.compareTo(b.itemCount),
  };
  final indexed = [for (var i = 0; i < packs.length; i++) (i, packs[i])];
  indexed.sort((a, b) {
    final c = compare(a.$2, b.$2);
    if (c != 0) return descending ? -c : c;
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Title filter plus an optional "not added yet" filter.
List<ChatUsedPack> filterPacks(
  List<ChatUsedPack> packs, {
  String query = '',
  bool onlyMissing = false,
}) {
  final needle = query.trim().toLowerCase();
  return [
    for (final pack in packs)
      if ((!onlyMissing || pack.addable) &&
          (needle.isEmpty || pack.title.toLowerCase().contains(needle)))
        pack,
  ];
}
