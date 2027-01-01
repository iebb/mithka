//
//  cloud_storage_client.dart
//
//  Telegram Mini-App CloudStorage KV transport for the settings backup. The
//  four reserved custom methods run as the signed-in USER through TDLib's
//  sendWebAppCustomRequest (MTProto bots.invokeWebViewCustomMethod) against
//  the @MithkaApp namespace bot — no bot token is embedded anywhere; the
//  user's own session authorizes every call. Storage is per (bot, account),
//  so every query is pinned to the owning account's slot and never rides the
//  active-account shortcut.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';

/// A CloudStorage operation failed. [messageKey] names the localized reason
/// the UI can toast; [detail] carries the transport's own words for logs.
class CloudStorageException implements Exception {
  const CloudStorageException(this.messageKey, {this.detail});

  final String messageKey;
  final String? detail;

  @override
  String toString() =>
      'CloudStorageException($messageKey${detail == null ? '' : ': $detail'})';
}

/// Thin wrapper over the four reserved Mini-App CloudStorage methods.
///
/// Method names and parameter shapes are fixed by Telegram; nothing here may
/// invent variants. Keys are 1–128 chars of `[A-Za-z0-9_-]`, values 0–4096
/// chars, and a (bot, user) pair holds at most 1024 keys.
class CloudStorageClient {
  CloudStorageClient({TdClient? client}) : _client = client ?? TdClient.shared;

  /// The namespace bot for Mithka settings storage. Only the public bot id
  /// and username are embedded — the client acts
  /// as the user, so no bot token exists in this codebase.
  static const int botUserId = 9027405526;
  static const String botUsername = 'MithkaApp';

  static const int maxKeyLength = 128;
  static const int maxValueLength = 4096;
  static const int maxKeysPerAccount = 1024;

  /// getStorageValues answers at most 50 keys per call.
  static const int readBatchSize = 50;

  /// How long the single warm-up retry waits before re-resolving the bot:
  /// long enough for a just-resolved user to reach the client's cache,
  /// short enough that a retrying user is not left waiting.
  static const Duration _warmUpRetryDelay = Duration(milliseconds: 400);

  static final RegExp _keyPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  final TdClient _client;

  /// Slots whose first custom-request cycle has run on this client. Each slot
  /// is a separate TDLib client with its own user cache: sendWebAppCustomRequest
  /// resolves bot_user_id with get_input_user, which fails on a client that
  /// never loaded the user. The numeric bot id is global, but the warm-up is
  /// per slot — a second account must run its own warm-up before its first
  /// custom request. After a slot's first cycle (best-effort warm-up plus the
  /// send, with at most one retry on a warm-up race) there are no more retries:
  /// a genuinely failing bot is never masked by a retry loop.
  final Set<int> _warmedSlots = {};

  /// The last TDLib transport error surfaced by this client, carrying TDLib's
  /// own `code` and `message`. Kept so a failure can be diagnosed from a pasted
  /// report even though the user-facing toast stays a friendly localized
  /// headline. Null until a transport call fails.
  TdError? _lastTransportError;

  /// The last TDLib transport error surfaced by this client, or null when none
  /// has occurred yet. This is the transport's copyable diagnostic: the
  /// user-facing headline stays localized, while `lastTransportError?.code` /
  /// `.message` carry the concrete reason.
  TdError? get lastTransportError => _lastTransportError;

  static bool isValidKey(String key) => _keyPattern.hasMatch(key);

