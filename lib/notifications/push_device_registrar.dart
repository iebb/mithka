import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../tdlib/json_helpers.dart' show TdJson, jsonInt;
import '../tdlib/td_client.dart';
import 'ios_communication_notification.dart';
import 'notification_controller.dart';
import 'notification_preferences.dart';
import 'push_fallback_policy.dart';
import 'push_service_settings.dart';
import 'unified_push_credentials.dart';

/// Builds the DeviceToken variant TDLib expects for a platform, or null on a
/// platform with no push transport.
@visibleForTesting
Map<String, dynamic>? deviceTokenRequestFor({
  required String platform,
  required String token,
  required bool encrypt,
  required bool isAppSandbox,
}) {
  switch (platform) {
    case 'android':
      return {
        '@type': 'deviceTokenFirebaseCloudMessaging',
        'token': token,
        'encrypt': encrypt,
      };
    case 'ios':
      return {
        '@type': 'deviceTokenApplePush',
        'device_token': token,
        'is_app_sandbox': isAppSandbox,
      };
    default:
      return null;
  }
}

/// Extracts the Telegram push payload map out of an FCM message's `data`
/// without asserting on its shape: a non-Telegram FCM message (analytics,
/// crash reporter) is data the registrar never touches.
@visibleForTesting
Map<String, dynamic>? telegramPushPayloadFromFCMData(
  Map<String, dynamic>? data,
) {
  if (data == null) return null;
  // FCM delivers the whole payload JSON-encoded under "p" when it is too
  // large for the dictionary form.
  final outerPayload = data['p'];
  if (outerPayload is String && outerPayload.isNotEmpty) {
    try {
      final decoded = jsonDecode(outerPayload);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } catch (_) {}
    // An encrypted registration delivers `p` as the base64url MTProto packet,
    // not as JSON. TDLib has the key and decrypts it in
    // processPushNotification, so the envelope has to reach it intact.
    return {'p': outerPayload};
  }
  if (data.containsKey('loc_key') || data.containsKey('custom')) {
    return _withDecodedCustom(data);
  }
  final nested = data['data'];
  if (nested is Map) {
    final inner = nested.map((key, value) => MapEntry(key.toString(), value));
    if (inner.containsKey('loc_key') || inner.containsKey('custom')) {
      return inner;
    }
  }
  return null;
}

/// FCM's dictionary form carries every value as a string, so the `custom`
/// object arrives JSON-encoded. Re-encoding the payload for TDLib would then
/// send `custom` as a string and TDLib would read no chat or message id out of
/// it.
Map<String, dynamic> _withDecodedCustom(Map<String, dynamic> data) {
  final custom = data['custom'];
  if (custom is! String || custom.isEmpty) return data;
  try {
    final decoded = jsonDecode(custom);
    if (decoded is Map) {
      return {
        ...data,
        'custom': decoded.map((key, value) => MapEntry(key.toString(), value)),
      };
    }
  } catch (_) {}
  return data;
}

/// Serializes registration work while remembering that inputs changed during
/// an in-flight pass. The queued pass observes the newest token/account policy.
@visibleForTesting
class PushRegistrationDrain {
  bool _running = false;
  bool _queued = false;

  bool get isRunning => _running;
  bool get isQueued => _queued;

  Future<void> run(Future<void> Function() operation) async {
    if (_running) {
      _queued = true;
      return;
    }
    _running = true;
    try {
      do {
        _queued = false;
        await operation();
      } while (_queued);
    } finally {
      _running = false;
    }
  }
}

class PushDeviceRegistrar {
  PushDeviceRegistrar._();
  static final PushDeviceRegistrar shared = PushDeviceRegistrar._();

  static const _channel = MethodChannel('mithka/push');
  static const _lastRegistrationKey = 'mithka.push.lastRegistration.v1';

  final TdClient _client = TdClient.shared;
  final NotificationPreferences _preferences = NotificationPreferences.shared;
  final PushServiceSettings _pushSettings = PushServiceSettings.shared;
  final PushServiceStatus _pushStatus = PushServiceStatus.shared;
  StreamSubscription? _sub;
  StreamSubscription<int>? _accountSub;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _foregroundMessageSub;
  String? _deviceToken;
  String? _lastRegistrationSignature;
  bool _running = false;
  bool _fcmStarted = false;
  bool _fcmBootstrapPending = false;

