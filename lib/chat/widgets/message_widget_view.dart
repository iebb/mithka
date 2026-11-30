import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../components/app_icons.dart';
import '../../components/confirm_dialog.dart';
import '../../components/toast.dart';
import '../../platform/ohos_support.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../mini_apps/telegram_webview_security.dart';
import 'message_widget_document.dart';
import 'message_widget_policy.dart';

/// What a widget bubble needs from the chat that shows it. Every query goes
/// to the account that owns the message, never to whichever account is
/// active.
class MessageWidgetHost {
  const MessageWidgetHost({
    required this.accountSlot,
    required this.chatId,
    required this.chatType,
    required this.isPrivateChatWithBot,
    required this.query,
    required this.viewer,
    required this.openExternalLink,
    required this.openTelegramLink,
  });

  final int accountSlot;
  final int chatId;
  final String? chatType;
  final bool isPrivateChatWithBot;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> request)
  query;

  /// The current user in WebAppUser shape, for widgets that may ask.
  final Future<Map<String, Object?>?> Function() viewer;
  final Future<void> Function(Uri url) openExternalLink;
  final Future<void> Function(Uri url) openTelegramLink;

  String storageKey(int messageId) => '$accountSlot:$chatId:$messageId';
}

/// Whether this build can run a widget inside a message bubble. Desktop
/// platforms have no in-list WebView and show the static card instead.
bool get messageWidgetWebViewSupported =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS || isOhos);

Future<bool>? _messageWidgetSandboxAvailable;

Future<bool> messageWidgetSandboxAvailable() {
  if (kIsWeb || !Platform.isAndroid) return Future.value(true);
  return _messageWidgetSandboxAvailable ??= () async {
    try {
      final info = await const MethodChannel(
        'mithka/app_info',
      ).invokeMapMethod<String, Object?>('info');
      final sdkInt = info?['sdkInt'];
      return messageWidgetAndroidSdkSupported(sdkInt is int ? sdkInt : null);
    } catch (_) {
      return false;
    }
  }();
}

/// Theme parameters and CSS variables for a widget on a bubble.
({Map<String, String> themeParams, Map<String, String> cssVariables})
messageWidgetTheme({
  required Brightness brightness,
  required Color background,
  required Color foreground,
  required Color secondary,
  required Color link,
  required Color accent,
  required double fontSize,
  required Map<String, num> safeArea,
}) {
  final separator = Color.alphaBlend(
    foreground.withValues(alpha: 0.14),
    background,
  );
  final secondaryBackground = Color.alphaBlend(
    foreground.withValues(alpha: 0.07),
    background,
  );
  final params = <String, String>{
    'bg_color': messageWidgetHexColor(background),
    'text_color': messageWidgetHexColor(foreground),
    'hint_color': messageWidgetHexColor(secondary),
    'link_color': messageWidgetHexColor(link),
    'button_color': messageWidgetHexColor(accent),
    'button_text_color': '#ffffff',
    'secondary_bg_color': messageWidgetHexColor(secondaryBackground),
    'accent_text_color': messageWidgetHexColor(link),
    'subtitle_text_color': messageWidgetHexColor(secondary),
    'destructive_text_color': '#ff3b30',
    'section_bg_color': messageWidgetHexColor(background),
    'section_header_text_color': messageWidgetHexColor(secondary),
    'section_separator_color': messageWidgetHexColor(separator),
    'header_bg_color': messageWidgetHexColor(background),
    'bottom_bar_bg_color': messageWidgetHexColor(background),
  };
  final scheme = brightness == Brightness.dark ? 'dark' : 'light';
  final css = <String, String>{
    for (final entry in params.entries)
      '--tg-theme-${entry.key.replaceAll('_', '-')}': entry.value,
    '--tg-color-scheme': scheme,
    '--tg-text-font-size': '${fontSize.toStringAsFixed(1)}px',
    '--tg-text-line-height': '1.35',
    '--tg-text-padding': '8px 12px',
    '--tg-button-bg': params['button_color']!,
    '--tg-button-text': params['button_text_color']!,
    '--tg-button-radius': '10px',
    '--tg-button-font': '600 15px system-ui,sans-serif',
    '--tg-button-padding': '0 14px',
    '--tg-button-height': '36px',
    '--tg-button-pressed-opacity': '0.7',
    '--tg-button-disabled-opacity': '0.45',
    ...messageWidgetSafeAreaCss(safeArea),
  };
  return (themeParams: params, cssVariables: css);
}