  /// Resolves the namespace bot for this slot and returns the known bot user
  /// id (botUserId = 9027405526).
  ///
  /// sendWebAppCustomRequest resolves bot_user_id through TDLib's get_input_user
  /// against THIS client's user cache (WebAppManager::invoke_web_view_custom_method
  /// -> get_input_user(bot_user_id)), so bot_user_id must be the bot's USER id,
  /// never a chat id from searchPublicChat (a different id space), and
  /// searchPublicChat may not resolve a bot username at all.
  ///
  /// The warm-up below is best-effort and never fatal: a failed warm-up does
  /// not abort the flow. We still return botUserId and _invoke attempts the
  /// request, with one bounded retry for a genuine first-call race.
  Future<int> _botId(int slot) async {
    if (!_warmedSlots.contains(slot)) {
      // Best-effort warm-up: load the namespace bot into this client's user
      // cache so get_input_user doesn't race on the first custom request.
      // searchPublicChat resolves a chat (a different id space) and may not
      // resolve a bot username at all; even when it answers it need not have
      // loaded the user with an access hash. After it answers, force-resolve
      // the bot user with getUser so TDLib pushes the user (with its access
      // hash) into this client's cache and get_input_user can build a usable
      // input user. A failed warm-up must NOT abort the flow, so errors here
      // are swallowed and the request still goes out with the known botUserId.
      try {
        await _client.queryForSlot(
          {'@type': 'searchPublicChat', 'username': botUsername},
          slot,
          timeout: const Duration(seconds: 10),
        );
        await _client.queryForSlot(
          {'@type': 'getUser', 'user_id': botUserId},
          slot,
          timeout: const Duration(seconds: 10),
        );
      } catch (error) {
        debugPrint('[cloud_sync] bot warm-up for slot $slot failed: $error');
      }
    }
    return botUserId;
  }

  /// Invokes one reserved custom method and decodes its JSON string result.
  /// saveStorageValue / deleteStorageValues answer with an empty body, which
  /// decodes to null; the getters answer with a JSON object / array string.
  ///
  /// A slot's FIRST custom request gets exactly one retry: right after
  /// login the resolve can race the client's user cache (a "user not
  /// found"-shaped answer), or the resolve plus the request can outrun the
  /// 20-second budget on a slow mobile link. The retry re-runs
  /// searchPublicChat for the slot and resends once; a warm slot or a
  /// non-warm-up failure rethrows untouched, so a genuinely failing bot is
  /// never masked by a retry loop.
  Future<Object?> _invoke(
    String method,
    Map<String, Object?> parameters,
    int slot,
  ) async {
    final firstAttempt = !_warmedSlots.contains(slot);
    final botId = await _botId(slot); // best-effort warm-up; always botUserId
    try {
      return _decode(await _customRequest(method, parameters, slot, botId));
    } catch (error) {
      if (!firstAttempt || !_isWarmUpRace(error)) rethrow;
      debugPrint(
        '[cloud_sync] warm-up race on slot $slot: $error; retrying once',
      );
      await Future<void>.delayed(_warmUpRetryDelay);
      // Re-warm (the slot is not marked yet) and resend once. Any failure from
      // here propagates: one retry, never a loop.
      await _botId(slot);
      return _decode(await _customRequest(method, parameters, slot, botId));
    } finally {
      _warmedSlots.add(slot);
    }
  }

  Future<Map<String, dynamic>> _customRequest(
    String method,
    Map<String, Object?> parameters,
    int slot,
    int botId,
  ) => _client.queryForSlot(
    {
      '@type': 'sendWebAppCustomRequest',
      'bot_user_id': botId,
      'method': method,
      'parameters': jsonEncode(parameters),
    },
    slot,
    timeout: const Duration(seconds: 20),
  );

  static Object? _decode(Map<String, dynamic> response) {
    final result = response.str('result') ?? '';
    if (result.isEmpty) return null;
    try {
      return jsonDecode(result);
    } catch (_) {
      // A non-JSON body is still a successful answer for the void methods.
      return result;
    }
  }

  /// Whether a failed custom request looks like the first-call warm-up race
  /// (the bot user is not resolvable yet, or the resolve plus the request
  /// outran the timeout) and is worth one immediate retry.
  static bool _isWarmUpRace(Object error) {
    if (error is TimeoutException) return true;
    if (error is! TdError) return false;
    final message = error.message.toLowerCase();
    return message.contains('not found') &&
        (message.contains('user') || message.contains('bot'));
  }

