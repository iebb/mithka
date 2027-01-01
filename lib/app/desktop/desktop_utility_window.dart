import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/account_store.dart';
import '../../auth/auth_manager.dart';
import '../../call/call_manager.dart';
import '../../call/call_overlay_host.dart';
import '../../call/calls_view.dart';
import '../../chat/admin/chat_info_view.dart';
import '../../chat/admin/group_remark_controller.dart';
import '../../chat/ai_translation/telegram_ai_editor_view.dart';
import '../../chat/ai_translation/telegram_ai_service.dart';
import '../../chat/chat_view.dart';
import '../../chat/chat_view_model.dart';
import '../../chat/composer/checklist_composer_view.dart';
import '../../chat/composer/contact_share_picker_view.dart';
import '../../chat/composer/location_picker_view.dart';
import '../../chat/composer/outgoing_attachment.dart';
import '../../chat/composer/poll_composer_view.dart';
import '../../chat/composer/rich_message_bot_relay.dart';
import '../../chat/composer/rich_message_source.dart';
import '../../chat/composer/rich_text_composer_view.dart';
import '../../chat/composer/scheduled_messages_view.dart';
import '../../chat/favorite_sticker_store.dart';
import '../../chat/group_scheduled_deletion.dart';
import '../../chat/links_search/link_preview_fixer.dart';
import '../../chat/media/audio_search_view.dart';
import '../../chat/media/music_player_controller.dart';
import '../../chat/media/shared_media_view.dart';
import '../../chat/media/video_playback_preferences.dart';
import '../../chat/stickers/chat_sticker_packs_view.dart';
import '../../chats/chat_folder_tag_controller.dart';
import '../../chats/folder_muted_badge_store.dart';
import '../../chats/local_folder_order_store.dart';
import '../../chats/local_pin_store.dart';
import '../../chats/playlist_folder_visibility.dart';
import '../../chats/search_view.dart';
import '../../components/app_actions.dart';
import '../../components/confirm_dialog.dart';
import '../../components/discard_guard.dart';
import '../../components/empty_state.dart';
import '../../components/error_toast.dart';
import '../../components/settings_window_chrome.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../config/build_flags.dart';
import '../../history/message_history_settings.dart';
import '../../history/message_history_store.dart';
import '../../l10n/app_locale_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../notifications/notification_preferences.dart';
import '../../pro/mithka_pro_service.dart';
import '../../profile/profile_detail_view.dart';
import '../../security/local_app_lock_controller.dart';
import '../../settings/ai_translation/ai_settings_controller.dart';
import '../../settings/ai_translation/translation_controller.dart';
import '../../settings/appearance/app_icon_controller.dart';
import '../../settings/business/business_settings_view.dart';
import '../../settings/desktop_hotkey_controller.dart';
import '../../settings/developer_mode_controller.dart';
import '../../settings/downloads_storage/auto_download_media_controller.dart';
import '../../settings/local_premium.dart';
import '../../settings/network_proxy/rich_message_relay_config.dart';
import '../../settings/privacy_security/blocked_user_service.dart';
import '../../settings/privacy_security/country_message_filter.dart';
import '../../settings/privacy_security/filter_rule_pack_store.dart';
import '../../settings/privacy_security/ghost_mode_controller.dart';
import '../../settings/privacy_security/hidden_sender_store.dart';
import '../../settings/privacy_security/keyword_blocker.dart';
import '../../settings/privacy_security/message_filter_settings.dart';
import '../../settings/privacy_security/safety_notice_controller.dart';
import '../../settings/privacy_security/sensitive_content_controller.dart';
import '../../settings/profile_account/edit_profile_view.dart';
import '../../settings/settings_view.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import '../app_navigator.dart';
import '../app_performance_controller.dart';
import '../app_root_text_style.dart';
import '../chat_deep_link_controller.dart';
import '../global_video_split_host.dart';
import '../scaled_app_view.dart';
import 'desktop_call_bridge.dart';
import 'desktop_panel_dialog.dart';
import 'desktop_utility_window_models.dart';
import 'desktop_utility_window_stub.dart'
    if (dart.library.io) 'desktop_utility_window_io.dart'
    as implementation;
import 'desktop_window_controls.dart';

export 'desktop_utility_window_models.dart';

class DesktopUtilityWindowService {
  DesktopUtilityWindowService._();

  static final DesktopUtilityWindowService instance =
      DesktopUtilityWindowService._();

  bool get isSupported => implementation.supportsDesktopUtilityWindows;

  void attachMainProxy({
    Future<void> Function()? onSettingsChanged,
    DesktopAccountBackupHandler? onAccountBackup,
    int? Function(int accountSlot)? accountUserIdForSlot,
  }) => implementation.attachDesktopUtilityMainProxy(
    onSettingsChanged: onSettingsChanged,
    onAccountBackup: onAccountBackup,
    accountUserIdForSlot: accountUserIdForSlot,
  );

