//
//  filter_rule_channel_source.dart
//
//  Message-filter rule packs served from the metadata Telegram channel —
//  the same remote-source shape the emoji font catalog uses. A
//  #filtersv1 catalog message holds a JSON body naming each pack's rule
//  document; the rule files are channel text documents fetched through the
//  active TDLib account, so no external HTTP host is involved once the client
//  is signed in. Self-contained mirror of emoji_channel_source.dart; the
//  emoji feature is deliberately left untouched.
//
//  Transient failures are tolerated instead of failing the pack: a failed
//  getFile poll continues the loop, and a failed attempt is retried a
//  bounded number of times with backoff (each retry re-runs getMessages, so
//  an expired file reference is refreshed). After the copy lands in the
//  app-global store, the per-account TDLib cache copy is released with
//  deleteFile — metadata data is cross-account, never per-account cache.
//
//  Download-cache rule (two kinds of download touch this channel):
//  · OUR downloads — downloadPack, called by the rule-pack store and its
//    views. They persist the artifact in the app-global store and then
//    RELEASE the per-account TDLib cache copy, but only when no other
//    transfer is active on the file (TDLib deleteFile cancels in-flight
//    downloads).
//  · The reader's downloads — the same documents tapped inside the metadata
//    channel chat, handled by the generic chat media flow (not this class).
//    Their TDLib cache copy is theirs: it is never deleted here, not even
//    as a side effect of our automatic download finishing first.
//
//  A stuck transfer never freezes the ring at a full circle: byte progress
//  stays capped below 1.0 until the copy lands, and the two dead shapes —
//  "completed" with no local file, and a transfer that is neither active
//  nor completed — fail the attempt after a few polls so the bounded retry
//  logic (not a nine-minute spin) takes over.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../config/build_flags.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';

/// One pack in the #filtersv1 catalog: a text/plain rule document inside
/// the metadata channel, addressed by message id and downloaded through
/// TDLib.
class FilterRulePack {
  const FilterRulePack({
    required this.id,
    required this.name,
    required this.edition,
    required this.risk,
    this.riskCode,
    required this.count,
    required this.recommended,
    required this.channelMessageId,
    this.sizeBytes,
    this.chatId = 0,
  });

  final String id;
  final String name;

  /// 'targeted' (recommended, low false-positive) or 'broad' (wider net).
  final String edition;

  /// Risk label from the catalog (Chinese 低/中/高), kept verbatim for older
  /// clients that display it as-is. New clients localize [riskCode] instead.
  final String risk;

  /// Risk code from the catalog ('low' / 'medium' / 'high'). The UI maps it
  /// to a localized label; an unknown code falls back to the raw string.
  /// Null when an older catalog omits it.
  final String? riskCode;
  final int count;
  final bool recommended;

  /// Message id of this pack's rule document inside the channel.
  final int channelMessageId;

  /// Byte size from the catalog message, used to verify cached files and to
  /// show the download size before the pack is fetched.
  final int? sizeBytes;

  /// Metadata channel chat id (0 until fetchCatalog stamps the resolved id).
  final int chatId;

  bool get isTargeted => edition == 'targeted';

  /// Catalog-shaped JSON so the on-disk cache can be re-read through the same
  /// [FilterRuleChannelSource.parseCatalog] the channel body uses.
  Map<String, dynamic> toCatalogJson() => {
    'id': id,
    'name': name,
    'edition': edition,
    'risk': risk,
    'riskCode': riskCode,
    'count': count,
    'recommended': recommended,
    'file': channelMessageId,
    'size': sizeBytes,
  };

  FilterRulePack withChatId(int chatId) => FilterRulePack(
    id: id,
    name: name,
    edition: edition,
    risk: risk,
    riskCode: riskCode,
    count: count,
    recommended: recommended,
    channelMessageId: channelMessageId,
    sizeBytes: sizeBytes,
    chatId: chatId,
  );
}

