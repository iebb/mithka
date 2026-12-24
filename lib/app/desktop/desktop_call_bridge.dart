//
//  desktop_call_bridge.dart
//
//  Calls live in the primary window: it owns the media engine, the microphone
//  and the remote assistance session. Every other window sends its request
//  here.
//

import 'package:flutter/foundation.dart';
import 'package:multi_window_manager/multi_window_manager.dart';

import '../../tdlib/td_client.dart';

/// Starts something for a contact. Any registered window may ask.
const desktopCallMethod = 'mithka.call.request';

/// Reads or changes who may control this computer. Settings windows only.
const desktopRemoteAssistContactsMethod = 'mithka.call.remote-assist-contacts';

typedef DesktopCallRequestHandler =
    Future<Map<String, Object?>> Function(
      int accountSlot,
      Map<Object?, Object?> request,
    );

abstract final class DesktopCallBridge {
  static const _refused = <String, Object?>{'ok': false};
  static Map<String, Object?>? _identity;

  /// Set by the primary window.
  static DesktopCallRequestHandler? onCall;
  static DesktopCallRequestHandler? onContacts;

  /// Test seam for the window manager's channel.
  @visibleForTesting
  static Future<Object?> Function(String method, Map<String, Object?> data)?
  debugSend;

  static bool get isChild => _identity != null;

  /// [identity] is what the primary window checks the sender against.
  static void bindChild(Map<String, Object?>? identity) => _identity = identity;

  static Future<Map<Object?, Object?>?> _request(
    String method,
    Map<String, Object?> request,
  ) async {
    final identity = _identity;
    if (identity == null) return null;
    final data = {...identity, 'request': request};
    try {
      final send = debugSend;
      final reply = send != null
          ? await send(method, data)
          : await MultiWindowManager.current.invokeMethodToWindow(
              0,
              method,
              data,
            );
      return reply is Map ? reply : null;
    } on Object catch (error) {
      debugPrint('Call request did not reach the main window: $error');
      return null;
    }
  }

  static Future<Map<Object?, Object?>?> requestCall(
    Map<String, Object?> request,
  ) => _request(desktopCallMethod, request);

  static Future<Map<Object?, Object?>?> requestContacts(
    Map<String, Object?> request,
  ) => _request(desktopRemoteAssistContactsMethod, request);

  /// Answers a registered window. Both registries check the sender before they
  /// supply its account.
  static Future<Map<String, Object?>> answer(
    String method,
    TdAccountLease? lease,
    Object? arguments,
  ) async {
    final handler = method == desktopCallMethod ? onCall : onContacts;
    final request = arguments is Map ? arguments['request'] : null;
    if (handler == null ||
        request is! Map ||
        lease == null ||
        lease.isReleased) {
      return _refused;
    }
    try {
      return await handler(lease.accountSlot, request);
    } on Object catch (error) {
      debugPrint('Call request failed: $error');
      return _refused;
    }
  }
}
