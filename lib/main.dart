//
//  main.dart
//
//  MithkaApp entry point. Wires the controllers (AuthManager, ThemeController,
//  AccountStore, DrawerController) as providers, applies the adaptive theme +
//  themeMode, and keys the content on the active account so the whole tree
//  rebuilds for the newly active account. Port of the Swift `MithkaApp`.
//

import 'dart:async';
import 'dart:ui' as ui;

import 'package:cineplay/cineplay.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app_navigator.dart';
import 'app/app_performance_controller.dart';
import 'app/app_presence_controller.dart';
import 'app/app_version.dart';
import 'app/chat_deep_link_controller.dart';
import 'app/content_view.dart';
import 'app/deep_link_service.dart';
import 'app/desktop/desktop_chat_window.dart';
import 'app/desktop/desktop_hotkey_host.dart';
import 'app/desktop/desktop_image_preview_window.dart';
import 'app/desktop/desktop_mini_app_window.dart';
import 'app/desktop/desktop_mini_app_window_app.dart';
import 'app/desktop/desktop_remote_assist_bar.dart';
import 'app/desktop/desktop_utility_window.dart';
import 'app/desktop/desktop_video_window.dart';
import 'app/desktop/desktop_window_controls.dart';
import 'app/global_video_split_host.dart';
import 'app/handoff_service.dart';
import 'app/horizontal_safe_viewport.dart';
import 'app/render_failure_card.dart';
import 'app/scaled_app_view.dart';
import 'app/telemetry_config.dart';
import 'app/video_window_telemetry.dart';
import 'auth/account_notices.dart';
import 'auth/account_store.dart';
import 'auth/auth_manager.dart';
import 'call/call_manager.dart';
import 'call/call_overlay_host.dart';
import 'call/desktop_call_host.dart';
import 'call/remote_assist/remote_assist_controller.dart';
import 'chat/admin/group_remark_controller.dart';
import 'chat/chat_view.dart';
import 'chat/chat_view_model.dart';
import 'chat/composer/composer_panel_metrics.dart';
import 'chat/favorite_sticker_store.dart';
import 'chat/group_scheduled_deletion.dart';
import 'chat/links_search/link_preview_fixer.dart';
import 'chat/media/music_player_controller.dart';
import 'chat/messages/gift_tint.dart';
import 'chat/stickers/animated_sticker_view.dart';
import 'chats/chat_folder_tag_controller.dart';
import 'chats/folder_muted_badge_store.dart';
import 'chats/local_folder_order_store.dart';
import 'chats/local_pin_store.dart';
import 'chats/playlist_folder_visibility.dart';
import 'components/app_actions.dart';
import 'components/drawer_controller.dart' as dc;
import 'config/build_flags.dart';
import 'history/message_history_settings.dart';
import 'history/message_history_store.dart';
import 'l10n/app_locale_controller.dart';
import 'l10n/app_localizations.dart';
import 'media/video_codecs.dart';
import 'media/video_playback_reporting.dart';
import 'media/video_view_compatibility.dart';
import 'notifications/in_app_notification_banner.dart';
import 'notifications/notification_controller.dart';
import 'notifications/notification_preferences.dart';
import 'notifications/push_device_registrar.dart';
import 'platform/app_haptics.dart';
import 'platform/application_exit_coordinator.dart';
import 'platform/desktop_audio_backend.dart';
import 'platform/firebase_configuration.dart';
import 'platform/network_change_monitor.dart';
import 'platform/ohos_support.dart';
import 'platform/process_engine.dart';
import 'platform/system_ui.dart';
import 'platform/windows_appearance.dart';
import 'pro/mithka_pro_service.dart';
import 'security/local_app_lock_controller.dart';
import 'security/local_app_lock_views.dart';
import 'settings/ai_translation/ai_settings_controller.dart';
import 'settings/ai_translation/translation_controller.dart';
import 'settings/appearance/app_icon_controller.dart';
import 'settings/business/business_service.dart';
import 'settings/desktop_hotkey_controller.dart';
import 'settings/developer_mode_controller.dart';
import 'settings/downloads_storage/auto_download_media_controller.dart';
import 'settings/local_premium.dart';
import 'settings/privacy_security/blocked_user_service.dart';
import 'settings/privacy_security/country_message_filter.dart';
import 'settings/privacy_security/filter_rule_pack_store.dart';
import 'settings/privacy_security/ghost_mode_controller.dart';
import 'settings/privacy_security/hidden_sender_store.dart';
import 'settings/privacy_security/keyword_blocker.dart';
import 'settings/privacy_security/message_filter_settings.dart';
import 'settings/privacy_security/safety_notice_controller.dart';
import 'settings/privacy_security/sensitive_content_controller.dart';
import 'settings/profile_account/account_backup_gateway.dart';
import 'tdlib/forum_topic_index.dart';
import 'tdlib/td_client.dart';
import 'theme/app_motion.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';

/// The language saved in the picker, or null for "follow the system".
///
/// Read-only: a legacy `zh-Hant` resolves as it will after migration, but only
/// the main window's [AppLocaleController] writes the migrated tag back.
Locale? _savedAppLocale(SharedPreferences? prefs) =>
    prefs == null ? null : AppLocaleController.storedLocale(prefs);

/// Loads the locale catalogue before the first frame.
///
/// Strings come from assets now, so every entry point — the app and each
/// desktop child window — has to await this or its early widgets render bare
/// keys. [appLocale] is the window's app language when the entry point knows
/// it; without it the window follows the system language.
Future<void> _preloadLocaleCatalogue(Locale? appLocale) {
  WidgetsFlutterBinding.ensureInitialized();
  final locale = appLocale ?? ui.PlatformDispatcher.instance.locale;
  AppStrings.setLocale(locale);
  return AppStrings.ensureLoaded(locale);
}

