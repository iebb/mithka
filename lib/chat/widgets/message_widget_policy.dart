import 'dart:convert';

import '../../tdlib/td_models.dart';

/// Height bounds of a widget bubble (core.telegram.org/bots/widgets, Sizes).
const double messageWidgetMinHeight = 50;
const double messageWidgetMaxHeight = 600;
const double messageWidgetMinWidth = 200;
const double messageWidgetPlaceholderHeight = 150;

/// Android 7.x WebView renders in the app's own process unless the device
/// opted in to multiprocess, so a renderer bug there would run inside
/// Mithka. Widgets need Android 8.0+, where the renderer is isolated.
bool messageWidgetAndroidSdkSupported(int? sdkInt) =>
    sdkInt != null && sdkInt >= 26;

/// Limits of the widget bridge. Everything coming from a widget is untrusted
/// bot code, so the app re-checks these natively; the JavaScript checks only
/// reproduce Telegram's error codes.
const int messageWidgetRequestMaxBytes = 64;
const int messageWidgetAnswerMaxBytes = 1024;
const int messageWidgetCopyMaxUnits = 256;
const int messageWidgetLinkMaxLength = 256;
const Duration messageWidgetTapWindow = Duration(milliseconds: 1000);
const Duration messageWidgetRateWindow = Duration(seconds: 5);
const int messageWidgetRateLimit = 5;
const Duration messageWidgetBackgroundSpacing = Duration(seconds: 5);
const Duration messageWidgetHapticTouchWindow = Duration(seconds: 5);
const int messageWidgetHapticsPerSecond = 10;

/// Hosts reserved for openTelegramLink; openLink refuses them.
const Set<String> messageWidgetTelegramHosts = {
  't.me',
  'telegram.me',
  'telegram.dog',
};

enum MessageWidgetRequestError {
  notAllowed('NOT_ALLOWED'),
  busy('BUSY'),
  rateLimited('RATE_LIMITED'),
  timeout('TIMEOUT'),
  failed('FAILED'),
  invalidAnswer('INVALID_ANSWER');

  const MessageWidgetRequestError(this.code);
  final String code;
}

/// Where a widget may ask its bot, per the widget spec's request table.
class MessageWidgetPermissions {
  const MessageWidgetPermissions({
    required this.canRequestOnTap,
    required this.canRequestInBackground,
    required this.chatType,
  });

  factory MessageWidgetPermissions.forMessage(
    MessageWidget widget, {
    required String? chatType,
    required bool isPrivateChatWithBot,
  }) {
    // A forward of a static widget is a frozen copy that can never ask; the
    // server refuses it too, but the app must not expose the viewer to it.
    final onTap = widget.canSendQueries && (!widget.isCopy || widget.isShared);
    return MessageWidgetPermissions(
      canRequestOnTap: onTap,
      canRequestInBackground:
          onTap &&
          widget.canSendBackgroundQueries &&
          !widget.isCopy &&
          isPrivateChatWithBot,
      chatType: widget.isCopy ? null : chatType,
    );
  }

  final bool canRequestOnTap;
  final bool canRequestInBackground;
  final String? chatType;

  /// The viewer is exposed only where the widget may send requests, so a
  /// widget that cannot ask does not learn who is looking.
  bool get exposesViewer => canRequestOnTap;
}

/// Telegram's chat type name for the widget's `chatType`.
String? messageWidgetChatType({
  required int chatId,
  required bool isGroup,
  required bool isChannel,
}) {
  if (isChannel) return 'channel';
  if (isGroup) return chatId <= -1000000000000 ? 'supergroup' : 'group';
  return 'private';
}

final RegExp _widgetViewerUsername = RegExp(r'^[A-Za-z0-9_]{5,32}$');

/// The widget `viewer` for a TDLib `user`, with only the fields the bot also
/// receives with a request. A field outside its rule is left out.
Map<String, Object?>? messageWidgetViewer(Map<String, dynamic> user) {
  final id = user['id'];
  if (id is! int || id <= 0) return null;
  String? name(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty || trimmed.length > 64 ? null : trimmed;
  }

  final usernames = user['usernames'];
  final active = usernames is Map ? usernames['active_usernames'] : null;
  final username = active is List
      ? active.whereType<String>().firstWhere(
          _widgetViewerUsername.hasMatch,
          orElse: () => '',
        )
      : '';
  final first = name(user['first_name']);
  final last = name(user['last_name']);
  return {
    'id': id,
    'first_name': ?first,
    'last_name': ?last,
    if (username.isNotEmpty) 'username': username,
    if (user['is_premium'] == true) 'is_premium': true,
  };
}

bool isValidMessageWidgetRequestData(Object? data) {
  if (data is! String) return false;
  final length = utf8.encode(data).length;
  return length >= 1 && length <= messageWidgetRequestMaxBytes;
}

bool isValidMessageWidgetCopyText(Object? text) =>
    text is String &&
    text.isNotEmpty &&
    text.length <= messageWidgetCopyMaxUnits;

/// The bot's answer as the widget receives it, or null when it is too large
/// to deliver (INVALID_ANSWER).
String? messageWidgetAnswerData(String data) =>
    utf8.encode(data).length <= messageWidgetAnswerMaxBytes ? data : null;

