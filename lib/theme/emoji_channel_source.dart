//
//  emoji_channel_source.dart
//
//  Emoji font catalog served from the @mithka_metadata Telegram channel —
//  the reference-style remote source. A #emojiv2 catalog message holds a
//  JSON body naming each pack's preview and font message ids; fonts are
//  channel documents fetched through the active TDLib account, so no
//  external HTTP host is involved once the client is signed in.
//
//  Transient failures are tolerated instead of failing the pack: a failed
//  getFile poll continues the loop, and a failed attempt is retried a
//  bounded number of times with backoff (each retry re-runs getMessages, so
//  an expired file reference is refreshed). After the copy lands in the
//  app-global store, the per-account TDLib cache copy is released with
//  deleteFile — metadata data is cross-account, never per-account cache.
//
//  Download-cache rule (two kinds of download touch this channel):
//  · OUR downloads — downloadFont / downloadArchive / downloadPreview, called
//    by the catalog and the picker. They persist the artifact in the
//    app-global store (emoji_fonts_v3) and then RELEASE the per-account
//    TDLib cache copy, but only when no other transfer is active on the file
//    (TDLib deleteFile cancels in-flight downloads).
//  · The reader's downloads — the same documents tapped inside the metadata
//    channel chat, handled by the generic chat media flow (not these
//    classes). Their TDLib cache copy is theirs: it is never deleted here,
//    not even as a side effect of our automatic download finishing first.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'emoji_font_catalog.dart';

/// The channel that serves the app's emoji packs.
class EmojiChannelSource {
  EmojiChannelSource({
    TdClient? client,
    Duration Function(int retry)? retryDelay,
  }) : _client = client ?? TdClient.shared,
       _retryDelay = retryDelay ?? _defaultRetryDelay;

  static const channelUsername = 'mithka_metadata';
  static const catalogTag = '#emojiv2';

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