Map<String, String> messageWidgetSafeAreaCss(Map<String, num> safeArea) => {
  '--tg-content-safe-area-inset-top': '0px',
  '--tg-content-safe-area-inset-left': '0px',
  '--tg-content-safe-area-inset-right': '0px',
  '--tg-content-safe-area-inset-bottom': '${safeArea['bottom'] ?? 0}px',
  '--tg-content-safe-area-corner-left': '${safeArea['cornerLeft'] ?? 0}px',
  '--tg-content-safe-area-corner-right': '${safeArea['cornerRight'] ?? 0}px',
};

String messageWidgetHexColor(Color color) {
  String channel(double value) =>
      (value * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${channel(color.r)}${channel(color.g)}${channel(color.b)}';
}

/// Web Storage and the measured height survive the widget being rebuilt
/// while the app runs. They are kept in memory only, never on disk, and are
/// keyed by account, chat and message so one widget cannot read another's.
@visibleForTesting
final Map<String, Map<String, Map<String, String>>> messageWidgetStorage = {};
final Map<String, double> _messageWidgetHeights = {};

/// Remembers widgets that were running when the app died, so a widget that
/// crashes its renderer (which can take an Android app down with it) does not
/// crash-loop the chat. After two such deaths it waits for a tap.
class MessageWidgetCrashGuard {
  MessageWidgetCrashGuard(this.key);

  static const _prefix = 'mithka.messageWidget.crash.';
  static const int stopAfter = 2;
  final String key;

  String get _running => '$_prefix$key.running';
  String get _count => '$_prefix$key.count';

  Future<bool> isStopped() async {
    final prefs = await SharedPreferences.getInstance();
    var count = prefs.getInt(_count) ?? 0;
    if (prefs.getBool(_running) ?? false) {
      count++;
      await prefs.setInt(_count, count);
      await prefs.remove(_running);
    }
    return count >= stopAfter;
  }

  Future<void> started() async =>
      (await SharedPreferences.getInstance()).setBool(_running, true);

  /// The widget ran long enough, or was closed normally.
  Future<void> settled({bool healthy = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_running);
    if (healthy) await prefs.remove(_count);
  }

  Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_running);
    await prefs.remove(_count);
  }
}

enum _WidgetPhase { idle, waitingForTap, running, stopped }

class MessageWidgetView extends StatefulWidget {
  const MessageWidgetView({
    super.key,
    required this.message,
    required this.widgetContent,
    required this.host,
    required this.maxWidth,
    required this.background,
    required this.foreground,
    required this.secondary,
    required this.link,
    required this.accent,
    required this.fontSize,
    required this.captionBelow,
    this.borderRadius,
  });

  final ChatMessage message;
  final MessageWidget widgetContent;
  final MessageWidgetHost? host;
  final double maxWidth;
  final Color background;
  final Color foreground;
  final Color secondary;
  final Color link;
  final Color accent;
  final double fontSize;

  /// With a caption below, the time sits in the caption line and nothing
  /// covers the widget.
  final bool captionBelow;
  final BorderRadius? borderRadius;

  @override
  State<MessageWidgetView> createState() => _MessageWidgetViewState();
}