/// The preferences store, or null when this engine cannot reach it: a video
/// window must still open, in the system language.
Future<SharedPreferences?> _optionalPreferences() async {
  try {
    return await SharedPreferences.getInstance();
  } on Object catch (error) {
    debugPrint('Preferences unavailable in this window: $error');
    return null;
  }
}

Future<void> main(List<String> arguments) async {
  installVideoCodecs();
  if (supportsDesktopVideoWindows) {
    final videoArguments = await CineplayDesktopWindows.initialize(arguments);
    if (videoArguments != null) {
      // The player's chrome follows the app language like every other window.
      final appLocale = _savedAppLocale(await _optionalPreferences());
      await _preloadLocaleCatalogue(appLocale);
      await initializeVideoWindowTelemetry();
      runApp(
        DesktopVideoWindowApp(arguments: videoArguments, appLocale: appLocale),
      );
      return;
    }
    final miniAppArguments =
        DesktopMiniAppWindowArguments.tryParseLaunchArguments(arguments);
    if (miniAppArguments != null) {
      configureAppImageCache();
      final launch = await DesktopMiniAppWindowService.instance
          .configureChildProxy(miniAppArguments);
      final prefs = await SharedPreferences.getInstance();
      await Future.wait<void>([
        _preloadLocaleCatalogue(_savedAppLocale(prefs)),
        ThemeController.preloadCachedEmojiFont(prefs),
      ]);
      runApp(DesktopMiniAppWindowApp(launch: launch, prefs: prefs));
      return;
    }
    final imageArguments =
        DesktopImagePreviewWindowArguments.tryParseLaunchArguments(arguments);
    if (imageArguments != null) {
      configureAppImageCache();
      await _preloadLocaleCatalogue(
        AppLocalizations.localeFromTag(imageArguments.localeTag),
      );
      runApp(DesktopImagePreviewWindowApp(arguments: imageArguments));
      return;
    }
    final assistBar = RemoteAssistBarState.tryParseLaunchArguments(arguments);
    if (assistBar != null) {
      await _preloadLocaleCatalogue(
        AppLocalizations.localeFromTag(assistBar.localeTag),
      );
      runApp(DesktopRemoteAssistBarApp(initial: assistBar));
      return;
    }
    await WindowsAppearance.shared.initialize();
    final utilityArguments =
        DesktopUtilityWindowArguments.tryParseLaunchArguments(arguments);
    if (utilityArguments != null) {
      configureAppImageCache();
      await DesktopUtilityWindowService.instance.configureChildProxy(
        utilityArguments,
      );
      final prefs = await SharedPreferences.getInstance();
      DesktopHotkeyController.initializeShared(prefs, replace: true);
      await Future.wait<void>([
        _preloadLocaleCatalogue(_savedAppLocale(prefs)),
        ThemeController.preloadCachedEmojiFont(prefs),
      ]);
      runApp(
        WindowsAppearance.shared.wrap(
          DesktopUtilityWindowApp(arguments: utilityArguments, prefs: prefs),
        ),
      );
      return;
    }
    final chatArguments = DesktopChatWindowArguments.tryParseLaunchArguments(
      arguments,
    );
    if (chatArguments != null) {
      configureAppImageCache();
      await DesktopChatWindowService.instance.configureChildProxy(
        chatArguments,
      );
      final prefs = await SharedPreferences.getInstance();
      await Future.wait<void>([
        _preloadLocaleCatalogue(_savedAppLocale(prefs)),
        ThemeController.preloadCachedEmojiFont(prefs),
      ]);
      runApp(
        WindowsAppearance.shared.wrap(
          DesktopChatWindowApp(arguments: chatArguments, prefs: prefs),
        ),
      );
      return;
    }
    await configurePrimaryDesktopWindowChrome();
  }
  if (!sentryEnabled) {
    WidgetsFlutterBinding.ensureInitialized();
    configureAppImageCache();
    await _bootstrapAndRunApp();
    return;
  }

  // Let Sentry install its frame-aware WidgetsBinding before app code creates
  // the ordinary binding. This is required for slow/frozen-frame measurements.
  await SentryFlutter.init(
    _configureSentry,
    appRunner: () async {
      configureAppImageCache();
      await _bootstrapAndRunApp();
    },
  );
}

