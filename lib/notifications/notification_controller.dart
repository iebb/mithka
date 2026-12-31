//
//  notification_controller.dart
//
//  Local notifications driven by TDLib updates. This is not a push service:
//  it can notify while the Flutter/TDLib process is alive in the background,
//  but APNs/FCM would still be needed for killed-app delivery.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app/chat_deep_link_controller.dart';
import '../config/build_flags.dart';
import '../settings/privacy_security/country_chat_blocker.dart';
import '../settings/privacy_security/hidden_sender_store.dart';
import '../settings/privacy_security/keyword_blocker.dart';
import '../settings/privacy_security/message_filter_settings.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/saved_messages_identity.dart';
import 'ios_communication_notification.dart';
import 'notification_preferences.dart';
import 'notification_target.dart';
import 'scope_notification_settings.dart';
import 'system_notification_details.dart';

enum NotificationSurface { none, inApp, system }

@visibleForTesting
NotificationSurface notificationSurfaceFor({
  required AppLifecycleState lifecycleState,
  required bool inAppBannersEnabled,
  required bool systemNotificationsAvailable,
}) {
  if (lifecycleState == AppLifecycleState.resumed) {
    return inAppBannersEnabled
        ? NotificationSurface.inApp
        : NotificationSurface.none;
  }
  return systemNotificationsAvailable
      ? NotificationSurface.system
      : NotificationSurface.none;
}

@visibleForTesting
String notificationTitleForAccount({
  required String title,
  required bool isActiveAccount,
  String? targetAccountName,
}) {
  final accountName = targetAccountName?.trim();
  if (isActiveAccount || accountName == null || accountName.isEmpty) {
    return title;
  }
  return '$title → $accountName';
}

@visibleForTesting
TdFileRef? notificationChatPhotoFromChat(Map<String, dynamic> chat) =>
    TDParse.smallPhoto(chat.obj('photo'));

/// Incoming messages up to `last_read_inbox_message_id` are read, no matter
/// which device read them. TDLib replays the whole offline backlog as
/// `updateNewMessage` once it reconnects, so this marker is what keeps a
/// launch from announcing conversations the user already cleared elsewhere.
@visibleForTesting
bool notificationMessageIsRead({
  required int messageId,
  required int lastReadInboxMessageId,
}) => messageId <= lastReadInboxMessageId;

/// Whether a read boundary retires the notification posted for
/// [notifiedMessageId]. The read can land on another client; the boundary is
/// the only thing this account receives, so it has to decide for both.
@visibleForTesting
bool notificationReadCovers({
  required int notifiedMessageId,
  required int lastReadMessageId,
}) => notifiedMessageId > 0 && lastReadMessageId >= notifiedMessageId;

class InAppNotificationBannerData {
  const InAppNotificationBannerData({
    required this.target,
    required this.title,
    required this.body,
    required this.photo,
    required this.squarePhoto,
  });

  final NotificationTarget target;
  final String title;
  final String body;
  final TdFileRef? photo;
  final bool squarePhoto;

  String get key => '${target.chatId}:${target.messageId ?? 0}';
}

class NotificationController with WidgetsBindingObserver, ChangeNotifier {
  NotificationController._();
  static final NotificationController shared = NotificationController._();

  // Built per call rather than held as a const: the channel name and
  // description are shown in Android's own settings and follow the app locale.
  static AndroidNotificationChannel get _androidChannel =>
      AndroidNotificationChannel(
        'messages',
        AppStrings.t(AppStringKeys.notificationChannelMessagesName),
        description: AppStrings.t(
          AppStringKeys.notificationChannelMessagesDescription,
        ),
        importance: Importance.high,
      );
  static const _notificationTapChannel = MethodChannel(
    'mithka/notification_tap',
  );
  static const _inAppBannersKey = 'mithka.notifications.inAppBanners.v1';

  /// How long the offline backlog is held when an account never reports
  /// `connectionStateReady` — a stalled sync must not mute notifications.
  static const _backlogSettleTimeout = Duration(seconds: 8);

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final IOSCommunicationNotificationBridge _iosCommunicationNotifications =
      const IOSCommunicationNotificationBridge();
  final TdClient _client = TdClient.shared;
  final NotificationPreferences _notificationPreferences =
      NotificationPreferences.shared;
  StreamSubscription? _sub;
  AppLifecycleState _state = AppLifecycleState.resumed;
  bool _ready = false;
  bool _notificationsAvailable = true;

  /// False once the OS refused (or the user denied) notification permission;
  /// remote push is pointless in that state and the push transport falls back
  /// to the in-app connection.
  bool get systemNotificationsAvailable => _notificationsAvailable;
  NotificationTarget? _lastOpenedTarget;
  DateTime? _lastOpenedAt;
  SharedPreferences? _preferences;
  bool _inAppBannersEnabled = true;
  InAppNotificationBannerData? _inAppBanner;
  Timer? _inAppBannerTimer;
  final Map<Object, _VisibleChatRegistration> _visibleChats = {};
  final Map<(int, int), Map<String, dynamic>> _chatNotificationSettings = {};
  final Map<int, int> _accountUserIdsByClient = {};
  final Map<(int, int), int> _lastReadInboxMessageIds = {};

  /// The newest message each chat's system notification displays, so a read
  /// boundary can tell whether it covers what is on screen.
  final Map<(int, int), ({int messageId, int notificationId})>
  _notifiedMessageIds = {};
  final Map<(int, int), Map<String, dynamic>> _backlogMessages = {};
  final Map<int, Timer> _backlogTimers = {};
  final Set<int> _syncedClients = {};

  /// Join status per (clientId, is-supergroup, group id). Keyed by group rather
  /// than chat because the invalidating update carries only the group, and the
  /// kind is part of the key because basic-group and supergroup identifiers are
  /// separate TDLib id spaces whose values can collide.
  final Map<(int, bool, int), bool> _groupJoinCache = {};

  /// Unread chats per account (clientId -> count) in the main list and the
  /// archive, as TDLib reports them through `updateUnreadChatCount`. The
  /// app-icon badge mirrors the active account's total. A chat is in exactly
  /// one of the two, so each unread chat counts once; folders only show chats
  /// from these two again and must not be added.
  final Map<int, int> _unreadChatCountByClient = {};