/// Validates an openLink URL: https, at most 256 characters, no user info,
/// and not a Telegram host (those go through openTelegramLink).
Uri? messageWidgetExternalLink(Object? url) {
  final uri = _httpsLink(url);
  if (uri == null) return null;
  return _isTelegramHost(uri.host) ? null : uri;
}

/// Validates an openTelegramLink URL: an https t.me-style link.
Uri? messageWidgetTelegramLink(Object? url) {
  final uri = _httpsLink(url);
  if (uri == null) return null;
  return _isTelegramHost(uri.host) ? uri : null;
}

Uri? _httpsLink(Object? url) {
  if (url is! String) return null;
  if (url.isEmpty || url.length > messageWidgetLinkMaxLength) return null;
  if (url.trim() != url) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme.toLowerCase() != 'https') return null;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  // Reject anything that could hide another authority from the user, such as
  // a backslash or control character that some URL parsers treat as '/'.
  if (url.contains('\\') || url.codeUnits.any((c) => c < 0x21 || c == 0x7f)) {
    return null;
  }
  return uri;
}

bool _isTelegramHost(String host) {
  final lower = host.toLowerCase();
  return messageWidgetTelegramHosts.any(
    (telegram) => lower == telegram || lower.endsWith('.$telegram'),
  );
}

/// Elements that can create a nested browsing context (a fresh JavaScript
/// realm with untouched network APIs such as WebRTC) or change how the
/// document loads. They are outside widget profile 1 and are neutralized in
/// the static HTML before the WebView parses it; the bootstrap script guards
/// the dynamic DOM.
final RegExp _forbiddenWidgetTag = RegExp(
  r'<(?=(?:iframe|frame|frameset|object|embed|portal|fencedframe|applet|base|meta|link)[\s/>])',
  caseSensitive: false,
);

/// Escapes the opening bracket of every forbidden start tag so the HTML parser
/// reads it as text. This runs over the whole document, script text included:
/// an SVG `<script>` is not raw text, so skipping script bodies would let a
/// `<foreignObject><iframe>` through.
String neutralizeMessageWidgetHtml(String html) =>
    html.replaceAll(_forbiddenWidgetTag, '&lt;');

/// One native tap unlocks one privileged call (request, link or copy) within
/// [messageWidgetTapWindow]. Taps are observed by Flutter, outside the
/// WebView, so widget code cannot forge them.
class MessageWidgetTapGate {
  MessageWidgetTapGate({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  DateTime? _grantedAt;
  DateTime? _lastTouch;

  void registerTap() {
    final now = _clock();
    _grantedAt = now;
    _lastTouch = now;
  }

  void registerTouch() => _lastTouch = _clock();

  bool consume() {
    final granted = _grantedAt;
    if (granted == null) return false;
    _grantedAt = null;
    return _clock().difference(granted) <= messageWidgetTapWindow;
  }

  bool get touchedRecently {
    final touch = _lastTouch;
    return touch != null &&
        _clock().difference(touch) <= messageWidgetHapticTouchWindow;
  }
}

/// Admission control for widget requests: one at a time, at most five per
/// five seconds, and background requests no closer than five seconds apart.
class MessageWidgetRequestLimiter {
  MessageWidgetRequestLimiter({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final List<DateTime> _recent = [];
  DateTime? _lastBackground;
  bool _inFlight = false;

  bool get inFlight => _inFlight;

  /// Returns null when the request may start, otherwise the error to report.
  MessageWidgetRequestError? begin({required bool background}) {
    if (_inFlight) return MessageWidgetRequestError.busy;
    final now = _clock();
    _recent.removeWhere((t) => now.difference(t) >= messageWidgetRateWindow);
    if (_recent.length >= messageWidgetRateLimit) {
      return MessageWidgetRequestError.rateLimited;
    }
    if (background) {
      final last = _lastBackground;
      if (last != null &&
          now.difference(last) < messageWidgetBackgroundSpacing) {
        return MessageWidgetRequestError.rateLimited;
      }
      _lastBackground = now;
    }
    _recent.add(now);
    _inFlight = true;
    return null;
  }

  void end() => _inFlight = false;
}

/// Caps haptics at ten per second, only around a real touch.
class MessageWidgetHapticLimiter {
  MessageWidgetHapticLimiter({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final List<DateTime> _recent = [];

  bool allow({required bool touchedRecently}) {
    if (!touchedRecently) return false;
    final now = _clock();
    _recent.removeWhere((t) => now.difference(t) >= const Duration(seconds: 1));
    if (_recent.length >= messageWidgetHapticsPerSecond) return false;
    _recent.add(now);
    return true;
  }
}

/// Width and height of the widget box from its size anchors.
({double width, double? fixedHeight}) messageWidgetBoxSize(
  MessageWidget widget, {
  required double bubbleMaxWidth,
}) {
  final maxWidth = bubbleMaxWidth < messageWidgetMinWidth
      ? messageWidgetMinWidth
      : bubbleMaxWidth;
  final width = widget.width > 0
      ? widget.width.toDouble().clamp(messageWidgetMinWidth, maxWidth)
      : maxWidth;
  final fixedHeight = widget.height > 0
      ? clampMessageWidgetHeight(widget.height.toDouble())
      : null;
  return (width: width.toDouble(), fixedHeight: fixedHeight);
}

double clampMessageWidgetHeight(double height) =>
    height.clamp(messageWidgetMinHeight, messageWidgetMaxHeight).toDouble();
