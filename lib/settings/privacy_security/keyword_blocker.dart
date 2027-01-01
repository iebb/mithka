//
//  keyword_blocker.dart
//
//  Local keyword-based spam blocker. Keywords are stored in SharedPreferences
//  and applied client-side to message text/notifications.
//

import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/build_flags.dart';

class KeywordBlocker extends ChangeNotifier {
  KeywordBlocker._();
  static final KeywordBlocker shared = KeywordBlocker._();

  static const _prefsKey = 'spamBlockKeywords';
  static const _urlKey = 'spamBlockKeywordListUrl';
  static const _senderKey = 'spamBlockSenderIds';

  SharedPreferences? _prefs;
  List<String> _keywords = const [];
  String _listUrl = '';
  Set<int> _blockedSenderIds = const <int>{};
  // matches() runs per keyword per message over the whole loaded transcript,
  // so the rules are compiled and case-folded once per keyword-list change
  // instead of once per test.
  List<RegExp> _compiledRules = const [];
  List<String> _plainLowered = const [];

  // Channel rule-pack rules (the deduped union of the enabled packs). Kept
  // apart from the user's manual keywords: never persisted to
  // spamBlockKeywords and never mixed into _keywords, so the two sources
  // stay independent.
  List<String> _packRules = const [];
  List<RegExp> _packInsensitiveRules = const [];
  List<RegExp> _packSensitiveRules = const [];
  List<String> _plainPackLowered = const [];

  // One combined alternation over the enabled pack rules, so matches() does
  // ONE engine scan per text instead of one per pack. Case-sensitive pack
  // rules (the /.../ form without the i flag) keep their own union so they
  // are never folded into the case-insensitive scan. A null union means the
  // combined pattern failed to compile (e.g. colliding named groups) and the
  // per-rule list for that group is scanned instead.
  RegExp? _combinedPackRegex;
  RegExp? _combinedPackCaseSensitiveRegex;

  // Backreferences (`\1`, `\k<name>`) only keep their meaning inside one
  // rule. Once several rules are folded into a single alternation the group
  // numbers are renumbered across alternatives, so a capture-dependent rule
  // must stay out of the union and keep its own per-rule scan.
  List<RegExp> _packInsensitiveStandalone = const [];
  List<RegExp> _packSensitiveStandalone = const [];

  // Per-rule compile cache keyed by the trimmed rule text. Re-deriving the
  // enabled union (every pack toggle, every startup sync) reuses the RegExp
  // instances already compiled for unchanged rules instead of recompiling
  // every alternation on the UI isolate. A null entry memoizes an invalid or
  // plain rule so it is never re-parsed either.
  final Map<String, RegExp?> _regexCache = {};
  int _regexCompiles = 0;

  // Bounded LRU of matches() results for the current rule revision. The
  // transcript rebuild and the chat-list preview re-test the same texts on
  // every policy notify, so a warm memo turns those passes into map lookups.
  // Any rule-list change bumps the revision and clears the cache.
  static const _matchCacheLimit = 4096;
  final Map<String, bool> _matchCache = {};
  Map<String, bool>? _snapshot;
  int _rulesRevision = 0;
  bool exceedsCacheCapacity(int count) => count > _matchCacheLimit;
  int _packRegexScans = 0;
  int _matchEvaluations = 0;
  int _matchCacheHits = 0;

  /// The current rule-set revision. A background computation captured against
  /// an older revision must not seed or apply its results after a rule change.
  int get rulesRevision => _rulesRevision;

  /// Test probe: how many rules went through compilation (cache misses).
  @visibleForTesting
  int get debugRegexCompiles => _regexCompiles;

  /// Test probe: the cached RegExp instance for a rule, for identity checks.
  @visibleForTesting
  RegExp? debugCompiledRuleFor(String rule) => _regexCache[rule.trim()];

  /// Test probe: pack-regex engine scans performed by uncached matches().
  /// One combined union scan per text, not one per enabled pack.
  @visibleForTesting
  int get debugPackRegexScans => _packRegexScans;

