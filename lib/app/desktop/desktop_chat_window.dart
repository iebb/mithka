import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/account_store.dart' show AccountSummary;
import '../../call/call_manager.dart';
import '../../call/call_overlay_host.dart';
import '../../chat/admin/chat_info_view.dart';
import '../../chat/admin/chat_members_view.dart';
import '../../chat/admin/group_remark_controller.dart';
import '../../chat/chat_view.dart';
import '../../chat/chat_view_model.dart';
import '../../chat/composer/composer_panel_metrics.dart';
import '../../chat/desktop_chat_context_pane.dart';
import '../../chat/favorite_sticker_store.dart';
import '../../chat/links_search/link_preview_fixer.dart';
import '../../chat/media/music_player_controller.dart';
import '../../chats/chat_folder_tag_controller.dart';
import '../../components/app_actions.dart';
import '../../components/settings_window_chrome.dart';
import '../../config/build_flags.dart';
import '../../history/message_history_settings.dart';
import '../../history/message_history_store.dart';
import '../../l10n/app_locale_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/ai_translation/ai_settings_controller.dart';
import '../../settings/ai_translation/translation_controller.dart';
import '../../settings/privacy_security/blocked_user_service.dart';
import '../../settings/privacy_security/country_message_filter.dart';
import '../../settings/privacy_security/filter_rule_pack_store.dart';
import '../../settings/privacy_security/hidden_sender_store.dart';
import '../../settings/privacy_security/keyword_blocker.dart';
import '../../settings/privacy_security/message_filter_settings.dart';
import '../../settings/privacy_security/sensitive_content_controller.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../adaptive_split_layout.dart';
import '../app_navigator.dart';
import '../app_root_text_style.dart';
import '../chat_deep_link_controller.dart';
import '../detail_content_reveal.dart';
import '../global_video_split_host.dart';
import '../scaled_app_view.dart';
import 'desktop_call_bridge.dart';
import 'desktop_chat_window_models.dart';
import 'desktop_chat_window_stub.dart'
    if (dart.library.io) 'desktop_chat_window_io.dart'
    as implementation;
import 'desktop_utility_window_models.dart';
import 'desktop_window_controls.dart';

export 'desktop_chat_window_models.dart';

const double _standaloneChatContextMinimumWidth = 800;

@visibleForTesting
bool desktopStandaloneChatUsesContextPane({
  required double width,
  required ChatKind? kind,
  bool dismissed = false,
}) =>
    !dismissed &&
    width >= _standaloneChatContextMinimumWidth &&
    (kind == ChatKind.group || kind == ChatKind.channel);

class DesktopChatWindowService {
  DesktopChatWindowService._();

  static final DesktopChatWindowService instance = DesktopChatWindowService._();

  bool get isSupported => implementation.supportsDesktopChatWindows;

  void attachMainProxy({
    int? Function(int accountSlot)? accountUserIdForSlot,
  }) => implementation.attachDesktopChatMainProxy(
    accountUserIdForSlot: accountUserIdForSlot,
  );

  void detachMainProxy() => implementation.detachDesktopChatMainProxy();

  void notifyAccountIdentityChanged() =>
      implementation.notifyDesktopChatAccountIdentityChanged();

  Future<void> notifyPresentationChanged() =>
      implementation.notifyDesktopChatPresentationChanged();

  Future<void> notifyHiddenSendersChanged() =>
      implementation.notifyDesktopChatHiddenSendersChanged();

  int? takeClosedChat(int slot, int userId, Set<int> visible) =>
      implementation.takeClosedChat(slot, userId, visible);

  Future<bool> open(DesktopChatWindowArguments arguments) =>
      implementation.openDesktopChatWindow(arguments);

  /// Hands a conversation selected in a standalone chat child back to the
  /// primary window. Returns false outside a registered chat child.
  Future<bool> openChatInPrimaryWindow(ChatDeepLinkRequest request) =>
      implementation.openChatInPrimaryWindowFromDesktopChat(request);

  Future<bool> requestUtilityWindow({
    required DesktopChatWindowArguments requestingChat,
    required DesktopUtilityWindowArguments utility,
  }) => implementation.requestDesktopUtilityWindowFromChat(
    requestingChat: requestingChat,
    utility: utility,
  );

  Future<void> configureChildProxy(DesktopChatWindowArguments arguments) =>
      implementation.configureDesktopChatChildProxy(arguments);