  void detachMainProxy() => implementation.detachDesktopUtilityMainProxy();

  void notifyAccountIdentityChanged() =>
      implementation.notifyDesktopUtilityAccountIdentityChanged();

  Route<void>? _settingsPanel;

  Future<bool> open(DesktopUtilityWindowArguments arguments) {
    // Both the rail and Ctrl+, come here. On Windows starting a second
    // engine for Settings can take down the entire process (#377).
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        arguments.kind == DesktopUtilityWindowKind.settings) {
      return Future.value(_openSettingsPanel(arguments));
    }
    return implementation.openDesktopUtilityWindow(arguments);
  }

  bool _openSettingsPanel(DesktopUtilityWindowArguments arguments) {
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return false;
    final accounts = navigator.context.read<AccountStore>();
    bool ownsPanel() =>
        accounts.activeSlot == arguments.accountSlot &&
        desktopUtilityAccountIdentityIsCurrent(
          kind: arguments.kind,
          registeredAccountUserId: arguments.accountUserId,
          currentAccountUserId: accounts.activeUserId,
        );

    if (!ownsPanel()) return false;
    if (_settingsPanel?.isActive ?? false) return true;
    final panel = desktopPanelRoute<void>(
      navigator.context,
      size: const Size(1080, 760),
      builder: (_) => SettingsView(
        showBackButton: false,
        allowSessionLifecycleActions: false,
        initialCategoryId: arguments.initialSettingsCategoryId,
      ),
    );
    void checkOwner() {
      if (!ownsPanel() && panel.isActive) navigator.removeRoute(panel);
    }

    _settingsPanel = panel;
    accounts.addListener(checkOwner);
    unawaited(
      navigator.push(panel).whenComplete(() {
        accounts.removeListener(checkOwner);
        if (_settingsPanel == panel) _settingsPanel = null;
      }),
    );
    return true;
  }

  /// Hands a conversation selected in a registered utility child back to the
  /// primary window. Returns false in the primary engine and on mobile so the
  /// caller can use normal in-window navigation.
  Future<bool> openChatInPrimaryWindow(ChatDeepLinkRequest request) =>
      implementation.openChatInPrimaryWindowFromDesktopUtility(request);

  Future<void> configureChildProxy(DesktopUtilityWindowArguments arguments) =>
      implementation.configureDesktopUtilityChildProxy(arguments);

  void attachChildPresentationReload(Future<void> Function() callback) =>
      implementation.attachDesktopUtilityChildPresentationReload(callback);

  void detachChildPresentationReload() =>
      implementation.detachDesktopUtilityChildPresentationReload();

  Future<void> notifyPresentationChanged() =>
      implementation.notifyDesktopUtilityPresentationChanged();

  Future<void> closeCurrentWindow() =>
      implementation.closeCurrentDesktopUtilityWindow();

  /// Holds this window's close button until [mayClose] agrees; null lets go.
  Future<void> setCloseGuard(Future<bool> Function()? mayClose) =>
      implementation.setDesktopUtilityCloseGuard(mayClose);

  Future<void> notifySettingsChanged(DesktopUtilityWindowArguments arguments) =>
      implementation.notifyDesktopUtilitySettingsChanged(arguments);

  /// Has the primary window, the only one that may touch an account's session,
  /// do one piece of backup work for this settings window. Null when it could
  /// not be reached.
  Future<Map<Object?, Object?>?> requestAccountBackup(
    Map<String, Object?> request,
  ) => implementation.requestDesktopAccountBackup(request);

  Future<void> notifyHiddenSendersChanged() =>
      implementation.notifyDesktopUtilityHiddenSendersChanged();

  Future<void> setHotkeyRecording(bool recording) =>
      implementation.setDesktopUtilityHotkeyRecording(recording);
}

/// Secondary-engine shell for production utility, chat-info, and profile
/// surfaces.
///
/// The child creates presentation controllers only. [TdClient] is configured
/// as a proxy before this widget is mounted, so the primary engine remains the
/// sole owner of native TDLib clients and their databases.
class DesktopUtilityWindowApp extends StatefulWidget {
  const DesktopUtilityWindowApp({
    super.key,
    required this.arguments,
    required this.prefs,
  });

  final DesktopUtilityWindowArguments arguments;
  final SharedPreferences prefs;

  @override
  State<DesktopUtilityWindowApp> createState() =>
      _DesktopUtilityWindowAppState();
}

