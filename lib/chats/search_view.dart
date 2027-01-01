//
//  search_view.dart
//
//  Chat search — a pushed secondary screen. Custom header (back chevron +
//  rounded search field) on the list-header wash, with a live list of matching
//  chats below. Port of the Swift `SearchView` / `_SearchViewModel`.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/active_conversation.dart';
import '../app/app_navigator.dart';
import '../app/ipad_window_chrome.dart';
import '../app/primary_chat_launcher.dart';
import '../auth/account_store.dart';
import '../chat/links_search/chat_search_query.dart';
import '../chat/links_search/chat_search_view.dart';
import '../chat/links_search/telegram_link.dart';
import '../chat/mini_apps/telegram_mini_app_recents.dart';
import '../chat/mini_apps/telegram_mini_app_view.dart';
import '../components/app_confirm_dialog.dart';
import '../components/app_date_picker.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/desktop_affordances.dart';
import '../components/labeled_tap.dart';
import '../components/list_keyboard.dart';
import '../components/photo_avatar.dart';
import '../components/settings_window_chrome.dart';
import '../components/strip_arrows.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../config/build_flags.dart';
import '../l10n/byte_text.dart';
import '../media/media_metadata.dart';
import '../platform/adaptive_platform.dart' show isTouchTargetPlatform;
import '../platform/keyboard_modifiers.dart';
import '../settings/privacy_security/keyword_blocker.dart';
import '../settings/privacy_security/message_filter_settings.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/saved_messages_identity.dart';
import 'chat_row_view.dart';
import 'filter_preview_resolver.dart';
import 'mini_apps_page.dart';
import 'public_discovery_view.dart';
import 'search_history_store.dart';
import 'search_token_suggestions.dart';
import 'search_token_views.dart';

/// Shared state for the compact desktop title-bar search field and its
/// anchored result panel.
typedef DesktopMiniAppSearch =
    Future<List<TelegramMiniAppRecent>> Function(String query);
typedef DesktopTelegramLinkOpener =
    FutureOr<void> Function(BuildContext context, String link);

// Search is information-dense, especially in the desktop result popover. Keep
// its emphasis at medium so the UI retains hierarchy without rendering every
// match like a bold heading.
const FontWeight _searchEmphasisWeight = AppTextWeight.medium;

class DesktopInlineSearchController extends ChangeNotifier {
  DesktopInlineSearchController({DesktopMiniAppSearch? miniAppSearch})
    : textController = TextEditingController(),
      focusNode = FocusNode(),
      _miniAppSearch = miniAppSearch ?? TelegramMiniAppRecents.search {
    _model.addListener(_handleModelChanged);
    focusNode.addListener(_handleFocusChanged);
    textController.addListener(_handleSelectionChanged);
  }

  static const List<SearchTab> _searchTabs = [
    SearchTab.chats,
    SearchTab.posts,
    SearchTab.media,
    SearchTab.links,
    SearchTab.files,
    SearchTab.music,
    SearchTab.voice,
  ];
  static const int _chatResultLimit = 4;
  static const int _messageResultLimit = 3;
  static const int _miniAppResultLimit = 3;

  final TextEditingController textController;
  final FocusNode focusNode;
  final DesktopMiniAppSearch _miniAppSearch;
  final _SearchViewModel _model = _SearchViewModel();
  Timer? _debounce;
  Timer? _suggestDebounce;
  String _query = '';
  bool _panelVisible = false;
  bool _debouncing = false;
  bool _miniAppsLoading = false;
  bool _disposed = false;
  int _miniAppRunId = 0;
  List<TelegramMiniAppRecent> _miniApps = const [];
  ActiveConversationScope? _scope;
  final ChatSearchTokenSuggester _suggester = ChatSearchTokenSuggester();
  ChatSearchTokens _tokens = const ChatSearchTokens(text: '');
  ChatSearchActiveToken? _activeToken;
  List<ChatSearchTokenSuggestion> _suggestions = const [];
  int _suggestRunId = 0;
  ChatSearchTokenSuggestion? _resolvedSender;
  ChatSearchTokenSuggestion? _resolvedChat;

  /// Picked from the suggestion list rather than typed — these outlive the
  /// text, because their token has been taken out of it.
  ChatSearchTokenSuggestion? _committedChat;
  ChatSearchTokenSuggestion? _committedSender;
  bool _scopeFromToken = false;

  String get query => _query;

  /// The words searched for, without the filters typed among them.
  String get words => _tokens.text.trim();

  /// What the scoped chat's own search takes over. It has no `in:`: the chat
  /// is decided by then.
  String get scopedQuery =>
      withoutTypedFilter(_query, ChatSearchTokenKind.chat).trim();

  /// The `in: <chat>` filter, set when search is opened from a conversation
  /// or by typing the token. While it is on, only that chat is searched.
  ActiveConversationScope? get scope => _scope;

  /// The token the caret is in, if it is one that offers suggestions.
  ChatSearchActiveToken? get activeToken => _activeToken;
  List<ChatSearchTokenSuggestion> get suggestions => _suggestions;

  /// The person explicitly picked for a `from:` filter, shown as a badge.
  ///
  /// A typed token may still resolve internally so it can filter results, but
  /// it remains editable text until the user chooses a suggestion.
  ChatSearchTokenSuggestion? get resolvedSender => _committedSender;

  /// Whether the field asks to be taught its syntax: focused, empty, and with
  /// nothing to show.
  ///
  /// A committed scope or sender does not close the lesson — the remaining
  /// tokens still combine with it — but once that filter's results are in, the
  /// panel answers with them and the hints return only when the field is
  /// emptied again.
  bool get showsTokenHints =>
      focusNode.hasFocus &&
      _query.trim().isEmpty &&
      !_activeTabs.any((tab) => _model.resultsFor(tab).isNotEmpty);

  /// The tokens this field can still state: everything except a filter that
  /// already sits as a badge (`in:` when scoped, `from:` when a sender is
  /// committed).
  List<SearchTokenHint> get visibleHints => [
    if (scope == null) searchTokenInHint,
    if (resolvedSender == null) searchTokenFromHint,
    searchTokenHasHint,
    searchTokenDateHint,
  ];

  bool get panelVisible => showsTokenHints || (_panelVisible && _hasSearch);
  bool get isLoading =>
      _debouncing || _miniAppsLoading || _activeTabs.any(_model.isLoading);

  /// A chat-scoped search has no chat or Mini App hits to offer.
  List<SearchTab> get _activeTabs {
    final filter = _tokens.filter;
    if (filter != null) {
      return SearchTab.values
          .where((tab) => tab.filter == filter.tdlibFilter)
          .toList();
    }
    return _scope == null && !MessageDateQuery.parse(_tokens.text).bounded
        ? _searchTabs
        : _searchTabs.where((tab) => tab != SearchTab.chats).toList();
  }

  List<TelegramMiniAppRecent> get _visibleMiniApps =>
      _scope == null && _tokens.filter == null ? _miniApps : const [];
  List<_DesktopInlineSearchSection> get _visibleSections {
    final sections = <_DesktopInlineSearchSection>[
      for (final tab in _activeTabs)
        if (_model.resultsFor(tab).isNotEmpty)
          _DesktopInlineSearchSection(
            tab: tab,
            hits: _model
                .resultsFor(tab)
                .take(
                  tab == SearchTab.chats
                      ? _chatResultLimit
                      : _messageResultLimit,
                )
                .toList(growable: false),
          ),
    ];
    final link = normalizeTelegramLink(_query);
    if (link == null) return sections;

    // A pasted Telegram link is an action, not just a text-search query. Put
    // its opener ahead of any chat result (including a freshly discovered
    // chat that has no message history yet), and do not spend one of the chat
    // result slots on it.
    final linkHit = _SearchHit.telegramLink(
      displayValue: _query.trim(),
      link: link,
    );
    final chatIndex = sections.indexWhere(
      (section) => section.tab == SearchTab.chats,
    );
    if (chatIndex < 0) {
      return [
        _DesktopInlineSearchSection(tab: SearchTab.chats, hits: [linkHit]),
        ...sections,
      ];
    }
    final chatSection = sections[chatIndex];
    sections[chatIndex] = _DesktopInlineSearchSection(
      tab: chatSection.tab,
      hits: [linkHit, ...chatSection.hits],
    );
    return sections;
  }

  /// Focuses the field, optionally scoping the search to a conversation.
  ///
  /// Passing null leaves an existing scope alone so re-focusing the field does
  /// not silently widen a search the user already narrowed.
  void focus({ActiveConversationScope? scope}) {
    if (_disposed) return;
    focusNode.requestFocus();
    final scopeChanged = scope != null && scope != _scope;
    if (scopeChanged) _applyScope(scope);
    final shouldShow = _hasSearch;
    if (_panelVisible == shouldShow && !scopeChanged) return;
    _panelVisible = shouldShow;
    notifyListeners();
  }

  void clearScope() {
    if (_disposed || _scope == null) return;
    // Picked or typed, the chat has to go with its badge: the next run reads
    // both again.
    _committedChat = null;
    _resolvedChat = null;
    _applyScope(null);
    focusNode.requestFocus();
    final text = withoutTypedFilter(_query, ChatSearchTokenKind.chat);
    if (text == _query) {
      notifyListeners();
      return;
    }
    textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    updateQuery(text);
  }

  /// Re-runs the current query against the new scope. Results from the old one
  /// describe a different corpus, so they are dropped rather than filtered.
  void _applyScope(ActiveConversationScope? scope) {
    _scope = scope;
    _scopeFromToken = false;
    _model.scopeChatId = scope?.chatId;
    _debounce?.cancel();
    _model.clearTabs(SearchTab.values);
    _invalidateMiniApps();
    _debouncing = _hasSearch;
    if (!_hasSearch) return;
    _debounce = Timer(const Duration(milliseconds: 240), () {
      if (_disposed) return;
      unawaited(_runSearch());
    });
  }

  void updateQuery(String value) {
    if (_disposed) return;
    _query = value;
    _tokens = parseChatSearchQuery(value);
    final caret = textController.selection.baseOffset;
    _activeToken = activeChatSearchToken(
      value,
      caret < 0 ? value.length : caret,
    );
    // A resolved token that no longer matches what is typed is stale. A
    // committed one has no text to match — it lives in its badge.
    if (_resolvedChat?.title != _tokens.inQuery) _resolvedChat = null;
    if (_resolvedSender?.token != _tokens.fromQuery) _resolvedSender = null;
    _panelVisible = _hasSearch || showsTokenHints;
    _debounce?.cancel();
    // Invalidate every in-flight category as soon as the text changes. The
    // next network fan-out remains debounced, but an older query can never
    // repopulate the panel during that debounce window.
    _model.clearTabs(SearchTab.values);
    _invalidateMiniApps();
    _startSuggestions();
    _debouncing = _hasSearch;
    if (_hasSearch) {
      _debounce = Timer(const Duration(milliseconds: 240), () {
        if (_disposed) return;
        unawaited(_runSearch());
      });
    }
    notifyListeners();
  }

  /// Whether the field asks for anything — words, or a token on its own.
  bool get _hasSearch =>
      _tokens.text.trim().isNotEmpty ||
      _tokens.inQuery != null ||
      _tokens.fromQuery != null ||
      _tokens.filter != null ||
      _committedChat != null ||
      _committedSender != null;

  Future<void> _runSearch() async {
    final tokens = _tokens;
    final query = tokens.text.trim();
    await _resolveTokens();
    if (_disposed || !identical(tokens, _tokens)) return;
    _debouncing = false;
    if ((tokens.fromQuery != null && _resolvedSender == null) ||
        (tokens.inQuery != null && _resolvedChat == null)) {
      notifyListeners();
      return;
    }
    _model.searchMany(query, _activeTabs, resultLimitPerTab: 6);
    if (_scope == null &&
        _model.senderUserId == null &&
        _tokens.filter == null &&
        !MessageDateQuery.parse(query).bounded &&
        query.isNotEmpty) {
      _startMiniAppSearch(query);
    }
    notifyListeners();
  }