  void attachChildPresentationReload(Future<void> Function() callback) =>
      implementation.attachDesktopChatChildPresentationReload(callback);

  void detachChildPresentationReload() =>
      implementation.detachDesktopChatChildPresentationReload();

  Future<void> closeCurrentWindow() =>
      implementation.closeCurrentDesktopChatWindow();
}

/// Secondary-window shell for the production conversation surface.
///
/// The child owns only presentation controllers. TDLib remains in the primary
/// engine and is reached through the transport configured before this widget
/// is mounted.
class DesktopChatWindowApp extends StatefulWidget {
  const DesktopChatWindowApp({
    super.key,
    required this.arguments,
    required this.prefs,
  });

  final DesktopChatWindowArguments arguments;
  final SharedPreferences prefs;

  @override
  State<DesktopChatWindowApp> createState() => _DesktopChatWindowAppState();
}

class _DesktopChatWindowAppState extends State<DesktopChatWindowApp>
    with WidgetsBindingObserver {
  late ThemeController _theme = ThemeController(
    widget.prefs,
    initialAccountSlot: widget.arguments.accountSlot,
  );
  late TranslationController _translation = TranslationController(widget.prefs);
  // Child engine: resolve a legacy tag, but leave migrating it to the main
  // window.
  late AppLocaleController _locale = AppLocaleController(
    widget.prefs,
    persistMigration: false,
  );
  late final AiSettingsController _ai = AiSettingsController(widget.prefs);
  late final GroupRemarkController _groupRemarks = GroupRemarkController(
    widget.prefs,
    initialAccountUserId: widget.arguments.accountUserId,
  );
  late final ChatFolderTagController _folderTags = ChatFolderTagController(
    widget.prefs,
  );
  late final CallManager _calls = CallManager.forwarding(
    DesktopCallBridge.requestCall,
  );
  bool _presentationReloading = false;
  bool _presentationReloadQueued = false;

  /// Re-reading the hidden members after another window changed them; that
  /// is not a change of this window's to report back.
  bool _readingHiddenSenders = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _theme.setActiveAccountSlot(
      widget.arguments.accountSlot,
      userId: widget.arguments.accountUserId,
    );
    DesktopChatWindowService.instance.attachChildPresentationReload(
      _reloadPresentationPreferences,
    );
    // Telegram §1.4 ghost folding resolves the owning account through this
    // static bridge; the primary window wires it to its AccountStore, but
    // this process has none — without the wiring every mirror lookup in the
    // ChatViewModel (ghost fold, reply anchors, view-edits) reads null and
    // silently no-ops. This window is one account, pinned for its lifetime.
    if (allowTelegramTosViolations) {
      final slot = widget.arguments.accountSlot;
      final userId = widget.arguments.accountUserId;
      final accountName = widget.arguments.accountName;
      ChatViewModel.accountSummaryProvider = userId == null
          ? null
          : (candidateSlot) => candidateSlot == slot
                ? AccountSummary(
                    slot: slot,
                    userId: userId,
                    name: accountName,
                    phone: '',
                  )
                : null;
    }
    // This window runs in its OWN process, so the keyboard-height record the
    // main bootstrap seeded is not present here. Restore it from the shared
    // preferences exactly as main.dart does, so a docked panel in a freshly
    // opened child window matches the last keyboard instead of waiting for a
    // new one to settle.
    ComposerPanelKeyboardMetrics.instance.initialize(widget.prefs);
    KeywordBlocker.shared.initialize(widget.prefs);
    if (allowTelegramTosViolations) {
      FilterRulePackStore.shared.initialize(widget.prefs);
      MessageFilterSettings.shared.initialize(widget.prefs);
    }
    LinkPreviewFixer.shared.initialize(widget.prefs);
    HiddenSenderStore.shared
      ..initialize(widget.prefs)
      ..addListener(_handleHiddenSendersChanged);
    CountryMessageFilter.shared.initialize(widget.prefs);
    FavoriteStickerStore.shared
      ..initialize(widget.prefs)
      ..setActiveAccountUserId(widget.arguments.accountUserId);
    MusicPlayerController.shared.initialize(widget.prefs);
    // Telegram §1.4 surfaces in a popped-out chat window: ghost bubbles and
    // the mirror-driven reply anchors read these two singletons. They are
    // process-wide, and this window runs in its OWN process — without the
    // seed here the switches read as off and the kept copies never fold in.
    if (allowTelegramTosViolations) {
      MessageHistorySettings.shared.initialize(widget.prefs);
      MessageHistoryStore.shared.initialize(widget.prefs);
    }
    unawaited(_ai.initialize());
    unawaited(SensitiveContentController.shared.initialize());
    unawaited(BlockedUserService.shared.loadBlockedUsers());
  }

  void _handleHiddenSendersChanged() {
    if (_readingHiddenSenders) return;
    unawaited(DesktopChatWindowService.instance.notifyHiddenSendersChanged());
  }

  Future<void> _reloadPresentationPreferences() async {
    if (_presentationReloading) {
      _presentationReloadQueued = true;
      return;
    }
    _presentationReloading = true;
    try {
      do {
        _presentationReloadQueued = false;
        try {
          await widget.prefs.reload();
        } on Object {
          // Keep the registered chat child alive if platform preferences are
          // temporarily unavailable; its current presentation remains valid.
          return;
        }
        if (!mounted) return;
        _ai.refreshComposerButtonPreference();
        _readingHiddenSenders = true;
        HiddenSenderStore.shared.initialize(widget.prefs);
        _readingHiddenSenders = false;
        KeywordBlocker.shared.initialize(widget.prefs);
        CountryMessageFilter.shared.initialize(widget.prefs);
        LinkPreviewFixer.shared.initialize(widget.prefs);
        FavoriteStickerStore.shared.syncSwitch(widget.prefs);
        // Settings changed in the primary window (ghost rendering, badge
        // style…): re-seed the §1.4 singletons from the reloaded prefs so
        // this window converges instead of keeping its boot-time values.
        if (allowTelegramTosViolations) {
          MessageHistorySettings.shared.initialize(widget.prefs);
        }

        final previousTheme = _theme;
        final previousTranslation = _translation;
        final previousLocale = _locale;
        final nextTheme =
            ThemeController(
              widget.prefs,
              initialAccountSlot: widget.arguments.accountSlot,
            )..setActiveAccountSlot(
              widget.arguments.accountSlot,
              userId: widget.arguments.accountUserId,
            );
        final nextTranslation = TranslationController(widget.prefs);
        final nextLocale = AppLocaleController(
          widget.prefs,
          persistMigration: false,
        );

        setState(() {
          _theme = nextTheme;
          _translation = nextTranslation;
          _locale = nextLocale;
        });
        unawaited(nextTheme.loadSelectedEmojiFontIfAvailable());
        WidgetsBinding.instance.addPostFrameCallback((_) {
          previousLocale.dispose();
          previousTranslation.dispose();
          previousTheme.dispose();
        });
      } while (_presentationReloadQueued && mounted);
    } finally {
      _presentationReloading = false;
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    _theme.syncTypographyLocale(
      appLocale:
          _locale.locale ??
          AppLocalizations.localeFromTag(widget.arguments.localeTag),
      systemLocale: locales?.isNotEmpty == true
          ? locales!.first
          : ui.PlatformDispatcher.instance.locale,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HiddenSenderStore.shared.removeListener(_handleHiddenSendersChanged);
    DesktopChatWindowService.instance.detachChildPresentationReload();
    unawaited(TdClient.shared.closeProxy());
    _calls.dispose();
    _groupRemarks.dispose();
    _folderTags.dispose();
    _ai.dispose();
    _locale.dispose();
    _translation.dispose();
    _theme.dispose();
    super.dispose();
  }

  ThemeData _themeData(Brightness brightness) {
    final colors = _theme.uiColorsFor(brightness);
    final families = _theme.effectiveFontFamilyChain();
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: families.isEmpty ? null : families.first,
      fontFamilyFallback: families.length > 1
          ? families.skip(1).toList()
          : null,
      scaffoldBackgroundColor: colors.background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: _theme.usesCloudThemeForUi(brightness)
            ? colors.linkBlue
            : _theme.brandColor,
        brightness: brightness,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: AppPageTransitionsBuilder(),
          TargetPlatform.linux: AppPageTransitionsBuilder(),
          TargetPlatform.macOS: AppPageTransitionsBuilder(),
          TargetPlatform.windows: AppPageTransitionsBuilder(),
        },
      ),
      extensions: [colors],
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
    );
    return _theme.applyAppTypography(base);
  }

  @override
  Widget build(BuildContext context) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: _theme),
      ChangeNotifierProvider.value(value: _translation),
      ChangeNotifierProvider.value(value: _locale),
      ChangeNotifierProvider.value(value: _ai),
      ChangeNotifierProvider.value(value: _groupRemarks),
      ChangeNotifierProvider.value(value: _folderTags),
      ChangeNotifierProvider.value(value: _calls),
    ],
    child: AnimatedBuilder(
      animation: Listenable.merge([_theme, _locale]),
      builder: (context, _) {
        final locale =
            _locale.locale ??
            AppLocalizations.localeFromTag(widget.arguments.localeTag);
        _theme.syncTypographyLocale(
          appLocale: locale,
          systemLocale: ui.PlatformDispatcher.instance.locale,
          notify: false,
        );
        return MaterialApp(
          actions: appActions,
          navigatorKey: appNavigatorKey,
          title: widget.arguments.title,
          debugShowCheckedModeBanner: false,
          locale: locale,
          localeResolutionCallback: AppLocalizations.resolveForApp,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          scrollBehavior: const AppScrollBehavior(),
          theme: _themeData(Brightness.light),
          darkTheme: _themeData(Brightness.dark),
          themeMode: _theme.themeMode,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final currentTheme = Theme.of(context);
            // An installed theme names its own on-accent ink; a colour the
            // user picked in 外观 has none, and derives one.
            final usesCloudTheme = _theme.usesCloudThemeForUi(
              currentTheme.brightness,
            );
            AppTheme.applyBrand(
              usesCloudTheme ? context.colors.linkBlue : _theme.brandColor,
              onAccent: usesCloudTheme ? context.colors.onAccent : null,
              brightness: currentTheme.brightness,
            );
            final themedChild = Theme(
              data: _theme.applyAppTypography(
                currentTheme,
                boldText: media.boldText,
              ),
              // Screens bring no text style of their own; without this default a
              // Text that omits its weight draws at Flutter's unstyled weight 900.
              child: AppRootTextStyle(theme: _theme, child: child),
            );
            // The window asks the platform for no title bar, so it draws its
            // own caption buttons over the page area — above every route and
            // sheet the window pushes, so the window can always be closed. The
            // scope tells the headers to keep that corner clear and to carry
            // the drag the title bar used to provide.
            final ownsWindowChrome = usesFlutterDesktopWindowControls;
            final appSurface = Stack(
              children: [
                // The scope sits above the split host: the pane that host
                // puts beside the page is a sibling of the page, so a scope
                // inside the page would leave the pane's corner under the
                // caption buttons.
                Positioned.fill(
                  child: ownsWindowChrome
                      ? SettingsWindowChrome(
                          child: GlobalVideoSplitHost(child: themedChild),
                        )
                      : GlobalVideoSplitHost(child: themedChild),
                ),
                Overlay(
                  initialEntries: [
                    OverlayEntry(
                      builder: (_) => const GlobalMusicPlayerOverlay(),
                    ),
                  ],
                ),
                Positioned.fill(
                  child: ownsWindowChrome
                      ? const SettingsWindowChrome(
                          child: GlobalCallOverlayHost(),
                        )
                      : const GlobalCallOverlayHost(),
                ),
                if (ownsWindowChrome)
                  const Positioned(
                    top: 0,
                    right: 0,
                    child: DesktopWindowControls(),
                  ),
              ],
            );
            return ScaledAppView(
              textScale: _theme.fontScale,
              interfaceScale: _theme.renderedInterfaceScale,
              child: appSurface,
            );
          },
          home: implementation.buildDesktopChatWindowHost(
            initialArguments: widget.arguments,
            builder: (context, arguments) => _DesktopStandaloneChatSurface(
              key: ValueKey(
                'desktop-production-chat-${arguments.accountSlot}-${arguments.chatId}',
              ),
              arguments: arguments,
            ),
          ),
        );
      },
    ),
  );
}

