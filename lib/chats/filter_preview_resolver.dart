//
//  filter_preview_resolver.dart
//
//  When a chat's latest message is text-filtered, preview surfaces fall back
//  to the latest UNFILTERED message instead of the blocked placeholder. This
//  singleton loads a short history window per (account, chat, lastMessageId)
//  through the CALLER's client-bound query path, caches the first
//  non-filtered non-service message, and notifies listeners when a fallback
//  lands so the chat list / search can repaint. Rule or policy changes drop
//  the cache; a newer last message supersedes the chat's older windows.
//

import 'dart:async';
import 'package:flutter/foundation.dart';
import '../config/build_flags.dart';
import '../settings/privacy_security/hidden_sender_store.dart';
import '../settings/privacy_security/keyword_blocker.dart';
import '../settings/privacy_security/message_filter_settings.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';

/// The unfiltered message a filtered preview falls back to.
class FilterPreviewFallback {
  const FilterPreviewFallback({
    required this.text,
    this.senderId,
    this.isOutgoing = false,
  });

  final String text;
  final int? senderId;
  final bool isOutgoing;
}

class FilterPreviewResolver extends ChangeNotifier {
  FilterPreviewResolver() {
    if (!allowTelegramTosViolations) return;
    HiddenSenderStore.shared.addListener(_onFilterInputsChanged);
    KeywordBlocker.shared.addListener(_onFilterInputsChanged);
    MessageFilterSettings.shared.addListener(_onFilterInputsChanged);
  }

  static final FilterPreviewResolver shared = FilterPreviewResolver();

  /// (clientId, chatId, lastMessageId) → fallback. A null VALUE means the
  /// scanned window held no unfiltered message and the placeholder stays;
  /// an absent key means not resolved yet.
  final Map<(int, int, int), FilterPreviewFallback?> _cache = {};
  final Set<(int, int, int)> _inFlight = {};

  // Startup floods one resolve per filtered chat with no bound, and the
  // TDLib request flood itself competes with the launch queries. Resolves
  // now queue behind a small concurrency cap; a slot frees as each window
  // lands, and the queue drains FIFO.
  static const _maxConcurrentLoads = 4;
  final List<
    ({
      (int, int, int) key,
      bool isChannel,
      Future<Map<String, dynamic>> Function(Map<String, dynamic> request) query,
    })
  >
  _loadQueue = [];
  int _loadSlotsInUse = 0;
  int _generation = 0;

  // The (clientId, chatId) keys whose cached windows changed since the
  // previous notification, published with each notify so listeners refresh
  // only the affected chats instead of walking every chat per resolved
  // window. A rule/policy clear marks every chat instead.
  final Set<(int, int)> _pendingChangedChats = {};
  bool _pendingAllChatsChanged = false;
  Set<(int, int)> _lastChangedChats = const {};
  bool _lastAllChatsChanged = false;

  /// Whether the notification being delivered invalidated every cached
  /// window (a rule or policy change).
  bool get lastNotifyChangedAllChats => _lastAllChatsChanged;

  /// The (clientId, chatId) keys whose fallbacks changed in the
  /// notification being delivered. Empty when [lastNotifyChangedAllChats].
  Set<(int, int)> get lastNotifyChangedChats => _lastChangedChats;

  void _notifyChanged() {
    _lastAllChatsChanged = _pendingAllChatsChanged;
    _lastChangedChats = _pendingAllChatsChanged
        ? const {}
        : Set.of(_pendingChangedChats);
    _pendingChangedChats.clear();
    _pendingAllChatsChanged = false;
    notifyListeners();
  }

  static const _historyLimit = 30;
  static const _noClient = -1;

  @visibleForTesting
  void resetForTesting() {
    _cache.clear();
    _inFlight.clear();
    _loadQueue.clear();
    _generation++;
    _pendingChangedChats.clear();
    _pendingAllChatsChanged = false;
    _lastChangedChats = const {};
    _lastAllChatsChanged = false;
  }

  /// Test probe: how many history loads are executing right now (bounded by
  /// the concurrency cap).
  @visibleForTesting
  int get debugInFlightLoads => _loadSlotsInUse;