  /// Turns typed tokens into the parameters the search runs with.
  ///
  /// `in:` wins over a scope inherited from an open chat, since typing it is
  /// the more deliberate act.
  Future<void> _resolveTokens() async {
    final tokens = _tokens;
    final committedChat = _committedChat;
    if (committedChat != null) {
      _scope = ActiveConversationScope(
        chatId: committedChat.id,
        title: committedChat.title,
      );
      _model.scopeChatId = committedChat.id;
    }
    final committedSender = _committedSender;
    if (committedSender != null) _model.senderUserId = committedSender.id;

    final inQuery = _tokens.inQuery;
    if (inQuery != null && _resolvedChat == null) {
      final matches = await _suggester.suggest(
        ChatSearchActiveToken(
          kind: ChatSearchTokenKind.chat,
          value: inQuery,
          start: 0,
          end: 0,
        ),
      );
      if (_disposed || !identical(tokens, _tokens)) return;
      _resolvedChat = matches.firstOrNull;
    }
    final resolvedChat = _resolvedChat;
    if (inQuery != null && resolvedChat != null) {
      _scope = ActiveConversationScope(
        chatId: resolvedChat.id,
        title: resolvedChat.title,
      );
    } else if (inQuery == null && _scopeFromToken && committedChat == null) {
      _scope = null;
      _scopeFromToken = false;
    }
    if (inQuery != null) _scopeFromToken = true;
    _model.scopeChatId = _scope?.chatId;

    final fromQuery = _tokens.fromQuery;
    if (fromQuery != null && _resolvedSender == null) {
      final matches = await _suggester.suggest(
        ChatSearchActiveToken(
          kind: ChatSearchTokenKind.from,
          value: fromQuery,
          start: 0,
          end: 0,
        ),
        scopeChatId: _scope?.chatId,
      );
      if (_disposed || !identical(tokens, _tokens)) return;
      _resolvedSender = matches.firstOrNull;
    }
    if (committedSender == null) {
      _model.senderUserId = fromQuery == null ? null : _resolvedSender?.id;
    }
  }