class _DesktopUtilityWindowAppState extends State<DesktopUtilityWindowApp>
    with WidgetsBindingObserver {
  late final AuthManager _auth = AuthManager();
  late final AccountStore _accounts = AccountStore(widget.prefs);
  late ThemeController _theme = ThemeController(
    widget.prefs,
    initialAccountSlot: widget.arguments.accountSlot,
  );
  late TranslationController _translation = TranslationController(widget.prefs);
  late final AiSettingsController _ai = AiSettingsController(widget.prefs);
  // Child engine: resolve a legacy tag, but leave migrating it to the main
  // window.
  late AppLocaleController _locale = AppLocaleController(
    widget.prefs,
    persistMigration: false,
  );
  late final GroupRemarkController _groupRemarks = GroupRemarkController(
    widget.prefs,
    initialAccountUserId: widget.arguments.accountUserId,
  );
  late final ChatFolderTagController _folderTags = ChatFolderTagController(
    widget.prefs,
  );
  late final MithkaProService _mithkaPro = MithkaProService.shared;
  late final AppIconController _appIcons = AppIconController(
    widget.prefs,
    proService: _mithkaPro,
  );
  late final AutoDownloadMediaController _autoDownload =
      AutoDownloadMediaController.shared;
  late final NotificationPreferences _notificationPreferences =
      NotificationPreferences.shared;
  late final DeveloperModeController _developer = DeveloperModeController(
    widget.prefs,
  );
  late final AppPerformanceController _performance = AppPerformanceController(
    widget.prefs,
  );
  late final SafetyNoticeController _safetyNotice = SafetyNoticeController(
    widget.prefs,
  );
  late final SensitiveContentController _sensitiveContent =
      SensitiveContentController.shared;
  late final LocalAppLockController _appLock = LocalAppLockController.shared;
  late final CallManager _calls = CallManager.forwarding(
    DesktopCallBridge.requestCall,
  );
  DesktopHotkeyController? _desktopHotkeys;
  final Map<ChangeNotifier, VoidCallback> _settingsSyncSources = {};
  Timer? _settingsSyncDebounce;
  late bool _lastPerformanceProfilingEnabled = _performance.profilingEnabled;
  bool _presentationReloading = false;
  bool _presentationReloadQueued = false;
  bool _applyingPresentationReload = false;
  ChatViewModel? _composerPickerViewModel;

  ChatViewModel get _pickerViewModel {
    final existing = _composerPickerViewModel;
    if (existing != null) return _withPanguPreferences(existing);
    final created = ChatViewModel(
      chatId: widget.arguments.chatId!,
      title: widget.arguments.title,
      markReadOnOpen: false,
      forumTopicId: widget.arguments.forumTopicId,
    )..onAppear();
    _composerPickerViewModel = created;
    return _withPanguPreferences(created);
  }

  /// The picker window has no chat view to mirror 盘古之白 from, so its model
  /// reads the switches straight off this window's theme controller.
  ChatViewModel _withPanguPreferences(ChatViewModel model) => model
    ..panguOnSend = _theme.panguOnSend
    ..panguOnEdit = _theme.panguOnEdit;

  void _syncCloseGuard() => unawaited(
    DesktopUtilityWindowService.instance.setCloseGuard(
      DiscardGuard.active.value?.mayClose,
    ),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DiscardGuard.active.addListener(_syncCloseGuard);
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
    MusicPlayerController.shared.initialize(widget.prefs);
    // Settings-only seed for the scheduled-deletion page this window hosts;
    // the deletion queue itself runs in the main engine's process.
    GroupScheduledDeletionController.shared.initialize(
      widget.prefs,
      startScheduler: false,
    );
    FolderMutedBadgeStore.shared.initialize(widget.prefs);
    // Without its preferences each of these reads "off" here, and a switch
    // turned in this window is never written.
    PlaylistFolderVisibility.shared.initialize(widget.prefs);
    LocalPinStore.shared.initialize(widget.prefs);
    FavoriteStickerStore.shared
      ..initialize(widget.prefs)
      ..setActiveAccountUserId(widget.arguments.accountUserId);
    // Telegram §1.4 surfaces reached from a utility window (chat info's kept
    // messages row and per-chat recording switch): these singletons are
    // process-wide and this window runs in its own process, so without the
    // seed here the switch reads the default and the exclude/record actions
    // act on a store with no exclusions loaded.
    if (allowTelegramTosViolations) {
      MessageHistorySettings.shared.initialize(widget.prefs);
      MessageHistoryStore.shared.initialize(widget.prefs);
      // The settings window reaches the kept-messages hub (ghost mode, local
      // premium) and the edit-profile window reads premium surfaces — both
      // controllers default to inert without their prefs, so a toggle there
      // would read wrong and write nothing.
      GhostModeController.shared.initialize(widget.prefs);
      LocalPremium.shared.initialize(widget.prefs);
      LocalFolderOrderStore.shared.initialize(widget.prefs);
    }
    _autoDownload.initialize(widget.prefs);
    _notificationPreferences.initialize(widget.prefs);
    _performance.start();
    _theme.setActiveAccountSlot(
      widget.arguments.accountSlot,
      userId: widget.arguments.accountUserId,
    );
    DesktopUtilityWindowService.instance.attachChildPresentationReload(
      _reloadPresentationPreferences,
    );
    _auth.start();
    _auth.reloadAuthState();
    unawaited(_accounts.refresh());
    // Telegram §1.4 ghost folding resolves the owning account through this
    // static bridge (the primary window wires it in main). This window's
    // ChatViews run against its pinned slot's proxy account.
    if (allowTelegramTosViolations) {
      ChatViewModel.accountSummaryProvider = _accounts.summaryForSlot;
    }
    unawaited(_sensitiveContent.initialize());
    unawaited(BlockedUserService.shared.loadBlockedUsers());
    if (widget.arguments.kind == DesktopUtilityWindowKind.settings) {
      _desktopHotkeys = DesktopHotkeyController.initializeShared(widget.prefs);
      for (final source in <ChangeNotifier>[
        _theme,
        _translation,
        _locale,
        _autoDownload,
        _notificationPreferences,
        FolderMutedBadgeStore.shared,
        VideoPlaybackPreferences.changes,
        _developer,
        _safetyNotice,
        KeywordBlocker.shared,
        CountryMessageFilter.shared,
        LinkPreviewFixer.shared,
        PlaylistFolderVisibility.shared,
        LocalPinStore.shared,
        FavoriteStickerStore.shared,
        // The main window does the deleting: it has to hear "off" at once.
        GroupScheduledDeletionController.shared,
        _desktopHotkeys!,
      ]) {
        _attachSettingsSyncSource(source);
      }
      _attachSettingsSyncSource(
        _performance,
        listener: _handlePerformanceSettingsChanged,
      );
      unawaited(_initializeAndAttachSettingsSource(_ai.initialize, _ai));
      unawaited(
        _initializeAndAttachSettingsSource(_mithkaPro.initialize, _mithkaPro),
      );
      unawaited(
        _initializeAndAttachSettingsSource(_appIcons.initialize, _appIcons),
      );
      unawaited(
        _initializeAndAttachSettingsSource(_appLock.initialize, _appLock),
      );
    } else {
      unawaited(_ai.initialize());
      unawaited(_mithkaPro.initialize());
      unawaited(_appIcons.initialize());
      unawaited(_appLock.initialize());
    }
  }

  Future<void> _initializeAndAttachSettingsSource(
    Future<void> Function() initialize,
    ChangeNotifier source,
  ) async {
    try {
      await initialize();
    } on Object {
      // A platform-backed settings controller can be unavailable in a child
      // engine. The rest of Settings remains live through the TD proxy.
    }
    if (mounted) _attachSettingsSyncSource(source);
  }

  void _attachSettingsSyncSource(
    ChangeNotifier source, {
    VoidCallback? listener,
  }) {
    if (_settingsSyncSources.containsKey(source)) return;
    final callback = listener ?? _scheduleSettingsSync;
    _settingsSyncSources[source] = callback;
    source.addListener(callback);
  }

  void _detachSettingsSyncSource(ChangeNotifier source) {
    final callback = _settingsSyncSources.remove(source);
    if (callback != null) source.removeListener(callback);
  }

  /// Hid or showed a member in this window: the primary window re-reads the
  /// list and passes it on. A reload from the primary is not echoed back.
  void _handleHiddenSendersChanged() {
    if (_applyingPresentationReload) return;
    unawaited(
      DesktopUtilityWindowService.instance.notifyHiddenSendersChanged(),
    );
  }

  Future<void> _reloadPresentationPreferences() async {
    if (_presentationReloading) {
      _presentationReloadQueued = true;
      return;
    }
    _presentationReloading = true;
    _applyingPresentationReload = true;
    try {
      do {
        _presentationReloadQueued = false;
        try {
          await widget.prefs.reload();
          FolderMutedBadgeStore.shared.initialize(widget.prefs);
          final desktopHotkeys = DesktopHotkeyController.maybeShared;
          if (desktopHotkeys != null) await desktopHotkeys.reload();
          // Inside the reload, so the listener does not echo it back.
          HiddenSenderStore.shared.initialize(widget.prefs);
          if (allowTelegramTosViolations) {
            MessageHistorySettings.shared.initialize(widget.prefs);
          }
        } on Object {
          // A transient platform-preferences failure must not unregister an
          // otherwise healthy TD proxy window from the primary bridge.
          return;
        }
        if (!mounted) return;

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

        if (widget.arguments.kind == DesktopUtilityWindowKind.settings) {
          _settingsSyncDebounce?.cancel();
          _settingsSyncDebounce = null;
          _detachSettingsSyncSource(previousTheme);
          _detachSettingsSyncSource(previousTranslation);
          _detachSettingsSyncSource(previousLocale);
        }

        setState(() {
          _theme = nextTheme;
          _translation = nextTranslation;
          _locale = nextLocale;
        });
        unawaited(nextTheme.loadSelectedEmojiFontIfAvailable());

        if (widget.arguments.kind == DesktopUtilityWindowKind.settings) {
          _attachSettingsSyncSource(nextTheme);
          _attachSettingsSyncSource(nextTranslation);
          _attachSettingsSyncSource(nextLocale);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          previousLocale.dispose();
          previousTranslation.dispose();
          previousTheme.dispose();
        });
      } while (_presentationReloadQueued && mounted);
    } finally {
      _applyingPresentationReload = false;
      _presentationReloading = false;
    }
  }

  void _handlePerformanceSettingsChanged() {
    final enabled = _performance.profilingEnabled;
    if (enabled == _lastPerformanceProfilingEnabled) return;
    _lastPerformanceProfilingEnabled = enabled;
    _scheduleSettingsSync();
  }

  void _scheduleSettingsSync() {
    if (widget.arguments.kind != DesktopUtilityWindowKind.settings ||
        _applyingPresentationReload) {
      return;
    }
    _settingsSyncDebounce?.cancel();
    // Most preference setters notify immediately and persist asynchronously.
    // Give the platform store time to commit before asking the primary engine
    // to reload its cached preferences and presentation controllers.
    _settingsSyncDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(
        DesktopUtilityWindowService.instance.notifySettingsChanged(
          widget.arguments,
        ),
      );
    });
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    _theme.syncTypographyLocale(
      appLocale: _effectiveLocale(),
      systemLocale: locales?.isNotEmpty == true
          ? locales!.first
          : ui.PlatformDispatcher.instance.locale,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DiscardGuard.active.removeListener(_syncCloseGuard);
    HiddenSenderStore.shared.removeListener(_handleHiddenSendersChanged);
    DesktopUtilityWindowService.instance.detachChildPresentationReload();
    _settingsSyncDebounce?.cancel();
    for (final entry in _settingsSyncSources.entries) {
      entry.key.removeListener(entry.value);
    }
    _settingsSyncSources.clear();
    _composerPickerViewModel
      ?..onDisappear()
      ..dispose();
    unawaited(TdClient.shared.closeProxy());
    _calls.dispose();
    _performance.dispose();
    _groupRemarks.dispose();
    _folderTags.dispose();
    _appIcons.dispose();
    _developer.dispose();
    _safetyNotice.dispose();
    _locale.dispose();
    _ai.dispose();
    _translation.dispose();
    _theme.dispose();
    _accounts.dispose();
    _auth.dispose();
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

  Locale? _effectiveLocale() => _locale.locale;

  Future<void> _sendSearchedAudio(int sourceChatId, ChatMessage message) async {
    if (!await _confirmPaidSend() || !mounted) return;
    await _pickerViewModel.sendAudioFromMessage(sourceChatId, message);
  }

  Future<bool> _pickAndSendLocalAudio() async {
    final preferred = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const [
        'mp3',
        'm4a',
        'aac',
        'flac',
        'wav',
        'ogg',
        'opus',
        'amr',
      ],
    );
    final result =
        preferred ?? await FilePicker.platform.pickFiles(allowMultiple: true);
    final attachments = result?.files
        .map((file) => file.path)
        .whereType<String>()
        .map(
          (path) => OutgoingAttachment(
            path: path,
            kind: OutgoingAttachmentKind.audio,
          ),
        )
        .toList(growable: false);
    if (attachments == null || attachments.isEmpty) return false;
    final sent = await _pickerViewModel.sendAttachments(attachments);
    return sent != false;
  }

  bool _sending = false;

  /// Runs one send from a composer window. A second click while it is under
  /// way is ignored, a paid chat is asked about first, and the window closes
  /// only once the message is really on its way, so nothing typed is lost.
  Future<void> _sendOnce(Future<bool> Function() send) async {
    if (_sending) return;
    _sending = true;
    try {
      if (!await _confirmPaidSend()) return;
      if (await send()) {
        await _closePickerWindow();
      } else if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.chatSendFailedTitle));
      }
    } on Object catch (error) {
      debugPrint('Composer window send failed: $error');
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.chatSendFailedTitle));
      }
    } finally {
      _sending = false;
    }
  }

  Future<bool> _confirmPaidSend() async {
    if (!await _pickerViewModel.prepareMessageSend() || !mounted) return false;
    if (!_pickerViewModel.requiresPaidMessage) return true;
    return confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.composerSendPaidMessageQuestion),
      message: AppStrings.t(AppStringKeys.composerPaidMessageCost, {
        'value1': _pickerViewModel.paidMessageStarCount,
      }),
      confirmText: AppStrings.t(AppStringKeys.composerSend),
    );
  }

  Map<String, dynamic>? get _topicRef =>
      switch (widget.arguments.forumTopicId) {
        final id? when id != 0 => {
          '@type': 'messageTopicForum',
          'forum_topic_id': id,
        },
        _ => null,
      };

  Future<void> _sendPickedLocation(LocationShareResult result) =>
      TdClient.shared.query({
        '@type': 'sendMessage',
        'chat_id': widget.arguments.chatId,
        'topic_id': ?_topicRef,
        'input_message_content': {
          '@type': 'inputMessageLocation',
          'location': {
            '@type': 'location',
            'latitude': result.center.latitude,
            'longitude': result.center.longitude,
            'horizontal_accuracy': 0,
          },
        },
      });

  Future<void> _sendPickedContact(MessageContactCard contact) =>
      _sendOnce(() => _pickerViewModel.sendContact(contact));

  Future<void> _sendPoll(PollComposerResult result) =>
      _sendOnce(() => _pickerViewModel.sendPoll(result));

  Future<void> _sendChecklist(ChecklistComposerResult result) async {
    if (result.title.trim().isEmpty || result.tasks.isEmpty) return;
    await _sendOnce(() => _pickerViewModel.sendChecklist(result));
  }

  Future<TelegramAiFormattedText> _loadComposerDraft() async {
    final chat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': widget.arguments.chatId,
    });
    final formatted = chat
        .obj('draft_message')
        ?.obj('input_message_text')
        ?.obj('text');
    return TelegramAiFormattedText(
      text: formatted?.str('text') ?? '',
      entities: formatted?.objects('entities') ?? const [],
    );
  }

  Future<TelegramAiFormattedText> _loadAiEditorDraft() async {
    await _pickerViewModel.telegramAi.capabilities();
    return _loadComposerDraft();
  }

  Future<void> _applyAiDraft(TelegramAiFormattedText result) async {
    _pickerViewModel.setDraft(
      result.text,
      formattedText: result.text,
      entities: result.entities,
    );
    await _pickerViewModel.persistComposerDraft();
    await _closePickerWindow();
  }

  Future<void> _sendRichText(RichTextComposerResult result) async {
    if (result.text.trim().isEmpty &&
        result.attachments.isEmpty &&
        result.segments.isEmpty) {
      return;
    }
    // Preparing files or relaying takes seconds; a second click must not send
    // the whole message again.
    if (_sending) return;
    _sending = true;
    try {
      if (!await _confirmPaidSend() || !mounted) return;
      var sentAny = false;
      if (result.sendsAsFormattedText) {
        // Inline formatting alone travels as an ordinary message (below).
      } else if (await TdClient.shared.activeAccountUsesBotApi() ||
          await _pickerViewModel.currentUserIsPremium()) {
        for (final segment in result.segments) {
          if (segment.isHtml) {
            final files = await Future.wait(
              segment.richFiles.map((file) async {
                final attachment = await resolveAttachmentDimensions(
                  file.attachment,
                );
                return RichMessageSendFile(id: file.id, attachment: attachment);
              }),
            );
            await _pickerViewModel.sendRichMessageHtml(
              segment.html,
              files: files,
              blocks: segment.blocks,
            );
            sentAny = true;
          } else if (segment.attachments.isNotEmpty) {
            if (await _pickerViewModel.sendAttachments(segment.attachments) ==
                false) {
              return;
            }
            sentAny = true;
          }
        }
      } else {
        final token = await RichMessageRelayConfig.readToken();
        if (token == null) {
          throw StateError('Rich message relay is not configured');
        }
        final relay = RichMessageBotRelay();
        try {
          final currentUserId = await _pickerViewModel.currentUserId();
          for (final segment in result.segments) {
            if (segment.isHtml) {
              final files = await Future.wait(
                segment.richFiles.map((file) async {
                  final attachment = await resolveAttachmentDimensions(
                    file.attachment,
                  );
                  return RichMessageSendFile(
                    id: file.id,
                    attachment: attachment,
                  );
                }),
              );
              await relay.sendAndCopy(
                token: token,
                html: segment.html,
                currentUserId: currentUserId,
                targetChatId: widget.arguments.chatId!,
                topicRef: _topicRef,
                tdClient: TdClient.shared,
                files: files,
                blocks: segment.blocks,
              );
              sentAny = true;
            } else if (segment.attachments.isNotEmpty) {
              if (await _pickerViewModel.sendAttachments(segment.attachments) ==
                  false) {
                return;
              }
              sentAny = true;
            }
          }
        } finally {
          relay.close();
        }
      }
      if (!sentAny && result.text.trim().isNotEmpty) {
        sentAny = await _pickerViewModel.sendFormatted(
          result.text,
          result.entities,
        );
      }
      if (sentAny) await _closePickerWindow();
    } catch (error) {
      if (mounted) showErrorToast(context, error);
    } finally {
      _sending = false;
    }
  }

  Future<void> _closePickerWindow() =>
      DesktopUtilityWindowService.instance.closeCurrentWindow();

  Widget _rootSurface() => switch (widget.arguments.kind) {
    DesktopUtilityWindowKind.calls => const CallsView(showBackButton: false),
    DesktopUtilityWindowKind.savedMessages => ChatView(
      key: ValueKey(
        'desktop-utility-saved-${widget.arguments.accountSlot}-${widget.arguments.chatId}',
      ),
      chatId: widget.arguments.chatId!,
      title: widget.arguments.title,
      showBackButton: false,
      requestComposerFocusOnReady: true,
    ),
    DesktopUtilityWindowKind.files => SharedMediaView(
      chatId: 0,
      title: widget.arguments.title,
      initialTab: 1,
      displayTitle: AppStringKeys.searchTabFiles,
      showBackButton: false,
    ),
    DesktopUtilityWindowKind.stickerFinder =>
      const SettingsCloudSyncScope.outsideMenu(
        child: ChatStickerPacksView(showBackButton: false),
      ),
    DesktopUtilityWindowKind.videos => SharedMediaView(
      chatId: 0,
      title: widget.arguments.title,
      initialTab: 4,
      displayTitle: AppStringKeys.sharedMediaVideos,
      lockedTab: true,
      showBackButton: false,
    ),
    DesktopUtilityWindowKind.search => SearchView(
      initialQuery: widget.arguments.initialQuery ?? '',
      initialTab: SearchTab.values
          .asNameMap()[widget.arguments.initialSearchTab],
      showBackButton: false,
    ),
    DesktopUtilityWindowKind.editProfile =>
      const SettingsCloudSyncScope.outsideMenu(
        child: EditProfileView(showBackButton: false),
      ),
    DesktopUtilityWindowKind.businessProfile =>
      const SettingsCloudSyncScope.outsideMenu(child: BusinessSettingsView()),
    DesktopUtilityWindowKind.settings => SettingsCloudSyncScope(
      allow: true,
      child: SettingsView(
        showBackButton: false,
        allowSessionLifecycleActions: false,
        initialCategoryId: widget.arguments.initialSettingsCategoryId,
      ),
    ),
    DesktopUtilityWindowKind.chatInfo => ChatInfoView(
      chatId: widget.arguments.chatId!,
      title: widget.arguments.title,
      showBackButton: false,
      accountUserId: widget.arguments.accountUserId,
    ),
    DesktopUtilityWindowKind.userProfile => ProfileDetailView(
      userId: widget.arguments.userId!,
      name: widget.arguments.title,
      showBackButton: false,
    ),
    DesktopUtilityWindowKind.audioPicker => AudioSearchView(
      showBackButton: false,
      onClose: _closePickerWindow,
      onSend: _sendSearchedAudio,
      onPickLocalInWindow: _pickAndSendLocalAudio,
    ),
    DesktopUtilityWindowKind.locationPicker => _DesktopLocationPickerRoot(
      onClose: _closePickerWindow,
      onSend: _sendPickedLocation,
    ),
    DesktopUtilityWindowKind.contactPicker => ContactSharePickerView(
      showBackButton: false,
      onClose: _closePickerWindow,
      onSelect: _sendPickedContact,
    ),
    DesktopUtilityWindowKind.pollComposer => _DesktopPollComposerRoot(
      viewModel: _pickerViewModel,
      onClose: _closePickerWindow,
      onSubmit: _sendPoll,
    ),
    DesktopUtilityWindowKind.checklistComposer => ChecklistComposerView(
      showBackButton: false,
      onClose: _closePickerWindow,
      onSubmit: _sendChecklist,
    ),
    DesktopUtilityWindowKind.scheduledMessages => ScheduledMessagesView(
      chatId: widget.arguments.chatId!,
      // No chatTitle: the window title says "Scheduled Messages", not the
      // chat's name, and read "Scheduled · Scheduled Messages".
      showBackButton: false,
    ),
    DesktopUtilityWindowKind.richTextComposer => _DesktopDraftUtilityRoot(
      loadDraft: _loadComposerDraft,
      builder: (draft) => RichTextComposerView(
        initialText: draft.text,
        initialEntities: draft.entities,
        title: AppStringKeys.composerRichTextMessageTitle,
        submitText: AppStringKeys.composerSend,
        showCloseAction: false,
        onClose: _closePickerWindow,
        onSubmit: _sendRichText,
      ),
    ),
    DesktopUtilityWindowKind.aiEditor => _DesktopDraftUtilityRoot(
      loadDraft: _loadAiEditorDraft,
      builder: (draft) => TelegramAiEditorView(
        service: _pickerViewModel.telegramAi,
        source: draft,
        showBackButton: false,
        onClose: _closePickerWindow,
        onSubmit: _applyAiDraft,
      ),
    ),
  };

  @override
  Widget build(BuildContext context) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: _auth),
      ChangeNotifierProvider.value(value: _accounts),
      ChangeNotifierProvider.value(value: _theme),
      ChangeNotifierProvider.value(value: _translation),
      ChangeNotifierProvider.value(value: _ai),
      ChangeNotifierProvider.value(value: PlaylistFolderVisibility.shared),
      ChangeNotifierProvider.value(value: _locale),
      ChangeNotifierProvider.value(value: _groupRemarks),
      ChangeNotifierProvider.value(value: _folderTags),
      ChangeNotifierProvider.value(value: _mithkaPro),
      ChangeNotifierProvider.value(value: _appIcons),
      ChangeNotifierProvider.value(value: _autoDownload),
      ChangeNotifierProvider.value(value: _developer),
      ChangeNotifierProvider.value(value: _performance),
      ChangeNotifierProvider.value(value: _safetyNotice),
      ChangeNotifierProvider.value(value: _sensitiveContent),
      ChangeNotifierProvider.value(value: _appLock),
      ChangeNotifierProvider.value(value: _calls),
    ],
    child: AnimatedBuilder(
      animation: Listenable.merge([_theme, _locale]),
      builder: (context, _) {
        final locale = _effectiveLocale();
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
            if (!desktopUtilityWindowHasUsableMetrics(media.size)) {
              return ColoredBox(color: currentTheme.scaffoldBackgroundColor);
            }
            return ScaledAppView(
              textScale: _theme.fontScale,
              interfaceScale: _theme.renderedInterfaceScale,
              child: appSurface,
            );
          },
          home: _rootSurface(),
        );
      },
    ),
  );
}