  /// Why the last FCM bootstrap returned nothing, in the platform's own words.
  /// "unavailable" alone cannot tell a missing Firebase config from a token
  /// that never arrived, and this is the only text a device without logcat
  /// can report.
  String? _fcmFailure;
  bool _fcmFailurePermanent = false;
  Timer? _fcmRetryTimer;
  int _fcmRetryCount = 0;
  DateTime? _lastNetworkRetryAt;

  /// Decides when the in-app keep-alive takes over. Exposed so tests can
  /// shorten the grace period instead of waiting real minutes.
  @visibleForTesting
  PushFallbackPolicy fallbackPolicy = PushFallbackPolicy();

  bool _fallbackKeepAlive = false;
  bool _keepAliveApplied = false;
  UnifiedPushCredentials? _unifiedCredentials;
  Map<String, dynamic>? _lastRegistrationRecord;
  SharedPreferences? _recordPreferences;
  final Map<int, int> _clientIdByReceiverId = {};
  final PushRegistrationDrain _registrationDrain = PushRegistrationDrain();

  /// Platform gate, replaced in tests so the Android branch runs on the host.
  @visibleForTesting
  String Function() debugPlatformName = () => Platform.isIOS
      ? 'ios'
      : Platform.isAndroid
      ? 'android'
      : 'other';

  /// FCM bootstrap, replaced in tests to avoid a live Firebase instance.
  @visibleForTesting
  Future<FCMBootstrap?> Function()? debugFCMBootstrap;

  /// Native bridge calls, replaced in tests to avoid a live MethodChannel.
  @visibleForTesting
  Future<Map<String, dynamic>?> Function(
    String method, [
    Map<String, dynamic>? arguments,
  ])?
  debugNativeCall;

  Future<void> start() async {
    if (_running) return;
    final platform = debugPlatformName();
    if (platform != 'ios' && platform != 'android') return;
    _running = true;
    await _pushSettings.ensureInitialized();
    _recordPreferences ??= await SharedPreferences.getInstance();
    _loadLastRegistrationRecord();
    _preferences.addListener(_preferencesChanged);
    _channel.setMethodCallHandler(_handleNativeMethod);
    if (platform == 'android') {
      _pushSettings.addListener(_pushSettingsChanged);
      _pushStatus.update(activeKind: _pushSettings.kind);
      await _applyNativePushMode();
      unawaited(_nativeCall('clearFallbackNotifications'));
      await _consumePendingNotificationTap();
    }
    // Every account, not just the active one: a second account reaching ready
    // is exactly when its own registerDevice has to be sent, and the active
    // slot's stream never reports it.
    _sub = _client
        .updatesOfAny(const [
          'updateAuthorizationState',
          'updateConnectionState',
        ], allAccounts: true)
        .listen(_handleTdUpdate);
    _accountSub = _client.subscribeActiveSlotChanges().listen((_) {
      if (_preferences.accountMode != NotificationAccountMode.current) return;
      _lastRegistrationSignature = null;
      unawaited(_registerIfPossible());
    });
    if (platform == 'ios') {
      try {
        final token = await _channel.invokeMethod<String>(
          'registerForRemoteNotifications',
        );
        _setDeviceToken(token);
      } catch (error) {
        debugPrint('APNs registration request failed: $error');
      }
    } else if (_pushSettings.kind == PushServiceKind.fcm ||
        _pushSettings.kind == PushServiceKind.microG) {
      unawaited(_bootstrapFCM());
    }
    unawaited(_registerIfPossible());
  }

  Future<Map<String, dynamic>?> _nativeCall(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    final override = debugNativeCall;
    if (override != null) return override(method, arguments);
    try {
      return await _channel.invokeMapMethod<String, dynamic>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Native push bridge $method failed: $error');
      return null;
    }
  }

  Future<void> _applyNativePushMode() async {
    final status = await _nativeCall('applyPushService', {
      'mode': _pushSettings.kind.index,
      'gateway': _pushSettings.gateway,
      'resident': _pushSettings.residentNotification,
    });
    if (status != null) {
      _pushStatus.updateFromNative(status);
      // The service state survives the process; the mirror does not. Adopt the
      // native answer so the next _setFallbackKeepAlive(false) actually clears
      // a fallback an earlier run left on, instead of being skipped as a no-op.
      final nativeKeepAlive = _pushStatus.keepAlive;
      _keepAliveApplied = nativeKeepAlive;
      _fallbackKeepAlive =
          nativeKeepAlive && _pushSettings.kind != PushServiceKind.inApp;
    }
    if (_pushSettings.kind == PushServiceKind.unifiedPush) {
      final registration = await _nativeCall('getUnifiedPushRegistration');
      unawaited(_applyUnifiedPushRegistration(registration));
    } else {
      _unifiedCredentials = null;
    }
  }