  /// Last unread-chat count per chat list (`chatListMain`, `chatListArchive`)
  /// and client, so the total can be summed without asking TDLib again.
  final Map<int, Map<String, int>> _unreadChatsByListForClient = {};
  (int, int)? _lastPublishedBadge;
  int? _lastPublishedBadgeSlot;
  StreamSubscription<int>? _activeSlotSub;

  /// The number the iOS app-icon badge should currently show: the active
  /// account's unread chat count, or 0 when the active client has reported
  /// none (a fresh login slot, or the last account having been removed).
  int get appIconBadgeCount => _activeUnreadChatCount ?? 0;

  int? get _activeUnreadChatCount {
    final active = _client.activeClientId;
    if (active == 0) return null;
    return _unreadChatCountByClient[active];
  }

  bool get inAppBannersEnabled => _inAppBannersEnabled;
  InAppNotificationBannerData? get inAppBanner => _inAppBanner;

  Future<void> start(SharedPreferences preferences) async {
    if (_ready) return;
    _preferences = preferences;
    _notificationPreferences.initialize(preferences);
    _inAppBannersEnabled = preferences.getBool(_inAppBannersKey) ?? true;
    WidgetsBinding.instance.addObserver(this);
    _state =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;

    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(
          '@mipmap/ic_launcher_letter_m_neutral',
        ),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          defaultPresentBanner: false,
          defaultPresentList: false,
          defaultPresentSound: false,
          defaultPresentBadge: false,
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          defaultPresentBanner: false,
          defaultPresentList: false,
          defaultPresentSound: false,
          defaultPresentBadge: false,
        ),
        linux: LinuxInitializationSettings(defaultActionName: 'Mithka'),
        windows: WindowsInitializationSettings(
          appName: 'Mithka',
          appUserModelId: 'Iebb.Mithka.Desktop',
          guid: '19a46b98-1781-4d9e-92ed-bd0576e48e2d',
        ),
      ),
      onDidReceiveNotificationResponse: _openNotification,
    );

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _activeSlotSub = _client.subscribeActiveSlotChanges().listen((_) {
        _seedUnreadCountsFromClientCache();
        unawaited(_syncAppIconBadge());
      });
      _notificationTapChannel.setMethodCallHandler(_handleNativeTap);
      try {
        final initial = await _notificationTapChannel
            .invokeMapMethod<String, dynamic>('getInitialNotification');
        if (initial != null) await _openRemoteNotification(initial);
      } on PlatformException catch (error) {
        debugPrint('Initial notification tap lookup failed: $error');
      }
    }

    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openNotification(launch?.notificationResponse);
      });
    }

    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_androidChannel);
    _sub = _client
        .updatesOfAny(const [
          'updateConnectionState',
          'updateChatReadInbox',
          'updateChatNotificationSettings',
          'updateScopeNotificationSettings',
          'updateBasicGroup',
          'updateSupergroup',
          'updateNewMessage',
          'updateUnreadChatCount',
        ], allAccounts: true)
        .listen(_handle);
    // TDLib starts before the app shell, so the first `updateUnreadChatCount`
    // can land before this listener exists and a non-replaying stream would
    // drop it. Seed from the client's cache so the icon still converges.
    _seedUnreadCountsFromClientCache();
    unawaited(_syncAppIconBadge());
    _ready = true;
    // Foreground banners don't require notification permission. Subscribe
    // before asking so an OS permission sheet can't create a blind spot.
    unawaited(requestPermissions());
  }

  Future<void> requestPermissions() async {
    try {
      final androidGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      final iosGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      final macosGranted = await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      if (androidGranted == false ||
          iosGranted == false ||
          macosGranted == false) {
        _notificationsAvailable = false;
      }
    } on PlatformException catch (error) {
      _notificationsAvailable = false;
      debugPrint('Local notification permission request failed: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _state = state;
    if (state != AppLifecycleState.resumed) dismissInAppBanner();
    // Coming back to the foreground is when a stale badge is most visible,
    // and reading a chat in-app only delivers a read update, not a badge one.
    // A push delivered while the app was suspended moved the icon through the
    // notification service extension, so the total is published again even
    // when the unread count itself did not change — that is what clears the
    // extension's extra counts and reasserts the authoritative number.
    if (state == AppLifecycleState.resumed) {
      _lastPublishedBadge = null;
      unawaited(_syncAppIconBadge());
    }
  }

  Future<void> _handle(Map<String, dynamic> update) async {
    final clientId = update.integer('@client_id') ?? _client.activeClientId;
    final isActiveAccount = clientId == _client.activeClientId;
    if (update.type == 'updateConnectionState') {
      _applyConnectionStateUpdate(update, clientId: clientId);
      return;
    }
    if (update.type == 'updateChatReadInbox') {
      _applyChatReadInboxUpdate(update, clientId: clientId);
      return;
    }
    if (update.type == 'updateChatNotificationSettings') {
      _applyChatNotificationSettingsUpdate(update, clientId: clientId);
      return;
    }
    if (update.type == 'updateScopeNotificationSettings') {
      final scope = update.obj('scope')?.type;
      final settings = update.obj('notification_settings');
      if (isActiveAccount && scope != null && settings != null) {
        ScopeNotificationSettings.shared.update(
          scope,
          settings.integer('mute_for') ?? 0,
        );
        ScopeNotificationSettings.shared.updateShowPreview(
          scope,
          settings.boolean('show_preview') ?? true,
        );
        ScopeNotificationSettings.shared.updateSoundId(
          scope,
          settings.int64('sound_id') ?? -1,
        );
        await _dismissBannerIfMuted(clientId: clientId);
      }
      return;
    }
    if (update.type == 'updateUnreadChatCount') {
      _applyUnreadChatCountUpdate(update, clientId: clientId);
      return;
    }
    if (update.type == 'updateBasicGroup' ||
        update.type == 'updateSupergroup') {
      final isSupergroupUpdate = update.type == 'updateSupergroup';
      final group = update.obj(
        isSupergroupUpdate ? 'supergroup' : 'basic_group',
      );
      final joined = isJoinedMemberStatus(group?.obj('status'));
      // The update already carries the whole group, so membership never has to
      // be re-queried per incoming message once the group has been seen once.
      final groupId = group?.int64('id');
      if (groupId != null) {
        _groupJoinCache[(clientId, isSupergroupUpdate, groupId)] = joined;
      }
      if (isActiveAccount && !joined) {
        unawaited(_dismissBannerIfNoLongerJoined(clientId: clientId));
      }
      return;
    }
    if (update.type != 'updateNewMessage') return;

    final raw = update.obj('message');
    if (raw == null || (raw.boolean('is_outgoing') ?? false)) return;

    // TDLib replays everything that arrived while the app was offline as fresh
    // `updateNewMessage` events, before it has caught up on where the other
    // devices left off. Hold that backlog until the account finishes syncing
    // so read conversations stay silent instead of flooding the launch.
    if (!_syncedClients.contains(clientId)) {
      _holdBacklogMessage(raw, update, clientId: clientId);
      return;
    }

    await _announceNewMessage(update, clientId: clientId);
  }

  Future<void> _announceNewMessage(
    Map<String, dynamic> update, {
    required int clientId,
  }) async {
    final raw = update.obj('message');
    if (raw == null) return;
    final isActiveAccount = clientId == _client.activeClientId;

    if (!await _receivesNotificationsFrom(
      clientId,
      isActiveAccount: isActiveAccount,
    )) {
      return;
    }

    if (await CountryChatBlocker.shared.handleIncomingMessage(
      raw,
      clientId: clientId,
    )) {
      return;
    }

    final chatId = raw.int64('chat_id');
    final messageId = raw.int64('id');
    final content = raw.obj('content');
    if (chatId == null || messageId == null || content == null) return;

    final chat = await _chat(chatId, clientId: clientId);
    if (_isReadMessage(
      clientId: clientId,
      chatId: chatId,
      messageId: messageId,
      chat: chat,
    )) {
      return;
    }
    final effective = chat == null
        ? null
        : await _effectiveSettings(chat, clientId);
    if (chat == null ||
        effective == null ||
        effective.muted ||
        !await _isJoinedChat(chatId, chat, clientId: clientId)) {
      return;
    }

    final kind = TDParse.chatKind(chat);
    final messageText = _notificationText(
      content,
      isChannel: kind == ChatKind.channel,
    );
    if (allowTelegramTosViolations) {
      // The exemption policy gates ONLY keyword/pack text filtering; the
      // hidden-sender check below stays active in every chat.
      final filterSettings = MessageFilterSettings.shared;
      final isManaged =
          filterSettings.exemptManagedChats &&
              (kind == ChatKind.group || kind == ChatKind.channel)
          ? await isManagedGroupOrChannelChat(
              chatId,
              chat: chat,
              clientId: clientId,
            )
          : false;
      if (filterSettings.textFilterApplies(kind: kind, isManaged: isManaged) &&
          KeywordBlocker.shared.matches(messageText)) {
        return;
      }
    } else if (KeywordBlocker.shared.matches(messageText)) {
      return;
    }
    // Same id space as ChatMessage.senderId: users positive, chats negative.
    final sender = raw.obj('sender_id');
    final senderId = sender?.int64('user_id') ?? sender?.int64('chat_id');
    if (HiddenSenderStore.shared.hides(senderId, chatId)) return;
    final surface = notificationSurfaceFor(
      lifecycleState: _state,
      inAppBannersEnabled: _inAppBannersEnabled,
      systemNotificationsAvailable: _notificationsAvailable,
    );
    // Only the system notification needs the icon in hand. Every other surface
    // still warms the app-group store the service extension reads for remote
    // pushes — it just no longer holds the banner behind a file read and a
    // possible avatar download.
    String? preparedIOSChatIconPath;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final prepared = _prepareIOSChatIcon(chat, chatId, clientId);
      if (surface == NotificationSurface.system) {
        preparedIOSChatIconPath = await prepared;
      } else {
        unawaited(prepared);
      }
    }
    if (surface == NotificationSurface.inApp) {
      if (isActiveAccount && _isChatVisible(chatId)) return;
      final showPreview =
          effective.showPreview && _notificationPreferences.inAppPreview;
      final sender = showPreview
          ? await _senderLabel(raw, chat, clientId)
          : null;
      final chatTitle = await _chatTitle(chat, clientId);
      final isTargetAccountActive = clientId == _client.activeClientId;
      final accountName = isTargetAccountActive
          ? null
          : await _notificationAccountName(clientId);
      final title = notificationTitleForAccount(
        title: chatTitle,
        isActiveAccount: isTargetAccountActive,
        targetAccountName: accountName,
      );
      final photo = isTargetAccountActive
          ? notificationChatPhotoFromChat(chat)
          : await _notificationChatPhoto(chat, clientId);
      final body = showPreview
          ? messageText
          : AppStrings.t(AppStringKeys.notificationNewMessage);
      _presentInAppBanner(
        InAppNotificationBannerData(
          target: NotificationTarget(
            chatId: chatId,
            messageId: messageId,
            title: chatTitle,
            accountSlot: _client.slotForClient(clientId),
          ),
          title: title,
          body: !showPreview || sender == null || sender.isEmpty
              ? body
              : '$sender: $body',
          photo: photo,
          squarePhoto: switch (TDParse.chatKind(chat)) {
            ChatKind.group || ChatKind.channel => true,
            _ => false,
          },
        ),
      );
      if (_notificationPreferences.inAppSounds) {
        unawaited(SystemSound.play(SystemSoundType.alert));
      }
      if (_notificationPreferences.inAppVibrate) {
        unawaited(AppHaptics.longPress());
      }
      return;
    }
    if (surface != NotificationSurface.system) return;
    final chatTitle = await _chatTitle(chat, clientId);
    final isTargetAccountActive = clientId == _client.activeClientId;
    final accountName = isTargetAccountActive
        ? null
        : await _notificationAccountName(clientId);
    final visibleTitle = _notificationPreferences.namesOnLockScreen
        ? chatTitle
        : 'Mithka';
    final title = notificationTitleForAccount(
      title: visibleTitle,
      isActiveAccount: isTargetAccountActive,
      targetAccountName: accountName,
    );
    final showPreview = effective.showPreview;
    final body = showPreview
        ? messageText
        : AppStrings.t(AppStringKeys.notificationNewMessage);
    final payload = jsonEncode({
      'chat_id': chatId,
      'message_id': messageId,
      'title': chatTitle,
      'account_slot': _client.slotForClient(clientId),
    });
    final chatIconPath =
        preparedIOSChatIconPath ??
        await _notificationChatIconPath(chat, clientId);
    final groupConversation = switch (TDParse.chatKind(chat)) {
      ChatKind.group || ChatKind.channel => true,
      _ => false,
    };
    final senderName =
        groupConversation && _notificationPreferences.namesOnLockScreen
        ? await _senderLabel(raw, chat, clientId) ?? title
        : title;

    final notificationId = _notificationIdFor(clientId, chatId);
    // The read may have arrived during the sender or icon lookups.
    final key = (clientId, chatId);
    if (_isReadMessage(
          clientId: clientId,
          chatId: chatId,
          messageId: messageId,
        ) ||
        (_notifiedMessageIds[key]?.messageId ?? 0) > messageId) {
      return;
    }
    _notifiedMessageIds[key] = (
      messageId: messageId,
      notificationId: notificationId,
    );
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _iosCommunicationNotifications.show(
          id: notificationId,
          title: title,
          body: body,
          conversationIdentifier: '${_client.slotForClient(clientId)}:$chatId',
          senderName: senderName,
          payload: payload,
          groupConversation: groupConversation,
          playSound: effective.soundEnabled,
          chatId: chatId,
          chatIconPath: chatIconPath,
        );
        return;
      }
      await _plugin.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: systemNotificationDetailsForChatIcon(
          chatIconPath,
          conversationTitle: title,
          messageBody: body,
          groupConversation: groupConversation,
          playSound: effective.soundEnabled,
          showOnLockScreen: _notificationPreferences.namesOnLockScreen,
        ),
        payload: payload,
      );
    } on MissingPluginException catch (error) {
      debugPrint(
        'Native communication notification bridge unavailable: $error',
      );
      await _showFallbackSystemNotification(
        id: notificationId,
        title: title,
        body: body,
        payload: payload,
        chatIconPath: chatIconPath,
        groupConversation: groupConversation,
        playSound: effective.soundEnabled,
      );
    } on PlatformException catch (error) {
      if (_isNotificationAuthorizationError(error)) {
        _notificationsAvailable = false;
      }
      debugPrint('Local notification display failed: $error');
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          !_isNotificationAuthorizationError(error)) {
        await _showFallbackSystemNotification(
          id: notificationId,
          title: title,
          body: body,
          payload: payload,
          chatIconPath: chatIconPath,
          groupConversation: groupConversation,
          playSound: effective.soundEnabled,
        );
      }
    }
  }

  Future<void> _showFallbackSystemNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
    required bool groupConversation,
    required bool playSound,
    String? chatIconPath,
  }) async {
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: systemNotificationDetailsForChatIcon(
          chatIconPath,
          conversationTitle: title,
          messageBody: body,
          groupConversation: groupConversation,
          playSound: playSound,
          showOnLockScreen: _notificationPreferences.namesOnLockScreen,
        ),
        payload: payload,
      );
    } on PlatformException catch (error) {
      if (_isNotificationAuthorizationError(error)) {
        _notificationsAvailable = false;
      }
      debugPrint('Fallback local notification display failed: $error');
    }
  }

  /// One notification per conversation instead of one per message: a new
  /// message replaces its chat's notification in place, so the shade shows the
  /// latest line of each conversation rather than the last N messages.
  int _notificationIdFor(int clientId, int chatId) {
    final slot = _client.slotForClient(clientId) ?? 0;
    return Object.hash(slot, chatId) & 0x7fffffff;
  }

  Future<String?> _prepareIOSChatIcon(
    Map<String, dynamic> chat,
    int chatId,
    int clientId,
  ) async {
    final path = await _notificationChatIconPath(chat, clientId);
    if (path == null) return null;
    unawaited(
      _iosCommunicationNotifications.cacheChatIcon(chatId: chatId, path: path),
    );
    return path;
  }

  Future<String?> _notificationChatIconPath(
    Map<String, dynamic> chat,
    int clientId,
  ) async {
    final photo = await _notificationChatPhoto(chat, clientId);
    if (photo == null) return null;
    return _readableNotificationIconPath(photo.localPath);
  }

  Future<TdFileRef?> _notificationChatPhoto(
    Map<String, dynamic> chat,
    int clientId,
  ) async {
    final photo = notificationChatPhotoFromChat(chat);
    if (photo == null) return null;
    final existing = await _readableNotificationIconPath(photo.localPath);
    if (existing != null) return photo;
    try {
      final downloaded = await _query({
        '@type': 'downloadFile',
        'file_id': photo.id,
        'priority': 16,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      }, clientId).timeout(const Duration(seconds: 2));
      final path = await _readableNotificationIconPath(
        downloaded.obj('local')?.str('path'),
      );
      if (path == null) return _notificationPhotoPlaceholder(photo);
      return TdFileRef(
        id: photo.id,
        localPath: path,
        miniThumb: photo.miniThumb,
        thumbnail: photo.thumbnail,
        hasAnimation: photo.hasAnimation,
        photoId: photo.photoId,
      );
    } catch (_) {
      return _notificationPhotoPlaceholder(photo);
    }
  }

  TdFileRef _notificationPhotoPlaceholder(TdFileRef photo) => TdFileRef(
    // TDLib file ids are account-local. Avoid resolving this id through a
    // newly active account if the originating account download failed.
    id: 0,
    miniThumb: photo.miniThumb,
    photoId: photo.photoId,
  );

  /// A reminder arrives in the account's own chat, which goes by the name the
  /// user chose for it.
  Future<String> _chatTitle(Map<String, dynamic> chat, int clientId) async {
    final title = chat.str('title') ?? 'Mithka';
    final peerUserId = chat.obj('type')?.int64('user_id');
    if (!SavedMessagesIdentity.enabled || peerUserId == null) return title;
    try {
      final own =
          _accountUserIdsByClient[clientId] ??
          (await _query({'@type': 'getMe'}, clientId)).int64('id');
      return SavedMessagesIdentity.titleFor(
        title,
        isOwnChat: peerUserId == own,
      );
    } catch (_) {
      return title;
    }
  }

  Future<String?> _notificationAccountName(int clientId) async {
    try {
      final user = await _query({'@type': 'getMe'}, clientId);
      final name = TDParse.userName(user).trim();
      return name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _receivesNotificationsFrom(
    int clientId, {
    required bool isActiveAccount,
  }) async {
    final mode = _notificationPreferences.accountMode;
    if (mode == NotificationAccountMode.all) return true;
    if (mode == NotificationAccountMode.current) return isActiveAccount;
    final cachedUserId = _accountUserIdsByClient[clientId];
    if (cachedUserId != null) {
      return _notificationPreferences.receivesNotificationsFrom(
        userId: cachedUserId,
        isActiveAccount: isActiveAccount,
      );
    }
    try {
      final user = await _query({'@type': 'getMe'}, clientId);
      final userId = user.int64('id');
      if (userId == null) return false;
      _accountUserIdsByClient[clientId] = userId;
      return _notificationPreferences.receivesNotificationsFrom(
        userId: userId,
        isActiveAccount: isActiveAccount,
      );
    } catch (_) {
      return false;
    }
  }

  Future<String?> _readableNotificationIconPath(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists() || await file.length() <= 0) return null;
      return path;
    } catch (_) {
      return null;
    }
  }

  bool _isNotificationAuthorizationError(PlatformException error) {
    final text = '${error.code} ${error.message} ${error.details}';
    return text.contains('not authorized') ||
        text.contains('UNErrorDomain') ||
        text.contains('Error 2003');
  }

  void _applyConnectionStateUpdate(
    Map<String, dynamic> update, {
    required int clientId,
  }) {
    final state = update.obj('state')?.type;
    if (state == null) return;
    if (state == 'connectionStateReady') {
      unawaited(_finishSync(clientId));
      return;
    }
    // `connectionStateUpdating` is TDLib downloading what arrived while the
    // app was offline. Every state short of ready can still deliver a backlog,
    // so a dropped connection re-arms the hold for the next reconnect.
    _syncedClients.remove(clientId);
  }

  /// Keeps only the newest held message per chat: a backlog is a summary of
  /// what was missed, not a replay of every message one notification at a time.
  void _holdBacklogMessage(
    Map<String, dynamic> message,
    Map<String, dynamic> update, {
    required int clientId,
  }) {
    final chatId = message.int64('chat_id');
    final messageId = message.int64('id');
    if (chatId == null || messageId == null) return;
    final key = (clientId, chatId);
    if (notificationMessageIsRead(
      messageId: messageId,
      lastReadInboxMessageId: _lastReadInboxMessageIds[key] ?? 0,
    )) {
      return;
    }
    final held = _backlogMessages[key]?.obj('message')?.int64('id') ?? 0;
    if (messageId >= held) _backlogMessages[key] = update;
    _backlogTimers[clientId] ??= Timer(
      _backlogSettleTimeout,
      () => unawaited(_finishSync(clientId)),
    );
  }

  Future<void> _finishSync(int clientId) async {
    _backlogTimers.remove(clientId)?.cancel();
    _syncedClients.add(clientId);
    final backlog = <Map<String, dynamic>>[];
    _backlogMessages.removeWhere((key, update) {
      if (key.$1 != clientId) return false;
      backlog.add(update);
      return true;
    });
    for (final update in backlog) {
      await _announceNewMessage(update, clientId: clientId);
    }
  }

  /// Unread chats in the chat list an `updateUnreadChatCount` names, or null
  /// when the list is not one the badge follows.
  ///
  /// TDLib reports each list separately; muted chats are left out.
  int? _unreadChatsForList(Map<String, dynamic> update) {
    if (_chatListKey(update.obj('chat_list')) == null) return null;
    return update.integer('unread_unmuted_count') ??
        update.integer('unread_count') ??
        0;
  }

  /// The list an update names, or null for one the badge does not follow. A
  /// folder is one of those: its chats are all in the main list or the archive
  /// as well, and would count twice.
  String? _chatListKey(Map<String, dynamic>? chatList) {
    return switch (chatList?.type) {
      'chatListMain' => 'chatListMain',
      'chatListArchive' => 'chatListArchive',
      _ => null,
    };
  }

  void _applyUnreadChatCountUpdate(
    Map<String, dynamic> update, {
    required int clientId,
  }) {
    final key = _chatListKey(update.obj('chat_list'));
    final count = _unreadChatsForList(update);
    if (key == null || count == null) return;
    final byList = _unreadChatsByListForClient.putIfAbsent(clientId, () => {});
    if (byList[key] == count) return;
    byList[key] = count;
    final total = byList.values.fold<int>(0, (sum, value) => sum + value);
    if (_unreadChatCountByClient[clientId] == total) return;
    _unreadChatCountByClient[clientId] = total;
    unawaited(_syncAppIconBadge());
  }

  /// Fills in counts for accounts whose `updateUnreadChatCount` arrived
  /// before [start] attached its listener.
  void _seedUnreadCountsFromClientCache() {
    for (final clientId in _client.registeredClientIds) {
      if (_unreadChatCountByClient.containsKey(clientId)) continue;
      final cached = _client.latestUnreadChatCountUpdatesForClient(clientId);
      if (cached.isEmpty) continue;
      var total = 0;
      final byList = _unreadChatsByListForClient.putIfAbsent(
        clientId,
        () => {},
      );
      for (final entry in cached.entries) {
        final count = _unreadChatsForList(entry.value);
        if (count == null) continue;
        byList[entry.key] = count;
        total += count;
      }
      _unreadChatCountByClient[clientId] = total;
    }
  }

  Future<void> _syncAppIconBadge() async {
    if (!_isAppIconBadgePlatform) return;
    final count = appIconBadgeCount;
    final slot = _client.activeSlot;
    if (_lastPublishedBadge == (slot, count)) return;
    try {
      if (_lastPublishedBadgeSlot != slot) {
        await _iosCommunicationNotifications.setBadgeAccountSlot(slot);
        _lastPublishedBadgeSlot = slot;
      }
      await _iosCommunicationNotifications.setBadge(count);
      _lastPublishedBadge = (slot, count);
    } on MissingPluginException {
      // The native bridge is absent in widget tests and on platforms whose
      // build has no communication notification channel.
    } on PlatformException catch (error) {
      debugPrint('Setting the app icon badge failed: $error');
    }
  }

  bool get _isAppIconBadgePlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  void _applyChatReadInboxUpdate(
    Map<String, dynamic> update, {
    required int clientId,
  }) {
    final chatId = update.int64('chat_id');
    final lastReadMessageId = update.int64('last_read_inbox_message_id');
    if (chatId == null || lastReadMessageId == null) return;
    final key = (clientId, chatId);
    if (lastReadMessageId > (_lastReadInboxMessageIds[key] ?? 0)) {
      _lastReadInboxMessageIds[key] = lastReadMessageId;
    }

    // Reading on another device must also retire the shade entry, exactly as
    // reading here would: the notification otherwise outlives the message and
    // keeps claiming unread content.
    final notified = _notifiedMessageIds[key];
    if (notified != null &&
        notificationReadCovers(
          notifiedMessageId: notified.messageId,
          lastReadMessageId: lastReadMessageId,
        )) {
      _notifiedMessageIds.remove(key);
      unawaited(_dismissChatNotification(notified.notificationId));
    }

    final held = _backlogMessages[key]?.obj('message')?.int64('id');
    if (held != null &&
        notificationMessageIsRead(
          messageId: held,
          lastReadInboxMessageId: lastReadMessageId,
        )) {
      _backlogMessages.remove(key);
    }

    // Reading on another device should also retire what is already on screen.
    final banner = _inAppBanner;
    final bannerMessageId = banner?.target.messageId;
    if (banner != null &&
        bannerMessageId != null &&
        banner.target.chatId == chatId &&
        _targetClientId(banner.target) == clientId &&
        notificationMessageIsRead(
          messageId: bannerMessageId,
          lastReadInboxMessageId: lastReadMessageId,
        )) {
      dismissInAppBanner();
    }
  }

  Future<void> _dismissChatNotification(int notificationId) async {
    try {
      await _plugin.cancel(id: notificationId);
    } on MissingPluginException {
      // Some targets have no local notification backend.
    } on PlatformException catch (error) {
      debugPrint('Notification cancel failed: ${error.code}');
    }
  }

  bool _isReadMessage({
    required int clientId,
    required int chatId,
    required int messageId,
    Map<String, dynamic>? chat,
  }) {
    final tracked = _lastReadInboxMessageIds[(clientId, chatId)] ?? 0;
    final reported = chat?.int64('last_read_inbox_message_id') ?? 0;
    return notificationMessageIsRead(
      messageId: messageId,
      lastReadInboxMessageId: tracked > reported ? tracked : reported,
    );
  }

  void _applyChatNotificationSettingsUpdate(
    Map<String, dynamic> update, {
    required int clientId,
  }) {
    final chatId = update.int64('chat_id');
    final settings = update.obj('notification_settings');
    if (chatId == null || settings == null) return;
    _chatNotificationSettings[(clientId, chatId)] = Map<String, dynamic>.from(
      settings,
    );
    final useDefault = settings.boolean('use_default_mute_for') ?? false;
    if (!useDefault) {
      if ((settings.integer('mute_for') ?? 0) > 0 &&
          _inAppBanner?.target.chatId == chatId &&
          _targetClientId(_inAppBanner!.target) == clientId) {
        dismissInAppBanner();
      }
      return;
    }
    unawaited(_dismissBannerIfMuted(chatId: chatId, clientId: clientId));
  }

  Future<void> _dismissBannerIfMuted({int? chatId, int? clientId}) async {
    final target = _inAppBanner?.target;
    final targetChatId = target?.chatId;
    if (targetChatId == null || chatId != null && targetChatId != chatId) {
      return;
    }
    final targetClientId = target == null
        ? _client.activeClientId
        : _targetClientId(target);
    if (clientId != null && clientId != targetClientId) return;
    final chat = await _chat(targetChatId, clientId: targetClientId);
    if (chat != null &&
        (await _effectiveSettings(chat, targetClientId)).muted) {
      dismissInAppBanner();
    }
  }

  Future<void> _dismissBannerIfNoLongerJoined({required int clientId}) async {
    final target = _inAppBanner?.target;
    final chatId = target?.chatId;
    if (chatId == null) return;
    final targetClientId = target == null
        ? _client.activeClientId
        : _targetClientId(target);
    if (targetClientId != clientId) return;
    final chat = await _chat(chatId, clientId: clientId);
    if (chat != null &&
        !await isJoinedGroupOrChannelChat(
          chatId,
          chat: chat,
          clientId: clientId,
        )) {
      dismissInAppBanner();
    }
  }

  @visibleForTesting
  void applyChatNotificationSettingsUpdateForTesting(
    Map<String, dynamic> update,
  ) {
    _applyChatNotificationSettingsUpdate(
      update,
      clientId: update.integer('@client_id') ?? _client.activeClientId,
    );
  }

  @visibleForTesting
  void markChatNotificationForTesting({
    required int chatId,
    required int messageId,
    int? clientId,
  }) {
    final client = clientId ?? _client.activeClientId;
    _notifiedMessageIds[(client, chatId)] = (
      messageId: messageId,
      notificationId: _notificationIdFor(client, chatId),
    );
  }

  @visibleForTesting
  int notificationIdForTesting(int clientId, int chatId) =>
      _notificationIdFor(clientId, chatId);

  @visibleForTesting
  void applyChatReadInboxUpdateForTesting(Map<String, dynamic> update) {
    _applyChatReadInboxUpdate(
      update,
      clientId: update.integer('@client_id') ?? _client.activeClientId,
    );
  }

  @visibleForTesting
  void applyConnectionStateUpdateForTesting(Map<String, dynamic> update) {
    _applyConnectionStateUpdate(
      update,
      clientId: update.integer('@client_id') ?? _client.activeClientId,
    );
  }

  @visibleForTesting
  void applyUnreadChatCountUpdateForTesting(Map<String, dynamic> update) {
    _applyUnreadChatCountUpdate(
      update,
      clientId: update.integer('@client_id') ?? _client.activeClientId,
    );
  }

  /// Holds a `updateNewMessage` the way [_handle] would while an account is
  /// still syncing, and reports the chats still queued for announcement.
  @visibleForTesting
  List<int> holdBacklogMessageForTesting(Map<String, dynamic> update) {
    final clientId = update.integer('@client_id') ?? _client.activeClientId;
    final message = update.obj('message');
    if (message != null) {
      _holdBacklogMessage(message, update, clientId: clientId);
    }
    return heldBacklogChatIdsForTesting(clientId);
  }

  @visibleForTesting
  List<int> heldBacklogChatIdsForTesting(int clientId) => [
    for (final key in _backlogMessages.keys)
      if (key.$1 == clientId) key.$2,
  ];

  @visibleForTesting
  bool isSyncedForTesting(int clientId) => _syncedClients.contains(clientId);

  @visibleForTesting
  bool isMessageReadForTesting({
    required int chatId,
    required int messageId,
    Map<String, dynamic>? chat,
    int? clientId,
  }) => _isReadMessage(
    clientId: clientId ?? _client.activeClientId,
    chatId: chatId,
    messageId: messageId,
    chat: chat,
  );

  @visibleForTesting
  void resetSyncStateForTesting() => _resetSyncState();

  void _resetSyncState() {
    for (final timer in _backlogTimers.values) {
      timer.cancel();
    }
    _backlogTimers.clear();
    _backlogMessages.clear();
    _lastReadInboxMessageIds.clear();
    _notifiedMessageIds.clear();
    _syncedClients.clear();
    _unreadChatCountByClient.clear();
    _unreadChatsByListForClient.clear();
    _lastPublishedBadge = null;
    _lastPublishedBadgeSlot = null;
  }

  Future<Map<String, dynamic>?> _chat(
    int chatId, {
    required int clientId,
  }) async {
    try {
      return await _query({'@type': 'getChat', 'chat_id': chatId}, clientId);
    } catch (_) {
      return null;
    }
  }

  /// Membership, answered from [_groupJoinCache] when the group's status has
  /// already been delivered — otherwise every incoming group message pays a
  /// getSupergroup/getBasicGroup round trip that the update stream repeats.
  Future<bool> _isJoinedChat(
    int chatId,
    Map<String, dynamic> chat, {
    required int clientId,
  }) async {
    final type = chat.obj('type');
    final isSupergroup = type?.type == 'chatTypeSupergroup';
    final groupId = switch (type?.type) {
      'chatTypeBasicGroup' => type?.int64('basic_group_id'),
      'chatTypeSupergroup' => type?.int64('supergroup_id'),
      _ => null,
    };
    if (groupId == null) {
      return isJoinedGroupOrChannelChat(chatId, chat: chat, clientId: clientId);
    }
    final key = (clientId, isSupergroup, groupId);
    final cached = _groupJoinCache[key];
    if (cached != null) return cached;
    final joined = await isJoinedGroupOrChannelChat(
      chatId,
      chat: chat,
      clientId: clientId,
    );
    _groupJoinCache[key] = joined;
    return joined;
  }

  Future<Map<String, dynamic>> _query(
    Map<String, dynamic> request,
    int clientId,
  ) {
    return clientId == _client.activeClientId
        ? _client.query(request)
        : _client.queryTo(request, clientId);
  }

  int _targetClientId(NotificationTarget target) {
    final slot = target.accountSlot;
    return slot == null
        ? _client.activeClientId
        : (_client.clientId(slot) ?? _client.activeClientId);
  }

  bool _isMuted(Map<String, dynamic> chat) {
    final chatId = chat.int64('id');
    final latestSettings = chatId == null
        ? null
        : _chatNotificationSettings[(_client.activeClientId, chatId)];
    if (latestSettings == null) {
      return ScopeNotificationSettings.shared.isMuted(chat);
    }
    return ScopeNotificationSettings.shared.isMuted({
      ...chat,
      'notification_settings': latestSettings,
    });
  }

  @visibleForTesting
  bool isChatMutedForTesting(Map<String, dynamic> chat) => _isMuted(chat);

  Future<_EffectiveNotificationSettings> _effectiveSettings(
    Map<String, dynamic> chat,
    int clientId,
  ) async {
    final chatId = chat.int64('id');
    final latest = chatId == null
        ? null
        : _chatNotificationSettings[(clientId, chatId)];
    final settings = latest ?? chat.obj('notification_settings');
    final useDefaultMute = settings?.boolean('use_default_mute_for') ?? false;
    final useDefaultPreview =
        settings?.boolean('use_default_show_preview') ?? true;
    final useDefaultSound = settings?.boolean('use_default_sound') ?? true;

    if (clientId == _client.activeClientId) {
      final effectiveChat = latest == null
          ? chat
          : {...chat, 'notification_settings': latest};
      return _EffectiveNotificationSettings(
        muted: ScopeNotificationSettings.shared.isMuted(effectiveChat),
        showPreview: ScopeNotificationSettings.shared.showPreview(
          effectiveChat,
        ),
        soundEnabled: ScopeNotificationSettings.shared.soundEnabled(
          effectiveChat,
        ),
      );
    }

    Map<String, dynamic>? scopeSettings;
    if (useDefaultMute || useDefaultPreview || useDefaultSound) {
      try {
        scopeSettings = await _query({
          '@type': 'getScopeNotificationSettings',
          'scope': {
            '@type': ScopeNotificationSettings.shared.scopeTagForChat(chat),
          },
        }, clientId);
      } catch (_) {}
    }
    final muteFor = useDefaultMute
        ? (scopeSettings?.integer('mute_for') ?? 0)
        : (settings?.integer('mute_for') ?? 0);
    final showPreview = useDefaultPreview
        ? (scopeSettings?.boolean('show_preview') ?? true)
        : (settings?.boolean('show_preview') ?? true);
    final soundId = useDefaultSound
        ? (scopeSettings?.int64('sound_id') ?? -1)
        : (settings?.int64('sound_id') ?? -1);
    return _EffectiveNotificationSettings(
      muted: muteFor > 0,
      showPreview: showPreview,
      soundEnabled: soundId != 0,
    );
  }

  String _notificationText(
    Map<String, dynamic> content, {
    bool isChannel = false,
  }) {
    final text = TDParse.messageText(
      content,
      isChannel: isChannel,
    ).replaceAll('\n', ' ').trim();
    return text.isEmpty
        ? AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)
        : text;
  }

  Future<String?> _senderLabel(
    Map<String, dynamic> message,
    Map<String, dynamic> chat,
    int clientId,
  ) async {
    final kind = TDParse.chatKind(chat);
    if (kind != ChatKind.group && kind != ChatKind.channel) return null;
    final sender = message.obj('sender_id');
    try {
      switch (sender?.type) {
        case 'messageSenderUser':
          final userId = sender?.int64('user_id');
          if (userId == null) return null;
          final user = await _query({
            '@type': 'getUser',
            'user_id': userId,
          }, clientId);
          return TDParse.userName(user);
        case 'messageSenderChat':
          final senderChatId = sender?.int64('chat_id');
          if (senderChatId == null) return null;
          return (await _chat(senderChatId, clientId: clientId))?.str('title');
      }
    } catch (_) {}
    return null;
  }

  Future<void> setInAppBannersEnabled(bool enabled) async {
    if (_inAppBannersEnabled == enabled) return;
    _inAppBannersEnabled = enabled;
    if (!enabled) dismissInAppBanner();
    notifyListeners();
    await _preferences?.setBool(_inAppBannersKey, enabled);
  }

  void _presentInAppBanner(InAppNotificationBannerData banner) {
    _inAppBannerTimer?.cancel();
    _inAppBanner = banner;
    notifyListeners();
    _inAppBannerTimer = Timer(const Duration(seconds: 4), dismissInAppBanner);
  }

  @visibleForTesting
  void presentInAppBannerForTesting(InAppNotificationBannerData banner) {
    _presentInAppBanner(banner);
  }

  void dismissInAppBanner() {
    _inAppBannerTimer?.cancel();
    _inAppBannerTimer = null;
    if (_inAppBanner == null) return;
    _inAppBanner = null;
    notifyListeners();
  }

  void openInAppBanner() {
    final target = _inAppBanner?.target;
    dismissInAppBanner();
    if (target != null) _openTarget(target);
  }

  void registerVisibleChat(
    Object owner,
    int chatId,
    bool Function() isVisible,
  ) {
    _visibleChats[owner] = _VisibleChatRegistration(chatId, isVisible);
  }

  void unregisterVisibleChat(Object owner) {
    _visibleChats.remove(owner);
  }

  bool _isChatVisible(int chatId) {
    for (final registration in _visibleChats.values) {
      if (registration.chatId != chatId) continue;
      try {
        if (registration.isVisible()) return true;
      } catch (_) {}
    }
    return false;
  }

  void _openNotification(NotificationResponse? response) {
    final target = NotificationTarget.fromLocalPayload(response?.payload);
    if (target != null) _openTarget(target);
  }

  /// Opens the chat named by a notification payload that reached the app
  /// through a native surface (the UnifiedPush fallback notification). The
  /// payload is the same JSON form [NotificationTarget.fromLocalPayload]
  /// already understands.
  void openPayload(String payload) {
    final target = NotificationTarget.fromLocalPayload(payload);
    if (target != null) _openTarget(target);
  }

  Future<dynamic> _handleNativeTap(MethodCall call) async {
    if (call.method != 'notificationTap') return;
    await _openRemoteNotification(call.arguments);
  }

  Future<void> _openRemoteNotification(Object? userInfo) async {
    final target = NotificationTarget.fromRemoteUserInfo(userInfo);
    if (target == null) return;
    _openTarget(await _withAccountSlot(target));
  }

  /// Tags a remote target with the slot its account occupies.
  ///
  /// Telegram's push payload names the account by user id; the slot is
  /// Mithka's own numbering and only resolvable here, where the client
  /// registry lives. Without it the tap reaches navigation carrying a chat id
  /// and no way to say which account it belongs to.
  Future<NotificationTarget> _withAccountSlot(NotificationTarget target) async {
    final userId = target.accountUserId;
    if (target.accountSlot != null || userId == null) return target;
    final slot = await _slotForAccountUserId(userId);
    return slot == null ? target : target.withAccountSlot(slot);
  }

  Future<int?> _slotForAccountUserId(int userId) async {
    for (final entry in _accountUserIdsByClient.entries) {
      if (entry.value == userId) return _client.slotForClient(entry.key);
    }
    // The cache only fills as notifications are filtered, so a tap that wakes
    // the app finds it empty. Ask each signed-in client who it is.
    for (final clientId in _client.registeredClientIds.toList()) {
      if (_accountUserIdsByClient.containsKey(clientId)) continue;
      try {
        final me = await _query({'@type': 'getMe'}, clientId);
        final id = me.int64('id');
        if (id == null) continue;
        _accountUserIdsByClient[clientId] = id;
        if (id == userId) return _client.slotForClient(clientId);
      } catch (_) {
        // An account that cannot answer cannot be the destination either.
      }
    }
    return null;
  }

  void _openTarget(NotificationTarget target) {
    final now = DateTime.now();
    final previous = _lastOpenedTarget;
    if (previous?.chatId == target.chatId &&
        previous?.messageId == target.messageId &&
        previous?.accountUserId == target.accountUserId &&
        previous?.accountSlot == target.accountSlot &&
        now.difference(
              _lastOpenedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
            ) <
            const Duration(seconds: 2)) {
      return;
    }
    _lastOpenedTarget = target;
    _lastOpenedAt = now;
    ChatDeepLinkController.shared.openChat(
      chatId: target.chatId,
      title: target.title ?? 'Mithka',
      messageId: target.messageId,
      accountUserId: target.accountUserId,
      accountSlot: target.accountSlot,
      fromNotification: true,
    );
  }

  Future<void> stop() async {
    WidgetsBinding.instance.removeObserver(this);
    dismissInAppBanner();
    _visibleChats.clear();
    _resetSyncState();
    await _sub?.cancel();
    _sub = null;
    await _activeSlotSub?.cancel();
    _activeSlotSub = null;
    _ready = false;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _notificationTapChannel.setMethodCallHandler(null);
    }
  }
}

class _EffectiveNotificationSettings {
  const _EffectiveNotificationSettings({
    required this.muted,
    required this.showPreview,
    required this.soundEnabled,
  });

  final bool muted;
  final bool showPreview;
  final bool soundEnabled;
}

class _VisibleChatRegistration {
  const _VisibleChatRegistration(this.chatId, this.isVisible);

  final int chatId;
  final bool Function() isVisible;
}