  void _startSuggestions() {
    _suggestDebounce?.cancel();
    final token = _activeToken;
    final runId = ++_suggestRunId;
    if (token == null) {
      _suggestions = const [];
      return;
    }
    // Every keystroke inside an `in:`/`from:` token fans out into a search plus
    // one round trip per candidate id, so coalesce it the way _runSearch is.
    // An empty token is the affordance shown the moment `in:` is typed, and it
    // has nothing to coalesce, so it stays immediate.
    if (token.value.isEmpty) {
      _fetchSuggestions(token, runId);
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 240), () {
      if (_disposed || runId != _suggestRunId) return;
      _fetchSuggestions(token, runId);
    });
  }

  void _fetchSuggestions(ChatSearchActiveToken token, int runId) {
    unawaited(() async {
      final results = await _suggester.suggest(
        token,
        scopeChatId: _scope?.chatId,
      );
      if (_disposed || runId != _suggestRunId) return;
      _suggestions = results;
      notifyListeners();
    }());
  }

  /// Commits a picked suggestion to a badge and takes its text out of the
  /// field, so the filter is stated once rather than twice.
  void applySuggestion(ChatSearchTokenSuggestion suggestion) {
    final token = _activeToken;
    if (_disposed || token == null) return;
    if (token.kind == ChatSearchTokenKind.has) {
      // A `has:` kind is complete text, not a badge — the field keeps the
      // token so the stated filter stays visible and editable.
      final applied = applyChatSearchToken(_query, token, suggestion.token);
      textController.value = TextEditingValue(
        text: applied.text,
        selection: TextSelection.collapsed(offset: applied.caret),
      );
      focusNode.requestFocus();
      updateQuery(applied.text);
      return;
    }
    if (token.kind == ChatSearchTokenKind.chat) {
      _committedChat = suggestion;
      _scope = ActiveConversationScope(
        chatId: suggestion.id,
        title: suggestion.title,
      );
      _scopeFromToken = true;
    } else {
      _committedSender = suggestion;
    }
    final applied = removeChatSearchToken(_query, token);
    textController.value = TextEditingValue(
      text: applied.text,
      selection: TextSelection.collapsed(offset: applied.caret),
    );
    focusNode.requestFocus();
    updateQuery(applied.text);
  }

  /// Starts a token in the field from the hint list.
  void startToken(String token) {
    if (_disposed) return;
    final text = _query.isEmpty || _query.endsWith(' ')
        ? '$_query$token'
        : '$_query $token';
    textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    focusNode.requestFocus();
    updateQuery(text);
  }

  /// Drops the committed `from:` badge.
  void clearSender() {
    if (_disposed || _committedSender == null) return;
    _committedSender = null;
    _resolvedSender = null;
    _model.senderUserId = null;
    focusNode.requestFocus();
    _restartSearch();
  }

  void _restartSearch() {
    _debounce?.cancel();
    _model.clearTabs(SearchTab.values);
    _invalidateMiniApps();
    _debouncing = _hasSearch;
    if (_hasSearch) {
      _debounce = Timer(
        const Duration(milliseconds: 240),
        () => _disposed ? null : unawaited(_runSearch()),
      );
    }
    notifyListeners();
  }

  void clear() {
    if (_disposed) return;
    _debounce?.cancel();
    textController.clear();
    _query = '';
    _tokens = const ChatSearchTokens(text: '');
    _activeToken = null;
    _suggestions = const [];
    _suggestRunId++;
    _resolvedChat = null;
    _resolvedSender = null;
    _committedChat = null;
    _committedSender = null;
    _model.senderUserId = null;
    _panelVisible = false;
    _debouncing = false;
    _model.clearTabs(SearchTab.values);
    _invalidateMiniApps();
    focusNode.requestFocus();
    notifyListeners();
  }

  void dismiss() {
    if (_disposed) return;
    if (!_panelVisible && !focusNode.hasFocus && _scope == null) return;
    _panelVisible = false;
    // The scope belongs to one search session. Keeping it would silently
    // narrow the next search, long after the chat that set it is gone.
    _scope = null;
    _scopeFromToken = false;
    _activeToken = null;
    _suggestions = const [];
    _suggestRunId++;
    _resolvedChat = null;
    _resolvedSender = null;
    _committedChat = null;
    _committedSender = null;
    _model.scopeChatId = null;
    _model.senderUserId = null;
    focusNode.unfocus();
    notifyListeners();
  }

  void _invalidateMiniApps() {
    _miniAppRunId += 1;
    _miniApps = const [];
    _miniAppsLoading = false;
  }

  void _startMiniAppSearch(String query) {
    final runId = ++_miniAppRunId;
    _miniAppsLoading = true;
    unawaited(_runMiniAppSearch(query, runId));
  }

  Future<void> _runMiniAppSearch(String query, int runId) async {
    try {
      final apps = await _miniAppSearch(query);
      if (!_isCurrentMiniAppRun(query, runId)) return;
      _miniApps = apps.take(_miniAppResultLimit).toList(growable: false);
    } catch (_) {
      if (!_isCurrentMiniAppRun(query, runId)) return;
      _miniApps = const [];
    }
    if (!_isCurrentMiniAppRun(query, runId)) return;
    _miniAppsLoading = false;
    notifyListeners();
  }

  bool _isCurrentMiniAppRun(String query, int runId) =>
      !_disposed && _miniAppRunId == runId && _query.trim() == query;

  void _handleModelChanged() {
    if (!_disposed) notifyListeners();
  }

  void _handleFocusChanged() {
    if (!_disposed) notifyListeners();
  }

  void _handleSelectionChanged() {
    if (_disposed || textController.text != _query) return;
    final caret = textController.selection.baseOffset;
    final next = activeChatSearchToken(
      _query,
      caret < 0 ? _query.length : caret,
    );
    final previous = _activeToken;
    if ((next?.kind, next?.value, next?.start, next?.end) ==
        (previous?.kind, previous?.value, previous?.start, previous?.end)) {
      return;
    }
    _activeToken = next;
    _startSuggestions();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _debounce?.cancel();
    _suggestDebounce?.cancel();
    _miniAppRunId += 1;
    _miniAppsLoading = false;
    _model.removeListener(_handleModelChanged);
    focusNode.removeListener(_handleFocusChanged);
    _model.dispose();
    textController.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

class _DesktopInlineSearchSection {
  const _DesktopInlineSearchSection({required this.tab, required this.hits});

  final SearchTab tab;
  final List<_SearchHit> hits;
}

/// The always-visible desktop search input that replaces the former icon-only
/// title-bar action.
class DesktopInlineSearchField extends StatelessWidget {
  const DesktopInlineSearchField({
    super.key,
    required this.controller,
    required this.onSearchAll,
  });

  static const double width = 220;

  /// A scoped field carries an `in: <chat>` chip, so it grows to keep a usable
  /// amount of room for the query itself.
  static const double scopedWidth = 348;
  static const double height = 28;

  static double widthFor(DesktopInlineSearchController controller) {
    final chips =
        (controller.scope == null ? 0 : 1) +
        (controller.resolvedSender == null ? 0 : 1);
    return chips == 0 ? width : width + chips * (scopedWidth - width);
  }

  final DesktopInlineSearchController controller;
  final FutureOr<void> Function(String query) onSearchAll;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final c = context.colors;
      final scope = controller.scope;
      return Focus(
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent || keyboardModifiersPressed()) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            controller.dismiss();
            return KeyEventResult.handled;
          }
          // Backspace at the start of an empty query removes the chip, the way
          // every other token field behaves.
          if (event.logicalKey == LogicalKeyboardKey.backspace &&
              controller.scope != null &&
              controller.textController.text.isEmpty) {
            controller.clearScope();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        // The width changes in the same frame the chip appears. Animating it
        // would leave the chip overflowing a still-narrow field for the length
        // of the transition.
        child: TextFieldTapRegion(
          child: Container(
            key: const ValueKey('desktop-title-bar-search'),
            width: widthFor(controller),
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: c.insetFill,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: controller.focusNode.hasFocus
                    ? AppTheme.brand.withValues(alpha: 0.72)
                    : c.divider.withValues(alpha: 0.55),
                width: controller.focusNode.hasFocus ? 1.25 : 0.5,
              ),
            ),
            child: Row(
              children: [
                AppIcon(
                  HeroAppIcons.magnifyingGlass,
                  size: 14,
                  color: c.textTertiary,
                ),
                const SizedBox(width: 6),
                if (scope != null) ...[
                  Flexible(
                    child: _DesktopInlineSearchTokenChip(
                      key: const ValueKey('desktop-title-bar-search-scope'),
                      labelKey: AppStringKeys.desktopSearchScopeIn,
                      value: scope.title,
                      onRemove: controller.clearScope,
                      removeKey: const ValueKey(
                        'desktop-title-bar-search-scope-remove',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (controller.resolvedSender case final sender?) ...[
                  Flexible(
                    child: _DesktopInlineSearchTokenChip(
                      key: const ValueKey('desktop-title-bar-search-from'),
                      labelKey: AppStringKeys.chatSearchTokenFrom,
                      value: sender.title,
                      onRemove: controller.clearSender,
                      removeKey: const ValueKey(
                        'desktop-title-bar-search-from-remove',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  // The title bar lies outside every page, and a text field
                  // needs a surface to draw on.
                  child: Material(
                    type: MaterialType.transparency,
                    child: TextField(
                      key: const ValueKey('desktop-title-bar-search-input'),
                      controller: controller.textController,
                      focusNode: controller.focusNode,
                      autocorrect: false,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(fontSize: 13, color: c.textPrimary),
                      cursorColor: AppTheme.brand,
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: AppStrings.t(
                          scope == null
                              ? AppStringKeys.chatsSearchPlaceholder
                              : AppStringKeys.desktopSearchScopePlaceholder,
                        ),
                        hintMaxLines: 1,
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: c.textTertiary,
                        ),
                      ),
                      onTap: controller.focus,
                      onChanged: controller.updateQuery,
                      onSubmitted: (value) {
                        if (value.trim().isEmpty) return;
                        final scope = controller.scope;
                        final query = scope == null
                            ? value.trim()
                            : controller.scopedQuery;
                        final host = desktopInlineSearchHostContext(context);
                        controller.dismiss();
                        if (scope != null) {
                          if (host != null) {
                            unawaited(
                              _openScopedChatSearch(host, scope, query),
                            );
                          }
                          return;
                        }
                        unawaited(Future<void>.sync(() => onSearchAll(query)));
                      },
                    ),
                  ),
                ),
                if (controller.query.isNotEmpty)
                  AppInteractiveSurface(
                    key: const ValueKey('desktop-title-bar-search-clear'),
                    semanticLabel: AppStringKeys.desktopSearchClear.l10n(
                      context,
                    ),
                    onTap: controller.clear,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: SizedBox.square(
                      dimension: 24,
                      child: Center(
                        child: AppIcon(
                          HeroAppIcons.xmark,
                          size: 12,
                          color: c.textTertiary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A committed token inside the search field.
///
/// It reads as one filter rather than typed text: the whole chip is tinted,
/// and its own control removes it without disturbing the query beside it.
class _DesktopInlineSearchTokenChip extends StatelessWidget {
  const _DesktopInlineSearchTokenChip({
    super.key,
    required this.labelKey,
    required this.value,
    required this.onRemove,
    this.removeKey,
  });

  static const double maxValueWidth = 132;

  final String labelKey;
  final String value;
  final VoidCallback onRemove;
  final Key? removeKey;

  @override
  Widget build(BuildContext context) {
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: _searchEmphasisWeight,
      color: AppTheme.brand,
    );
    return Container(
      height: 20,
      padding: const EdgeInsets.only(left: 6, right: 2),
      decoration: BoxDecoration(
        color: AppTheme.brand.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            labelKey.l10n(context),
            style: labelStyle.copyWith(
              color: AppTheme.brand.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(width: 3),
          // Flexible as well as bounded: a name gets at most [maxValueWidth],
          // and still gives way if the field itself is squeezed narrower.
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: maxValueWidth),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: labelStyle,
              ),
            ),
          ),
          AppInteractiveSurface(
            key: removeKey,
            semanticLabel:
                (labelKey == AppStringKeys.desktopSearchScopeIn
                        ? AppStringKeys.desktopSearchScopeRemove
                        : AppStringKeys.chatInfoRemove)
                    .l10n(context),
            onTap: onRemove,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox.square(
              dimension: 24,
              child: Center(
                child: AppIcon(
                  HeroAppIcons.xmark,
                  size: 10,
                  color: AppTheme.brand,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact in-place desktop results. Full category search remains available
/// through the fixed bottom action without replacing the current workspace.
class DesktopInlineSearchPanel extends StatelessWidget {
  const DesktopInlineSearchPanel({
    super.key,
    required this.controller,
    required this.onSearchAll,
    this.onSearchCategory,
    this.onOpenMiniApp,
    this.onOpenTelegramLink,
  });

  static const double width = 440;
  static const double maxResultsHeight = 464;

  final DesktopInlineSearchController controller;
  final FutureOr<void> Function(String query) onSearchAll;

  /// Section-header chevron: run the full search scoped to that category.
  /// Falls back to [onSearchAll] when null.
  final FutureOr<void> Function(String query, SearchTab tab)? onSearchCategory;
  final FutureOr<void> Function(TelegramMiniAppRecent app)? onOpenMiniApp;
  final DesktopTelegramLinkOpener? onOpenTelegramLink;

  void _openCategory(BuildContext context, SearchTab tab) {
    final query = controller.query.trim();
    if (query.isEmpty) return;
    // Scoped results are all one chat's messages; a per-category full search
    // has nothing narrower to offer than that chat's own history.
    if (controller.scope != null) {
      _openFooterSearch(context);
      return;
    }
    controller.dismiss();
    final scoped = onSearchCategory;
    if (scoped != null) {
      unawaited(Future<void>.sync(() => scoped(query, tab)));
    } else {
      unawaited(Future<void>.sync(() => onSearchAll(query)));
    }
  }

  String _footerLabel(BuildContext context) => controller.scope == null
      ? AppStringKeys.desktopSearchAll.l10n(context)
      : AppStringKeys.desktopSearchScopePlaceholder.l10n(context);

  String get _footerQuery => controller.scope == null
      ? controller.query.trim()
      : controller.scopedQuery;

  /// The footer honours the `in:` chip: a scoped query opens that chat's own
  /// full history search instead of quietly widening back to every chat.
  void _openFooterSearch(BuildContext context) {
    if (controller.query.trim().isEmpty) return;
    final scope = controller.scope;
    final query = _footerQuery;
    final host = desktopInlineSearchHostContext(context);
    controller.dismiss();
    if (scope == null) {
      unawaited(Future<void>.sync(() => onSearchAll(query)));
      return;
    }
    if (host == null) return;
    unawaited(_openScopedChatSearch(host, scope, query));
  }

  /// The panel's chrome, shared by the results list and the token suggestions
  /// so a token being typed does not change the shape under the field.
  Widget _panelShell(
    BuildContext context, {
    required Widget child,
    bool walkable = true,
  }) {
    final c = context.colors;
    return TextFieldTapRegion(
      child: EscapeToDismiss.menu(
        enabled: walkable,
        field: controller.focusNode,
        onDismiss: controller.dismiss,
        child: Container(
          key: const ValueKey('desktop-inline-search-panel'),
          width: width,
          constraints: const BoxConstraints(maxHeight: 540),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.background,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: c.divider, width: 0.75),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF000000).withValues(alpha: 0.22),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      if (!controller.panelVisible) return const SizedBox.shrink();
      final c = context.colors;
      final sections = controller._visibleSections;
      final miniApps = controller._visibleMiniApps;
      // A token being typed is a question about who or where, so the panel
      // answers that one instead of showing results for a half-written filter.
      final token = controller.activeToken;
      if (token != null) {
        return _panelShell(
          context,
          child: SearchTokenSuggestionList(
            suggestions: controller.suggestions,
            onPick: controller.applySuggestion,
          ),
        );
      }
      if (controller.showsTokenHints) {
        return _panelShell(
          context,
          // The hints leave with the caret, so there is nothing to step into.
          walkable: false,
          child: SearchTokenHints(
            hints: controller.visibleHints,
            onPick: controller.startToken,
          ),
        );
      }
      return _panelShell(
        context,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: maxResultsHeight,
                  minHeight: 76,
                ),
                child: _resultList(context, sections, miniApps),
              ),
            ),
            Container(height: 0.5, color: c.divider),
            AppInteractiveSurface(
              key: const ValueKey('desktop-inline-search-all'),
              semanticLabel: _footerLabel(context),
              onTap: () => _openFooterSearch(context),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(12),
              ),
              child: SizedBox(
                height: 58,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppTheme.brand,
                          shape: BoxShape.circle,
                        ),
                        child: AppIcon(
                          HeroAppIcons.magnifyingGlass,
                          size: 17,
                          color: AppTheme.onBrand,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${_footerLabel(context)}  $_footerQuery',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: _searchEmphasisWeight,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      AppIcon(
                        HeroAppIcons.chevronRight,
                        size: 16,
                        color: c.textTertiary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _resultList(
    BuildContext context,
    List<_DesktopInlineSearchSection> sections,
    List<TelegramMiniAppRecent> miniApps,
  ) {
    final c = context.colors;
    if (controller.isLoading && sections.isEmpty && miniApps.isEmpty) {
      return const Center(child: AppActivityIndicator(size: 22));
    }
    if (sections.isEmpty && miniApps.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
          child: Text(
            AppStringKeys.chatsSearchNoResults.l10n(context),
            style: TextStyle(fontSize: 13, color: c.textTertiary),
          ),
        ),
      );
    }
    return ListView(
      key: const ValueKey('desktop-inline-search-results'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      shrinkWrap: true,
      children: _sectionWidgets(context, sections, miniApps, c),
    );
  }

  List<Widget> _sectionWidgets(
    BuildContext context,
    List<_DesktopInlineSearchSection> sections,
    List<TelegramMiniAppRecent> miniApps,
    AppColors c,
  ) {
    final widgets = <Widget>[];

    void addDivider() {
      if (widgets.isNotEmpty) {
        widgets.add(
          Container(
            height: 0.5,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            color: c.divider,
          ),
        );
      }
    }

    final highlight = controller.words;

    void addSearchSection(_DesktopInlineSearchSection section) {
      addDivider();
      widgets.add(
        _DesktopInlineSearchSectionHeader(
          tab: section.tab,
          onOpenCategory: () => _openCategory(context, section.tab),
        ),
      );
      for (var index = 0; index < section.hits.length; index++) {
        final hit = section.hits[index];
        if (index > 0) {
          widgets.add(
            Container(
              height: 0.5,
              margin: const EdgeInsets.only(left: 62),
              color: c.divider,
            ),
          );
        }
        widgets.add(
          _DesktopInlineSearchHitAction(
            hit: hit,
            highlight: highlight,
            onOpen: () {
              // dismiss() unmounts this row, and opening a chat awaits the
              // desktop handoff before using its context — an unmounted one
              // makes it bail, so the tap did nothing.
              final host = desktopInlineSearchHostContext(context);
              controller.dismiss();
              if (host == null) return;
              unawaited(
                _openSearchHit(
                  host,
                  hit,
                  onOpenTelegramLink: onOpenTelegramLink,
                  onChatOpened: (chatId) => _recordSearchHistory(host, chatId),
                ),
              );
            },
          ),
        );
      }
    }

    for (final section in sections.where(
      (section) => section.tab == SearchTab.chats,
    )) {
      addSearchSection(section);
    }
    if (miniApps.isNotEmpty) {
      addDivider();
      widgets.add(
        _DesktopInlineSearchSectionHeader(
          tab: SearchTab.miniApps,
          onOpenCategory: () => _openCategory(context, SearchTab.miniApps),
        ),
      );
      for (var index = 0; index < miniApps.length; index++) {
        if (index > 0) {
          widgets.add(
            Container(
              height: 0.5,
              margin: const EdgeInsets.only(left: 62),
              color: c.divider,
            ),
          );
        }
        final app = miniApps[index];
        widgets.add(
          _DesktopInlineMiniAppAction(
            app: app,
            onOpen: () {
              // Same as the chat rows: this one is unmounted by dismiss().
              final host = desktopInlineSearchHostContext(context);
              controller.dismiss();
              final override = onOpenMiniApp;
              if (override != null) {
                unawaited(Future<void>.sync(() => override(app)));
                return;
              }
              if (host == null) return;
              unawaited(_openDesktopInlineMiniApp(host, app));
            },
          ),
        );
      }
    }
    for (final section in sections.where(
      (section) => section.tab != SearchTab.chats,
    )) {
      addSearchSection(section);
    }
    return widgets;
  }
}

/// The context the inline panel routes through.
///
/// The panel is mounted by `MaterialApp.builder`, which puts it *above* the
/// app Navigator — so `Navigator.of` on the panel's own context finds nothing
/// and throws before a row can open anything. The app navigator's overlay
/// context can push and outlives the row that
/// [DesktopInlineSearchController.dismiss] unmounts.
BuildContext? desktopInlineSearchHostContext(BuildContext context) {
  final navigator = appNavigatorKey.currentState ?? Navigator.maybeOf(context);
  return navigator?.overlay?.context ?? navigator?.context;
}

/// Opens one chat's full history search, then jumps to whatever hit was picked.
Future<void> _openScopedChatSearch(
  BuildContext context,
  ActiveConversationScope scope,
  String query,
) async {
  final navigator = Navigator.maybeOf(context);
  if (navigator == null) return;
  final messageId = await navigator.push<int>(
    AppPageRoute<int>(
      pageBuilder: (_, _, _) => ChatSearchView(
        chatId: scope.chatId,
        title: scope.title,
        initialQuery: query,
      ),
    ),
  );
  if (messageId == null || !context.mounted) return;
  await openChatFromCurrentWindow(
    context,
    chatId: scope.chatId,
    title: scope.title,
    initialMessageId: messageId,
  );
}

Future<void> _openDesktopInlineMiniApp(
  BuildContext context,
  TelegramMiniAppRecent app,
) async {
  final opened = await openTelegramMiniApp(
    context,
    chatId: app.chatId,
    botUserId: app.botUserId,
    url: app.url,
    title: app.launchTitle,
    keyboardButtonText: app.keyboardButtonText,
    mainWebApp: app.mainWebApp,
    startParameter: app.startParameter,
    webAppShortName: app.webAppShortName,
    allowWriteAccess: app.allowWriteAccess,
    photo: app.photo,
  );
  if (opened || !context.mounted) return;
  // The host context is the navigator's own overlay, which `Overlay.of` cannot
  // find by walking ancestors — resolve that overlay directly so the failure
  // is still reported instead of silently dropped.
  final overlay =
      Overlay.maybeOf(context, rootOverlay: true) ??
      appNavigatorKey.currentState?.overlay;
  if (overlay == null) return;
  showToastOverlay(overlay, AppStrings.t(AppStringKeys.miniAppCannotStart));
}

class _DesktopInlineSearchSectionHeader extends StatelessWidget {
  const _DesktopInlineSearchSectionHeader({
    required this.tab,
    this.onOpenCategory,
  });

  final SearchTab tab;

  /// Opens the full search scoped to this category (the trailing chevron).
  final VoidCallback? onOpenCategory;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final header = Container(
      key: ValueKey('desktop-inline-search-section-${tab.name}'),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              tab.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: _searchEmphasisWeight,
                color: c.textSecondary,
              ),
            ),
          ),
          if (onOpenCategory != null)
            AppIcon(HeroAppIcons.chevronRight, size: 12, color: c.textTertiary),
        ],
      ),
    );
    if (onOpenCategory == null) return header;
    // Down from the search text should land on a result, not on its heading.
    return FocusTraversalGroup(
      descendantsAreTraversable: false,
      child: AppInteractiveSurface(
        key: ValueKey('desktop-inline-search-section-open-${tab.name}'),
        semanticLabel: tab.label,
        onTap: onOpenCategory,
        child: header,
      ),
    );
  }
}

class _DesktopInlineSearchHitAction extends StatelessWidget {
  const _DesktopInlineSearchHitAction({
    required this.hit,
    required this.onOpen,
    this.highlight = '',
  });

  final _SearchHit hit;
  final VoidCallback onOpen;
  final String highlight;

  @override
  Widget build(BuildContext context) => AppInteractiveSurface(
    key: hit.telegramLink == null
        ? null
        : const ValueKey('desktop-inline-search-deeplink'),
    semanticLabel: hit.title,
    onTap: onOpen,
    child: _DesktopCompactSearchHitRow(hit: hit, highlight: highlight),
  );
}

/// Splits [text] into spans with case-insensitive occurrences of each
/// whitespace-separated term of [query] rendered in the highlight style.
List<InlineSpan> searchHighlightSpans(
  String text,
  String query, {
  required TextStyle base,
  required TextStyle highlight,
}) {
  final terms = query
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty)
      .map(RegExp.escape)
      .toList();
  if (text.isEmpty || terms.isEmpty) {
    return [TextSpan(text: text, style: base)];
  }
  final pattern = RegExp(terms.join('|'), caseSensitive: false);
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(
        TextSpan(text: text.substring(cursor, match.start), style: base),
      );
    }
    spans.add(
      TextSpan(text: text.substring(match.start, match.end), style: highlight),
    );
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: base));
  }
  return spans;
}

class _DesktopInlineMiniAppAction extends StatelessWidget {
  const _DesktopInlineMiniAppAction({required this.app, required this.onOpen});

  final TelegramMiniAppRecent app;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => AppInteractiveSurface(
    key: ValueKey(
      'desktop-inline-search-mini-app-${app.botUserId}-${app.chatId}',
    ),
    semanticLabel: app.displayTitle,
    onTap: onOpen,
    child: SizedBox(
      height: AppMetric.rowExtentFor(context, base: 56, lines: const [14, 12]),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            PhotoAvatar(title: app.displayTitle, photo: app.photo, size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: _searchEmphasisWeight,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    AppStringKeys.miniAppName.l10n(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DesktopCompactSearchHitRow extends StatelessWidget {
  const _DesktopCompactSearchHitRow({required this.hit, this.highlight = ''});

  final _SearchHit hit;
  final String highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final titleStyle = TextStyle(
      fontSize: 14,
      fontWeight: _searchEmphasisWeight,
      color: c.textPrimary,
    );
    final subtitleStyle = TextStyle(fontSize: 12, color: c.textSecondary);
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            _DesktopCompactSearchThumb(hit: hit),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: searchHighlightSpans(
                        hit.title,
                        highlight,
                        base: titleStyle,
                        highlight: titleStyle.copyWith(color: AppTheme.brand),
                      ),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (hit.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(
                        children: searchHighlightSpans(
                          hit.subtitle,
                          highlight,
                          base: subtitleStyle,
                          highlight: subtitleStyle.copyWith(
                            color: AppTheme.brand,
                            fontWeight: _searchEmphasisWeight,
                          ),
                        ),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopCompactSearchThumb extends StatelessWidget {
  const _DesktopCompactSearchThumb({required this.hit});

  final _SearchHit hit;

  @override
  Widget build(BuildContext context) =>
      SavedMessagesIdentity.shownFor(
        context,
        isOwnChat: hit.chat?.isSavedMessages ?? false,
      )
      ? const SavedMessagesAvatar(size: 40)
      : SearchHitLeadingImage(
          title: hit.avatarTitle,
          isPeer: hit.isPeerResult,
          size: 40,
          photo: hit.photo,
          media: hit.media,
          icon: hit.icon,
          tint: hit.tint,
        );
}

/// Which chat list this search belongs to.
///
/// The reference client searches the folder it was opened from: the main list searches
/// `folder_id = 0`, the archive searches `folder_id = 1`, and the local dialog
/// query is filtered by that id — so a chat archived behind the archive row is
/// invisible to the main list's search, while the archive's own search finds it.
enum ChatSearchScope { main, archive }

class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    this.initialQuery = '',
    this.initialTab,
    this.showBackButton = true,
    this.historyStore,
    this.scope = ChatSearchScope.main,
  });

  final String initialQuery;

  /// Opens the view pre-scoped to one category (the dropdown's per-section
  /// chevrons land here).
  final SearchTab? initialTab;
  final bool showBackButton;

  /// Injectable for tests; defaults to the shared store.
  final SearchHistoryStore? historyStore;

  /// The chat list this screen was opened from.
  final ChatSearchScope scope;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  final _vm = _SearchViewModel();
  late final SearchHistoryStore _history =
      widget.historyStore ?? SearchHistoryStore.shared;
  late SearchTab _tab = widget.initialTab ?? SearchTab.chats;
  late String _query;
  Timer? _searchDebounce;

  /// The active account's searched chats, newest first, resolved into rows.
  ///
  /// Ids are the store's truth; the summaries are only this screen's cache —
  /// a chat that cannot be resolved (left, deleted) drops its row while the
  /// id stays in the history, exactly like a dialog the reference can no
  /// longer load.
  List<ChatSummary> _recentChats = const [];
  final Map<int, ChatSummary> _recentChatCache = {};
  bool _historyLoaded = false;
  int? _historyUserId;
  int _historyGeneration = 0;

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery.trim();
    _selectQueryTab(_query);
    _controller = TextEditingController(text: _query);
    _vm.addListener(() => setState(() {}));
    _vm.scope = widget.scope;
    _vm.search(_query, _tab);
    _history.addListener(_handleHistoryChanged);
    unawaited(_loadHistory());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _focus.requestFocus();
      });
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _history.removeListener(_handleHistoryChanged);
    _controller.dispose();
    _focus.dispose();
    _vm.dispose();
    super.dispose();
  }

  /// The account whose history this screen reads and writes, or null when no
  /// account identity has resolved yet (history then stays dormant).
  int? get _accountUserId {
    try {
      return context.read<AccountStore>().activeUserId;
    } catch (_) {
      // Preview and widget-test trees may not install the account store.
      return null;
    }
  }

  void _handleHistoryChanged() {
    if (mounted) unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    final generation = ++_historyGeneration;
    final userId = _accountUserId;
    if (userId != _historyUserId) {
      // Chat ids are account-scoped; a resolved summary from another account
      // must never be drawn as this one's history row.
      _historyUserId = userId;
      _recentChatCache.clear();
      _recentChats = const [];
    }
    final ids = await _history.load(userId);
    if (!mounted || generation != _historyGeneration) return;
    final missing = [
      for (final id in ids)
        if (!_recentChatCache.containsKey(id)) id,
    ];
    if (missing.isNotEmpty) {
      final fetched = await Future.wait(missing.map(_fetchRecentChat));
      if (!mounted || generation != _historyGeneration) return;
      for (var i = 0; i < missing.length; i++) {
        final chat = fetched[i];
        if (chat != null) _recentChatCache[missing[i]] = chat;
      }
    }
    // The store's order is authoritative: a cache hit still has to follow the
    // position its id holds, not the order it was first resolved in.
    final chats = <ChatSummary>[];
    for (final id in ids) {
      final chat = _recentChatCache[id];
      // The history list follows the same folder as the results: a chat
      // archived since the last search must not resurface as a "recent" hit on
      // the main list, and vice versa.
      if (chat != null && (chat.archiveOrder > 0) == _archiveScope) {
        chats.add(chat);
      }
    }
    setState(() {
      _recentChats = chats;
      _historyLoaded = true;
    });
  }

  bool get _archiveScope => _vm.scope == ChatSearchScope.archive;

  /// Turns this archive-scoped search into the ordinary one in place.
  ///
  /// The archive tag is a label, not a control, so a hold on it is the hidden
  /// way back to the main list's search: the placeholder, the discovery button
  /// and every section request (chat list, message search) switch with it.
  void _switchToMainScope() {
    if (!_archiveScope) return;
    _vm.scope = ChatSearchScope.main;
    // Drop the archive's results and retire their in-flight runs before the
    // main query starts, so an older page can never land on the new scope.
    _vm.clearTabs(SearchTab.values);
    setState(() {});
    _vm.search(_query, _tab);
    unawaited(_loadHistory());
  }

  /// The scope tag beside the field: it names the search as the archive's
  /// instead of offering public discovery, which the archive scope excludes.
  Widget _archiveTag() {
    return GestureDetector(
      key: const ValueKey('search-archive-tag'),
      behavior: HitTestBehavior.opaque,
      onLongPress: _switchToMainScope,
      child: SizedBox(
        height: 34,
        child: Center(
          child: Container(
            height: 24,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: AppTheme.brand.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  HeroAppIcons.archiveBox,
                  size: 12,
                  color: AppTheme.brand,
                ),
                const SizedBox(width: 5),
                Text(
                  AppStringKeys.chatListArchive.l10n(context),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: AppTextWeight.medium,
                    color: AppTheme.brand,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<ChatSummary?> _fetchRecentChat(int id) async {
    try {
      return await flagOwnChat(
        TDParse.chat(
          await TdClient.shared.query({'@type': 'getChat', 'chat_id': id}),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// The history entries the typed text still describes.
  ///
  /// The reference matches a word of the chat's name against the query and
  /// keeps at most five; with no query it shows the whole list.
  List<ChatSummary> get _visibleRecents {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _recentChats;
    final out = <ChatSummary>[];
    for (final chat in _recentChats) {
      if (_recentMatches(chat.title, query) ||
          _recentMatches(chat.visibleTitle, query)) {
        out.add(chat);
        if (out.length >= 5) break;
      }
    }
    return out;
  }

  static bool _recentMatches(String title, String query) {
    for (final word in title.toLowerCase().split(' ')) {
      if (word.isEmpty) continue;
      if (word.startsWith(query) || query.startsWith(word)) return true;
    }
    return false;
  }

  void _recordHistory(int chatId) {
    unawaited(_history.record(_accountUserId, chatId));
  }

  Future<void> _openRecent(ChatSummary chat) async {
    _recordHistory(chat.id);
    await openChatFromCurrentWindow(
      context,
      chatId: chat.id,
      title: chat.title,
    );
  }

  Future<void> _confirmRemoveRecent(ChatSummary chat) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.searchHistoryRemoveTitle,
      message: AppStrings.t(AppStringKeys.searchHistoryRemoveMessage, {
        'value1': chat.visibleTitle,
      }),
      confirmText: AppStringKeys.searchHistoryRemoveAction,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _history.remove(_accountUserId, chat.id);
  }

  Future<void> _confirmClearHistory() async {
    final visible = _visibleRecents;
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.searchHistoryClearTitle,
      message: AppStringKeys.searchHistoryClearMessage,
      confirmText: AppStringKeys.searchHistoryClearAction,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // A narrowed list clears only the rows it is showing; the unfiltered list
    // clears everything, the way the reference's Clear does.
    if (_query.trim().isEmpty) {
      await _history.clear(_accountUserId);
    } else {
      await _history.removeAll(_accountUserId, [
        for (final chat in visible) chat.id,
      ]);
    }
  }

  Future<void> _chooseRange() async {
    _focus.unfocus();
    final start = await showAppDatePicker(
      context,
      title: AppStringKeys.channelDirectMessagesRangeStart.l10n(context),
    );
    if (!mounted || start == null) return;
    final end = await showAppDatePicker(
      context,
      initialDate: start,
      firstDate: start,
      title: AppStringKeys.channelDirectMessagesRangeEnd.l10n(context),
    );
    if (!mounted || end == null) return;
    String day(DateTime value) => value.toIso8601String().split('T').first;
    final until = DateTime(end.year, end.month, end.day + 1);
    final words = MessageDateQuery.parse(_query).text;
    final next = '$words after:${day(start)} before:${day(until)}'.trim();
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {
      _query = next;
      _selectQueryTab(next);
    });
    _searchNow(next, _tab);
  }

  void _selectQueryTab(String q) {
    final tokens = parseChatSearchQuery(q);
    if (tokens.filter != null) {
      _tab = SearchTab.values.firstWhere(
        (t) => t.filter == tokens.filter!.tdlibFilter,
      );
    } else if (_tab.filter == null &&
        (tokens.inQuery != null ||
            tokens.fromQuery != null ||
            MessageDateQuery.parse(q).bounded)) {
      _tab = SearchTab.posts;
    }
  }

  void _scheduleSearch(String q) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 240), () {
      if (mounted) _vm.search(q, _tab);
    });
  }

  void _searchNow(String q, SearchTab tab) {
    _searchDebounce?.cancel();
    _vm.search(q, tab);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.groupedBackground,
      body: Column(
        children: [
          _header(),
          Expanded(child: _results()),
        ],
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    // A window that draws its own caption buttons floats them over the
    // header's trailing corner: the rows that share that corner keep it
    // clear, while the field's row sits below them and follows the
    // window's own edges.
    final windowChrome = SettingsWindowChrome.maybeOf(context) != null;
    final chrome = headerChromePaddingOf(context);
    return Container(
      padding: windowChrome ? chrome.copyWith(right: 0) : chrome,
      decoration: BoxDecoration(
        color: c.listHeaderTint,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (windowChrome) _windowTitleRow(c),
          SizedBox(
            height: 52,
            child: Stack(
              children: [
                // The header's own empty chrome carries the drag the missing
                // title bar used to provide. It sits behind the row, so the
                // search field keeps every gesture of its own.
                Positioned.fill(
                  child: settingsWindowDragRegion(
                    context,
                    const SizedBox.expand(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      if (widget.showBackButton)
                        LabeledTap(
                          key: const ValueKey('search-view-back'),
                          label: AppStrings.t(AppStringKeys.navigationBack),
                          onTap: () => Navigator.of(context).pop(),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: AppIcon(
                              HeroAppIcons.chevronLeft,
                              size: 22,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Container(
                          key: const ValueKey('search-field'),
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: c.searchFill,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              AppIcon(
                                HeroAppIcons.magnifyingGlass,
                                size: 15,
                                color: c.textTertiary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: _controller,
                                  focusNode: _focus,
                                  autocorrect: false,
                                  textInputAction: TextInputAction.search,
                                  style: TextStyle(
                                    fontSize: isTouchTargetPlatform() ? 16 : 15,
                                    color: c.textPrimary,
                                  ),
                                  cursorColor: AppTheme.brand,
                                  decoration: InputDecoration(
                                    isCollapsed: true,
                                    border: InputBorder.none,
                                    hintText: AppStrings.t(
                                      _archiveScope
                                          ? AppStringKeys
                                                .archiveSearchPlaceholder
                                          : AppStringKeys.topicChatSearch,
                                    ),
                                    hintMaxLines: 1,
                                    hintStyle: TextStyle(
                                      fontSize: isTouchTargetPlatform()
                                          ? 16
                                          : 15,
                                      color: c.textTertiary,
                                    ),
                                  ),
                                  onChanged: (q) {
                                    setState(() {
                                      _query = q;
                                      _selectQueryTab(q);
                                    });
                                    _scheduleSearch(q);
                                  },
                                ),
                              ),
                              AppInteractiveSurface(
                                key: const ValueKey('search-date-range'),
                                semanticLabel: AppStringKeys.searchDateRange
                                    .l10n(context),
                                onTap: _chooseRange,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 5,
                                  ),
                                  child: AppIcon(
                                    HeroAppIcons.calendarDays,
                                    size: 17,
                                    color:
                                        MessageDateQuery.parse(_query).bounded
                                        ? AppTheme.brand
                                        : c.textTertiary,
                                  ),
                                ),
                              ),
                              if (_query.isNotEmpty)
                                LabeledTap(
                                  label: AppStrings.t(
                                    AppStringKeys.desktopSearchClear,
                                  ),
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.md,
                                  ),
                                  onTap: () {
                                    _controller.clear();
                                    setState(() => _query = '');
                                    _searchNow('', _tab);
                                  },
                                  child: AppIcon(
                                    HeroAppIcons.xmark,
                                    size: 16,
                                    color: c.textTertiary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (_archiveScope) ...[
                        const SizedBox(width: 10),
                        _archiveTag(),
                      ] else if (!windowChrome) ...[
                        const SizedBox(width: 10),
                        _discoveryButton(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.only(right: settingsWindowChromeInset(context)),
            child: _tabBar(),
          ),
        ],
      ),
    );
  }

  /// The name a chrome window's missing title bar used to carry, and the
  /// discovery action beside it: one row as tall as the caption buttons, so
  /// they read as one line, with the field below it.
  Widget _windowTitleRow(AppColors c) => Padding(
    padding: EdgeInsets.only(right: settingsWindowChromeInset(context)),
    child: SizedBox(
      height: AppMetric.windowCaptionButtonHeight,
      child: Padding(
        padding: AppInsets.navHeader,
        child: Row(
          children: [
            Expanded(
              child: settingsWindowDragRegion(
                context,
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    AppStrings.t(AppStringKeys.topicChatSearch),
                    key: const ValueKey('search-window-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodyLarge(
                      c.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                ),
              ),
            ),
            if (!_archiveScope)
              _discoveryButton(height: AppMetric.windowCaptionButtonHeight),
          ],
        ),
      ),
    ),
  );

  /// Opens public discovery for the typed query. It sits beside the field on
  /// an ordinary screen; in a window that draws its own caption buttons it
  /// takes the caption row instead, which lines it up with those buttons and
  /// leaves the field the window's full width.
  Widget _discoveryButton({double height = 34}) => LabeledTap(
    key: const ValueKey('search-discovery-button'),
    label: AppStrings.t(AppStringKeys.publicDiscoveryDiscover),
    onTap: () {
      _focus.unfocus();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PublicDiscoveryView(initialQuery: _query),
        ),
      );
    },
    child: SizedBox(
      width: 34,
      height: height,
      child: Center(
        child: AppIcon(HeroAppIcons.globe, size: 21, color: AppTheme.brand),
      ),
    ),
  );

  Widget _results() {
    final c = context.colors;
    if (_tab == SearchTab.miniApps) {
      return MiniAppsSearchTab(query: _query);
    }
    final hits = _vm.resultsFor(_tab);
    if (_tab == SearchTab.chats) return _chatResults(hits);
    if (_vm.isLoading(_tab) && hits.isEmpty) return _loading(c);
    if (hits.isEmpty) {
      return _empty(AppStrings.t(AppStringKeys.chatsSearchNoResults));
    }
    return Container(
      color: c.background,
      child: ListKeyboard(
        field: _focus,
        child: ListView.builder(
          padding: EdgeInsets.zero,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: hits.length,
          itemBuilder: (context, i) =>
              ListKeyboardRow(id: 'hit-$i', child: _hitListRow(hits[i])),
        ),
      ),
    );
  }

  /// The Chats tab: the account's search history first, then live results.
  ///
  /// The reference treats the typed text as a filter over the history before
  /// the network answers, so a chat searched before is one word away instead
  /// of one round trip.
  Widget _chatResults(List<_SearchHit> hits) {
    final c = context.colors;
    final query = _query.trim();
    final recents = _visibleRecents;
    final recentIds = {for (final chat in recents) chat.id};
    final visibleHits = [
      for (final hit in hits)
        if (hit.chat == null || !recentIds.contains(hit.chat!.id)) hit,
    ];
    if (query.isEmpty && recents.isEmpty) {
      if (!_historyLoaded) return ColoredBox(color: c.groupedBackground);
      return _empty(AppStrings.t(AppStringKeys.chatsSearchPlaceholder));
    }
    if (query.isNotEmpty && recents.isEmpty && visibleHits.isEmpty) {
      if (_vm.isLoading(_tab) && hits.isEmpty) return _loading(c);
      return _empty(AppStrings.t(AppStringKeys.chatsSearchNoResults));
    }
    final gap = recents.isNotEmpty && visibleHits.isNotEmpty ? 1 : 0;
    final itemCount =
        (recents.isEmpty ? 0 : 1) + recents.length + gap + visibleHits.length;
    return Container(
      color: c.background,
      child: ListKeyboard(
        field: _focus,
        child: ListView.builder(
          padding: EdgeInsets.zero,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: itemCount,
          itemBuilder: (context, i) {
            if (recents.isNotEmpty) {
              if (i == 0) return _recentHeader(c);
              if (i <= recents.length) {
                final chat = recents[i - 1];
                return ListKeyboardRow(
                  id: 'recent-${chat.id}',
                  child: _recentRow(chat),
                );
              }
              i -= recents.length + 1;
              if (gap == 1) {
                if (i == 0) {
                  return ColoredBox(
                    color: c.groupedBackground,
                    child: const SizedBox(height: 8),
                  );
                }
                i -= 1;
              }
            }
            return ListKeyboardRow(
              id: 'hit-$i',
              child: _hitListRow(visibleHits[i]),
            );
          },
        ),
      ),
    );
  }

  Widget _hitListRow(_SearchHit hit) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppInteractiveSurface(
          onTap: () => _open(hit),
          child: hit.chat != null ? ChatRowView(chat: hit.chat!) : _hitRow(hit),
        ),
        const InsetDivider(leadingInset: 78),
      ],
    );
  }

  /// The "Recent" band above the history rows, with the reference's Clear.
  Widget _recentHeader(AppColors c) {
    return Container(
      key: const ValueKey('search-recent-header'),
      height: 34,
      padding: const EdgeInsets.only(left: 14, right: 6),
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Expanded(
            child: Text(
              AppStrings.t(AppStringKeys.searchRecent),
              style: TextStyle(
                fontSize: 13,
                fontWeight: _searchEmphasisWeight,
                color: c.textSecondary,
              ),
            ),
          ),
          AppInteractiveSurface(
            key: const ValueKey('search-recent-clear'),
            onTap: () => unawaited(_confirmClearHistory()),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                AppStrings.t(AppStringKeys.searchHistoryClearAction),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: _searchEmphasisWeight,
                  color: AppTheme.brand,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentRow(ChatSummary chat) {
    return AppInteractiveSurface(
      key: ValueKey('search-recent-${chat.id}'),
      onTap: () => unawaited(_openRecent(chat)),
      onLongPress: () => unawaited(_confirmRemoveRecent(chat)),
      onSecondaryTap: () => unawaited(_confirmRemoveRecent(chat)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChatRowView(chat: chat),
          const InsetDivider(leadingInset: 78),
        ],
      ),
    );
  }

  Widget _loading(AppColors c) {
    return Container(
      color: c.groupedBackground,
      alignment: Alignment.center,
      child: const SizedBox(
        width: 22,
        height: 22,
        child: AppActivityIndicator(size: 22),
      ),
    );
  }

  Future<void> _open(_SearchHit hit) async {
    await _openSearchHit(context, hit, onChatOpened: _recordHistory);
  }

  Widget _hitRow(_SearchHit hit) {
    final c = context.colors;
    final thumb = _hitThumb(hit);
    return Container(
      height: AppMetric.rowExtentFor(context, base: 66, lines: const [16, 13]),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: c.background,
      child: Row(
        children: [
          thumb,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: _searchEmphasisWeight,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hit.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: c.textSecondary),
                ),
              ],
            ),
          ),
          if (hit.timeLabel.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(
              hit.timeLabel,
              style: TextStyle(fontSize: 13, color: c.textTertiary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _hitThumb(_SearchHit hit) => SearchHitLeadingImage(
    title: hit.avatarTitle,
    isPeer: hit.isPeerResult,
    size: 54,
    photo: hit.photo,
    media: hit.media,
    icon: hit.icon,
    tint: hit.tint,
  );

  Widget _empty(String text) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      color: c.groupedBackground,
      alignment: Alignment.center,
      child: Text(text, style: TextStyle(fontSize: 14, color: c.textTertiary)),
    );
  }

  Widget _tabBar() {
    // The archive search carries the same sections the main one does: a
    // reaction to a message in the archive has to be findable from there, and
    // its message/media sections are scoped to the archive chat list (see
    // `_runMessages`), so switching sections never leaves the folder.
    final c = context.colors;
    return Container(
      height: 44,
      color: c.listHeaderTint,
      alignment: Alignment.centerLeft,
      child: StripArrows(
        color: c.listHeaderTint,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [for (final tab in SearchTab.values) _tabButton(tab)],
          ),
        ),
      ),
    );
  }

  Widget _tabButton(SearchTab tab) {
    final c = context.colors;
    final selected = _tab == tab;
    return AppInteractiveSurface(
      onTap: () {
        if (_tab == tab) return;
        setState(() => _tab = tab);
        _searchNow(_query, tab);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 160),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected
                      ? _searchEmphasisWeight
                      : AppTextWeight.regular,
                  color: selected ? AppTheme.brand : c.textSecondary,
                ),
                child: Text(tab.label, maxLines: 1),
              ),
              Positioned(
                bottom: 4,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: selected ? 18 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: AppTheme.brand,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Records a chat opened from the desktop search popover into the same
/// history the mobile search page lists.
///
/// The popover is dismissed before the hit opens, so the caller passes the
/// navigator's overlay context — the one that outlives the row.
void _recordSearchHistory(BuildContext context, int chatId) {
  int? userId;
  try {
    userId = context.read<AccountStore>().activeUserId;
  } catch (_) {
    // No account store in this tree; the history stays dormant.
    userId = null;
  }
  unawaited(SearchHistoryStore.shared.record(userId, chatId));
}

Future<void> _openSearchHit(
  BuildContext context,
  _SearchHit hit, {
  DesktopTelegramLinkOpener? onOpenTelegramLink,
  void Function(int chatId)? onChatOpened,
}) async {
  final telegramLink = hit.telegramLink;
  if (telegramLink != null) {
    final opener = onOpenTelegramLink;
    if (opener != null) await opener(context, telegramLink);
    return;
  }
  if (hit.message != null && hit.chatId != null) {
    final title = hit.sourceTitle;
    onChatOpened?.call(hit.chatId!);
    await openChatFromCurrentWindow(
      context,
      chatId: hit.chatId!,
      title: title.isEmpty ? hit.title : title,
      initialMessageId: hit.message!.id,
    );
    return;
  }
  final chat = hit.chat;
  if (chat != null) {
    onChatOpened?.call(chat.id);
    await openChatFromCurrentWindow(
      context,
      chatId: chat.id,
      title: chat.title,
    );
    return;
  }
  final userId = hit.userId;
  if (userId == null) return;
  try {
    final chat = await TdClient.shared.query({
      '@type': 'createPrivateChat',
      'user_id': userId,
      'force': false,
    });
    final summary = TDParse.chat(chat);
    if (!context.mounted || summary == null) return;
    onChatOpened?.call(summary.id);
    await openChatFromCurrentWindow(
      context,
      chatId: summary.id,
      title: summary.title,
    );
  } catch (_) {}
}

enum SearchTab {
  chats,
  miniApps,
  posts,
  media,
  photos,
  videos,
  links,
  files,
  music,
  voice;

  String get label => switch (this) {
    SearchTab.chats => AppStrings.t(AppStringKeys.searchTabChats),
    SearchTab.miniApps => AppStrings.t(AppStringKeys.searchTabMiniApps),
    SearchTab.posts => AppStrings.t(AppStringKeys.searchTabMessages),
    SearchTab.photos => AppStrings.t(AppStringKeys.sharedMediaPhotos),
    SearchTab.videos => AppStrings.t(AppStringKeys.sharedMediaVideos),
    SearchTab.media => AppStrings.t(AppStringKeys.searchTabMedia),
    SearchTab.links => AppStrings.t(AppStringKeys.searchTabLinks),
    SearchTab.files => AppStrings.t(AppStringKeys.searchTabFiles),
    SearchTab.music => AppStrings.t(AppStringKeys.searchTabMusic),
    SearchTab.voice => AppStrings.t(AppStringKeys.searchTabVoiceMessages),
  };

  String? get filter => switch (this) {
    SearchTab.chats => null,
    SearchTab.miniApps => null,
    SearchTab.posts => 'searchMessagesFilterEmpty',
    SearchTab.media => 'searchMessagesFilterPhotoAndVideo',
    SearchTab.photos => 'searchMessagesFilterPhoto',
    SearchTab.videos => 'searchMessagesFilterVideo',
    SearchTab.links => 'searchMessagesFilterUrl',
    SearchTab.files => 'searchMessagesFilterDocument',
    SearchTab.music => 'searchMessagesFilterAudio',
    SearchTab.voice => 'searchMessagesFilterVoiceNote',
  };
}

class _SearchViewModel extends ChangeNotifier {
  _SearchViewModel() {
    if (allowTelegramTosViolations) {
      FilterPreviewResolver.shared.addListener(_onPreviewFallbackResolved);
    }
  }

  /// A resolved preview fallback repaints the chat hits that were showing
  /// the blocked placeholder.
  void _onPreviewFallbackResolved() {
    if (_disposed) return;
    notifyListeners();
  }

  /// The chat list this search belongs to; see [ChatSearchScope].
  ChatSearchScope scope = ChatSearchScope.main;

  bool get _searchesArchive => scope == ChatSearchScope.archive;

  /// Whether a chat may appear in this search's results.
  ///
  /// `archiveOrder` is TDLib's own chat-list position: a chat is either in the
  /// archive list or it is not, which is exactly the split the reference client's
  /// `folder_id` gives its local dialog query.
  bool _inScope(ChatSummary summary) =>
      (summary.archiveOrder > 0) == _searchesArchive;

  /// When set, message categories query this chat's history instead of every
  /// chat list — the `in: <chat>` scope of the desktop inline search.
  int? scopeChatId;

  /// When set, only this user's messages count — the `from:` token.
  ///
  /// TDLib can filter by sender per chat but not across a chat list, so an
  /// unscoped sender search runs over the chats that user and the account
  /// actually share. That is a bounded set and each request is still filtered
  /// by the server, so counts stay honest.
  int? senderUserId;

  final Map<int, List<int>> _commonChatCache = {};

  final Map<SearchTab, List<_SearchHit>> _results = {
    for (final tab in SearchTab.values) tab: <_SearchHit>[],
  };
  final Set<SearchTab> _loading = {};
  final Map<SearchTab, String> _queries = {
    for (final tab in SearchTab.values) tab: '',
  };
  final Map<SearchTab, int> _runIds = {
    for (final tab in SearchTab.values) tab: 0,
  };
  bool _disposed = false;

  List<_SearchHit> resultsFor(SearchTab tab) => _results[tab] ?? const [];
  bool isLoading(SearchTab tab) => _loading.contains(tab);

  void search(String q, SearchTab tab) {
    if (_disposed) return;
    _startSearch(q.trim(), tab, resultLimit: 60);
    notifyListeners();
  }

  void searchMany(
    String q,
    Iterable<SearchTab> tabs, {
    required int resultLimitPerTab,
  }) {
    if (_disposed) return;
    final trimmed = q.trim();
    for (final tab in tabs) {
      _startSearch(trimmed, tab, resultLimit: resultLimitPerTab);
    }
    notifyListeners();
  }

  void clearTabs(Iterable<SearchTab> tabs) {
    if (_disposed) return;
    for (final tab in tabs) {
      _queries[tab] = '';
      _runIds[tab] = (_runIds[tab] ?? 0) + 1;
      _results[tab] = const [];
      _loading.remove(tab);
    }
    notifyListeners();
  }

  void _startSearch(String trimmed, SearchTab tab, {required int resultLimit}) {
    if (_disposed) return;
    final runId = (_runIds[tab] ?? 0) + 1;
    _runIds[tab] = runId;
    _queries[tab] = trimmed;
    if (tab == SearchTab.miniApps) {
      _results[tab] = const [];
      _loading.remove(tab);
      return;
    }
    if (trimmed.isEmpty && tab == SearchTab.chats) {
      _results[tab] = const [];
      _loading.remove(tab);
      return;
    }
    _loading.add(tab);
    if (tab == SearchTab.chats) {
      unawaited(_runChats(trimmed, tab, runId, resultLimit));
    } else {
      unawaited(_runMessages(trimmed, tab, runId, resultLimit));
    }
  }

  Future<ChatSummary?> _fetchChat(int id) async {
    try {
      return await flagOwnChat(
        TDParse.chat(
          await TdClient.shared.query({'@type': 'getChat', 'chat_id': id}),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// The account's own chat, when it goes by Saved Messages and [query] starts
  /// that name or one of its words.
  Future<ChatSummary?> _ownChatNamed(String query) async {
    if (!SavedMessagesIdentity.enabled) return null;
    final name = AppStrings.t(AppStringKeys.savedMessages).toLowerCase();
    final typed = query.toLowerCase();
    if (!name.startsWith(typed) &&
        !name.split(' ').any((word) => word.startsWith(typed))) {
      return null;
    }
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      return await flagOwnChat(
        TDParse.chat(
          await TdClient.shared.query({
            '@type': 'createPrivateChat',
            'user_id': me.int64('id'),
            'force': false,
          }),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _runChats(
    String trimmed,
    SearchTab tab,
    int runId,
    int resultLimit,
  ) async {
    try {
      final out = <_SearchHit>[];
      final seenChats = <int>{};
      final seenUsers = <int>{};

      Future<void> addChat(int id, {String? subtitle}) async {
        if (!_isCurrent(tab, runId, trimmed) ||
            out.length >= resultLimit ||
            !seenChats.add(id)) {
          return;
        }
        try {
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': id,
          });
          final s = await flagOwnChat(TDParse.chat(chat));
          if (s == null || !_inScope(s)) return;
          out.add(_SearchHit.chat(s, subtitle: subtitle));
          final uid = s.peerUserId;
          if (uid != null) seenUsers.add(uid);
        } catch (_) {}
      }

      final local = await TdClient.shared.query({
        '@type': 'searchChats',
        'query': trimmed,
        'type_filter': null,
        'limit': resultLimit,
      });
      if (!_isCurrent(tab, runId, trimmed)) return;
      // The local ids always fit inside resultLimit, so every one of them would
      // be fetched anyway — do it concurrently instead of paying up to 60
      // sequential round trips before the first result can paint. Future.wait
      // keeps index order, so the hit order is unchanged.
      final localIds = <int>[
        for (final id in (local.int64Array('chat_ids') ?? const <int>[]).take(
          resultLimit,
        ))
          if (seenChats.add(id)) id,
      ];
      final localChats = await Future.wait(localIds.map(_fetchChat));
      final ownChat = await _ownChatNamed(trimmed);
      if (!_isCurrent(tab, runId, trimmed)) return;
      // Telegram only knows this chat by the user's own name. Without it here,
      // a search for Saved Messages lists nothing but strangers' channels.
      final ownFirst = ownChat != null && seenChats.add(ownChat.id);
      for (final s in [if (ownFirst) ownChat, ...localChats]) {
        if (s == null || out.length >= resultLimit) continue;
        // The reference client's local search filters by folder_id: the archive searches
        // only archived chats, the main list only the rest.
        if (!_inScope(s)) continue;
        out.add(_SearchHit.chat(s));
        final uid = s.peerUserId;
        if (uid != null) seenUsers.add(uid);
      }

      // Contacts and public chats are not part of the archive: the reference client's
      // folder-scoped search lists archived chats, not people.
      if (_searchesArchive) {
        _finish(tab, runId, trimmed, out.take(resultLimit).toList());
        return;
      }

      try {
        final contacts = await TdClient.shared.query({
          '@type': 'searchContacts',
          'query': trimmed,
          'limit': resultLimit,
        });
        for (final id
            in (contacts.int64Array('user_ids') ?? const <int>[]).take(
              resultLimit,
            )) {
          if (!_isCurrent(tab, runId, trimmed) || out.length >= resultLimit) {
            break;
          }
          if (!seenUsers.add(id)) continue;
          try {
            final user = await TdClient.shared.query({
              '@type': 'getUser',
              'user_id': id,
            });
            out.add(_SearchHit.user(id, user));
          } catch (_) {}
        }
      } catch (_) {}
      if (!_isCurrent(tab, runId, trimmed)) return;

      try {
        final public = await TdClient.shared.query({
          '@type': 'searchPublicChats',
          'query': trimmed,
          'type_filter': null,
        });
        for (final id in (public.int64Array('chat_ids') ?? const <int>[]).take(
          resultLimit,
        )) {
          await addChat(
            id,
            subtitle: AppStrings.t(
              AppStringKeys.chatsSearchPublicGroupsAndChannels,
            ),
          );
        }
      } catch (_) {}
      if (!_isCurrent(tab, runId, trimmed)) return;

      final handle = telegramUsernameFromQuery(trimmed);
      if (handle != null) {
        try {
          final chat = await TdClient.shared.query({
            '@type': 'searchPublicChat',
            'username': handle,
          });
          final id = chat.int64('id');
          if (id != null) await addChat(id, subtitle: '@$handle');
        } catch (_) {}
      }
      if (!_isCurrent(tab, runId, trimmed)) return;

      final lookupUserId = telegramUserIdFromQuery(trimmed);
      if (lookupUserId != null &&
          out.length < resultLimit &&
          seenUsers.add(lookupUserId)) {
        try {
          final user = await TdClient.shared.query({
            '@type': 'getUser',
            'user_id': lookupUserId,
          });
          if (!_isCurrent(tab, runId, trimmed)) return;
          if (user.obj('type')?.type != 'userTypeDeleted' &&
              out.length < resultLimit) {
            out.add(_SearchHit.user(lookupUserId, user, showUserId: true));
          }
        } catch (_) {}
      }

      _finish(tab, runId, trimmed, out.take(resultLimit).toList());
    } catch (_) {
      _finish(tab, runId, trimmed, const []);
    }
  }

  Future<void> _runMessages(
    String trimmed,
    SearchTab tab,
    int runId,
    int resultLimit,
  ) async {
    final filter = tab.filter;
    if (filter == null) return;
    final tokens = parseChatSearchQuery(trimmed);
    final dates = MessageDateQuery.parse(tokens.text);
    if (dates.emptyRange) {
      _finish(tab, runId, trimmed, const []);
      return;
    }
    var scopeChatId = this.scopeChatId;
    var senderUserId = this.senderUserId;
    try {
      // The full-page search can be opened with the inline field's original
      // tokens. Resolve them before requesting any page and never silently
      // broaden an unresolved sender or chat to an unfiltered search.
      Future<int?> resolve(ChatSearchTokenKind kind, String value) async {
        final matches = await ChatSearchTokenSuggester().suggest(
          ChatSearchActiveToken(kind: kind, value: value, start: 0, end: 0),
          scopeChatId: scopeChatId,
        );
        final exact = matches.where(
          (match) =>
              match.title.toLowerCase() == value.toLowerCase() ||
              match.token.toLowerCase() == value.toLowerCase(),
        );
        return (exact.firstOrNull ?? matches.firstOrNull)?.id;
      }

      if (tokens.inQuery case final chat?) {
        scopeChatId = await resolve(ChatSearchTokenKind.chat, chat);
        if (!_isCurrent(tab, runId, trimmed)) return;
        if (scopeChatId == null) {
          _finish(tab, runId, trimmed, const []);
          return;
        }
        final summary = await _fetchChat(scopeChatId);
        if (!_isCurrent(tab, runId, trimmed)) return;
        if (summary == null || !_inScope(summary)) {
          _finish(tab, runId, trimmed, const []);
          return;
        }
      }
      if (tokens.fromQuery case final sender?) {
        senderUserId = await resolve(ChatSearchTokenKind.from, sender);
        if (!_isCurrent(tab, runId, trimmed)) return;
        if (senderUserId == null) {
          _finish(tab, runId, trimmed, const []);
          return;
        }
      }
      final List<List<Map<String, dynamic>>> pages;
      if (scopeChatId != null) {
        pages = [
          await _searchMessagesInChat(
            chatId: scopeChatId,
            dates: dates,
            filter: filter,
            limit: resultLimit,
            senderUserId: senderUserId,
          ),
        ];
      } else if (senderUserId != null) {
        final chatIds = await _commonChatIds(senderUserId);
        if (!_isCurrent(tab, runId, trimmed)) return;
        pages = await Future.wait([
          for (final chatId in chatIds)
            _searchMessagesInChat(
              chatId: chatId,
              dates: dates,
              filter: filter,
              limit: resultLimit,
              senderUserId: senderUserId,
            ),
        ]);
      } else {
        // One folder at a time, like the dialog section: the archive's
        // message, media, file and link sections read the archive chat list,
        // the main search reads the main one. `searchMessages` takes exactly
        // one `chat_list`, so the scope cannot be lost in a merge of results.
        pages = [
          await _searchMessagesInList(
            dates: dates,
            filter: filter,
            chatList: {
              '@type': _searchesArchive ? 'chatListArchive' : 'chatListMain',
            },
            limit: resultLimit,
          ),
        ];
      }
      if (!_isCurrent(tab, runId, trimmed)) return;
      final raw = <Map<String, dynamic>>[for (final page in pages) ...page]
        ..sort(
          (a, b) => (b.integer('date') ?? 0).compareTo(a.integer('date') ?? 0),
        );
      final seen = <String>{};
      final parsed = <(ChatMessage, int, _SearchSource)>[];
      final sourceCache = <int, _SearchSource>{};
      for (final object in raw) {
        if (!dates.contains(object.integer('date'))) continue;
        if (!_isCurrent(tab, runId, trimmed) || parsed.length >= resultLimit) {
          break;
        }
        final chatId = object.int64('chat_id');
        if (chatId == null) continue;
        final source = sourceCache[chatId] ??= await _sourceFor(chatId);
        if (senderUserId != null &&
            scopeChatId == null &&
            source.archived != _searchesArchive) {
          continue;
        }
        final message = TDParse.message(object, isChannel: source.isChannel);
        if (message == null) continue;
        final key = '$chatId:${message.id}';
        if (!seen.add(key)) continue;
        parsed.add((message, chatId, source));
      }
      final senderPhotos = await _senderPhotosFor(parsed, tab);
      if (!_isCurrent(tab, runId, trimmed)) return;
      final out = <_SearchHit>[
        for (final (message, chatId, source) in parsed)
          _SearchHit.message(
            message,
            chatId: chatId,
            source: source,
            tab: tab,
            senderPhoto: senderPhotos[message.senderId],
            senderKnown: senderPhotos.containsKey(message.senderId),
          ),
      ];
      _finish(tab, runId, trimmed, out);
    } catch (_) {
      _finish(tab, runId, trimmed, const []);
    }
  }

  /// Every chat the account and [userId] share, plus their private chat.
  ///
  /// A private chat's id is the user's own id in TDLib, so it needs no lookup.
  Future<List<int>> _commonChatIds(int userId) async {
    final cached = _commonChatCache[userId];
    if (cached != null) return cached;
    final ids = <int>[userId];
    try {
      final response = await TdClient.shared.query({
        '@type': 'getGroupsInCommon',
        'user_id': userId,
        'offset_chat_id': 0,
        'limit': 100,
      });
      ids.addAll(response.int64Array('chat_ids') ?? const <int>[]);
    } catch (_) {
      // No shared groups readable; the private chat alone is still a result.
    }
    final unique = List<int>.unmodifiable(ids.toSet());
    _commonChatCache[userId] = unique;
    return unique;
  }

  Future<List<Map<String, dynamic>>> _searchMessagesInChat({
    required int chatId,
    required MessageDateQuery dates,
    required String filter,
    required int limit,
    int? senderUserId,
  }) async {
    try {
      var from = 0;
      if (dates.maxDate != 0) {
        final anchor = await TdClient.shared.query({
          '@type': 'getChatMessageByDate',
          'chat_id': chatId,
          'date': dates.maxDate,
        });
        from = anchor.int64('id') ?? 0;
        if (from == 0 || _disposed) return const [];
      }
      final res = await TdClient.shared.query({
        '@type': 'searchChatMessages',
        'chat_id': chatId,
        'query': dates.text,
        'sender_id': senderUserId == null
            ? null
            : {'@type': 'messageSenderUser', 'user_id': senderUserId},
        'from_message_id': from,
        'offset': 0,
        'limit': limit,
        'filter': {'@type': filter},
      });
      return res.objects('messages') ?? const <Map<String, dynamic>>[];
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<Map<String, dynamic>>> _searchMessagesInList({
    required MessageDateQuery dates,
    required String filter,
    required Map<String, dynamic> chatList,
    required int limit,
  }) async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'searchMessages',
        'chat_list': chatList,
        'query': dates.text,
        'offset': '',
        'limit': limit,
        'filter': {'@type': filter},
        'chat_type_filter': null,
        'min_date': dates.minDate,
        'max_date': dates.maxDate,
      });
      return res.objects('messages') ?? const <Map<String, dynamic>>[];
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// Resolves the avatar of each message's actual author. A search hit used to
  /// lead with the chat photo, which names the wrong person for a group search
  /// result; one request per distinct sender fills every row.
  Future<Map<int, TdFileRef?>> _senderPhotosFor(
    List<(ChatMessage, int, _SearchSource)> messages,
    SearchTab tab,
  ) async {
    final photos = <int, TdFileRef?>{};
    final pending = <int, Future<TdFileRef?>>{};
    for (final (message, _, source) in messages) {
      // The Media and Music tabs paint their own picture, so a hit with one
      // needs no avatar; every other tab (including Messages) shows the sender.
      if (_SearchHit._messageMediaThumb(message, tab) != null) continue;
      final id = message.senderId;
      if (id == null) continue;
      pending.putIfAbsent(
        id,
        () => messageSenderPhoto(message, chatPhoto: source.photo),
      );
    }
    await Future.wait([
      for (final entry in pending.entries)
        entry.value.then((photo) => photos[entry.key] = photo),
    ]);
    return photos;
  }

  Future<_SearchSource> _sourceFor(int chatId) async {
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      final summary = await flagOwnChat(TDParse.chat(chat));
      return _SearchSource(
        title: summary?.visibleTitle ?? chat.str('title') ?? '',
        photo: TDParse.smallPhoto(chat.obj('photo')),
        isChannel: TDParse.chatKind(chat) == ChatKind.channel,
        archived: (summary?.archiveOrder ?? 0) > 0,
      );
    } catch (_) {
      return const _SearchSource(title: '', photo: null);
    }
  }

  void _finish(SearchTab tab, int runId, String query, List<_SearchHit> out) {
    if (!_isCurrent(tab, runId, query)) return;
    _results[tab] = out;
    _loading.remove(tab);
    notifyListeners();
  }

  bool _isCurrent(SearchTab tab, int runId, String query) =>
      !_disposed && _runIds[tab] == runId && _queries[tab] == query;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (allowTelegramTosViolations) {
      FilterPreviewResolver.shared.removeListener(_onPreviewFallbackResolved);
    }
    for (final tab in SearchTab.values) {
      _runIds[tab] = (_runIds[tab] ?? 0) + 1;
    }
    _loading.clear();
    super.dispose();
  }
}

/// The avatar a message search hit leads with: its sender's profile photo, or
/// [chatPhoto] when the message has no user/chat author (service, anonymous).
@visibleForTesting
Future<TdFileRef?> messageSenderPhoto(
  ChatMessage message, {
  TdFileRef? chatPhoto,
}) async {
  if (message.senderPhoto != null) return message.senderPhoto;
  final id = message.senderId;
  if (id == null || id == 0) return chatPhoto;
  try {
    final object = id > 0
        ? await TdClient.shared.query({'@type': 'getUser', 'user_id': id})
        : await TdClient.shared.query({'@type': 'getChat', 'chat_id': id});
    if (id > 0) {
      message.senderName ??= TDParse.userName(object);
    } else {
      message.senderName ??= object.str('title');
    }
    return TDParse.smallPhoto(
      id > 0 ? object.obj('profile_photo') : object.obj('photo'),
    );
  } catch (_) {
    return null;
  }
}

/// The picture a message hit leads with for [tab]. Exposed so the tab rule
/// (Media → thumbnail, Music → cover, Messages → sender avatar) stays testable.
@visibleForTesting
TdFileRef? searchTabMediaThumb(ChatMessage message, SearchTab tab) =>
    _SearchHit._messageMediaThumb(message, tab);

/// The leading image of a search row.
///
/// Every result in the Chats/Messages/Links/Files/Voice tabs identifies the
/// message's SENDER with the same round avatar the chat list uses (not the chat
/// the search found it in, and not the message's content type). Only the Media
/// tab shows a thumbnail and the Music tab a cover, both in a rounded square:
/// there the picture IS the result. Hits with no identity (a `tg://` link
/// suggestion) keep their glyph in the same circle.
class SearchHitLeadingImage extends StatelessWidget {
  const SearchHitLeadingImage({
    super.key,
    required this.title,
    required this.isPeer,
    required this.size,
    required this.icon,
    required this.tint,
    this.photo,
    this.media,
  });

  /// The peer's name; the monogram falls back to it when there is no photo.
  final String title;

  /// True for a chat / user / message hit, whose leading image is an identity.
  final bool isPeer;
  final double size;
  final TdFileRef? photo;

  /// A media thumbnail (`message.image` for photo/video/animation) or a
  /// music cover. Non-null wins over the peer avatar and draws as a rounded
  /// square instead of a circle.
  final TdFileRef? media;
  final AppIconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final media = this.media;
    if (media != null) {
      return ClipRRect(
        key: const ValueKey('search-hit-media-thumb'),
        borderRadius: BorderRadius.circular(size * 0.15),
        child: SizedBox(
          width: size,
          height: size,
          child: TDImage(
            photo: media.thumbnail ?? media,
            cornerRadius: 0,
            cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
            cacheHeight: (size * MediaQuery.devicePixelRatioOf(context))
                .round(),
          ),
        ),
      );
    }
    if (isPeer || photo != null) {
      return PhotoAvatar(title: title, photo: photo, size: size);
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: AppIcon(icon, size: size * 0.44, color: tint),
    );
  }
}

class _SearchHit {
  _SearchHit({
    required this.title,
    required this.subtitle,
    this.timeLabel = '',
    this.date = 0,
    this.sourceTitle = '',
    AppIconData? icon,
    this.tint = const Color(0xFF12B7F5),
    this.photo,
    this.chat,
    this.userId,
    this.chatId,
    this.message,
    this.telegramLink,
    this.media,
  }) : icon = icon ?? HeroAppIcons.message;

  factory _SearchHit.chat(ChatSummary chat, {String? subtitle}) => _SearchHit(
    title: chat.visibleTitle,
    subtitle: subtitle ?? _chatSubtitle(chat),
    photo: chat.photo,
    chat: chat,
    userId: chat.peerUserId,
  );

  factory _SearchHit.user(
    int id,
    Map<String, dynamic> user, {
    bool showUserId = false,
  }) {
    final username =
        user.obj('usernames')?.str('editable_username') ??
        TDParse.activeUsernames(user).firstOrNull;
    final hasUsername = username != null && username.isNotEmpty;
    final baseSubtitle = hasUsername ? '@$username' : TDParse.userStatus(user);
    return _SearchHit(
      title: TDParse.userName(user),
      subtitle: showUserId
          ? (hasUsername ? '$baseSubtitle · ID: $id' : 'ID: $id')
          : baseSubtitle,
      photo: TDParse.smallPhoto(user.obj('profile_photo')),
      userId: id,
    );
  }

  factory _SearchHit.telegramLink({
    required String displayValue,
    required String link,
  }) => _SearchHit(
    title: AppStrings.t(AppStringKeys.linkHandlerOpenChat),
    subtitle: displayValue,
    telegramLink: link,
    icon: HeroAppIcons.link,
    tint: AppTheme.brand,
  );

  factory _SearchHit.message(
    ChatMessage message, {
    required int chatId,
    required _SearchSource source,
    required SearchTab tab,
    TdFileRef? senderPhoto,
    bool senderKnown = false,
  }) {
    final document = message.document;
    final music = message.music;
    final title = document?.fileName ?? music?.title ?? _messageTitle(message);
    final subtitle = _messageSubtitle(message, source.title);
    final media = _messageMediaThumb(message, tab);
    return _SearchHit(
      title: title,
      subtitle: subtitle,
      timeLabel: DateText.listLabel(message.date),
      date: message.date,
      sourceTitle: source.title,
      // A message hit identifies the person who wrote it, not the chat the
      // search found it in. A resolved sender with no photo keeps the monogram
      // (sender; a chat photo would name the wrong peer). Media/music hits
      // replace this with their picture.
      photo: senderKnown ? senderPhoto : source.photo,
      chatId: chatId,
      message: message,
      icon: _messageIcon(message),
      tint: _messageTint(message),
      media: media,
    );
  }

  final String title;
  final String subtitle;
  final String timeLabel;
  final int date;
  final String sourceTitle;
  final TdFileRef? photo;
  final ChatSummary? chat;

  /// The name the leading avatar's monogram draws from: the message's sender
  /// when known, otherwise the chat it was found in, never the message text.
  String get avatarTitle {
    final sender = message?.senderName?.trim();
    if (sender != null && sender.isNotEmpty) return sender;
    return sourceTitle.isNotEmpty ? sourceTitle : title;
  }

  /// Chat, user and message hits all identify a peer; a bare link suggestion
  /// does not.
  bool get isPeerResult => chat != null || userId != null || message != null;
  final int? userId;
  final int? chatId;
  final ChatMessage? message;
  final String? telegramLink;

  /// The result's own picture, only in the Media (thumbnail) and Music (cover)
  /// tabs; every other tab keeps the sender/peer avatar.
  final TdFileRef? media;
  final AppIconData icon;
  final Color tint;

  static String _chatSubtitle(ChatSummary chat) {
    if (chat.kind == ChatKind.group) {
      return AppStrings.t(AppStringKeys.linkHandlerGroupLabel);
    }
    if (chat.kind == ChatKind.channel) {
      return AppStrings.t(AppStringKeys.tabChannels);
    }
    if (chat.kind == ChatKind.bot) {
      return AppStrings.t(AppStringKeys.chatsSearchBots);
    }
    return chat.lastMessage.isEmpty
        ? AppStrings.t(AppStringKeys.audioSearchChatTab)
        : _chatPreviewText(chat);
  }

  /// A text-filtered last message falls back to the latest unfiltered
  /// message, the same policy the chat-list previews use. Search rides the
  /// active account (every query here is TdClient.shared), so the resolver
  /// does too; management status is unknown here and reads as not-managed.
  static String _chatPreviewText(ChatSummary chat) {
    final text = chat.lastMessage;
    if (!allowTelegramTosViolations) return text;
    if (!MessageFilterSettings.shared.textFilterApplies(kind: chat.kind) ||
        !KeywordBlocker.shared.matches(text)) {
      return text;
    }
    final resolver = FilterPreviewResolver.shared;
    final client = TdClient.shared;
    final clientId = client.activeClientId;
    final fallback = resolver.fallbackFor(
      chat.id,
      chat.lastMessageId,
      clientId: clientId,
    );
    if (fallback != null) return fallback.text;
    resolver.resolve(
      chatId: chat.id,
      lastMessageId: chat.lastMessageId,
      isChannel: chat.kind == ChatKind.channel,
      clientId: clientId,
      query: (request) {
        if (clientId != client.activeClientId) {
          throw StateError('Preview owner changed');
        }
        return client.queryTo(request, clientId);
      },
    );
    return AppStrings.t(AppStringKeys.chatListBlockedPlaceholder);
  }

  static String _messageTitle(ChatMessage message) {
    if (message.music != null) return message.music!.title;
    if (message.voice != null) {
      return AppStrings.t(AppStringKeys.sharedMediaVoiceMessages);
    }
    if (message.video != null) {
      final text = message.text.trim();
      return text.isEmpty ||
              text == AppStrings.t(AppStringKeys.chatVideoPlaceholder)
          ? AppStrings.t(AppStringKeys.chatVideoPlaceholder)
          : text;
    }
    if (message.image != null) {
      final text = message.text.trim();
      return text.isEmpty ||
              text == AppStrings.t(AppStringKeys.composerImagePreview)
          ? AppStrings.t(AppStringKeys.composerImagePreview)
          : text;
    }
    return message.text.trim().isEmpty
        ? AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)
        : message.text.trim();
  }

  static String _messageSubtitle(ChatMessage message, String sourceTitle) {
    final pieces = <String>[];
    final document = message.document;
    if (document != null && document.size > 0) {
      pieces.add(formatByteSize(document.size));
    }
    final music = message.music;
    if (music?.performer?.isNotEmpty == true) pieces.add(music!.performer!);
    if (message.voice != null && message.voice!.duration > 0) {
      pieces.add(formatMediaDuration(message.voice!.duration));
    }
    if (sourceTitle.isNotEmpty) pieces.add(sourceTitle);
    final text = message.text.trim();
    if (text.isNotEmpty &&
        document == null &&
        music == null &&
        message.voice == null &&
        text != AppStrings.t(AppStringKeys.composerImagePreview) &&
        text != AppStrings.t(AppStringKeys.chatVideoPlaceholder)) {
      pieces.add(text.replaceAll('\n', ' '));
    }
    return pieces.join(' · ');
  }

  /// The picture a message hit leads with, decided by the selected search tab,
  /// not by the message's content type: the Media tab shows the thumbnail, the
  /// Music tab the cover, and every other tab (Messages included) shows the
  /// sender avatar even when the message carries a picture.
  static TdFileRef? _messageMediaThumb(ChatMessage message, SearchTab tab) {
    return switch (tab) {
      SearchTab.media || SearchTab.photos || SearchTab.videos => message.image,
      SearchTab.music => message.music?.cover,
      _ => null,
    };
  }

  static AppIconData _messageIcon(ChatMessage message) {
    if (message.document != null) return HeroAppIcons.file;
    if (message.music != null) return HeroAppIcons.music;
    if (message.voice != null) return HeroAppIcons.microphone;
    if (message.linkPreview != null) return HeroAppIcons.link;
    if (message.video != null) return HeroAppIcons.video;
    if (message.image != null) return HeroAppIcons.image;
    return HeroAppIcons.message;
  }

  static Color _messageTint(ChatMessage message) {
    if (message.document != null) return const Color(0xFF4AA3F0);
    if (message.music != null) return const Color(0xFFFF8A2A);
    if (message.voice != null) return const Color(0xFF28A878);
    if (message.linkPreview != null) return const Color(0xFF8E7BFF);
    if (message.video != null) return const Color(0xFF7B61FF);
    if (message.image != null) return const Color(0xFF15A7F7);
    return AppTheme.brand;
  }
}

class _SearchSource {
  const _SearchSource({
    required this.title,
    required this.photo,
    this.isChannel = false,
    this.archived,
  });
  final String title;
  final TdFileRef? photo;
  final bool isChannel;
  final bool? archived;
}
