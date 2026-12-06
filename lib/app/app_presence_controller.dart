import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/build_flags.dart';
import '../settings/privacy_security/ghost_mode_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

/// Reports the user's presence to Telegram through TDLib's `online` option.
///
/// TDLib clients start offline and only the application can say the user is
/// using it, so without this every account looked offline to its contacts.
/// The app is online while it is in the foreground and offline once it is
/// backgrounded, minimized or closed; on desktop, also while its window is not
/// focused. Every signed-in TDLib account is updated, as each one is in use
/// whenever the app is.
///
/// Telegram §1.4 boundary: only an opted-in self-build's ghost mode
/// ([allowTelegramTosViolations]) may hold presence offline. While it does,
/// this controller sends nothing; once it lets go, the real foreground state
/// is pushed again, replacing the possibly stale value ghost mode restored.
class AppPresenceController with WidgetsBindingObserver {
  AppPresenceController({TdClient? client, bool? desktop})
    : _client = client ?? TdClient.shared,
      _desktop = desktop ?? _isDesktopPlatform;

  static final AppPresenceController shared = AppPresenceController();

  static bool get _isDesktopPlatform =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux => true,
        _ => false,
      };

  final TdClient _client;
  final bool _desktop;

  /// The presence the app should report, or null before any lifecycle state
  /// is known (an engine started for a background push has no UI yet, and
  /// must not mark the user online).
  bool? _online;

  /// The last value sent to each client, so a repeated lifecycle state sends
  /// nothing new.
  final Map<int, bool> _sent = {};

  bool _started = false;
  bool _ghostHeld = false;
  StreamSubscription<Map<String, dynamic>>? _authSubscription;

  @visibleForTesting
  bool? get onlineForTesting => _online;

  /// Starts following the app lifecycle. Primary engine only: secondary
  /// desktop windows reach TDLib through the primary one, which already
  /// reports presence for every account.
  void start({AppLifecycleState? initialState}) {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _authSubscription = _client
        .updatesOf('updateAuthorizationState', allAccounts: true)
        .listen(_onAuthorizationState);
    if (allowTelegramTosViolations) {
      _ghostHeld = _ghostHoldsPresence;
      GhostModeController.shared.addListener(_onGhostModeChanged);
    }
    final state = initialState ?? WidgetsBinding.instance.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  void stop() {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSubscription?.cancel());
    _authSubscription = null;
    if (allowTelegramTosViolations) {
      GhostModeController.shared.removeListener(_onGhostModeChanged);
    }
    _sent.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final online = switch (state) {
      AppLifecycleState.resumed => true,
      // On phones, inactive is a transient overlay (app switcher, control
      // centre, a system prompt) over an app the user is still in. On desktop
      // it means the window lost focus.
      AppLifecycleState.inactive => _desktop ? false : _online,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
    };
    if (online == null || online == _online) return;
    _online = online;
    _applyToAll();
  }

  bool get _ghostHoldsPresence =>
      allowTelegramTosViolations &&
      GhostModeController.shared.shouldShareOnline();

  void _onGhostModeChanged() {
    final held = _ghostHoldsPresence;
    if (held == _ghostHeld) return;
    _ghostHeld = held;
    if (held) return;
    // Ghost mode handed back the presence it recorded when it took over,
    // which may predate a lifecycle change since. Report the real one.
    _sent.clear();
    _applyToAll();
  }

  void _onAuthorizationState(Map<String, dynamic> update) {
    final clientId = update.integer('@client_id');
    if (clientId == null) return;
    // A client that (re)authorizes starts offline again.
    _sent.remove(clientId);
    if (update.obj('authorization_state')?.type != 'authorizationStateReady') {
      return;
    }
    _applyTo(clientId);
  }

  void _applyToAll() {
    final clientIds = _client.registeredClientIds.toList(growable: false);
    _sent.removeWhere((clientId, _) => !clientIds.contains(clientId));
    for (final clientId in clientIds) {
      _applyTo(clientId);
    }
  }

  void _applyTo(int clientId) {
    final online = _online;
    if (online == null || _ghostHoldsPresence) return;
    final slot = _client.slotForClient(clientId);
    // A Bot API account has no presence: bots are never "online".
    if (slot == null || _client.isBotApiSlot(slot)) return;
    if (_sent[clientId] == online) return;
    _sent[clientId] = online;
    _client.sendTo({
      '@type': 'setOption',
      'name': 'online',
      'value': {'@type': 'optionValueBoolean', 'value': online},
    }, clientId);
  }
}