class _MessageWidgetViewState extends State<MessageWidgetView>
    with WidgetsBindingObserver {
  final MessageWidgetTapGate _tapGate = MessageWidgetTapGate();
  final MessageWidgetRequestLimiter _limiter = MessageWidgetRequestLimiter();
  final MessageWidgetHapticLimiter _haptics = MessageWidgetHapticLimiter();
  final String _nonce = newTelegramWebViewBridgeNonce();
  WebViewController? _controller;
  _WidgetPhase _phase = _WidgetPhase.idle;
  double? _height;
  bool _sandboxAvailable = true;
  bool _active = true;
  bool _watching = false;
  Timer? _pollTimer;
  Timer? _healthyTimer;
  MessageWidgetCrashGuard? _crashGuard;
  Offset? _downPosition;
  DateTime? _downTime;

  MessageWidget get _content => widget.widgetContent;
  MessageWidgetHost? get _host => widget.host;

  String? get _storageKey => _host?.storageKey(widget.message.id);

  MessageWidgetPermissions get _permissions =>
      MessageWidgetPermissions.forMessage(
        _content,
        chatType: _host?.chatType,
        isPrivateChatWithBot: _host?.isPrivateChatWithBot ?? false,
      );

  Map<String, num> get _safeArea => widget.captionBelow
      ? const {'top': 0, 'right': 0, 'bottom': 0, 'left': 0}
      : {
          'top': 0,
          'right': 0,
          'bottom': 22,
          'left': 0,
          'cornerRight': Directionality.of(context) == TextDirection.rtl
              ? 0
              : 64,
          'cornerLeft': Directionality.of(context) == TextDirection.rtl
              ? 64
              : 0,
        };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final key = _storageKey;
    _height = key == null ? null : _messageWidgetHeights[key];
    if (!messageWidgetWebViewSupported || _host == null) return;
    _crashGuard = MessageWidgetCrashGuard(
      base64Url.encode(utf8.encode(key!)).replaceAll('=', ''),
    );
    unawaited(_decideStart());
  }

  Future<void> _decideStart() async {
    final sandboxed = await messageWidgetSandboxAvailable();
    final stopped = await _crashGuard!.isStopped();
    if (!mounted) return;
    // Widget code never runs just because a message arrived: the user
    // starts every widget, so receiving one cannot reach the renderer.
    setState(() {
      _sandboxAvailable = sandboxed;
      _phase = stopped ? _WidgetPhase.stopped : _WidgetPhase.waitingForTap;
    });
  }

  Future<void> _start() async {
    final host = _host;
    if (host == null || _controller != null || !_sandboxAvailable) return;
    final permissions = _permissions;
    Map<String, Object?>? viewer;
    if (permissions.exposesViewer) {
      try {
        viewer = await host.viewer();
      } catch (_) {}
    }
    if (!mounted) return;
    final theme = _theme();
    final storage = messageWidgetStorage[_storageKey!] ?? const {};
    final document = buildMessageWidgetDocument(
      _content.html,
      MessageWidgetBootstrap(
        nonce: _nonce,
        isForward: _content.isCopy,
        chatType: permissions.chatType,
        viewer: permissions.exposesViewer ? viewer : null,
        publicData: _content.publicData.isEmpty ? null : _content.publicData,
        chatData: _content.isCopy || _content.chatData.isEmpty
            ? null
            : _content.chatData,
        colorScheme: Theme.of(context).brightness == Brightness.dark
            ? 'dark'
            : 'light',
        themeParams: theme.themeParams,
        cssVariables: theme.cssVariables,
        safeArea: _safeArea,
        canRequest: permissions.canRequestOnTap,
        canRequestInBackground: permissions.canRequestInBackground,
        storage: storage,
      ),
    );
    final controller = _buildController();
    await _crashGuard?.started();
    _healthyTimer = Timer(const Duration(seconds: 10), () {
      unawaited(_crashGuard?.settled(healthy: true));
    });
    if (!mounted) return;
    setState(() {
      _controller = controller;
      _phase = _WidgetPhase.running;
    });
    await controller.loadHtmlString(document);
  }

  WebViewController _buildController() {
    late final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        mediaTypesRequiringUserAction: PlaybackMediaTypes.values.toSet(),
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }
    final controller =
        WebViewController.fromPlatformCreationParams(
            params,
            // Widgets never get the camera, microphone or any other device.
            onPermissionRequest: (request) => unawaited(request.deny()),
          )
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(const Color(0x00000000))
          ..enableZoom(false)
          ..addJavaScriptChannel(
            messageWidgetBridgeName,
            onMessageReceived: (message) =>
                unawaited(_handleBridgeMessage(message.message)),
          )
          ..setNavigationDelegate(
            NavigationDelegate(
              // A widget cannot navigate: only the initial document loads.
              onNavigationRequest: (request) =>
                  request.isMainFrame && request.url == 'about:blank'
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent,
              onWebResourceError: (error) {
                if (error.errorType ==
                        WebResourceErrorType.webContentProcessTerminated &&
                    mounted) {
                  _stop();
                }
              },
            ),
          );
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      unawaited(platform.setAllowFileAccess(false));
      unawaited(platform.setAllowContentAccess(false));
      unawaited(platform.setGeolocationEnabled(false));
      unawaited(platform.setMediaPlaybackRequiresUserGesture(true));
    }
    if (platform is WebKitWebViewController) {
      unawaited(platform.setAllowsLinkPreview(false));
      unawaited(platform.setAllowsBackForwardNavigationGestures(false));
    }
    return controller;
  }

  void _stop() {
    _pollTimer?.cancel();
    _healthyTimer?.cancel();
    setState(() {
      _controller = null;
      _phase = _WidgetPhase.stopped;
    });
  }

  ({Map<String, String> themeParams, Map<String, String> cssVariables})
  _theme() => messageWidgetTheme(
    brightness: Theme.of(context).brightness,
    background: widget.background,
    foreground: widget.foreground,
    secondary: widget.secondary,
    link: widget.link,
    accent: widget.accent,
    fontSize: widget.fontSize,
    safeArea: _safeArea,
  );

  @override
  void didUpdateWidget(covariant MessageWidgetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller == null) return;
    final old = oldWidget.widgetContent;
    final next = _content;
    final chatChanged = !next.isCopy && old.chatData != next.chatData;
    final publicChanged = old.publicData != next.publicData;
    if (chatChanged || publicChanged) {
      _deliver({
        'type': 'state',
        if (chatChanged)
          'chatData': next.chatData.isEmpty ? null : next.chatData,
        if (publicChanged)
          'publicData': next.publicData.isEmpty ? null : next.publicData,
      });
    }
    if (oldWidget.background != widget.background ||
        oldWidget.foreground != widget.foreground ||
        oldWidget.link != widget.link) {
      final theme = _theme();
      _deliver({
        'type': 'theme',
        'colorScheme': Theme.of(context).brightness == Brightness.dark
            ? 'dark'
            : 'light',
        'themeParams': theme.themeParams,
        'cssVariables': theme.cssVariables,
      });
    }
    if (oldWidget.captionBelow != widget.captionBelow) {
      _deliver({
        'type': 'safeArea',
        'safeArea': _safeArea,
        'cssVariables': messageWidgetSafeAreaCss(_safeArea),
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _setActive(state == AppLifecycleState.resumed);
  }

  void _setActive(bool value) {
    if (_active == value) return;
    _active = value;
    _deliver({'type': 'active', 'value': value});
    _schedulePoll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _healthyTimer?.cancel();
    if (_phase == _WidgetPhase.running) unawaited(_crashGuard?.settled());
    super.dispose();
  }

  void _deliver(Map<String, Object?> message) {
    final controller = _controller;
    if (controller == null) return;
    final payload = messageWidgetScriptJson({...message, 'nonce': _nonce});
    unawaited(
      controller
          .runJavaScript('window.__mithkaWidgetDeliver($payload);')
          .catchError((_) {}),
    );
  }

  Future<void> _handleBridgeMessage(String raw) async {
    if (!mounted || raw.length > 16 * 1024) return;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map || decoded['nonce'] != _nonce) return;
    switch (decoded['type']) {
      case 'height':
        final value = decoded['value'];
        if (value is num && _content.height == 0) {
          final height = clampMessageWidgetHeight(value.toDouble());
          _messageWidgetHeights[_storageKey!] = height;
          if (height != _height) setState(() => _height = height);
        }
      case 'request':
        await _handleRequest(decoded['id'], decoded['data'], decoded['tap']);
      case 'copy':
        final text = decoded['text'];
        if (!isValidMessageWidgetCopyText(text) || !await _consumeTap()) {
          return;
        }
        await Clipboard.setData(ClipboardData(text: text as String));
        if (mounted) {
          showToast(
            context,
            AppStrings.t(AppStringKeys.messageWidgetCopied, {'value1': text}),
          );
        }
      case 'openLink':
        final uri = messageWidgetExternalLink(decoded['url']);
        if (uri == null || !await _consumeTap() || !mounted) return;
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.messageWidgetOpenLinkTitle,
          message: uri.toString(),
          confirmText: AppStringKeys.messageWidgetOpenLinkConfirm,
        );
        if (confirmed) await _host?.openExternalLink(uri);
      case 'openTelegramLink':
        final uri = messageWidgetTelegramLink(decoded['url']);
        if (uri == null || !await _consumeTap()) return;
        await _host?.openTelegramLink(uri);
      case 'storage':
        _storeWebStorage(decoded['kind'], decoded['data']);
      case 'watch':
        _watching = decoded['on'] == true && _content.isShared;
        _schedulePoll(immediate: true);
      case 'haptic':
        if (!_active ||
            !_haptics.allow(touchedRecently: _tapGate.touchedRecently)) {
          return;
        }
        _playHaptic(decoded['kind'], decoded['style']);
    }
  }

  /// The JavaScript side's tap flag is only a hint. The tap itself must have
  /// been seen by Flutter; platform views may deliver the click a moment
  /// before Flutter's pointer-up, so allow a short grace period.
  Future<bool> _consumeTap() async {
    if (_tapGate.consume()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return _tapGate.consume();
  }

  Future<void> _handleRequest(Object? id, Object? data, Object? tap) async {
    if (id is! int) return;
    void answer({String? result, MessageWidgetRequestError? error}) =>
        _deliver({
          'type': 'answer',
          'id': id,
          if (error != null) 'code': error.code else 'result': result,
        });
    if (!isValidMessageWidgetRequestData(data)) {
      answer(error: MessageWidgetRequestError.failed);
      return;
    }
    final permissions = _permissions;
    var tapped = false;
    if (tap == true && permissions.canRequestOnTap) {
      tapped = await _consumeTap();
    }
    final background = !tapped;
    if (!permissions.canRequestOnTap ||
        (background && !(permissions.canRequestInBackground && _active))) {
      answer(error: MessageWidgetRequestError.notAllowed);
      return;
    }
    final admission = _limiter.begin(background: background);
    if (admission != null) {
      answer(error: admission);
      return;
    }
    try {
      final response = await _host!.query({
        '@type': 'getWidgetQueryAnswer',
        'chat_id': _host!.chatId,
        'message_id': widget.message.id,
        'query_type': {'@type': 'widgetQueryTypeData', 'with_wallet': false},
        'data': base64Encode(utf8.encode(data as String)),
      });
      final result = messageWidgetAnswerData(response['data'] as String? ?? '');
      if (result == null) {
        answer(error: MessageWidgetRequestError.invalidAnswer);
      } else {
        answer(result: result.isEmpty ? null : result);
      }
    } on TdError catch (error) {
      answer(
        error: error.code == 502
            ? MessageWidgetRequestError.timeout
            : error.code == 429
            ? MessageWidgetRequestError.rateLimited
            : MessageWidgetRequestError.failed,
      );
    } catch (_) {
      answer(error: MessageWidgetRequestError.failed);
    } finally {
      _limiter.end();
    }
  }

  void _storeWebStorage(Object? kind, Object? data) {
    if ((kind != 'local' && kind != 'session') || data is! Map) return;
    final values = <String, String>{};
    var size = 0;
    for (final entry in data.entries) {
      final key = entry.key, value = entry.value;
      if (key is! String || value is! String) return;
      size += utf8.encode(key).length + utf8.encode(value).length;
      if (size > 4096) return;
      values[key] = value;
    }
    final key = _storageKey;
    if (key == null) return;
    (messageWidgetStorage[key] ??= {})[kind as String] = values;
  }

  void _schedulePoll({bool immediate = false}) {
    _pollTimer?.cancel();
    if (!_watching || !_active || _controller == null) return;
    _pollTimer = Timer(
      immediate ? Duration.zero : const Duration(seconds: 5),
      _pollPublicData,
    );
  }

  Future<void> _pollPublicData() async {
    final host = _host;
    if (host == null || !_watching || !_active) return;
    var period = 5;
    try {
      final response = await host.query({
        '@type': 'getWidgetPublicData',
        'chat_id': host.chatId,
        'message_id': widget.message.id,
      });
      final data = response['data'] as String? ?? '';
      period = (response['poll_period'] as int? ?? 5).clamp(1, 3600);
      _deliver({'type': 'state', 'publicData': data.isEmpty ? null : data});
    } catch (_) {}
    if (!mounted || !_watching || !_active) return;
    _pollTimer?.cancel();
    _pollTimer = Timer(Duration(seconds: period), _pollPublicData);
  }

  void _playHaptic(Object? kind, Object? style) {
    switch (kind) {
      case 'impact':
        switch (style) {
          case 'light':
            HapticFeedback.lightImpact();
          case 'heavy' || 'rigid':
            HapticFeedback.heavyImpact();
          case 'soft':
            HapticFeedback.selectionClick();
          case 'medium':
            HapticFeedback.mediumImpact();
        }
      case 'notification':
        switch (style) {
          case 'error':
            HapticFeedback.vibrate();
          case 'warning':
            HapticFeedback.mediumImpact();
          case 'success':
            HapticFeedback.lightImpact();
        }
      case 'selection':
        HapticFeedback.selectionClick();
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    _downPosition = event.position;
    _downTime = DateTime.now();
    _tapGate.registerTouch();
  }

  void _onPointerUp(PointerUpEvent event) {
    final down = _downPosition, at = _downTime;
    _downPosition = null;
    _downTime = null;
    if (down == null || at == null) return;
    if ((event.position - down).distance > 10) return;
    if (DateTime.now().difference(at) > const Duration(milliseconds: 500)) {
      return;
    }
    _tapGate.registerTap();
  }

  Future<void> _runAfterTap() async {
    if (_phase == _WidgetPhase.stopped) await _crashGuard?.reset();
    await _start();
  }

  @override
  Widget build(BuildContext context) {
    final size = messageWidgetBoxSize(
      _content,
      bubbleMaxWidth: widget.maxWidth,
    );
    final height =
        size.fixedHeight ?? _height ?? messageWidgetPlaceholderHeight;
    final controller = _controller;
    final Widget child;
    if (controller != null) {
      child = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: (_) => _downPosition = null,
        child: WebViewWidget(
          key: ValueKey('messageWidgetWebView-${widget.message.id}'),
          controller: controller,
          // Taps belong to the widget; drags and holds stay the chat's.
          gestureRecognizers: const {
            Factory<OneSequenceGestureRecognizer>(TapGestureRecognizer.new),
          },
        ),
      );
    } else {
      child = _placeholder(context);
    }
    return ClipRRect(
      borderRadius: widget.borderRadius ?? BorderRadius.zero,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: size.width,
        height: controller == null && _phase != _WidgetPhase.running
            ? null
            : height,
        color: widget.background,
        child: child,
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    final supported =
        messageWidgetWebViewSupported && _host != null && _sandboxAvailable;
    final (icon, label) = switch (_phase) {
      _ when !supported => (
        HeroAppIcons.puzzle,
        AppStringKeys.messageWidgetUnsupported,
      ),
      _WidgetPhase.stopped => (
        HeroAppIcons.exclamationCircle,
        AppStringKeys.messageWidgetStopped,
      ),
      _WidgetPhase.waitingForTap => (
        HeroAppIcons.puzzle,
        AppStringKeys.messageWidgetTapToLoad,
      ),
      _ => (HeroAppIcons.puzzle, AppStringKeys.messageWidgetLoading),
    };
    final tappable =
        supported &&
        (_phase == _WidgetPhase.waitingForTap ||
            _phase == _WidgetPhase.stopped);
    return GestureDetector(
      key: const ValueKey('messageWidgetPlaceholder'),
      behavior: HitTestBehavior.opaque,
      onTap: tappable ? () => unawaited(_runAfterTap()) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 26),
        child: Row(
          children: [
            AppIcon(icon, color: widget.accent, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppStringKeys.messageWidgetTitle.l10n(context),
                    style: TextStyle(
                      color: widget.foreground,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label.l10n(context),
                    style: TextStyle(color: widget.secondary, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