  Future<void> _consumePendingNotificationTap() async {
    final result = await _nativeCall('consumeNotificationTap');
    final payload = result?['payload'];
    if (payload is String && payload.isNotEmpty) {
      NotificationController.shared.openPayload(payload);
    }
  }

  void _loadLastRegistrationRecord() {
    final raw = _recordPreferences?.getString(_lastRegistrationKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _lastRegistrationRecord = decoded.map(
          (key, value) => MapEntry(key.toString(), value),
        );
      }
    } catch (_) {}
  }

  Future<void> _saveLastRegistrationRecord(Map<String, dynamic> record) async {
    _lastRegistrationRecord = record;
    await _recordPreferences?.setString(
      _lastRegistrationKey,
      jsonEncode(record),
    );
  }

  Future<void> _clearLastRegistrationRecord() async {
    _lastRegistrationRecord = null;
    await _recordPreferences?.remove(_lastRegistrationKey);
  }

  void _pushSettingsChanged() {
    _lastRegistrationSignature = null;
    _resetRetryBudget();
    // Failures belonged to the previous transport; the new choice starts with
    // a clean slate.
    fallbackPolicy.reset();
    _fcmFailurePermanent = false;
    _pushStatus.update(activeKind: _pushSettings.kind, clearError: true);
    unawaited(_applyNativePushMode());
    final kind = _pushSettings.kind;
    if (kind == PushServiceKind.fcm || kind == PushServiceKind.microG) {
      unawaited(_bootstrapFCM());
    } else {
      unawaited(_tokenRefreshSub?.cancel());
      _tokenRefreshSub = null;
      unawaited(_foregroundMessageSub?.cancel());
      _foregroundMessageSub = null;
      _fcmStarted = false;
      _fcmRetryTimer?.cancel();
      _fcmRetryTimer = null;
      _fcmRetryCount = 0;
    }
    if (kind != PushServiceKind.unifiedPush) {
      _unifiedCredentials = null;
    }
    unawaited(_registerIfPossible());
  }

  Future<void> retry() async {
    _lastRegistrationSignature = null;
    _fcmRetryCount = 0;
    _fcmStarted = false;
    _pushStatus.update(clearError: true);
    await _applyNativePushMode();
    final kind = _pushSettings.kind;
    if (kind == PushServiceKind.fcm || kind == PushServiceKind.microG) {
      await _bootstrapFCM();
    }
    await _registerIfPossible();
  }

  Future<void> _bootstrapFCM() async {
    if (_fcmStarted) return;
    if (_pushSettings.kind != PushServiceKind.fcm &&
        _pushSettings.kind != PushServiceKind.microG) {
      return;
    }
    _fcmRetryTimer?.cancel();
    _fcmStarted = true;
    _fcmBootstrapPending = true;
    FCMBootstrap? bootstrap;
    try {
      bootstrap = await (debugFCMBootstrap?.call() ?? _liveFCMBootstrap());
    } finally {
      _fcmBootstrapPending = false;
    }
    if (bootstrap == null) {
      _fcmStarted = false;
      debugPrint('FCM registration skipped: no usable token');
      // A temporary network failure must not switch transports on the first
      // try. Only a failure streak long enough to be an outage (or one that
      // cannot ever recover, like a missing Firebase config) starts the
      // keep-alive; the status stays "registering" while the retries run.
      final fallback = fallbackPolicy.recordFailure(
        permanent: _fcmFailurePermanent,
      );
      _pushStatus.update(
        error: fallback ? 'fcm_unavailable' : null,
        detail: _fcmFailure ?? 'no FCM token',
      );
      if (fallback) await _setFallbackKeepAlive(true);
      unawaited(_registerIfPossible());
      _scheduleFCMRetry();
      return;
    }
    if (_pushSettings.kind != PushServiceKind.fcm &&
        _pushSettings.kind != PushServiceKind.microG) {
      // The transport changed while getToken() was in flight; the listeners
      // this pass would create would belong to nobody and never be cancelled.
      return;
    }
    _fcmRetryCount = 0;
    _setDeviceToken(bootstrap.initialToken);
    unawaited(_registerIfPossible());
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = bootstrap.tokenRefresh.listen((token) {
      _setDeviceToken(token);
      unawaited(_registerIfPossible());
    });
    await _foregroundMessageSub?.cancel();
    _foregroundMessageSub = bootstrap.foregroundMessages.listen(
      _handleFCMForegroundMessage,
    );
  }

  /// Retry delays for a failed token fetch. microG can take a few seconds
  /// after boot to bind its GMS service, and a phone that lost its network for
  /// a while must still register on its own once the radio comes back — so the
  /// schedule backs off to five minutes and then keeps trying for as long as
  /// the transport is selected. The user's cancel switch is the transport
  /// picker, not a failed attempt.
  static const _fcmRetryDelays = [
    Duration(seconds: 20),
    Duration(seconds: 40),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  void _scheduleFCMRetry() {
    if (_pushSettings.kind != PushServiceKind.fcm &&
        _pushSettings.kind != PushServiceKind.microG) {
      return;
    }
    final delay =
        _fcmRetryDelays[_fcmRetryCount.clamp(0, _fcmRetryDelays.length - 1)];
    _fcmRetryCount++;
    _fcmRetryTimer?.cancel();
    _fcmRetryTimer = Timer(delay, () {
      if (_pushSettings.kind != PushServiceKind.fcm &&
          _pushSettings.kind != PushServiceKind.microG) {
        return;
      }
      unawaited(_bootstrapFCM());
    });
  }

  Future<FCMBootstrap?> _liveFCMBootstrap() async {
    try {
      // Do not wait for main's idle telemetry task: it can be delayed for
      // longer than any sensible registration timeout on a cold start. When
      // the native google-services config exists, initialize without explicit
      // options so FlutterFire adopts FirebaseInitProvider's [DEFAULT] app
      // (passing the hardcoded options here throws "already exists").
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp().timeout(const Duration(seconds: 15));
      }
      if (Firebase.apps.isEmpty) {
        debugPrint('FCM registration skipped: Firebase has no default app');
        _fcmFailure = 'Firebase has no default app';
        _fcmFailurePermanent = true;
        return null;
      }
      // Token retrieval is independent of the POST_NOTIFICATIONS dialog; the
      // notification controller owns the permission prompt and this bootstrap
      // must not block behind it.
      final token = await FirebaseMessaging.instance.getToken().timeout(
        const Duration(seconds: 15),
      );
      if (token == null || token.trim().isEmpty) {
        debugPrint('FCM registration skipped: empty device token');
        _fcmFailure = 'empty FCM token';
        return null;
      }
      _fcmFailure = null;
      _fcmFailurePermanent = false;
      return FCMBootstrap(
        initialToken: token,
        tokenRefresh: FirebaseMessaging.instance.onTokenRefresh,
        foregroundMessages: FirebaseMessaging.onMessage,
      );
    } on TimeoutException catch (error) {
      debugPrint('FCM registration timed out: $error');
      _fcmFailure = 'getToken timed out';
      _fcmFailurePermanent = Firebase.apps.isEmpty;
      return null;
    } catch (error) {
      debugPrint('FCM registration failed: $error');
      _fcmFailure = error.toString();
      _fcmFailurePermanent = Firebase.apps.isEmpty;
      return null;
    }
  }

  void _handleFCMForegroundMessage(RemoteMessage message) {
    final payload = telegramPushPayloadFromFCMData(message.data);
    if (payload == null) return;
    unawaited(_processPush(payload));
  }

  /// Routes a Telegram FCM payload to the account that owns it. Telegram's
  /// payload carries a `user_id` naming the receiving account, and a multi-
  /// account client must not feed account A's push into account B's TDLib.
  Future<void> _processPush(Map<String, dynamic> payload) => _processPushJson(
    jsonEncode(payload),
    payloadUserId: jsonInt(payload['user_id']),
  );

  /// Handles a push payload that already arrived as JSON — FCM data, the
  /// UnifiedPush bridge's decrypted `{"p": ...}` body, or a plaintext simple
  /// push. TDLib's `processPushNotification` accepts the payload verbatim and
  /// performs any additional decryption it asked the server for.
  Future<void> _processPushJson(String payload, {int? payloadUserId}) async {
    if (payload.trim().isEmpty) return;
    // The payload's own user id is authoritative; the receiver-id table is a
    // shortcut that is only evaluated on the active client, so it must not be
    // allowed to override it.
    final targetClientId =
        _clientIdForPushUserId(payloadUserId) ??
        _clientIdForPushUserId(_userIdInsidePayload(payload)) ??
        _clientIdForPushReceiver(payload);
    final request = {'@type': 'processPushNotification', 'payload': payload};
    try {
      if (targetClientId != null) {
        await _client.queryTo(request, targetClientId);
      } else {
        await _client.query(request);
      }
    } catch (error) {
      debugPrint('processPushNotification failed: $error');
    }
  }

  int? _userIdInsidePayload(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      final custom = decoded['custom'];
      return jsonInt(decoded['user_id']) ??
          jsonInt(custom is Map ? custom['user_id'] : null);
    } catch (_) {
      return null;
    }
  }

  int? _clientIdForPushReceiver(String payload) {
    if (_clientIdByReceiverId.isEmpty) return null;
    try {
      final result = _client.execute({
        '@type': 'getPushReceiverId',
        'payload': payload,
      });
      final receiverId = jsonInt(result?['id']);
      if (receiverId == null || receiverId == 0) return null;
      return _clientIdByReceiverId[receiverId];
    } catch (_) {}
    return null;
  }

  /// Registration runs when something changes — a token, a preference, an
  /// account — but a transient failure (a timeout, an account that is not
  /// ready yet) had no second chance until the user touched settings.
  static const _retryDelays = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];
  int _retryAttempt = 0;
  Timer? _retryTimer;

  void _resetRetryBudget() {
    _retryAttempt = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _scheduleRetry() {
    if (_retryAttempt >= _retryDelays.length) return;
    final delay = _retryDelays[_retryAttempt++];
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (_running) unawaited(_registerIfPossible());
    });
  }

  int? _clientIdForPushUserId(int? userId) {
    if (userId == null) return null;
    for (final entry in _knownUserIdsByClient.entries) {
      if (entry.value == userId) return entry.key;
    }
    return null;
  }

  /// accountId → userId, filled by each registration pass so push routing can
  /// pick the owning TDLib client without another getMe round trip.
  final Map<int, int> _knownUserIdsByClient = {};

  void _preferencesChanged() {
    _lastRegistrationSignature = null;
    _resetRetryBudget();
    unawaited(_registerIfPossible());
  }

  Future<dynamic> _handleNativeMethod(MethodCall call) async {
    switch (call.method) {
      case 'deviceToken':
        _setDeviceToken(call.arguments as String?);
        unawaited(_registerIfPossible());
      case 'registrationError':
        debugPrint('APNs registration failed: ${call.arguments}');
      case 'pushPayload':
        final payload = call.arguments;
        if (payload is String) {
          unawaited(_processPushJson(payload));
        } else if (payload is Map) {
          unawaited(
            _processPush(
              payload.map((key, value) => MapEntry(key.toString(), value)),
            ),
          );
        }
      case 'unifiedPushRegistration':
        unawaited(_applyUnifiedPushRegistration(call.arguments));
      case 'pushStatus':
        final status = call.arguments;
        if (status is Map) {
          _pushStatus.updateFromNative(
            status.map((key, value) => MapEntry(key.toString(), value)),
          );
        }
      case 'pushWake':
        unawaited(_wakeAccounts());
      case 'notificationTap':
        final payload = call.arguments;
        if (payload is String && payload.isNotEmpty) {
          NotificationController.shared.openPayload(payload);
        }
    }
  }

  Future<void> _applyUnifiedPushRegistration(Object? value) async {
    final credentials = UnifiedPushCredentials.fromMap(value);
    _unifiedCredentials = credentials;
    if (credentials == null) {
      _pushStatus.update(
        clearEndpoint: true,
        registered: false,
        keepAlive:
            _fallbackKeepAlive || _pushSettings.kind == PushServiceKind.inApp,
      );
      if (_pushSettings.kind == PushServiceKind.unifiedPush) {
        // The distributor dropped the registration, so the endpoint the server
        // still holds is dead: every message posted to it is lost. Forget the
        // signature so the next pass revokes it, hold the connection open
        // meanwhile, and try to get a new endpoint.
        _lastRegistrationSignature = null;
        await _setFallbackKeepAlive(true);
        unawaited(_registerIfPossible());
      }
      return;
    }
    _lastRegistrationSignature = null;
    _pushStatus.update(
      distributor: credentials.distributor,
      endpoint: credentials.endpoint,
      clearError: true,
    );
    unawaited(_registerIfPossible());
  }

  Future<void> _wakeAccounts() async {
    for (final clientId in _client.registeredClientIds.toList()) {
      try {
        // Any query resumes a suspended TDLib connection.
        await _client.queryTo(
          {'@type': 'getOption', 'name': 'version'},
          clientId,
          timeout: const Duration(seconds: 5),
        );
      } catch (_) {}
    }
  }

  void _handleTdUpdate(Map<String, dynamic> update) {
    if (update.type == 'updateConnectionState') {
      // The network is back: a scheduled token retry does not have to wait out
      // its backoff. Only the presence of a pending retry matters, so the
      // steady stream of connection updates on a healthy account is a no-op.
      if (update.obj('state')?.type != 'connectionStateReady') return;
      if (_fcmRetryTimer == null) return;
      final now = DateTime.now();
      final last = _lastNetworkRetryAt;
      if (last != null && now.difference(last) < const Duration(seconds: 15)) {
        return;
      }
      _lastNetworkRetryAt = now;
      _fcmRetryTimer?.cancel();
      _fcmRetryTimer = null;
      _fcmRetryCount = 0;
      if (_pushSettings.kind == PushServiceKind.fcm ||
          _pushSettings.kind == PushServiceKind.microG) {
        unawaited(_bootstrapFCM());
      }
      return;
    }
    if (update.type != 'updateAuthorizationState') return;
    final state = update.obj('authorization_state');
    if (state?.type == 'authorizationStateReady') {
      unawaited(_registerIfPossible());
    }
  }

  void _setDeviceToken(String? token) {
    final normalized = token?.trim();
    // A new token is a new registration problem: the delays spent on the old
    // one must not silence the retries for this one.
    if (normalized != _deviceToken) _resetRetryBudget();
    if (normalized == null || normalized.isEmpty) {
      // A revoked token is a lost registration: keep handing the old one to
      // the server and every push lands nowhere. Drop it so the next pass
      // deregisters instead of re-registering a dead token.
      if (_deviceToken == null) return;
      _deviceToken = null;
      _lastRegistrationSignature = null;
      return;
    }
    if (_deviceToken == normalized) return;
    _deviceToken = normalized;
    _lastRegistrationSignature = null;
  }

  Future<void> _registerIfPossible() =>
      _registrationDrain.run(_registerOnceIfPossible);

  Future<void> _registerOnceIfPossible() async {
    if (!_running) return;
    final kind = debugPlatformName() == 'android'
        ? _pushSettings.kind
        : PushServiceKind.fcm;
    // A device token nobody can show is worse than none: the server stops
    // waking the app and the socket fallback is what still delivers. Keep the
    // fallback on and say why instead of registering.
    if (debugPlatformName() == 'android' &&
        !NotificationController.shared.systemNotificationsAvailable) {
      // Notifications are off system-wide: no transport can deliver, so the
      // failure is permanent by definition.
      fallbackPolicy.recordFailure(permanent: true);
      await _setFallbackKeepAlive(true);
      _pushStatus.update(error: 'notifications_disabled', registered: false);
      return;
    }
    try {
      final readyUsersByClient = await _readyUsersByClient();
      final usersByClient = <int, int>{
        for (final entry in readyUsersByClient.entries)
          if (_preferences.receivesNotificationsFrom(
            userId: entry.value,
            isActiveAccount: entry.key == _client.activeClientId,
          ))
            entry.key: entry.value,
      };
      if (usersByClient.isEmpty) {
        // An empty result is ambiguous: every slot may have failed its probe
        // (transient, the mapping is still right) or the accounts may really
        // be gone. Drop only the entries whose client no longer exists.
        final live = _client.registeredClientIds.toSet();
        _knownUserIdsByClient.removeWhere(
          (clientId, _) => !live.contains(clientId),
        );
        return;
      }
      final userIds = usersByClient.values.toSet().toList()..sort();
      _knownUserIdsByClient
        ..clear()
        ..addAll(usersByClient);

      final tokens = switch (kind) {
        PushServiceKind.inApp => <Map<String, dynamic>>[],
        PushServiceKind.unifiedPush =>
          _unifiedCredentials?.isComplete ?? false
              ? unifiedPushDeviceTokens(_unifiedCredentials!)
              : null,
        PushServiceKind.fcm || PushServiceKind.microG =>
          _deviceToken == null
              ? null
              : [
                  deviceTokenRequestFor(
                    platform: debugPlatformName(),
                    token: _deviceToken!,
                    // TDLib generates a 256-byte MTProto auth key, sends it as
                    // the registerDevice secret, and decrypts the payload in
                    // processPushNotification. The cost is that a process with
                    // no engine cannot read the payload, which is exactly what
                    // the native fallback notification assumes.
                    encrypt: true,
                    // Sandbox is a signing question, not a debug one: a
                    // profile build is signed for development and gets a
                    // sandbox token too.
                    isAppSandbox: !kReleaseMode,
                  )!,
                ],
      };
      if (tokens == null) {
        if (debugPlatformName() == 'android') {
          // The FCM token request has not finished yet. Marking the transport
          // unavailable here would flash (or pin) an error before getToken()
          // has had a chance to return; wait for the bootstrap result instead.
          if ((kind == PushServiceKind.fcm || kind == PushServiceKind.microG) &&
              _fcmBootstrapPending) {
            _pushStatus.update(clearError: true);
            return;
          }
          // The chosen transport has nothing to register yet. Do not leave a
          // previous transport's subscription alive next to it; a stale FCM
          // token plus a UnifiedPush endpoint double-posts every message.
          await _deregisterPrevious(usersByClient);
          if (kind == PushServiceKind.unifiedPush) {
            // No distributor is a permanent condition of this device.
            fallbackPolicy.recordFailure(permanent: true);
            _pushStatus.update(error: 'unified_unavailable');
            await _setFallbackKeepAlive(true);
          } else {
            // The FCM bootstrap already recorded this failure. Stay on
            // "registering" until the streak becomes an outage; the keep-alive
            // only starts once the policy says so.
            final engaged = fallbackPolicy.engaged;
            _pushStatus.update(error: engaged ? 'fcm_unavailable' : null);
            if (engaged) await _setFallbackKeepAlive(true);
          }
        }
        return;
      }

      final signature =
          '$kind|${jsonEncode(tokens)}|$kDebugMode|${userIds.join(',')}';
      if (_lastRegistrationSignature == signature) return;
      if (tokens.isEmpty) {
        await _deregisterPrevious(usersByClient);
        _lastRegistrationSignature = signature;
        _pushStatus.update(
          registered: false,
          keepAlive: true,
          clearError: true,
        );
        await _setFallbackKeepAlive(false);
        await _saveLastRegistrationRecord({
          'kind': kind.name,
          'tokens': const <Map<String, dynamic>>[],
        });
        return;
      }

      await _deregisterPrevious(
        usersByClient,
        // The account set is part of the identity: when an account is signed
        // out or stops receiving, its registration has to be revoked too.
        unlessSignature: '$kind|${jsonEncode(tokens)}|${userIds.join(',')}',
      );
      _clientIdByReceiverId.clear();
      for (final entry in usersByClient.entries) {
        final otherUserIds = userIds
            .where((userId) => userId != entry.value)
            .toList(growable: false);
        for (final token in tokens) {
          final result = await _client.queryTo(
            {
              '@type': 'registerDevice',
              'device_token': token,
              'other_user_ids': otherUserIds,
            },
            entry.key,
            timeout: const Duration(seconds: 8),
          );
          final receiverId = jsonInt(result['id']);
          if (receiverId != null) {
            _clientIdByReceiverId[receiverId] = entry.key;
          }
        }
      }
      _lastRegistrationSignature = signature;
      await _saveLastRegistrationRecord({'kind': kind.name, 'tokens': tokens});
      _retryAttempt = 0;
      _retryTimer?.cancel();
      _retryTimer = null;
      fallbackPolicy.recordSuccess();
      await _setFallbackKeepAlive(false);
      _pushStatus.update(
        registered: true,
        keepAlive: false,
        clearError: true,
        clearDetail: true,
      );
      // The service extension stamps the slot onto a delivered push, so it
      // needs the mapping before the next one arrives rather than at tap time.
      await _publishAccountSlots(usersByClient);
      debugPrint('Registered $kind push device token with TDLib');
    } catch (error) {
      debugPrint('TDLib push device registration failed: $error');
      // One failed round trip (a timeout while the socket reconnects) is not
      // an outage: keep the transport's own state until the policy has seen a
      // long-enough streak, then hold the connection open as the fallback.
      final engaged = fallbackPolicy.recordFailure(permanent: false);
      _pushStatus.update(
        error: engaged ? 'registration_failed' : null,
        registered: false,
        detail: error.toString(),
      );
      if (engaged) await _setFallbackKeepAlive(true);
      _scheduleRetry();
    }
  }

  /// Removes whatever transport was registered in an earlier run (or earlier
  /// in this one) before a different token takes its place.
  Future<void> _deregisterPrevious(
    Map<int, int> usersByClient, {
    String? unlessSignature,
  }) async {
    final record = _lastRegistrationRecord;
    if (record == null) return;
    final previousTokens = record['tokens'];
    if (previousTokens is! List || previousTokens.isEmpty) return;
    final previousSignature = '${record['kind']}|${jsonEncode(previousTokens)}';
    if (unlessSignature != null && previousSignature == unlessSignature) {
      return;
    }
    final userIds = usersByClient.values.toSet().toList()..sort();
    for (final entry in usersByClient.entries) {
      final otherUserIds = userIds
          .where((userId) => userId != entry.value)
          .toList(growable: false);
      for (final rawToken in previousTokens) {
        if (rawToken is! Map) continue;
        final token = rawToken.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        final empty = _emptyDeviceToken(token);
        if (empty == null) continue;
        try {
          await _client.queryTo(
            {
              '@type': 'registerDevice',
              'device_token': empty,
              'other_user_ids': otherUserIds,
            },
            entry.key,
            timeout: const Duration(seconds: 8),
          );
        } catch (error) {
          debugPrint('Push deregistration failed: $error');
        }
      }
    }
    await _clearLastRegistrationRecord();
  }

  Map<String, dynamic>? _emptyDeviceToken(Map<String, dynamic> token) {
    switch (token['@type']) {
      case 'deviceTokenFirebaseCloudMessaging':
        return {...token, 'token': ''};
      case 'deviceTokenWebPush':
        return {
          ...token,
          'endpoint': '',
          'p256dh_base64url': '',
          'auth_base64url': '',
        };
      case 'deviceTokenSimplePush':
        return {...token, 'endpoint': ''};
      default:
        return null;
    }
  }

  Future<void> _setFallbackKeepAlive(bool enabled) async {
    if (debugPlatformName() != 'android') return;
    if (!kPushKeepAliveAvailable) return;
    if (_pushSettings.kind == PushServiceKind.inApp) return;
    // The mirror is process-local while the service state survives in native
    // prefs. Turning the fallback OFF is therefore always sent: a stale "on"
    // from an earlier run is exactly what keeps a notification alive in a
    // transport that never asked for it. Only the "on" direction may be
    // skipped.
    if (enabled && _fallbackKeepAlive && _keepAliveApplied) return;
    _keepAliveApplied = enabled;
    _fallbackKeepAlive = enabled;
    await _nativeCall('setKeepAlive', {'enabled': enabled});
    _pushStatus.update(keepAlive: enabled);
  }

  Future<void> _publishAccountSlots(Map<int, int> usersByClient) async {
    if (!Platform.isIOS) return;
    final slotsByUserId = <int, int>{};
    for (final entry in usersByClient.entries) {
      final slot = _client.slotForClient(entry.key);
      if (slot != null) slotsByUserId[entry.value] = slot;
    }
    try {
      await const IOSCommunicationNotificationBridge().setAccountSlots(
        slotsByUserId,
      );
    } catch (error) {
      debugPrint('Publishing notification account slots failed: $error');
    }
  }

  Future<Map<int, int>> _readyUsersByClient() async {
    final usersByClient = <int, int>{};
    for (final slot in _client.configuredSlots) {
      final clientId = _client.clientId(slot);
      if (clientId == null) continue;
      try {
        final state = await _client.queryTo(
          {'@type': 'getAuthorizationState'},
          clientId,
          timeout: const Duration(seconds: 2),
        );
        if (state.type != 'authorizationStateReady') continue;
        final me = await _client.queryTo(
          {'@type': 'getMe'},
          clientId,
          timeout: const Duration(seconds: 3),
        );
        final userId = me.int64('id');
        if (userId != null) usersByClient[clientId] = userId;
      } catch (_) {
        continue;
      }
    }
    return usersByClient;
  }

  Future<void> stop() async {
    _preferences.removeListener(_preferencesChanged);
    _pushSettings.removeListener(_pushSettingsChanged);
    await _sub?.cancel();
    _sub = null;
    await _accountSub?.cancel();
    _accountSub = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    await _foregroundMessageSub?.cancel();
    _foregroundMessageSub = null;
    _fcmRetryTimer?.cancel();
    _fcmRetryTimer = null;
    _fcmRetryCount = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
    _fcmBootstrapPending = false;
    _running = false;
    _fcmStarted = false;
    _fcmFailurePermanent = false;
    // The FCM token belongs to a live FCM subscription; a stopped registrar
    // re-fetches it through the bootstrap instead of registering a stale one.
    _deviceToken = null;
    _lastRegistrationSignature = null;
    fallbackPolicy.reset();
  }
}

/// The FCM surface [PushDeviceRegistrar] needs, mirrored by tests.
class FCMBootstrap {
  const FCMBootstrap({
    required this.initialToken,
    required this.tokenRefresh,
    required this.foregroundMessages,
  });

  final String? initialToken;
  final Stream<String> tokenRefresh;
  final Stream<RemoteMessage> foregroundMessages;
}