class _DesktopStandaloneChatSurface extends StatefulWidget {
  const _DesktopStandaloneChatSurface({super.key, required this.arguments});

  final DesktopChatWindowArguments arguments;

  @override
  State<_DesktopStandaloneChatSurface> createState() =>
      _DesktopStandaloneChatSurfaceState();
}

class _DesktopStandaloneChatSurfaceState
    extends State<_DesktopStandaloneChatSurface> {
  ChatKind? _kind;

  /// This window's hand-made pane choice. Null follows the app-wide default in
  /// [ThemeController.hideChatContextPane].
  bool? _contextDismissed;
  int? _forumTopicId;

  @override
  void didUpdateWidget(_DesktopStandaloneChatSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.arguments.chatId == widget.arguments.chatId) return;
    _kind = null;
    _contextDismissed = null;
    _forumTopicId = null;
  }

  void _openTopicTranscript(int? topicId) {
    if (_forumTopicId == topicId) return;
    setState(() => _forumTopicId = topicId);
  }

  void _handleKindResolved(ChatKind kind) {
    if (_kind == kind) return;
    setState(() {
      _kind = kind;
      _contextDismissed = null;
    });
  }

  bool _canShowContextPane(BuildContext context) =>
      desktopStandaloneChatUsesContextPane(
        width: MediaQuery.sizeOf(context).width,
        kind: _kind,
        dismissed:
            _contextDismissed ??
            context.watch<ThemeController>().hideChatContextPane,
      );

  Future<void> _openFullInfo() async {
    await DesktopChatWindowService.instance.requestUtilityWindow(
      requestingChat: widget.arguments,
      utility: DesktopUtilityWindowArguments(
        kind: DesktopUtilityWindowKind.chatInfo,
        accountSlot: widget.arguments.accountSlot,
        accountUserId: widget.arguments.accountUserId,
        chatId: widget.arguments.chatId,
        title: widget.arguments.title,
        localeTag: Localizations.localeOf(context).toLanguageTag(),
        dark: Theme.of(context).brightness == Brightness.dark,
      ),
    );
  }

  Future<void> _openMembers() => Navigator.of(context).push<void>(
    AppPageRoute<void>(
      pageBuilder: (_, _, _) => ChatMembersView(
        chatId: widget.arguments.chatId,
        title: widget.arguments.title,
      ),
    ),
  );

  void _openMember(ChatMember member) {
    _openUserProfile(member.id, member.name);
  }

  void _openUserProfile(int userId, String name) {
    unawaited(
      DesktopChatWindowService.instance.requestUtilityWindow(
        requestingChat: widget.arguments,
        utility: DesktopUtilityWindowArguments(
          kind: DesktopUtilityWindowKind.userProfile,
          accountSlot: widget.arguments.accountSlot,
          accountUserId: widget.arguments.accountUserId,
          userId: userId,
          title: name,
          localeTag: Localizations.localeOf(context).toLanguageTag(),
          dark: Theme.of(context).brightness == Brightness.dark,
        ),
      ),
    );
  }

  void _handleInfoPressed() {
    final canUsePane =
        MediaQuery.sizeOf(context).width >=
            _standaloneChatContextMinimumWidth &&
        (_kind == ChatKind.group || _kind == ChatKind.channel);
    if (!canUsePane) {
      unawaited(_openFullInfo());
      return;
    }
    setState(
      () => _contextDismissed =
          !(_contextDismissed ??
              context.read<ThemeController>().hideChatContextPane),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showContextPane = _canShowContextPane(context);
    final contextPane = showContextPane
        ? KeyedSubtree(
            key: const ValueKey('desktop-standalone-context-pane'),
            child: DesktopChatContextPane(
              chatId: widget.arguments.chatId,
              title: widget.arguments.title,
              onOpenMembers: () => unawaited(_openMembers()),
              onOpenMember: _openMember,
            ),
          )
        : null;
    final chat = ChatView(
      key: ValueKey((
        'desktop-standalone-chat',
        widget.arguments.chatId,
        _forumTopicId,
      )),
      chatId: widget.arguments.chatId,
      title: widget.arguments.title,
      forumTopicId: _forumTopicId,
      onOpenTopicTranscript: _openTopicTranscript,
      showBackButton: false,
      requestComposerFocusOnReady: true,
      onChatKindResolved: _handleKindResolved,
      trailingPane: contextPane,
      trailingPaneWidth: desktopInfoPaneWidth,
      onTrailingPaneToggle:
          desktopStandaloneChatUsesContextPane(
            width: MediaQuery.sizeOf(context).width,
            kind: _kind,
          )
          ? _handleInfoPressed
          : null,
      onInfoPressed: _kind == ChatKind.group || _kind == ChatKind.channel
          ? _handleInfoPressed
          : null,
      onOpenFullInfo: () => unawaited(_openFullInfo()),
      onOpenUserProfile: _openUserProfile,
    );
    return DetailContentReveal(
      motionKey: ValueKey((
        'desktop-standalone-topic',
        widget.arguments.chatId,
        _forumTopicId,
      )),
      child: chat,
    );
  }
}