/// The optional `combined` field of a version-4 `#filtersv1` catalog: ONE
/// channel document whose body is the 15 pack sections concatenated in
/// `packs[]` order (each section keeps its `# <name>` header + `re:` line).
/// The channel publishes this document and edits the catalog to point at it; old
/// clients that only read `packs[]` are unaffected.
class FilterRuleCombined {
  const FilterRuleCombined({
    required this.file,
    required this.size,
    required this.count,
  });

  /// Channel message id of the combined document.
  final int file;

  /// Byte size of the combined document, used to verify the cached copy.
  final int size;

  /// Total rule-item count across all 15 sections (informational).
  final int count;

  Map<String, dynamic> toJson() => {'file': file, 'size': size, 'count': count};

  factory FilterRuleCombined.fromJson(Map<String, dynamic> json) =>
      FilterRuleCombined(
        file: (json['file'] as num).toInt(),
        size: (json['size'] as num).toInt(),
        count: (json['count'] as num).toInt(),
      );
}

/// The parsed `#filtersv1` catalog: the 15 per-category packs (unchanged
/// shape) plus the optional combined-file descriptor.
class FilterRuleCatalog {
  const FilterRuleCatalog({required this.packs, this.combined});

  final List<FilterRulePack> packs;
  final FilterRuleCombined? combined;
}

/// The channel that serves the message-filter rule packs.
class FilterRuleChannelSource {
  FilterRuleChannelSource({
    TdClient? client,
    Duration Function(int retry)? retryDelay,
  }) : _client = client ?? TdClient.shared,
       _retryDelay = retryDelay ?? _defaultRetryDelay;

  static const channelUsername = 'mithka_metadata';
  static const catalogTag = '#filtersv1';

  /// Total attempts one document download gets before giving up: a
  /// transient network blip or an expired file reference no longer kills
  /// the pack — each retry re-runs getMessages, which is what refreshes the
  /// reference.
  static const maxDownloadAttempts = 3;

  final TdClient _client;

  /// Backoff before retry [1], [2], … of a failed download attempt.
  /// Injectable so tests retry without real sleeps.
  final Duration Function(int retry) _retryDelay;

  static Duration _defaultRetryDelay(int retry) => switch (retry) {
    1 => const Duration(seconds: 2),
    _ => const Duration(seconds: 5),
  };

  /// Cache of chat_id so repeated lookups don't re-resolve the peer.
  int? _cachedChatId;

  /// Resolves the metadata channel to its chat id via searchPublicChat.
  Future<int?> _chatId() async {
    final cached = _cachedChatId;
    if (cached != null) return cached;
    if (!_client.hasActiveClient) return null;
    try {
      final chat = await _client.query({
        '@type': 'searchPublicChat',
        'username': channelUsername,
      }, timeout: const Duration(seconds: 10));
      final id = chat.int64('id');
      if (id == null || id == 0) return null;
      _cachedChatId = id;
      return id;
    } catch (error) {
      debugPrint(
        '[filter_rule_channel_source] metadata channel lookup failed '
        'type=${error.runtimeType}',
      );
      return null;
    }
  }

  /// Fetches and parses the #filtersv1 catalog into pack entries. Returns
  /// null when the channel is unreachable (no account / network) so the
  /// caller can fall back to its on-disk cache. The catalog's optional
  /// `combined` field (one concatenated document holding every pack's
  /// sections) is carried alongside the unchanged `packs[]`.
  Future<FilterRuleCatalog?> fetchCatalog() async {
    if (!allowTelegramTosViolations) return null;
    final chatId = await _chatId();
    if (chatId == null) return null;
    try {
      final response = await _client.query({
        '@type': 'searchChatMessages',
        'chat_id': chatId,
        'query': catalogTag,
        'from_message_id': 0,
        'offset': 0,
        'limit': 4,
        'filter': {'@type': 'searchMessagesFilterEmpty'},
      }, timeout: const Duration(seconds: 15));
      final messages = response.objects('messages') ?? const [];
      for (final message in messages) {
        final text = message.obj('content')?.obj('text')?.str('text');
        if (text == null || !text.startsWith(catalogTag)) continue;
        final catalog = parseCatalog(text);
        if (catalog == null) continue;
        return FilterRuleCatalog(
          packs: [for (final pack in catalog.packs) pack.withChatId(chatId)],
          combined: catalog.combined,
        );
      }
      return null;
    } catch (error) {
      debugPrint(
        '[filter_rule_channel_source] catalog search failed '
        'type=${error.runtimeType}',
      );
      return null;
    }
  }

