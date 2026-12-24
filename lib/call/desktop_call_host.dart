//
//  desktop_call_host.dart
//
//  Everything about calls that belongs to the primary desktop window: the one
//  remote assistance session, the ringtone, the always-visible indicator, and
//  requests from the app's other windows.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:multi_window_manager/multi_window_manager.dart';

import '../app/app_navigator.dart';
import '../app/desktop/desktop_call_bridge.dart';
import '../app/desktop/desktop_remote_assist_bar.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import 'call_manager.dart';
import 'desktop_call_ringer.dart';
import 'remote_assist/remote_assist_actions.dart';
import 'remote_assist/remote_assist_contacts.dart';
import 'remote_assist/remote_assist_controller.dart';
import 'remote_assist/remote_assist_link.dart';
import 'remote_assist/remote_assist_protocol.dart';
import 'remote_assist/remote_assist_trust.dart';

class DesktopCallHost {
  DesktopCallHost({
    required this.calls,
    required this.localeTag,
    required this.isDark,
    required this.accountUserIdForSlot,
  }) : trust = RemoteAssistTrustStore() {
    _link = CallRemoteAssistLink(calls);
    assist = RemoteAssistController(link: _link, trust: trust)
      ..onHostingChanged = _hostingChanged;
    _ringer = DesktopCallRinger(calls);
    _bar = DesktopRemoteAssistBar(
      onStop: assist.stop,
      onControlChanged: assist.setControlEnabled,
    );
  }

  void start() {
    calls.onNeedsAttention = _raise;
    DesktopCallBridge.onCall = _answerCall;
    DesktopCallBridge.onContacts = _answerContacts;
  }

  /// Null where calls do not run on a desktop engine.
  static DesktopCallHost? create({
    required CallManager calls,
    required String Function() localeTag,
    required bool Function() isDark,
    required int? Function(int accountSlot) accountUserIdForSlot,
  }) => CallManager.isDesktopCallPlatform
      ? DesktopCallHost(
          calls: calls,
          localeTag: localeTag,
          isDark: isDark,
          accountUserIdForSlot: accountUserIdForSlot,
        )
      : null;

  final CallManager calls;
  final String Function() localeTag;
  final bool Function() isDark;
  final int? Function(int accountSlot) accountUserIdForSlot;
  final RemoteAssistTrustStore trust;
  late final RemoteAssistController assist;
  late final CallRemoteAssistLink _link;
  late final DesktopCallRinger _ringer;
  late final DesktopRemoteAssistBar _bar;
  bool _pinned = false;

  /// Shows the window without taking the keyboard: a call can arrive in the
  /// middle of a sentence, and the next key must not answer it.
  void _raise() => unawaited(_window((window) => window.show(inactive: true)));

  Future<void> _window(
    Future<void> Function(MultiWindowManager window) action,
  ) async {
    try {
      await action(MultiWindowManager.current);
    } on Object catch (error) {
      debugPrint('Call window unavailable: $error');
    }
  }

  void _hostingChanged(RemoteAssistSession? session) =>
      unawaited(_showHosting(session));

  Future<void> _showHosting(RemoteAssistSession? session) async {
    if (session == null) {
      await _bar.show(null);
      if (_pinned) {
        _pinned = false;
        await _window((window) => window.setAlwaysOnTop(false));
      }
      return;
    }
    final shown = await _bar.show(
      RemoteAssistBarState(
        name: session.peer.name,
        controlling: session.controlEnabled,
        canControl: _link.canBeControlled,
        localeTag: localeTag(),
        dark: isDark(),
      ),
    );
    if (shown || _pinned || !assist.isBeingControlled) return;
    // No floating bar here, so the window with the banner stays in view.
    _pinned = true;
    await _window((window) async {
      await window.show(inactive: true);
      await window.setAlwaysOnTop(true);
    });
  }

  Future<Map<String, Object?>> _answerCall(
    int accountSlot,
    Map<Object?, Object?> request,
  ) async {
    CallStartResult result;
    switch (request) {
      case {
        'kind': final String kind && ('voice' || 'video'),
        'userId': final int userId,
      }:
        result = calls.startCall(
          userId,
          kind == 'video',
          accountSlot: accountSlot,
        );
      case {
        'kind': 'assist',
        'userId': final int userId,
        'mode': final String name,
      }:
        final mode = RemoteAssistMode.values.asNameMap()[name];
        result = mode == null
            ? CallStartResult.unsupported
            : beginRemoteAssist(
                calls,
                assist,
                userId,
                mode,
                accountSlot: accountSlot,
              );
        // The asking window reports the outcome itself.
        if (result == CallStartResult.started) _raise();
        return {'ok': true, 'result': result.name};
      case {
            'kind': 'group',
            'chatId': final int chatId,
            'title': final String title,
            'isVideo': final bool isVideo,
            'inviteHash': final String inviteHash,
          }
          when accountSlot == TdClient.shared.activeSlot:
        result = _startGroup(
          calls.startGroupCall(
            chatId: chatId,
            title: title,
            isVideo: isVideo,
            inviteHash: inviteHash,
          ),
        );
      case {
            'kind': 'group-link',
            'link': final String link,
            'title': final String title,
            'isVideo': final bool isVideo,
          }
          when accountSlot == TdClient.shared.activeSlot:
        result = _startGroup(
          calls.joinUnboundGroupCall(
            inviteLink: link,
            title: title,
            isVideo: isVideo,
          ),
        );
      default:
        return const {'ok': false};
    }
    if (result != CallStartResult.started) {
      _toast(
        result == CallStartResult.busy
            ? AppStringKeys.callAlreadyInProgress
            : AppStringKeys.callsUnavailableOnDesktop,
      );
    }
    _raise();
    return {'ok': true, 'result': result.name};
  }

  CallStartResult _startGroup(Future<void> start) {
    unawaited(
      start.catchError((Object error) {
        debugPrint('Group call from another window failed: $error');
        _toast(AppStringKeys.callsUnavailableOnDesktop);
      }),
    );
    return CallStartResult.started;
  }

  void _toast(String key) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) showToastOverlay(overlay, AppStrings.t(key));
  }

  Future<Map<String, Object?>> _answerContacts(
    int accountSlot,
    Map<Object?, Object?> request,
  ) async {
    final userId = accountUserIdForSlot(accountSlot);
    if (userId == null) return const {'ok': false};
    return LocalRemoteAssistContacts(trust, userId).answer(request);
  }

  void dispose() {
    DesktopCallBridge.onCall = null;
    DesktopCallBridge.onContacts = null;
    calls.onNeedsAttention = null;
    _ringer.dispose();
    assist.dispose();
    _link.dispose();
    _bar.dispose();
    trust.dispose();
  }
}