@visibleForTesting
bool desktopUtilityWindowHasUsableMetrics(Size size) =>
    size.width >= 320 && size.height >= 200;

class _DesktopPollComposerRoot extends StatefulWidget {
  const _DesktopPollComposerRoot({
    required this.viewModel,
    required this.onClose,
    required this.onSubmit,
  });

  final ChatViewModel viewModel;
  final Future<void> Function() onClose;
  final Future<void> Function(PollComposerResult result) onSubmit;

  @override
  State<_DesktopPollComposerRoot> createState() =>
      _DesktopPollComposerRootState();
}

class _DesktopPollComposerRootState extends State<_DesktopPollComposerRoot> {
  late final Future<int> _maximumOptions = widget.viewModel
      .pollAnswerCountMax();

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
    future: _maximumOptions,
    builder: (context, snapshot) {
      final maximumOptions = snapshot.data;
      if (maximumOptions == null) {
        return Scaffold(
          backgroundColor: context.colors.background,
          body: const Center(child: AppActivityIndicator(size: 24)),
        );
      }
      return PollComposerView(
        maxOptions: maximumOptions,
        showBackButton: false,
        onClose: widget.onClose,
        onSubmit: widget.onSubmit,
      );
    },
  );
}

class _DesktopDraftUtilityRoot extends StatefulWidget {
  const _DesktopDraftUtilityRoot({
    required this.loadDraft,
    required this.builder,
  });