Future<void> _bootstrapAndRunApp() async {
  // Backstop for the one thing that can abort the whole process: a second
  // FlutterEngine in this process. TDLib's receive lock is a process-wide
  // native static, and the engine that owned it cannot release it after its VM
  // is destroyed, so the newcomer's first `td_receive` hits
  //   [Client.cpp:285] Receive must not be called simultaneously...
  // Native already turns a duplicate launch into `onNewIntent` on the live
  // instance; this closes the window before it does, and covers every launch
  // path (deep links, shares, launcher aliases, recents entries).
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    final engine = await processEngineState();
    if (engine.hasLiveSiblingEngine) {
      // A configuration change creates this engine before the old Activity's
      // onDestroy returns; give that beat a moment before deciding.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if ((await processEngineState()).hasLiveSiblingEngine) {
        await SystemNavigator.pop();
        return;
      }
    }
  }
  // Register before AuthManager starts TDLib. Flutter's macOS delegate waits
  // for this cancelable exit response, so even a very early Quit drains native
  // clients before AppKit unloads libtdjson.
  try {
    await ApplicationExitCoordinator.install().timeout(
      const Duration(seconds: 5),
    );
  } catch (error) {
    // A broken lifecycle channel must not prevent Flutter from presenting the
    // login screen. The native bridge still has a mandatory-exit fallback.
    debugPrint('Application exit coordination unavailable at startup: $error');
  }
  GoogleFonts.config.allowRuntimeFetching = true;
  // Bring TDLib up first: session restore is the longest serial chain in a
  // launch, and nothing below depends on it — the widget tree attaches to
  // AuthManager's stream whenever it is ready.
  AccountNotices.shared.start();
  final auth = AuthManager()..start();
  // Seed the version Telegram's Devices screen shows. PackageInfo is a
  // platform-channel read, so it cannot block the launch: TDLib boots with
  // the legacy placeholder and every later setTdlibParameters (login, slot
  // restore, hot restart) carries the real value.
  unawaited(
    AppVersion.load().then((version) {
      TdClient.applicationVersionProvider = () =>
          version.version.isNotEmpty ? version.version : '1.0';
    }),
  );
  registerOhosDartPluginFallbacks();
  // flutter_sound has no Windows/Linux/macOS native player; answer it with the
  // media engine the desktop already bundles for video, or nothing plays.
  registerDesktopAudioPlayerFallback();
  final isMobile = isMobilePlatform;
  if (isMobile) {
    // Let iPhone and iPad follow every physical orientation. Desktop windows
    // have no orientation/system bars — skip both platform-channel round
    // trips there. Nothing below reads the reply, and it only lands once the
    // Activity has processed it, so it must not sit on the chain to runApp.
    unawaited(
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    // Draw under transparent status / navigation bars (edge-to-edge).
    configureImmersiveSystemUI();
  }
  // Neither of these reads the preferences, so their platform round trips
  // (the lock's keystore read is the slow one on Android) start now instead
  // of queueing behind the preferences load.
  final appLockReady = LocalAppLockController.shared.initialize();
  final videoViewTypeReady = initializeCompatibleVideoViewType();
  final prefs = await SharedPreferences.getInstance();
  // These must land before the first frame — the catalogue or early widgets
  // render bare keys, the lock or the chat list flashes before the gate, and
  // video surfaces must be selected before any controller is created. Their
  // platform and asset reads are independent, so they overlap.
  await Future.wait<void>([
    _preloadLocaleCatalogue(_savedAppLocale(prefs)),
    appLockReady,
    ThemeController.preloadCachedEmojiFont(prefs),
    videoViewTypeReady,
  ]);
  ComposerPanelKeyboardMetrics.instance.initialize(prefs);
  DesktopHotkeyController.initializeShared(prefs, replace: true);
  KeywordBlocker.shared.initialize(prefs);
  if (allowTelegramTosViolations) {
    FilterRulePackStore.shared.initialize(prefs);
    MessageFilterSettings.shared.initialize(prefs);
  }
  LinkPreviewFixer.shared.initialize(prefs);
  HiddenSenderStore.shared.initialize(prefs);
  AppHaptics.shared.initialize(prefs);
  CountryMessageFilter.shared.initialize(prefs);
  // Compile-time gated: reads persisted ghost-mode prefs and pushes the
  // `online` TDLib option only in opted-in self-built binaries.
  if (allowTelegramTosViolations) {
    GhostModeController.shared.initialize(prefs);
  }
  // Ordinary presence: online in the foreground, offline in the background.
  // After the ghost controller so an opted-in hold is seen from the start.
  AppPresenceController.shared.start();
  unawaited(SensitiveContentController.shared.initialize());
  MusicPlayerController.shared.initialize(prefs);
  GiftTintCache.shared.initialize(prefs);
  // The topic index is cached on disk so a bot forum's tabs and transcripts
  // stay reachable after an offline restart (getForumTopics needs the network).
  ForumTopicIndex.shared.initialize(prefs);
  PlaylistFolderVisibility.shared.initialize(prefs);
  FolderMutedBadgeStore.shared.initialize(prefs);
  // Telegram §1.4 exception: the deleted/edited message mirror exists only in
  // opted-in self-builds — with the flag off nothing is subscribed, read or
  // written, and old saved state stays inert.
  if (allowTelegramTosViolations) {
    MessageHistorySettings.shared.initialize(prefs);
    LocalPremium.shared.initialize(prefs);
    LocalFolderOrderStore.shared.initialize(prefs);
    MessageHistoryStore.shared.initialize(prefs);
    unawaited(MessageHistoryStore.shared.ensureLoaded());
    MessageHistoryStore.shared.startObserving();
  }
  // Device-only pins beyond the server cap live in this build's own
  // preferences; the store is inert (and reads nothing) until its switch is
  // turned on.
  LocalPinStore.shared.initialize(prefs);
  // Same shape for sticker favorites beyond the server cap.
  FavoriteStickerStore.shared.initialize(prefs);
  // Client-side auto-delete for groups without a server-side timer; reloads
  // whatever became due while the app was not running.
  GroupScheduledDeletionController.shared.initialize(prefs);
  // Preload Telegram blocked-user list so chat filters have data right away.
  unawaited(BlockedUserService.shared.loadBlockedUsers());
  // A dropped Wi-Fi or VPN leaves TDLib holding a dead socket; the monitor
  // re-asserts its network type on every interface change so the client dials
  // again instead of sitting "connecting" until the next launch.
  NetworkChangeMonitor.shared.start();
  // Firebase + analytics + Sentry tags are several platform-channel round
  // trips that nothing in the widget tree depends on. Firebase's own init runs
  // on the calling platform thread, so hold it until the scheduler is idle
  // instead of letting it contend with the channel traffic launch needs.
  unawaited(
    SchedulerBinding.instance.scheduleTask<void>(_initTelemetry, Priority.idle),
  );
  final app = MithkaApp(prefs: prefs, auth: auth);
  _runAppWithNonFatalGoogleFonts(app);
}