  /// The cached fallback, or null when unresolved or none was found; use
  /// [isResolved] to tell those two apart.
  FilterPreviewFallback? fallbackFor(
    int chatId,
    int lastMessageId, {
    int? clientId,
  }) => _cache[(clientId ?? _noClient, chatId, lastMessageId)];

  bool isResolved(int chatId, int lastMessageId, {int? clientId}) =>
      _cache.containsKey((clientId ?? _noClient, chatId, lastMessageId));

  /// Starts resolving unless the key is cached or already in flight. [query]
  /// must be the caller's client-bound path — chat and message ids are
  /// account-scoped, so an account-keyed model must never ride the active
  /// account's query after a switch.
  void resolve({
    required int chatId,
    required int lastMessageId,
    required bool isChannel,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic> request)
    query,
    int? clientId,
  }) {
    if (!allowTelegramTosViolations || lastMessageId == 0) return;
    final key = (clientId ?? _noClient, chatId, lastMessageId);
    if (_cache.containsKey(key) || !_inFlight.add(key)) return;
    _loadQueue.add((key: key, isChannel: isChannel, query: query));
    _pumpLoadQueue();
  }

  void _pumpLoadQueue() {
    while (_loadSlotsInUse < _maxConcurrentLoads && _loadQueue.isNotEmpty) {
      final entry = _loadQueue.removeAt(0);
      _loadSlotsInUse++;
      unawaited(
        _load(
          entry.key,
          generation: _generation,
          isChannel: entry.isChannel,
          query: entry.query,
        ).whenComplete(() {
          _loadSlotsInUse--;
          _pumpLoadQueue();
        }),
      );
    }
  }

  Future<void> _load(
    (int, int, int) key, {
    required int generation,
    required bool isChannel,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic> request)
    query,
  }) async {
    final (slot, chatId, lastMessageId) = key;
    FilterPreviewFallback? fallback;
    try {
      final res = await query({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': lastMessageId,
        'offset': 0,
        'limit': _historyLimit,
        'only_local': false,
      });
      // Newest → older: the first message that is neither a service message
      // nor text-filtered (nor from a hidden sender) is the preview.
      if (_generation != generation) return;
      for (final raw
          in res.objects('messages') ?? const <Map<String, dynamic>>[]) {
        final content = raw.obj('content');
        if (content == null || TDParse.isServiceContent(content.type)) {
          continue;
        }
        final sender = raw.obj('sender_id');
        final senderId = sender?.int64('user_id') ?? sender?.int64('chat_id');
        if (HiddenSenderStore.shared.hides(senderId, chatId)) continue;
        final text = TDParse.messageText(content, isChannel: isChannel);
        if (KeywordBlocker.shared.matches(text)) continue;
        fallback = FilterPreviewFallback(
          text: text,
          senderId: senderId,
          isOutgoing: raw.boolean('is_outgoing') ?? false,
        );
        break;
      }
    } catch (_) {
      // Unreachable history: leave the key unresolved so a later preview
      // pass retries; the placeholder stays meanwhile.
      if (_generation == generation) _inFlight.remove(key);
      return;
    }
    _inFlight.remove(key);
    // A newer last message supersedes every older window for this chat.
    _cache.removeWhere(
      (k, _) => k.$1 == slot && k.$2 == chatId && k.$3 != lastMessageId,
    );
    _cache[key] = fallback;
    _pendingChangedChats.add((slot, chatId));
    _notifyChanged();
  }

  /// Drops every cached window for one chat (its last message changed).
  void invalidateChat(int chatId, {int? clientId}) {
    final slot = clientId ?? _noClient;
    final before = _cache.length;
    _cache.removeWhere((k, _) => k.$1 == slot && k.$2 == chatId);
    if (_cache.length != before) {
      _pendingChangedChats.add((slot, chatId));
      _notifyChanged();
    }
  }

  void _onFilterInputsChanged() {
    if (!allowTelegramTosViolations) return;
    _generation++;
    _loadQueue.clear();
    _inFlight.clear();
    _cache.clear();
    _pendingAllChatsChanged = true;
    _notifyChanged();
  }

  @override
  void dispose() {
    HiddenSenderStore.shared.removeListener(_onFilterInputsChanged);
    KeywordBlocker.shared.removeListener(_onFilterInputsChanged);
    MessageFilterSettings.shared.removeListener(_onFilterInputsChanged);
    super.dispose();
  }
}