  /// Test probe: matches() evaluations that ran the full matcher (memo
  /// misses) on this isolate. Bulk off-isolate prewarming keeps this bounded
  /// during a large-transcript rule toggle and the chat-list preview pass;
  /// the chat-list prewarm reads the same counter for its performance
  /// metric, so the getter is visible outside tests as well.
  int get debugMatchEvaluations => _matchEvaluations;

  /// Test probe: matches() calls answered from the memo.
  @visibleForTesting
  int get debugMatchCacheHits => _matchCacheHits;

  /// Test probe: current memo occupancy (bounded by the LRU limit).
  @visibleForTesting
  int get debugMatchCacheLength => _matchCache.length;

  List<String> get keywords => List.unmodifiable(_keywords);
  List<String> get packRules => allowTelegramTosViolations
      ? List.unmodifiable(_packRules)
      : const <String>[];
  bool get hasTextRules =>
      _keywords.isNotEmpty ||
      (allowTelegramTosViolations && _packRules.isNotEmpty);
  String get listUrl => _listUrl;
  bool get isEnabled =>
      _keywords.isNotEmpty ||
      (allowTelegramTosViolations && _packRules.isNotEmpty) ||
      _blockedSenderIds.isNotEmpty;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _keywords = _normalizeList(prefs.getStringList(_prefsKey) ?? const []);
    _listUrl = prefs.getString(_urlKey)?.trim() ?? '';
    _blockedSenderIds = _parseSenderIds(
      prefs.getStringList(_senderKey) ?? const [],
    );
    _rebuildRules();
    notifyListeners();
  }

  bool matches(String text) {
    if (text.trim().isEmpty) return false;
    if (_keywords.isEmpty &&
        (!allowTelegramTosViolations || _packRules.isEmpty)) {
      return false;
    }
    final cached = _snapshot?[text] ?? _matchCache[text];
    if (cached != null) {
      _matchCacheHits++;
      // Refresh recency so the hot transcript texts survive eviction.
      _matchCache.remove(text);
      _storeMatch(text, cached);
      return cached;
    }
    _matchEvaluations++;
    final result = _matchWithRules(
      text,
      manual: _compiledRules,
      packInsensitive: _packInsensitiveRules,
      packSensitive: _packSensitiveRules,
      combinedPack: _combinedPackRegex,
      combinedPackCaseSensitive: _combinedPackCaseSensitiveRegex,
      packInsensitiveStandalone: _packInsensitiveStandalone,
      packSensitiveStandalone: _packSensitiveStandalone,
      plain: _plainLowered,
      plainPack: _plainPackLowered,
      onPackScan: () => _packRegexScans++,
    );
    _storeMatch(text, result);
    return result;
  }

  void _storeMatch(String text, bool result) {
    _matchCache[text] = result;
    while (_matchCache.length > _matchCacheLimit) {
      _matchCache.remove(_matchCache.keys.first);
    }
  }

  /// Use the complete result during one synchronous pass. Only accessed
  /// entries enter the LRU, so eviction cannot invalidate the next lookup.
  /// When [seedAll] is true, also seed unaccessed snapshot results such as
  /// fallback texts into the LRU after [rebuild], for callers whose later
  /// async work re-reads them outside [rebuild].
  void withMatchSnapshot(
    Map<String, bool> results, {
    required int revision,
    bool seedAll = false,
    required VoidCallback rebuild,
  }) {
    if (!allowTelegramTosViolations || revision != _rulesRevision) return;
    final previous = _snapshot;
    _snapshot = results;
    try {
      rebuild();
    } finally {
      _snapshot = revision == _rulesRevision ? previous : null;
    }
    if (seedAll && revision == _rulesRevision) {
      for (final entry in results.entries) {
        _storeMatch(entry.key, entry.value);
      }
    }
  }

  /// Recomputes [matches] for a snapshot of texts in a background isolate.
  /// RegExp instances are not sendable, so the rule STRINGS travel and are
  /// recompiled there; the semantics mirror [matches] exactly (manual rules
  /// keep their own flags, pack rules scan as one combined union, plain
  /// keywords match the case-folded text).
  static Map<String, bool> computeMatchesSnapshot(
    (List<String>, List<String>, List<String>) payload,
  ) {
    final (manualRules, rawPackRules, texts) = payload;
    final packRules = allowTelegramTosViolations
        ? rawPackRules
        : const <String>[];
    final manual = <RegExp>[];
    final plain = <String>[];
    for (final rule in manualRules) {
      final regex = _regexFromRule(rule);
      if (regex != null) {
        manual.add(regex);
      } else {
        plain.add(rule.toLowerCase());
      }
    }
    final insensitive = <RegExp>[];
    final sensitive = <RegExp>[];
    final plainPack = <String>[];
    for (final rule in packRules) {
      final regex = _regexFromRule(rule);
      if (regex != null) {
        (regex.isCaseSensitive ? sensitive : insensitive).add(regex);
      } else {
        plainPack.add(rule.toLowerCase());
      }
    }
    final combined = _combineRegexes(insensitive);
    final combinedCaseSensitive = _combineRegexes(sensitive);
    final standalone = insensitive.where(_usesBackReference).toList();
    final standaloneSensitive = sensitive.where(_usesBackReference).toList();
    final out = <String, bool>{};
    for (final text in texts) {
      if (out.containsKey(text)) continue;
      if (text.trim().isEmpty || (manualRules.isEmpty && packRules.isEmpty)) {
        out[text] = false;
        continue;
      }
      out[text] = _matchWithRules(
        text,
        manual: manual,
        packInsensitive: insensitive,
        packSensitive: sensitive,
        combinedPack: combined,
        combinedPackCaseSensitive: combinedCaseSensitive,
        packInsensitiveStandalone: standalone,
        packSensitiveStandalone: standaloneSensitive,
        plain: plain,
        plainPack: plainPack,
      );
    }
    return out;
  }

  /// The one matcher shared by the UI-isolate [matches] and the off-isolate
  /// snapshot computation, so the two can never drift apart. Regex rules keep
  /// matching the original text, plain keywords the folded copy; manual rules
  /// first, then the channel pack rules — either source can hide a message.
  static bool _matchWithRules(
    String text, {
    required List<RegExp> manual,
    required List<RegExp> packInsensitive,
    required List<RegExp> packSensitive,
    required RegExp? combinedPack,
    required RegExp? combinedPackCaseSensitive,
    required List<RegExp> packInsensitiveStandalone,
    required List<RegExp> packSensitiveStandalone,
    required List<String> plain,
    required List<String> plainPack,
    void Function()? onPackScan,
  }) {
    for (final regex in manual) {
      if (regex.hasMatch(text)) return true;
    }
    if (combinedPack != null) {
      onPackScan?.call();
      if (combinedPack.hasMatch(text)) return true;
      for (final regex in packInsensitiveStandalone) {
        onPackScan?.call();
        if (regex.hasMatch(text)) return true;
      }
    } else {
      for (final regex in packInsensitive) {
        onPackScan?.call();
        if (regex.hasMatch(text)) return true;
      }
    }
    if (combinedPackCaseSensitive != null) {
      onPackScan?.call();
      if (combinedPackCaseSensitive.hasMatch(text)) return true;
      for (final regex in packSensitiveStandalone) {
        onPackScan?.call();
        if (regex.hasMatch(text)) return true;
      }
    } else {
      for (final regex in packSensitive) {
        onPackScan?.call();
        if (regex.hasMatch(text)) return true;
      }
    }
    if (plain.isEmpty && plainPack.isEmpty) return false;
    final normalized = text.toLowerCase();
    for (final keyword in plain) {
      if (normalized.contains(keyword)) return true;
    }
    for (final keyword in plainPack) {
      if (normalized.contains(keyword)) return true;
    }
    return false;
  }

  /// Replaces the channel rule-pack rules with the deduped union of the
  /// enabled packs. Rebuilds the compiled pack rules and notifies, but never
  /// writes spamBlockKeywords — manual keywords are untouched. An unchanged
  /// union is a no-op: listeners (chat-list previews, open transcripts) must
  /// not re-filter when nothing changed, e.g. the second startup sync.
  void setPackRules(List<String> rules) {
    if (!allowTelegramTosViolations) {
      _packRules = const [];
      return;
    }
    // Regex source is case-sensitive even when matching ignores case:
    // for example, \d and \D describe opposite sets of characters.
    final next = rules
        .map((rule) => rule.trim())
        .where((rule) => rule.isNotEmpty)
        .toSet()
        .toList();
    if (listEquals(_packRules, next)) return;
    _packRules = next;
    _rebuildPackRules();
    notifyListeners();
  }

  void _rebuildPackRules() {
    final insensitive = <RegExp>[];
    final sensitive = <RegExp>[];
    final plain = <String>[];
    for (final rule in _packRules) {
      final regex = _compiledFor(rule);
      if (regex != null) {
        (regex.isCaseSensitive ? sensitive : insensitive).add(regex);
      } else {
        plain.add(rule.toLowerCase());
      }
    }
    _packInsensitiveRules = insensitive;
    _packSensitiveRules = sensitive;
    _packInsensitiveStandalone = insensitive.where(_usesBackReference).toList();
    _packSensitiveStandalone = sensitive.where(_usesBackReference).toList();
    _plainPackLowered = plain;
    _combinedPackRegex = _combineRegexes(insensitive);
    _combinedPackCaseSensitiveRegex = _combineRegexes(sensitive);
    _invalidateMatchCache();
  }

  /// Folds a group of same-flag regexes into one alternation. Each pattern
  /// rides in a non-capturing group so alternation precedence survives; a
  /// single rule reuses its cached instance. Rules that refer to their own
  /// captures (`\1`, `\k<name>`) are not folded in: after merging, their
  /// backreferences would point at a capture from another rule (or none), so
  /// they keep an independent per-rule scan instead. A compile failure
  /// (e.g. duplicate named groups across rules) returns null and the caller
  /// falls back to the per-rule scans.
  static RegExp? _combineRegexes(List<RegExp> rules) {
    final combinable = rules.where((r) => !_usesBackReference(r)).toList();
    if (combinable.isEmpty) return null;
    if (combinable.length == 1) return combinable.first;
    final pattern = combinable.map((r) => '(?:${r.pattern})').join('|');
    return _safeRegex(pattern, caseSensitive: combinable.first.isCaseSensitive);
  }

  /// True when [rule] refers to its own captures, so merging it into a
  /// shared alternation would change what its backreferences resolve to.
  static bool _usesBackReference(RegExp rule) {
    return RegExp(r'\\([1-9]|k<[^>]*>)').hasMatch(rule.pattern);
  }

  void _rebuildRules() {
    final compiled = <RegExp>[];
    final plain = <String>[];
    for (final keyword in _keywords) {
      final regex = _compiledFor(keyword);
      if (regex != null) {
        compiled.add(regex);
      } else {
        plain.add(keyword.toLowerCase());
      }
    }
    _compiledRules = compiled;
    _plainLowered = plain;
    _invalidateMatchCache();
  }

  void _invalidateMatchCache() {
    _rulesRevision++;
    _snapshot = null;
    _matchCache.clear();
  }

  RegExp? _compiledFor(String rule) {
    final key = rule.trim();
    if (_regexCache.containsKey(key)) return _regexCache[key];
    _regexCompiles++;
    final regex = _regexFromRule(key);
    _regexCache[key] = regex;
    return regex;
  }

  bool isSenderBlocked(int? senderId) {
    return senderId != null && _blockedSenderIds.contains(senderId);
  }

  void add(String value) {
    final keyword = _normalize(value);
    if (keyword == null) return;
    if (_keywords.any((k) => k.toLowerCase() == keyword.toLowerCase())) return;
    _keywords = [..._keywords, keyword];
    _save();
  }

  void remove(String value) {
    final lower = value.toLowerCase();
    final next = _keywords.where((k) => k.toLowerCase() != lower).toList();
    if (next.length == _keywords.length) return;
    _keywords = next;
    _save();
  }

  void addBlockedSender(int senderId) {
    if (senderId <= 0 || _blockedSenderIds.contains(senderId)) return;
    _blockedSenderIds = {..._blockedSenderIds, senderId};
    _saveBlockedSenders();
  }

  void removeBlockedSender(int senderId) {
    if (!_blockedSenderIds.contains(senderId)) return;
    _blockedSenderIds = {..._blockedSenderIds}..remove(senderId);
    _saveBlockedSenders();
  }

  void replaceAll(List<String> values) {
    _keywords = _normalizeList(values);
    _save();
  }

  void setListUrl(String value) {
    _listUrl = value.trim();
    _prefs?.setString(_urlKey, _listUrl);
    notifyListeners();
  }

  Future<int> refreshFromUrl() async {
    final uri = Uri.tryParse(_listUrl);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('Invalid keyword list URL');
    }
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'text/plain,*/*');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final body = await utf8.decodeStream(response);
      final remote = _parseList(body);
      final before = _keywords.length;
      _keywords = _normalizeList([..._keywords, ...remote]);
      _save();
      return _keywords.length - before;
    } finally {
      client.close(force: true);
    }
  }

  static List<String> _normalizeList(List<String> values) {
    final out = <String>[];
    final seen = <String>{};
    for (final value in values) {
      final keyword = _normalize(value);
      if (keyword == null) continue;
      final key = keyword.toLowerCase();
      if (seen.add(key)) out.add(keyword);
    }
    return out;
  }

  static String? _normalize(String value) {
    final keyword = value.trim();
    return keyword.isEmpty ? null : keyword;
  }

  static List<String> _parseList(String body) {
    return body.split(RegExp(r'\r?\n')).map((line) => line.trim()).where((
      line,
    ) {
      if (line.isEmpty) return false;
      if (line.startsWith('#') || line.startsWith('//')) return false;
      return true;
    }).toList();
  }

  static Set<int> _parseSenderIds(List<String> values) {
    return values
        .map((value) => int.tryParse(value.trim()))
        .whereType<int>()
        .where((value) => value > 0)
        .toSet();
  }

  static RegExp? _regexFromRule(String rule) {
    final trimmed = rule.trim();
    if (trimmed.startsWith('re:') || trimmed.startsWith('regex:')) {
      final pattern = trimmed.substring(trimmed.indexOf(':') + 1).trim();
      if (pattern.isEmpty) return null;
      return _safeRegex(pattern, caseSensitive: false);
    }
    if (trimmed.length >= 2 && trimmed.startsWith('/')) {
      final lastSlash = trimmed.lastIndexOf('/');
      if (lastSlash > 0) {
        final pattern = trimmed.substring(1, lastSlash);
        final flags = trimmed.substring(lastSlash + 1);
        return _safeRegex(pattern, caseSensitive: !flags.contains('i'));
      }
    }
    return null;
  }

  static RegExp? _safeRegex(String pattern, {required bool caseSensitive}) {
    try {
      return RegExp(pattern, caseSensitive: caseSensitive);
    } catch (_) {
      return null;
    }
  }

  void _save() {
    _prefs?.setStringList(_prefsKey, _keywords);
    _rebuildRules();
    notifyListeners();
  }

  void _saveBlockedSenders() {
    _prefs?.setStringList(
      _senderKey,
      _blockedSenderIds.map((id) => id.toString()).toList()..sort(),
    );
    notifyListeners();
  }
}