Future<void> _initTelemetry() async {
  final version = AppVersion.load();
  try {
    // Two unrelated platform channels — awaiting them in turn costs an extra
    // round trip on a platform thread that launch is already contending for.
    final (hasFirebaseConfiguration, appVersion) = await (
      FirebaseConfiguration.isAvailable,
      version,
    ).wait;
    if (hasFirebaseConfiguration) {
      // Do not pass DefaultFirebaseOptions here. On Android the build's
      // google-services.json has already created the [DEFAULT] FirebaseApp
      // through FirebaseInitProvider; initializing again with the hardcoded
      // FlutterFire options throws "FirebaseApp name [DEFAULT] already
      // exists", which used to abort this whole telemetry block. Omitting the
      // options makes FlutterFire adopt the native app (and its project) and
      // keeps push registration on the same project as the FCM receiver.
      await Firebase.initializeApp();
      await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(true);
      final parameters = {
        ...appVersion.analyticsParameters,
        'app_platform': defaultTargetPlatform.name,
      };
      await FirebaseAnalytics.instance.setDefaultEventParameters(parameters);
      await FirebaseAnalytics.instance.logAppOpen(parameters: parameters);
    } else {
      debugPrint('Firebase configuration not found; analytics disabled');
    }
  } catch (_) {
    // A missing Analytics plugin must not also lose the Sentry release tags.
    debugPrint('Firebase analytics initialization failed');
  }
  if (!sentryEnabled) return;
  try {
    final appVersion = await version;
    await Sentry.configureScope((scope) async {
      await scope.setTag('app.version', appVersion.version);
      await scope.setTag('app.build_number', appVersion.buildNumber);
      await scope.setTag('git.commit', appVersion.commit);
    });
  } catch (_) {
    debugPrint('Sentry release tagging failed');
  }
}

void _configureSentry(SentryFlutterOptions options) {
  options.dsn = sentryDsn;
  options.environment = sentryEnvironment;
  // Let SentryFlutter derive bundle-id@version+build so Dart events share the
  // same release as native iOS crash reports. The git SHA remains a tag.
  options.navigatorKey = appNavigatorKey;
  options.sendDefaultPii = false;
  options.tracesSampleRate = sentryTracesSampleRate;
  options.maxBreadcrumbs = 200;
  options.beforeSend = (event, hint) => _isGoogleFontLoadFailure(event)
      ? null
      : sanitizeVideoPlaybackEvent(event);
}

bool _isGoogleFontLoadFailure(SentryEvent event) {
  final parts = <String>[
    event.throwable?.toString() ?? '',
    event.message?.formatted ?? '',
    event.message?.template ?? '',
    for (final exception in event.exceptions ?? const [])
      '${exception.type ?? ''} ${exception.value ?? ''}',
  ];
  return _isGoogleFontLoadFailureText(parts.join('\n'));
}

void _runAppWithNonFatalGoogleFonts(Widget app) {
  // A widget that throws during build paints an unlabelled grey box in
  // release; name the failure instead so a report carries the exception.
  installRenderFailureCard();
  final previousFlutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (_isGoogleFontLoadFailureText(details.exceptionAsString())) return;
    previousFlutterOnError?.call(details);
  };

  final previousPlatformOnError = ui.PlatformDispatcher.instance.onError;
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    if (_isGoogleFontLoadFailureText(error.toString())) return true;
    return previousPlatformOnError?.call(error, stack) ?? false;
  };

  runApp(WindowsAppearance.shared.wrap(app));
}

bool _isGoogleFontLoadFailureText(String value) {
  final text = value.toLowerCase();
  final isGoogleFonts =
      text.contains('google_fonts') ||
      text.contains('googlefonts') ||
      text.contains('fonts.gstatic.com') ||
      text.contains('fonts.googleapis.com');
  if (!isGoogleFonts) return false;
  return text.contains('failed to load font') ||
      text.contains('unable to load font') ||
      text.contains('handshakeexception') ||
      text.contains('socketexception') ||
      text.contains('clientexception');
}

typedef _MithkaAppConsumer =
    Consumer3<ThemeController, AccountStore, AppLocaleController>;

class MithkaApp extends StatefulWidget {
  const MithkaApp({super.key, required this.prefs, this.auth});
  final SharedPreferences prefs;

  /// Bootstrap-started AuthManager, so TDLib session restore runs in
  /// parallel with the first build instead of after it.
  final AuthManager? auth;

  @override
  State<MithkaApp> createState() => _MithkaAppState();
}

class _MithkaAppState extends State<MithkaApp> with WidgetsBindingObserver {
  late final AuthManager _auth = widget.auth ?? AuthManager();
  late final AccountStore _accounts = AccountStore(widget.prefs);
  late final MithkaProService _mithkaPro = MithkaProService.shared;
  late ThemeController _theme = ThemeController(
    widget.prefs,
    initialAccountSlot: _accounts.activeSlot,
    initialAccountUserId: _accounts.activeUserId,
  );
  late TranslationController _translation = TranslationController(widget.prefs);
  late AiSettingsController _ai = AiSettingsController(widget.prefs);
  late bool _lastShowComposerAiButton;
  late AppLocaleController _locale = AppLocaleController(widget.prefs);
  late final dc.DrawerController _drawer = dc.DrawerController();
  late final ChatDeepLinkController _chatDeepLinks =
      ChatDeepLinkController.shared;
  late final GroupRemarkController _groupRemarks = GroupRemarkController(
    widget.prefs,
    initialAccountUserId: _accounts.activeUserId,
  );
  late final ChatFolderTagController _folderTags = ChatFolderTagController(
    widget.prefs,
  );
  late AppIconController _appIcons = AppIconController(
    widget.prefs,
    proService: _mithkaPro,
  );
  late final AutoDownloadMediaController _autoDownload =
      AutoDownloadMediaController.shared;
  late DeveloperModeController _developer = DeveloperModeController(
    widget.prefs,
  );
  late AppPerformanceController _performance = AppPerformanceController(
    widget.prefs,
    memoryTrimmers: [clearChatMemoryCaches, clearAnimatedStickerMemoryCache],
  );
  late SafetyNoticeController _safetyNotice = SafetyNoticeController(
    widget.prefs,
  );
  late final SensitiveContentController _sensitiveContent =
      SensitiveContentController.shared;
  late final LocalAppLockController _appLock = LocalAppLockController.shared;
  late final CallManager _calls = CallManager()..start();
  late final DesktopCallHost? _callHost = DesktopCallHost.create(
    calls: _calls,
    localeTag: () => (_locale.locale ?? ui.PlatformDispatcher.instance.locale)
        .toLanguageTag(),
    isDark: () => _theme.effectiveBrightness == Brightness.dark,
    accountUserIdForSlot: _accountUserIdForSlot,
  );
  bool _desktopSettingsReloading = false;
  bool _desktopSettingsReloadQueued = false;