  /// Maps transport failures onto the localized error family. A missing
  /// account (no client for the slot, nothing active) reads as "no account";
  /// everything else keeps TDLib's own code/message for the log.
  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on CloudStorageException {
      rethrow;
    } on TdError catch (error) {
      _lastTransportError = error;
      debugPrint(
        '[cloud_sync] transport failed: code=${error.code} '
        'message=${error.message}',
      );
      final message = error.message.toLowerCase();
      final unresolved =
          message.contains('user not found') ||
          message.contains('have no access to the user');
      if (unresolved) {
        // TDLib's get_input_user failed because the bot user is not in this
        // client's cache or has no usable access hash: a resolution failure,
        // not a transport problem.
        throw CloudStorageException(
          'cloudSyncErrorUserNotFound',
          detail: 'code=${error.code} message=${error.message}',
        );
      }
      if (error.code == 400) {
        // bots_invokeWebViewCustomMethod server rejections propagate
        // unchanged; carry the server's own reason in the detail.
        throw CloudStorageException(
          'cloudSyncErrorServerRejected',
          detail: 'code=${error.code} message=${error.message}',
        );
      }
      // Genuine transport failures.
      throw CloudStorageException(
        'cloudSyncErrorNetwork',
        detail: 'code=${error.code} message=${error.message}',
      );
    } on StateError catch (error) {
      debugPrint('[cloud_sync] transport failed: $error');
      throw CloudStorageException('cloudSyncErrorNoAccount', detail: '$error');
    } catch (error) {
      debugPrint('[cloud_sync] transport failed: $error');
      throw CloudStorageException('cloudSyncErrorNetwork', detail: '$error');
    }
  }

  void _validateKey(String key) {
    if (!isValidKey(key)) {
      throw CloudStorageException(
        'cloudSyncErrorNetwork',
        detail: 'invalid storage key "$key"',
      );
    }
  }

  /// saveStorageValue — writes one key/value pair.
  Future<void> saveValue(
    String key,
    String value, {
    required int accountSlot,
  }) => _guard(() async {
    _validateKey(key);
    if (value.length > maxValueLength) {
      throw CloudStorageException(
        'cloudSyncErrorTooLarge',
        detail: 'value for "$key" is ${value.length} chars',
      );
    }
    await _invoke('saveStorageValue', {
      'key': key,
      'value': value,
    }, accountSlot);
  });

  /// getStorageValues — reads up to [readBatchSize] keys per call; larger
  /// lists are split and merged. Missing keys are absent from the result.
  Future<Map<String, String>> getValues(
    List<String> keys, {
    required int accountSlot,
  }) => _guard(() async {
    for (final key in keys) {
      _validateKey(key);
    }
    final values = <String, String>{};
    for (var start = 0; start < keys.length; start += readBatchSize) {
      final batch = keys.sublist(
        start,
        (start + readBatchSize).clamp(0, keys.length),
      );
      if (batch.isEmpty) continue;
      final result = await _invoke('getStorageValues', {
        'keys': batch,
      }, accountSlot);
      if (result is Map) {
        for (final entry in result.entries) {
          final value = entry.value;
          if (entry.key is String && value is String) {
            values[entry.key as String] = value;
          }
        }
      }
    }
    return values;
  });

  /// deleteStorageValues — removes the given keys in batches.
  Future<void> deleteValues(List<String> keys, {required int accountSlot}) =>
      _guard(() async {
        for (final key in keys) {
          _validateKey(key);
        }
        for (var start = 0; start < keys.length; start += readBatchSize) {
          final batch = keys.sublist(
            start,
            (start + readBatchSize).clamp(0, keys.length),
          );
          if (batch.isEmpty) continue;
          await _invoke('deleteStorageValues', {'keys': batch}, accountSlot);
        }
      });

  /// getStorageKeys — every key this (bot, account) pair holds.
  Future<List<String>> getKeys({required int accountSlot}) => _guard(() async {
    final result = await _invoke('getStorageKeys', const {}, accountSlot);
    if (result is! List) return const [];
    return [
      for (final key in result)
        if (key is String) key,
    ];
  });
}