  /// Cache of chat_id → chat so repeated lookups don't re-resolve the peer.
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
        '[emoji_channel_source] metadata channel lookup failed '
        'type=${error.runtimeType}',
      );
      return null;
    }
  }

  /// Fetches and parses the #emojiv2 catalog into manifest entries. Returns
  /// null when the channel is unreachable (no account / network) so the
  /// caller can fall back to the HTTP manifest.
  Future<List<EmojiFontManifestEntry>?> fetchCatalog() async {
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
        final entries = parseCatalog(text);
        if (entries == null) continue;
        return [
          for (final entry in entries)
            EmojiFontManifestEntry(
              key: entry.key,
              label: entry.label,
              license: entry.license,
              chatId: chatId,
              channelMessageId: entry.channelMessageId,
              channelArchiveMessageId: entry.channelArchiveMessageId,
              channelPreviewMessageId: entry.channelPreviewMessageId,
              sizeBytes: entry.sizeBytes,
            ),
        ];
      }
      return null;
    } catch (error) {
      debugPrint(
        '[emoji_channel_source] catalog search failed '
        'type=${error.runtimeType}',
      );
      return null;
    }
  }

  /// Catalog text is `<tag>\n{json}` — the same body the reference client helper
  /// parses. Mapped onto [EmojiFontManifestEntry]s with the channel message
  /// id kept as the download address; chatId is left 0 for fetchCatalog to
  /// stamp once the channel is known.
  ///
  /// `zip` (optional) points at a `application/zip` message that carries the
  /// pack's font inside: the reference channel serves heavy packs that way
  /// (the Apple set is a 24 MB archive rather than a 45 MB font document), so
  /// the entry remembers both addresses and the catalog downloads the archive
  /// first.
  @visibleForTesting
  static List<EmojiFontManifestEntry>? parseCatalog(String body) {
    final jsonStart = body.indexOf('{');
    if (jsonStart < 0) return null;
    final decoded = jsonDecode(body.substring(jsonStart));
    if (decoded is! Map) return null;
    final emojis = decoded['emojis'];
    if (emojis is! List) return null;
    final entries = <EmojiFontManifestEntry>[];
    for (final item in emojis) {
      if (item is! Map) continue;
      final key = (item['id'] as String?)?.trim() ?? '';
      final label = (item['name'] as String?)?.trim() ?? '';
      final file = (item['file'] as num?)?.toInt();
      final zip = (item['zip'] as num?)?.toInt();
      final size = (item['size'] as num?)?.toInt();
      final preview = (item['preview'] as num?)?.toInt();
      if (key.isEmpty || label.isEmpty || file == null || file <= 0) continue;
      entries.add(
        EmojiFontManifestEntry(
          key: key,
          label: label,
          license: (item['license'] as String?)?.trim() ?? '',
          chatId: 0,
          channelMessageId: file,
          channelArchiveMessageId: (zip != null && zip > 0) ? zip : null,
          channelPreviewMessageId: (preview != null && preview > 0)
              ? preview
              : null,
          sizeBytes: size,
        ),
      );
    }
    return entries.isEmpty ? null : entries;
  }

  /// Downloads a pack's archive (an `application/zip` document holding the
  /// font) to [destPath]. Same pipeline as [downloadFont], with the archive's
  /// own content type accepted so a wrong-kind message is still rejected.
  Future<int?> downloadArchive({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) => _downloadChannelDocument(
    chatId: chatId,
    messageId: messageId,
    destPath: destPath,
    expectedMimeType: 'application/zip',
    onProgress: onProgress,
  );

  /// Downloads a pack's font file (a .ttf document in the channel) to
  /// [destPath]. Returns the byte length, or null on any failure.
  ///
  /// The document's `mime_type` is deliberately not pinned: Telegram serves
  /// the same .ttf as `font/ttf`, `application/x-font-ttf` or
  /// `application/octet-stream` depending on the uploader's client, and a
  /// `font/` prefix check rejected every real-device download. The pack's
  /// byte size is verified later by [EmojiFontCatalog.ensureFontDownloaded],
  /// so a wrong-kind file can't register as a broken family here.
  Future<int?> downloadFont({
    required int chatId,
    required int messageId,
    required String destPath,
    void Function(double progress)? onProgress,
  }) => _downloadChannelDocument(
    chatId: chatId,
    messageId: messageId,
    destPath: destPath,
    expectedMimeType: '',
    onProgress: onProgress,
  );

  /// Downloads a pack's preview image (a PNG document in the channel) to
  /// [destPath]. Returns the byte length, or null on any failure — the
  /// caller falls back to a bundled asset.
  Future<int?> downloadPreview({
    required int chatId,
    required int messageId,
    required String destPath,
  }) => _downloadChannelDocument(
    chatId: chatId,
    messageId: messageId,
    destPath: destPath,
    expectedMimeType: 'image/',
  );

  /// TDLib stores supergroup/channel message ids as `server_id << 20`; the
  /// catalog text carries the plain server ids (file: 23 → TDLib 24117248).
  /// Passing the server id straight to getMessages yields TdError 400
  /// "Invalid message identifier" and every download silently fails.
  static const _channelMessageIdShift = 20;

  @visibleForTesting
  static int toTdlibMessageId(int channelMessageId) =>
      channelMessageId << _channelMessageIdShift;

  /// Shared message → document → downloadFile pipeline for both font and
  /// preview documents. [expectedMimeType] rejects wrong-kind messages (a
  /// font where a preview should be, and vice versa).
  ///
  /// downloadFile is fired with synchronous: false, then getFile is polled
  /// until is_downloading_completed flips true — mirroring td_image_loader's
  /// pattern. synchronous: true on real devices can report incomplete even
  /// when the transfer is in flight, which made every pack download fail.
  ///
  /// A transient error no longer kills the whole download: a failed getFile
  /// poll continues the loop ([pollBudget] still bounds the wait), and a
  /// failed attempt is retried up to [maxDownloadAttempts] times with
  /// backoff — each retry re-runs getMessages, which refreshes an expired
  /// file reference.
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
          '[emoji_channel_source] no active client, skipping retries '
          'chatId=$chatId msgId=$messageId',
        );
        break;
      }
      if (budget.elapsed >= pollBudget) {
        debugPrint(
          '[emoji_channel_source] giving up, poll budget exhausted '
          'chatId=$chatId msgId=$messageId',
        );
        break;
      }
      debugPrint(
        '[emoji_channel_source] retrying document download chatId=$chatId '
        'msgId=$messageId attempt=${attempt + 1}/$maxDownloadAttempts',
      );
      await Future.delayed(_retryDelay(attempt));
    }
    return null;
  }

  /// Wall-clock window the getFile poll loop may span across all attempts.
  static const pollBudget = Duration(minutes: 9);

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
          '[emoji_channel_source] message missing chatId=$chatId '
          'serverMsgId=$messageId tdMsgId=$tdMessageId returned=${list.length} '
          'responseType=${messages.str('@type')}',
        );
        return null;
      }
      final document = message.obj('content')?.obj('document');
      // TDLib's document object keeps the download file one level deeper:
      // content.document is the `document`, and content.document.document is
      // the `file` carrying id/size. Reading document.id yields null (the
      // teleproto probe that suggested a flat shape was a different JSON
      // schema), so every download skipped with "no file id".
      final file = document?.obj('document');
      final fileId = file?.int64('id');
      if (fileId == null || fileId == 0) {
        debugPrint(
          '[emoji_channel_source] no fileId for chatId=$chatId msgId=$messageId '
          'document=${jsonEncode(document)}',
        );
        return null;
      }
      final mime = document?.str('mime_type') ?? '';
      if (expectedMimeType.isNotEmpty && !mime.startsWith(expectedMimeType)) {
        debugPrint(
          '[emoji_channel_source] mime mismatch chatId=$chatId msgId=$messageId '
          'expected=$expectedMimeType actual=$mime',
        );
        return null;
      }

      final downloadResponse = await _client.query({
        '@type': 'downloadFile',
        // TDLib JSON API transports int64 fields as strings to avoid precision
        // loss on large file ids (e.g. 6046350849301554328 > 2^53). Sending a
        // raw Dart int through JSON would round-trip through a double and
        // corrupt the id, making downloadFile fail silently.
        'file_id': fileId.toString(),
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      }, timeout: const Duration(seconds: 10));
      // A failed downloadFile (error response) means the attempt can't
      // proceed — bail out instead of polling getFile for up to nine minutes.
      if (downloadResponse.str('@type') == 'error') {
        debugPrint(
          '[emoji_channel_source] downloadFile error chatId=$chatId msgId=$messageId '
          'fileId=$fileId response=${jsonEncode(downloadResponse)}',
        );
        return null;
      }
      debugPrint(
        '[emoji_channel_source] downloadFile accepted chatId=$chatId '
        'msgId=$messageId fileId=$fileId '
        'responseType=${downloadResponse.str('@type')}',
      );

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
            '[emoji_channel_source] getFile poll failed, continuing '
            'chatId=$chatId msgId=$messageId fileId=$fileId '
            'type=${error.runtimeType}',
          );
          continue;
        }
        final local = fileInfo.obj('local');
        final done = local?.boolean('is_downloading_completed') == true;
        final active = local?.boolean('is_downloading_active') == true;
        final path = local?.str('path');
        // Same poll doubles as the progress signal: prefix bytes over the
        // file's total size. 45 MB packs otherwise sit behind a spinner with
        // no way to tell "downloading" from "stuck".
        final total = fileInfo.int64('size') ?? file?.int64('size') ?? 0;
        final downloaded = local?.int64('downloaded_prefix_size') ?? 0;
        if (onProgress != null && total > 0) {
          onProgress((downloaded / total).clamp(0.0, 1.0));
        }
        debugPrint(
          '[emoji_channel_source] getFile poll msgId=$messageId '
          'done=$done path=${path ?? ''} '
          'downloaded=$downloaded '
          'size=${local?.int64('downloaded_size') ?? 0}',
        );
        if (done && path != null && path.isNotEmpty) {
          final src = File(path);
          if (await src.exists()) {
            final dst = File(destPath);
            await dst.parent.create(recursive: true);
            await src.copy(destPath);
            await _releaseTdlibCacheCopy(fileId, active);
            return await dst.length();
          }
        }
      }
      debugPrint(
        '[emoji_channel_source] poll timeout chatId=$chatId msgId=$messageId '
        'fileId=$fileId elapsedMs=${budget.elapsed.inMilliseconds}',
      );
      return null;
    } catch (error) {
      final detail = error is TdError
          ? 'code=${error.code} message=${error.message}'
          : '$error';
      debugPrint(
        '[emoji_channel_source] document download failed '
        'type=${error.runtimeType} $detail',
      );
      return null;
    }
  }

  /// Releases TDLib's per-account cache copy once the global app-support
  /// copy has landed: @mithka_metadata data is cross-account, persistent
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
        '[emoji_channel_source] skipping TDLib cache release, download '
        'still active elsewhere fileId=$fileId',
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
        '[emoji_channel_source] deleteFile failed fileId=$fileId '
        'type=${error.runtimeType}',
      );
    }
  }
}