  /// Whether the app has actually been in the background since the last
  /// resume. Starts true so the first resume of a session still refreshes.
  bool _wasBackgrounded = true;

  @override
  void initState() {
    super.initState();
    MusicPlayerController.shared.setActiveAccountSlot(_accounts.activeSlot);
    if (allowTelegramTosViolations) {
      ChatViewModel.accountSummaryProvider = _accounts.summaryForSlot;
    }
    WidgetsBinding.instance.addObserver(this);
    _performance.start();
    _accounts.addListener(_handleActiveAccountChange);
    _theme.addListener(_handleThemePreferencesChange);
    WindowsAppearance.shared.addListener(_syncWindowBrightness);
    _lastShowComposerAiButton = _ai.showComposerAiButton;
    _ai.addListener(_handleAiPreferencesChange);
    HiddenSenderStore.shared.addListener(_handleHiddenSendersChange);
    BusinessQuickReplyService.shared.startPreloading(
      enabled: _theme.quickRepliesEnabled,
    );
    // FontLoader.load registers a multi-MB colour font on the UI thread and
    // invalidates the font collection, forcing a re-layout of every laid-out
    // string. Text renders with the platform emoji fallback until it lands,
    // so it waits for a gap in the scheduler instead of the launch frames.
    unawaited(
      SchedulerBinding.instance.scheduleTask<void>(
        // The selected emoji font is usually cached and loads in one file
        // read; on a fresh install this is also where the default Apple
        // font downloads (45 MB, off the launch frames). Registering a
        // colour font is a UI-thread cost that must never ride the launch
        // frames.
        () async {
          await _theme.loadSelectedEmojiFontIfAvailable();
        },
        Priority.idle,
      ),
    );
    _autoDownload.initialize(widget.prefs);
    _auth.start();
    DeepLinkService.shared.start(auth: _auth, appLock: _appLock);
    HandoffService.shared.start(
      accounts: _accounts,
      auth: _auth,
      appLock: _appLock,
    );
    DesktopMiniAppWindowService.instance.attachMainProxy();
    DesktopChatWindowService.instance.attachMainProxy(
      accountUserIdForSlot: _accountUserIdForSlot,
    );
    DesktopUtilityWindowService.instance.attachMainProxy(
      onSettingsChanged: _reloadDesktopSettings,
      onAccountBackup: answerAccountBackupRequest,
      accountUserIdForSlot: _accountUserIdForSlot,
    );
    _callHost?.start();
    unawaited(_ai.initialize());
    // Binding the store and querying its catalogue is platform + network work
    // that nothing on the launch path reads — the paywall re-initializes it
    // itself if it opens first.
    unawaited(
      SchedulerBinding.instance.scheduleTask<void>(
        _mithkaPro.initialize,
        Priority.idle,
      ),
    );
    unawaited(_appIcons.initialize());
    unawaited(_folderTags.refresh());
    unawaited(_accounts.recoverPendingAddOnStartup(_auth));
    NotificationController.shared.start(widget.prefs);
    // An iOS registerForRemoteNotifications round trip that nothing observes
    // during launch.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => PushDeviceRegistrar.shared.start(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _performance.dispose();
    _accounts.removeListener(_handleActiveAccountChange);
    _theme.removeListener(_handleThemePreferencesChange);
    WindowsAppearance.shared.removeListener(_syncWindowBrightness);
    _ai.removeListener(_handleAiPreferencesChange);
    HiddenSenderStore.shared.removeListener(_handleHiddenSendersChange);
    _groupRemarks.dispose();
    _folderTags.dispose();
    DesktopMiniAppWindowService.instance.detachMainProxy();
    DesktopChatWindowService.instance.detachMainProxy();
    DesktopUtilityWindowService.instance.detachMainProxy();
    unawaited(HandoffService.shared.stop());
    _callHost?.dispose();
    _calls.dispose();
    super.dispose();
  }

  void _handleActiveAccountChange() {
    MusicPlayerController.shared.setActiveAccountSlot(_accounts.activeSlot);
    _groupRemarks.setActiveAccountUserId(_accounts.activeUserId);
    FavoriteStickerStore.shared.setActiveAccountUserId(_accounts.activeUserId);
    unawaited(_folderTags.refresh());
    _theme.setActiveAccountSlot(
      _accounts.activeSlot,
      userId: _accounts.activeUserId,
    );
    DesktopMiniAppWindowService.instance.notifyAccountIdentityChanged();
    DesktopChatWindowService.instance.notifyAccountIdentityChanged();
    DesktopUtilityWindowService.instance.notifyAccountIdentityChanged();
  }

  int? _accountUserIdForSlot(int slot) {
    for (final account in _accounts.summaries) {
      if (account.slot == slot) return account.userId;
    }
    return null;
  }