  /// Catalog text is `<tag>\n{json}`. The body's `packs` array names each
  /// rule document; chatId is left 0 for fetchCatalog to stamp once the
  /// channel is known. Every field is carried so a rebuild never drops the
  /// size/file address the download and verification depend on. The optional
  /// `combined` field (one concatenated document holding all pack sections)
  /// is read alongside the unchanged `packs[]`.
  @visibleForTesting
  static FilterRuleCatalog? parseCatalog(String body) => parseCatalogBody(body);

  /// Public worker behind [parseCatalog]; the pack store re-reads its on-disk
  /// catalog cache through this same parser so a cached entry carries every
  /// field the live catalog does.
  static FilterRuleCatalog? parseCatalogBody(String body) {
    final jsonStart = body.indexOf('{');
    if (jsonStart < 0) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(body.substring(jsonStart));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final packs = decoded['packs'];
    if (packs is! List) return null;
    final entries = <FilterRulePack>[];
    for (final item in packs) {
      if (item is! Map) continue;
      final id = (item['id'] as String?)?.trim() ?? '';
      final name = (item['name'] as String?)?.trim() ?? '';
      final file = (item['file'] as num?)?.toInt();
      if (id.isEmpty || name.isEmpty || file == null || file <= 0) continue;
      entries.add(
        FilterRulePack(
          id: id,
          name: name,
          edition: (item['edition'] as String?)?.trim() ?? 'broad',
          risk: (item['risk'] as String?)?.trim() ?? '',
          riskCode: (item['riskCode'] as String?)?.trim(),
          count: (item['count'] as num?)?.toInt() ?? 0,
          recommended: item['recommended'] == true,
          channelMessageId: file,
          sizeBytes: (item['size'] as num?)?.toInt(),
        ),
      );
    }
    if (entries.isEmpty) return null;
    final combined = _parseCombinedField(decoded['combined']);
    return FilterRuleCatalog(packs: entries, combined: combined);
  }

  /// Parses the optional catalog `combined` field:
  /// `{"file":<msgId>,"size":<bytes>,"count":<totalItems>}`. Returns null when
  /// absent or malformed, so the client falls back to per-pack downloads.
  static FilterRuleCombined? _parseCombinedField(Object? combined) {
    if (combined is! Map) return null;
    final file = (combined['file'] as num?)?.toInt();
    final size = (combined['size'] as num?)?.toInt();
    final count = (combined['count'] as num?)?.toInt();
    if (file == null || file <= 0 || size == null || count == null) return null;
    return FilterRuleCombined(file: file, size: size, count: count);
  }