  final Future<TelegramAiFormattedText> Function() loadDraft;
  final Widget Function(TelegramAiFormattedText draft) builder;

  @override
  State<_DesktopDraftUtilityRoot> createState() =>
      _DesktopDraftUtilityRootState();
}

class _DesktopDraftUtilityRootState extends State<_DesktopDraftUtilityRoot> {
  late Future<TelegramAiFormattedText> _draft = widget.loadDraft();

  @override
  Widget build(BuildContext context) => FutureBuilder<TelegramAiFormattedText>(
    future: _draft,
    builder: (context, snapshot) {
      final draft = snapshot.data;
      if (draft == null) {
        return Scaffold(
          backgroundColor: context.colors.background,
          body:
              snapshot.hasError &&
                  snapshot.connectionState == ConnectionState.done
              ? AppEmptyState.failed(
                  title: friendlyErrorText(snapshot.error!),
                  onRetry: () => setState(() {
                    _draft = widget.loadDraft();
                  }),
                )
              : const Center(child: AppActivityIndicator(size: 24)),
        );
      }
      return widget.builder(draft);
    },
  );
}

class _DesktopLocationPickerRoot extends StatefulWidget {
  const _DesktopLocationPickerRoot({
    required this.onSend,
    required this.onClose,
  });

  final Future<void> Function(LocationShareResult result) onSend;
  final Future<void> Function() onClose;

  @override
  State<_DesktopLocationPickerRoot> createState() =>
      _DesktopLocationPickerRootState();
}

class _DesktopLocationPickerRootState
    extends State<_DesktopLocationPickerRoot> {
  late final Future<LatLng> _initial = resolveLocationPickerStart();

  @override
  Widget build(BuildContext context) => FutureBuilder<LatLng>(
    future: _initial,
    builder: (context, snapshot) {
      final initial = snapshot.data;
      if (initial == null) {
        return Scaffold(
          backgroundColor: context.colors.background,
          body: const Center(child: AppActivityIndicator(size: 24)),
        );
      }
      return LocationPickerView(
        initial: initial,
        showBackButton: false,
        onClose: widget.onClose,
        onSend: widget.onSend,
      );
    },
  );
}