  /// Hidden members changed here, or a child window asked this one to
  /// re-read them: every other window re-reads them too.
  void _handleHiddenSendersChange() {
    unawaited(DesktopChatWindowService.instance.notifyPresentationChanged());
  }

  void _handleAiPreferencesChange() {
    final showButton = _ai.showComposerAiButton;
    if (_lastShowComposerAiButton == showButton) return;
    _lastShowComposerAiButton = showButton;
    unawaited(DesktopChatWindowService.instance.notifyPresentationChanged());
  }

  void _handleThemePreferencesChange() {
    BusinessQuickReplyService.shared.setPreloadingEnabled(
      _theme.quickRepliesEnabled,
    );
    unawaited(
      DesktopImagePreviewWindowService.instance.broadcastBrightness(
        _resolvedDesktopDark,
      ),
    );
    unawaited(DesktopChatWindowService.instance.notifyPresentationChanged());
  }

  bool get _resolvedDesktopDark =>
      _theme.effectiveBrightness == Brightness.dark;

  Future<void> _reloadDesktopSettings() async {
    if (_desktopSettingsReloading) {
      _desktopSettingsReloadQueued = true;
      return;
    }
    _desktopSettingsReloading = true;
    try {
      do {
        _desktopSettingsReloadQueued = false;
        await widget.prefs.reload();
        await DesktopHotkeyController.shared.reload();
        FolderMutedBadgeStore.shared.initialize(widget.prefs);
        NotificationPreferences.shared.initialize(widget.prefs);
        if (!mounted) return;

        final previousTheme = _theme;
        final previousTranslation = _translation;
        final previousAi = _ai;
        final previousLocale = _locale;
        final previousAppIcons = _appIcons;
        final previousDeveloper = _developer;
        final previousPerformance = _performance;
        final previousSafetyNotice = _safetyNotice;

        final nextTheme = ThemeController(
          widget.prefs,
          initialAccountSlot: _accounts.activeSlot,
          initialAccountUserId: _accounts.activeUserId,
        );
        final nextTranslation = TranslationController(widget.prefs);
        final nextAi = AiSettingsController(widget.prefs);
        final nextLocale = AppLocaleController(widget.prefs);
        final nextAppIcons = AppIconController(
          widget.prefs,
          proService: _mithkaPro,
        );
        final nextDeveloper = DeveloperModeController(widget.prefs);
        final nextPerformance = AppPerformanceController(
          widget.prefs,
          memoryTrimmers: [
            clearChatMemoryCaches,
            clearAnimatedStickerMemoryCache,
          ],
        )..start();
        final nextSafetyNotice = SafetyNoticeController(widget.prefs);

        previousAi.removeListener(_handleAiPreferencesChange);
        _lastShowComposerAiButton = nextAi.showComposerAiButton;
        nextAi.addListener(_handleAiPreferencesChange);
        previousTheme.removeListener(_handleThemePreferencesChange);
        nextTheme.addListener(_handleThemePreferencesChange);
        BusinessQuickReplyService.shared.setPreloadingEnabled(
          nextTheme.quickRepliesEnabled,
        );
        unawaited(
          SchedulerBinding.instance.scheduleTask<void>(
            nextTheme.loadSelectedEmojiFontIfAvailable,
            Priority.idle,
          ),
        );

        _autoDownload.initialize(widget.prefs);
        KeywordBlocker.shared.initialize(widget.prefs);
        if (allowTelegramTosViolations) {
          FilterRulePackStore.shared.initialize(widget.prefs);
          MessageFilterSettings.shared.initialize(widget.prefs);
        }
        HiddenSenderStore.shared.initialize(widget.prefs);
        CountryMessageFilter.shared.initialize(widget.prefs);
        LinkPreviewFixer.shared.initialize(widget.prefs);
        PlaylistFolderVisibility.shared.initialize(widget.prefs);
        LocalPinStore.shared.syncSwitch(widget.prefs);
        FavoriteStickerStore.shared.syncSwitch(widget.prefs);
        GroupScheduledDeletionController.shared.initialize(widget.prefs);
        if (allowTelegramTosViolations) {
          GhostModeController.shared.initialize(widget.prefs);
          MessageHistorySettings.shared.initialize(widget.prefs);
        }
        MusicPlayerController.shared.initialize(widget.prefs);
        BlockedUserService.shared.enabled = nextTheme.hideBlockedUserMessages;
        if (nextTheme.hideBlockedUserMessages) {
          unawaited(BlockedUserService.shared.loadBlockedUsers());
        }
        unawaited(_appLock.reloadFromStorage());
        unawaited(_mithkaPro.refresh());
        unawaited(nextAi.initialize());
        unawaited(nextAppIcons.initialize());

        setState(() {
          _theme = nextTheme;
          _translation = nextTranslation;
          _ai = nextAi;
          _locale = nextLocale;
          _appIcons = nextAppIcons;
          _developer = nextDeveloper;
          _performance = nextPerformance;
          _safetyNotice = nextSafetyNotice;
        });
        unawaited(
          DesktopImagePreviewWindowService.instance.broadcastBrightness(
            _resolvedDesktopDark,
          ),
        );
        unawaited(
          DesktopChatWindowService.instance.notifyPresentationChanged(),
        );

        WidgetsBinding.instance.addPostFrameCallback((_) {
          previousPerformance.dispose();
          previousAppIcons.dispose();
          previousDeveloper.dispose();
          previousSafetyNotice.dispose();
          previousLocale.dispose();
          previousAi.dispose();
          previousTranslation.dispose();
          previousTheme.dispose();
        });
      } while (_desktopSettingsReloadQueued && mounted);
    } finally {
      _desktopSettingsReloading = false;
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    _theme.syncTypographyLocale(
      appLocale: _locale.locale,
      systemLocale: locales?.isNotEmpty == true
          ? locales!.first
          : ui.PlatformDispatcher.instance.locale,
    );
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    if (WindowsAppearance.shared.value == null) _syncWindowBrightness();
  }

  void _syncWindowBrightness() {
    if (_theme.mode != AppearanceMode.system) return;
    unawaited(
      DesktopImagePreviewWindowService.instance.broadcastBrightness(
        _resolvedDesktopDark,
      ),
    );
    unawaited(DesktopChatWindowService.instance.notifyPresentationChanged());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLock.handleLifecycleState(state);
    if (state != AppLifecycleState.resumed) {
      // `inactive` on its own is a Control Center glance, the notification
      // shade or a permission sheet — the app never actually left.
      if (state != AppLifecycleState.inactive) {
        _wasBackgrounded = true;
        _mithkaPro.invalidateEntitlement();
      }
      return;
    }
    TdClient.shared.restartReceiveIsolate();
    // Refreshing per glance is a store network round trip for an entitlement
    // that cannot have moved; purchases arrive through the gateway's own
    // transaction listener, never through this poll.
    if (!_wasBackgrounded) return;
    _wasBackgrounded = false;
    // Never coalesce resume authorization into a pre-background catalog load.
    // Its state response was invalidated and may still be suspended.
    unawaited(_mithkaPro.refreshEntitlement());
  }

  /// Last [_themeData] result per brightness, with the inputs it was built
  /// from. `ColorScheme.fromSeed` is uncached HCT colour science and both
  /// brightnesses are rebuilt on every ThemeController notification, almost
  /// all of which (a toggle, a slider step) change nothing the theme reads.
  final Map<Brightness, _ThemeDataMemo> _themeDataMemo = {};

  ThemeData _themeData(Brightness brightness, ThemeController theme) {
    final colors = theme.uiColorsFor(brightness);
    final families = theme.effectiveFontFamilyChain();
    final typographyLocale = theme.effectiveTypographyLocale;
    final fontCacheRevision = theme.fontCacheRevision;
    final seedColor = theme.usesCloudThemeForUi(brightness)
        ? colors.linkBlue
        : theme.brandColor;
    final memo = _themeDataMemo[brightness];
    if (memo != null &&
        memo.colors == colors &&
        memo.seedColor == seedColor &&
        memo.typographyLocale == typographyLocale &&
        memo.fontCacheRevision == fontCacheRevision &&
        listEquals(memo.families, families)) {
      return memo.data;
    }
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: families.isEmpty ? null : families.first,
      fontFamilyFallback: families.length > 1
          ? families.skip(1).toList()
          : null,
      scaffoldBackgroundColor: colors.background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: brightness,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: AppPageTransitionsBuilder(),
          TargetPlatform.macOS: AppPageTransitionsBuilder(),
          TargetPlatform.windows: AppPageTransitionsBuilder(),
        },
      ),
      extensions: [colors],
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
    );
    final data = theme.applyAppTypography(base);
    _themeDataMemo[brightness] = _ThemeDataMemo(
      colors: colors,
      families: families,
      seedColor: seedColor,
      typographyLocale: typographyLocale,
      fontCacheRevision: fontCacheRevision,
      data: data,
    );
    return data;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _auth),
        ChangeNotifierProvider.value(value: _theme),
        ChangeNotifierProvider.value(value: _translation),
        ChangeNotifierProvider.value(value: _ai),
        ChangeNotifierProvider.value(value: _locale),
        ChangeNotifierProvider.value(value: _accounts),
        ChangeNotifierProvider.value(value: _groupRemarks),
        ChangeNotifierProvider.value(value: _folderTags),
        ChangeNotifierProvider.value(value: _mithkaPro),
        ChangeNotifierProvider.value(value: _chatDeepLinks),
        ChangeNotifierProvider.value(value: _appIcons),
        ChangeNotifierProvider.value(value: _autoDownload),
        ChangeNotifierProvider.value(value: _developer),
        ChangeNotifierProvider.value(value: _performance),
        ChangeNotifierProvider.value(value: _safetyNotice),
        ChangeNotifierProvider.value(value: _sensitiveContent),
        ChangeNotifierProvider.value(value: _appLock),
        ChangeNotifierProvider.value(value: _calls),
        ListenableProvider<RemoteAssistController?>.value(
          value: _callHost?.assist,
        ),
        ChangeNotifierProvider<dc.DrawerController>.value(value: _drawer),
        ChangeNotifierProvider<PlaylistFolderVisibility>.value(
          value: PlaylistFolderVisibility.shared,
        ),
      ],
      child: _MithkaAppConsumer(
        builder: (context, theme, accounts, locale, _) {
          theme.syncTypographyLocale(
            appLocale: locale.locale,
            systemLocale: ui.PlatformDispatcher.instance.locale,
            notify: false,
          );
          return MaterialApp(
            actions: appActions,
            navigatorKey: appNavigatorKey,
            title: 'Mithka',
            debugShowCheckedModeBanner: false,
            // Null follows the system language, which is what
            // AppLocaleController stores for "follow system".
            locale: locale.locale,
            localeResolutionCallback: AppLocalizations.resolveForApp,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            navigatorObservers: _telemetryNavigatorObservers(),
            scrollBehavior: const AppScrollBehavior(),
            theme: _themeData(Brightness.light, theme),
            darkTheme: _themeData(Brightness.dark, theme),
            themeMode: theme.themeMode,
            // Apply the user's chosen font size app-wide (设置 › 外观 › 字体大小).
            builder: (context, child) {
              // Aspect-scoped: MediaQuery.of would re-run this whole closure on
              // every keyboard-inset and window-resize frame just to read
              // boldText.
              final boldText = MediaQuery.boldTextOf(context);
              final currentTheme = Theme.of(context);
              // An installed theme names its own on-accent ink; a colour the
              // user picked in 外观 has none, and derives one.
              final usesCloudTheme = theme.usesCloudThemeForUi(
                currentTheme.brightness,
              );
              AppTheme.applyBrand(
                usesCloudTheme ? context.colors.linkBlue : theme.brandColor,
                onAccent: usesCloudTheme ? context.colors.onAccent : null,
                brightness: currentTheme.brightness,
              );
              final themedChild = Theme(
                data: theme.applyAppTypography(
                  currentTheme,
                  boldText: boldText,
                ),
                // Cupertino-rooted screens (SearchView and friends) sit under no
                // text style of their own, so any Text that omits a decoration
                // inherits Flutter's yellow "unstyled" underline. A Material
                // ancestor would also fix it, but the app avoids Material
                // surfaces and only the text default is actually missing.
                child: DefaultTextStyle.merge(
                  style: const TextStyle(decoration: TextDecoration.none),
                  child: child ?? const SizedBox.shrink(),
                ),
              );
              final unlockedApp = Stack(
                children: [
                  Positioned.fill(
                    child: GlobalVideoSplitHost(
                      child: HorizontalSafeViewport(
                        sideNavigation: true,
                        child: themedChild,
                      ),
                    ),
                  ),
                  Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => const HorizontalSafeViewport(
                          child: Stack(children: [GlobalMusicPlayerOverlay()]),
                        ),
                      ),
                    ],
                  ),
                  Positioned.fill(
                    child: HorizontalSafeViewport(
                      child: InAppNotificationBannerHost(
                        controller: NotificationController.shared,
                      ),
                    ),
                  ),
                  const Positioned.fill(
                    child: HorizontalSafeViewport(
                      child: GlobalCallOverlayHost(),
                    ),
                  ),
                ],
              );
              final framedUnlockedApp = DesktopPrimaryWindowFrame(
                key: desktopPrimaryWindowIdentityKey(
                  accounts.activeSlot,
                  accounts.activeUserId,
                ),
                accountReady: context.watch<AuthManager>().step is AuthReady,
                child: unlockedApp,
              );
              final appLock = context.watch<LocalAppLockController>();
              final appChild = Stack(
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      excluding: appLock.locked,
                      // The gate fades away over the app; settling the app
                      // from a hair of over-scale gives the hand-off depth.
                      // It never scales below 1, so no edge is ever exposed.
                      child: AnimatedScale(
                        scale: appLock.locked ? 1.012 : 1,
                        duration: const Duration(milliseconds: 340),
                        curve: Curves.easeOutCubic,
                        child: framedUnlockedApp,
                      ),
                    ),
                  ),
                  const Positioned.fill(child: LocalAppLockGate()),
                ],
              );
              final hotkeyController = DesktopHotkeyController.shared;
              final hotkeyChild = DesktopHotkeyHost(
                controller: hotkeyController,
                enabled: !appLock.locked,
                child: DesktopPrimaryHotkeyBindings(
                  controller: hotkeyController,
                  child: appChild,
                ),
              );
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: systemUiOverlayStyleForSurface(context.colors.navBar),
                child: ScaledAppView(
                  textScale: theme.fontScale,
                  interfaceScale: theme.renderedInterfaceScale,
                  child: DefaultTextStyle(
                    style: theme.applyAppTextStyle(
                      AppTextStyle.body(context.colors.textPrimary),
                      boldText: boldText,
                    ),
                    child: ColoredBox(
                      color: context.colors.background,
                      child: hotkeyChild,
                    ),
                  ),
                ),
              );
            },
            // Rebuild the tree when the active account changes; the
            // identity key lives INSIDE ContentView's ready surface now, so
            // the auth gate (and its add-account crossfade) survives the
            // slot change instead of being torn down with this subtree.
            home: const ContentView(),
            // Root-navigator guard: system intents, deep links, and
            // notifications may push named routes this MaterialApp never
            // declares. Without onUnknownRoute, release strips the
            // assert in WidgetsAppState._onUnknownRoute and the null
            // check on `widget.onUnknownRoute` throws. Fall back to
            // ContentView instead of crashing.
            onUnknownRoute: (RouteSettings settings) => MaterialPageRoute<void>(
              builder: (_) => const ContentView(),
              settings: settings,
            ),
          );
        },
      ),
    );
  }
}