  /// Downloads a pack's rule file (a text/plain document in the channel) to
  /// [destPath]. Returns the byte length, or null on any failure.
  Future<int?> downloadPack({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) {
    if (!allowTelegramTosViolations) return Future<int?>.value();
    return _downloadChannelDocument(
      chatId: chatId,
      messageId: messageId,
      destPath: destPath,
      expectedMimeType: 'text/',
      onProgress: onProgress,
    );
  }

  /// TDLib stores supergroup/channel message ids as `server_id << 20`; the
  /// catalog text carries the plain server ids (file: 64 → TDLib 67108864).
  /// Passing the server id straight to getMessages yields TdError 400
  /// "Invalid message identifier" and every download silently fails.
  static const _channelMessageIdShift = 20;

  @visibleForTesting
  static int toTdlibMessageId(int channelMessageId) =>
      channelMessageId << _channelMessageIdShift;

  /// Shared message → document → downloadFile pipeline. [expectedMimeType]
  /// rejects wrong-kind messages (a font where a rule file should be).
  ///
  /// downloadFile is fired with synchronous: false, then getFile is polled
  /// until is_downloading_completed flips true — mirroring the emoji source.
  /// synchronous: true on real devices can report incomplete even when the
  /// transfer is in flight, which made every pack download fail.
  ///
  /// A transient error no longer kills the whole download: a failed getFile
  /// poll continues the loop ([pollBudget] still bounds the wait), and a
  /// failed attempt is retried up to [maxDownloadAttempts] times with
  /// backoff — each retry re-runs getMessages, which refreshes an expired
  /// file reference.
  ///
  /// Two stuck shapes are cut short instead of freezing the ring at a full
  /// circle for the rest of [pollBudget]: a download that claims to be
  /// complete but whose local file never appears fails after
  /// [doneCheckLimit] re-checks, and a transfer that reports neither
  /// is_downloading_active nor is_downloading_completed for
  /// [inactivePollLimit] consecutive polls fails immediately. Reported byte
  /// progress also stays capped below 1.0 until the copy lands, so the
  /// packs ring never renders a full circle for an unfinished pack.
  Future<int?> _downloadChannelDocument({
    required int chatId,
    required int messageId,
    required String destPath,
    required String expectedMimeType,
    void Function(double progress)? onProgress,
  }) async {
    final budget = Stopwatch()..start();
    for (var attempt = 1; attempt <= maxDownloadAttempts; attempt++) {
      final bytes = await _attemptDownloadChannelDocument(
        chatId: chatId,
        messageId: messageId,
        destPath: destPath,
        expectedMimeType: expectedMimeType,
        onProgress: onProgress,
        budget: budget,
      );
      if (bytes != null) return bytes;
      if (attempt >= maxDownloadAttempts) break;
      // No active account client means the transport is gone (logged out /
      // switching): a retry can never answer, so stop instead of sleeping
      // out the backoff. A transient network blip keeps the client active
      // and surfaces as a TdError, which the retry above covers.
      if (!_client.hasActiveClient) {
        debugPrint(
          '[filter_rule_channel_source] no active client, skipping retries '
          'chatId=$chatId msgId=$messageId',
        );
        break;
      }
      if (budget.elapsed >= pollBudget) {
        debugPrint(
          '[filter_rule_channel_source] giving up, poll budget exhausted '
          'chatId=$chatId msgId=$messageId',
        );
        break;
      }
      debugPrint(
        '[filter_rule_channel_source] retrying document download '
        'chatId=$chatId msgId=$messageId '
        'attempt=${attempt + 1}/$maxDownloadAttempts',
      );
      await Future.delayed(_retryDelay(attempt));
    }
    return null;
  }

  /// Wall-clock window the getFile poll loop may span across all attempts.
  static const pollBudget = Duration(minutes: 9);

  /// Reported byte progress is capped below 1.0 until the copy lands:
  /// downloaded_prefix_size can legitimately reach the total (or a stale
  /// poll can claim it) while is_downloading_completed is still false, and
  /// a per-batch packs ring must never show a full circle for an unfinished
  /// pack. Only the completing poll — the one whose copy actually landed —
  /// reports 1.0.
  static const _progressCap = 0.98;

  /// Consecutive polls claiming a complete transfer (completed flag or full
  /// prefix) whose local file still never materializes before the attempt
  /// fails and the retry logic takes over: TDLib normally lands the file
  /// within a poll or two, so a copy that keeps missing for ~10 s is a stuck
  /// download, not a slow one.
  static const doneCheckLimit = 5;

  /// Consecutive polls reporting neither is_downloading_active nor
  /// is_downloading_completed before the attempt fails: the transfer died
  /// server-side, and waiting out [pollBudget] only freezes the ring.
  static const inactivePollLimit = 3;

  /// One download attempt: getMessages → document → downloadFile → poll.
  /// Returns the copied byte length, or null when the attempt failed (the
  /// caller decides whether to retry).
  Future<int?> _attemptDownloadChannelDocument({
    required int chatId,
    required int messageId,
    required String destPath,
    required String expectedMimeType,
    required Stopwatch budget,
    void Function(double progress)? onProgress,
  }) async {
    var fullChecks = 0;
    var stalePolls = 0;
    final tdMessageId = toTdlibMessageId(messageId);
    try {
      final messages = await _client.query({
        '@type': 'getMessages',
        'chat_id': chatId,
        'message_ids': [tdMessageId],
      }, timeout: const Duration(seconds: 15));
      final list = messages.objects('messages') ?? const [];
      Map<String, dynamic>? message;
      for (final candidate in list) {
        if (candidate.int64('id') == tdMessageId) message = candidate;
      }
      if (message == null) {
        debugPrint(
          '[filter_rule_channel_source] message missing chatId=$chatId '
          'serverMsgId=$messageId tdMsgId=$tdMessageId returned=${list.length}',
        );
        return null;
      }
      final document = message.obj('content')?.obj('document');
      // TDLib's document object keeps the download file one level deeper:
      // content.document is the `document`, and content.document.document is
      // the `file` carrying id/size. Reading document.id yields null.
      final file = document?.obj('document');
      final fileId = file?.int64('id');
      if (fileId == null || fileId == 0) {
        debugPrint(
          '[filter_rule_channel_source] no fileId chatId=$chatId '
          'msgId=$messageId',
        );
        return null;
      }
      final mime = document?.str('mime_type') ?? '';
      if (expectedMimeType.isNotEmpty && !mime.startsWith(expectedMimeType)) {
        debugPrint(
          '[filter_rule_channel_source] mime mismatch chatId=$chatId '
          'msgId=$messageId expected=$expectedMimeType actual=$mime',
        );
        return null;
      }

      final downloadResponse = await _client.query({
        '@type': 'downloadFile',
        // TDLib JSON API transports int64 fields as strings to avoid precision
        // loss on large file ids. Sending a raw Dart int through JSON would
        // round-trip through a double and corrupt the id.
        'file_id': fileId.toString(),
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      }, timeout: const Duration(seconds: 10));
      // A failed downloadFile (error response) means the attempt can't
      // proceed — bail out instead of polling getFile for minutes.
      if (downloadResponse.str('@type') == 'error') {
        debugPrint(
          '[filter_rule_channel_source] downloadFile error chatId=$chatId '
          'msgId=$messageId fileId=$fileId',
        );
        return null;
      }

      while (budget.elapsed < pollBudget) {
        await Future.delayed(const Duration(seconds: 2));
        final Map<String, dynamic> fileInfo;
        try {
          fileInfo = await _client.query({
            '@type': 'getFile',
            'file_id': fileId.toString(),
          }, timeout: const Duration(seconds: 10));
        } catch (error) {
          // A transient poll failure — a TDLib error (network blip) or a
          // query timeout — is not the end of the transfer: keep polling,
          // the budget bounds the wait. Anything else (e.g. a client that
          // went away) propagates to the attempt's catch.
          if (error is! TdError && error is! TimeoutException) rethrow;
          debugPrint(
            '[filter_rule_channel_source] getFile poll failed, continuing '
            'chatId=$chatId msgId=$messageId fileId=$fileId '
            'type=${error.runtimeType}',
          );
          continue;
        }
        final local = fileInfo.obj('local');
        final done = local?.boolean('is_downloading_completed') == true;
        final active = local?.boolean('is_downloading_active') == true;
        final path = local?.str('path');
        final total = fileInfo.int64('size') ?? file?.int64('size') ?? 0;
        final downloaded = local?.int64('downloaded_prefix_size') ?? 0;
        final pathReady = path != null && path.isNotEmpty;
        if (done && pathReady) {
          final src = File(path);
          if (await src.exists()) {
            final dst = File(destPath);
            await dst.parent.create(recursive: true);
            await src.copy(destPath);
            await _releaseTdlibCacheCopy(fileId, active);
            // 1.0 is reported ONLY here, on the poll whose copy actually
            // landed — never from byte progress alone.
            onProgress?.call(1.0);
            return await dst.length();
          }
        }
        // Byte progress can only ever be ILLUSORY full: the prefix can
        // legitimately reach total before is_downloading_completed flips
        // (or while the local path is still missing), and a poll answered
        // for a superseded download keeps reporting the old prefix. The
        // batch ring is a PACKS-done indicator — a pack must never render
        // as a full circle from byte progress alone, so the reported
        // fraction stays capped below 1.0 and only the completing poll
        // above reaches 1.0.
        if (onProgress != null && total > 0) {
          onProgress((downloaded / total).clamp(0.0, 1.0) * _progressCap);
        }
        // Stuck shape 1: the transfer claims to be finished (completed
        // flag or full prefix) but the local file never materializes — the
        // copy block above just missed it. Re-check a bounded number of
        // times (TDLib usually lands the path within a poll or two), then
        // fail the attempt so the retry logic takes over, instead of
        // reporting near-full progress for the rest of [pollBudget].
        if (done || (total > 0 && downloaded >= total)) {
          fullChecks++;
        } else {
          fullChecks = 0;
        }
        if (fullChecks >= doneCheckLimit) {
          debugPrint(
            '[filter_rule_channel_source] bail-early: done but no file '
            'chatId=$chatId msgId=$messageId fileId=$fileId '
            'checks=$fullChecks path=${path ?? ''} '
            'prefix=$downloaded total=$total',
          );
          return null;
        }
        // Stuck shape 2: the transfer is not running — neither active nor
        // completed — for several consecutive polls. The download died
        // server-side; waiting out [pollBudget] only freezes the ring.
        if (!active && !done) {
          stalePolls++;
        } else {
          stalePolls = 0;
        }
        if (stalePolls >= inactivePollLimit) {
          debugPrint(
            '[filter_rule_channel_source] bail-early: transfer inactive '
            'chatId=$chatId msgId=$messageId fileId=$fileId '
            'consecutiveInactive=$stalePolls prefix=$downloaded total=$total',
          );
          return null;
        }
      }
      debugPrint(
        '[filter_rule_channel_source] poll timeout chatId=$chatId '
        'msgId=$messageId fileId=$fileId elapsedMs='
        '${budget.elapsed.inMilliseconds}',
      );
      return null;
    } catch (error) {
      final detail = error is TdError
          ? 'code=${error.code} message=${error.message}'
          : '$error';
      debugPrint(
        '[filter_rule_channel_source] document download failed '
        'type=${error.runtimeType} $detail',
      );
      return null;
    }
  }

  /// Releases TDLib's per-account cache copy once the global app-support
  /// copy has landed: metadata channel data is cross-account, persistent
  /// state and must not squat in one account's file cache.
  ///
  /// deleteFile also CANCELS active downloads of the file, so the cleanup
  /// only runs when nobody else is mid-transfer: the reader can be manually
  /// downloading the same document through the chat view, and that transfer
  /// is theirs — not ours to kill. While `is_downloading_active` holds, the
  /// cache copy is skipped entirely (the next automatic download cleans it);
  /// a failure is logged and never fails the download — the persisted
  /// artifact is the global copy.
  Future<void> _releaseTdlibCacheCopy(int fileId, bool active) async {
    if (active) {
      debugPrint(
        '[filter_rule_channel_source] skipping TDLib cache release, '
        'download still active elsewhere fileId=$fileId',
      );
      return;
    }
    try {
      await _client.query({
        '@type': 'deleteFile',
        // deleteFile's file_id is an int32 in the TDLib scheme, unlike the
        // string-encoded int64 file ids downloadFile/getFile carry.
        'file_id': fileId,
      }, timeout: const Duration(seconds: 10));
    } catch (error) {
      debugPrint(
        '[filter_rule_channel_source] deleteFile failed fileId=$fileId '
        'type=${error.runtimeType}',
      );
    }
  }
}