/// A built [ThemeData] together with everything [_MithkaAppState._themeData]
/// read to build it. Font scale and interface scale are deliberately absent:
/// they are applied downstream by `ScaledAppView`, never by the theme.
class _ThemeDataMemo {
  const _ThemeDataMemo({
    required this.colors,
    required this.families,
    required this.seedColor,
    required this.typographyLocale,
    required this.fontCacheRevision,
    required this.data,
  });

  final AppColors colors;
  final List<String> families;
  final Color seedColor;
  final Locale? typographyLocale;
  final int fontCacheRevision;
  final ThemeData data;
}

NavigatorObserver? _buildSentryNavigatorObserver() =>
    sentryEnabled ? SentryNavigatorObserver() : null;

final NavigatorObserver? _sentryNavigatorObserver =
    _buildSentryNavigatorObserver();

List<NavigatorObserver> _telemetryNavigatorObservers() {
  final observers = <NavigatorObserver>[?_sentryNavigatorObserver];
  try {
    if (Firebase.apps.isNotEmpty) {
      observers.add(
        FirebaseAnalyticsObserver(analytics: FirebaseAnalytics.instance),
      );
    }
  } catch (_) {
    // Sentry navigation breadcrumbs do not depend on Firebase availability.
  }
  return observers;
}
