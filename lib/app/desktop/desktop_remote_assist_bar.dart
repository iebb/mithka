//
//  desktop_remote_assist_bar.dart
//
//  A small window above everything else for as long as someone sees or controls
//  this computer. The main window may be hidden or covered then, and the person
//  sitting here must always be able to see it is happening and stop it.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:multi_window_manager/multi_window_manager.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import 'desktop_child_window_startup.dart';

const _windowType = 'mithka.remote-assist-bar';
const _protocolVersion = 1;
const _stateMethod = 'mithka.remote-assist-bar.state';
const _actionMethod = 'mithka.remote-assist-bar.action';

/// Wide enough for a long name in the longest language: who is here and what
/// they can do must never be cut off.
const remoteAssistBarSize = Size(560, 52);

@immutable
class RemoteAssistBarState {
  const RemoteAssistBarState({
    required this.name,
    required this.controlling,
    required this.canControl,
    required this.localeTag,
    required this.dark,
  });

  final String name;

  /// Whether their input reaches this computer, or they only watch.
  final bool controlling;
  final bool canControl;
  final String localeTag;
  final bool dark;

  Map<String, Object?> toJson() => {
    'type': _windowType,
    'v': _protocolVersion,
    'name': name,
    'controlling': controlling,
    'canControl': canControl,
    'locale': localeTag,
    'dark': dark,
  };

  static RemoteAssistBarState? tryParse(Object? source) {
    if (source case {
      'type': _windowType,
      'v': _protocolVersion,
      'name': final String name,
      'controlling': final bool controlling,
      'canControl': final bool canControl,
      'locale': final String locale,
      'dark': final bool dark,
    }) {
      return RemoteAssistBarState(
        name: name,
        controlling: controlling,
        canControl: canControl,
        localeTag: locale,
        dark: dark,
      );
    }
    return null;
  }

  static RemoteAssistBarState? tryParseLaunchArguments(List<String> arguments) {
    for (final argument in arguments) {
      if (!argument.contains(_windowType)) continue;
      try {
        final state = tryParse(jsonDecode(argument));
        if (state != null) return state;
      } on FormatException {
        continue;
      }
    }
    return null;
  }
}

/// The primary window's side: opens the bar, keeps it current, and hears back.
class DesktopRemoteAssistBar with WindowListener {
  DesktopRemoteAssistBar({
    required this.onStop,
    required this.onControlChanged,
  });

  final VoidCallback onStop;
  final ValueChanged<bool> onControlChanged;
  final _startup = DesktopChildWindowStartup();
  RemoteAssistBarState? _state;
  int? _windowId;
  bool _opening = false;
  bool _listening = false;

  /// Shows or updates the bar; null closes it. Completes with false when no bar
  /// could be shown, so the caller can keep the main window in view instead.
  Future<bool> show(RemoteAssistBarState? state) async {
    _state = state;
    if (state == null) {
      await _close();
      return true;
    }
    final windowId = _windowId;
    if (windowId != null) {
      await _send(windowId, state);
      return true;
    }
    if (_opening) return true;
    _opening = true;
    MultiWindowManager? window;
    try {
      await MultiWindowManager.ensureInitialized(0);
      _listen();
      window = await MultiWindowManager.createWindow([
        jsonEncode(state.toJson()),
      ]);
      if (window == null || window.id <= 0) return false;
      _startup.begin(window.id);
      _windowId = window.id;
      await window.waitUntilReadyToShow(
        const WindowOptions(
          size: remoteAssistBarSize,
          minimumSize: remoteAssistBarSize,
          maximumSize: remoteAssistBarSize,
          alwaysOnTop: true,
          skipTaskbar: true,
          titleBarStyle: TitleBarStyle.hidden,
          windowButtonVisibility: false,
        ),
      );
      // On Linux a fixed size makes this window 200 pixels tall.
      if (defaultTargetPlatform != TargetPlatform.linux) {
        await window.setResizable(false);
      }
      await window.setAlignment(Alignment.topCenter);
      await window.show(inactive: true);
      await window.setAlwaysOnTop(true);
      return true;
    } on Object catch (error) {
      debugPrint('Remote assistance bar unavailable: $error');
      _windowId = null;
      if (window != null && window.id > 0) {
        try {
          await window.close();
        } on Object {
          // It may never have opened.
        }
      }
      return false;
    } finally {
      _opening = false;
      // The session changed while the window was opening.
      final latest = _state;
      if (latest == null) {
        unawaited(_close());
      } else if (!identical(latest, state)) {
        final id = _windowId;
        if (id != null) unawaited(_send(id, latest));
      }
    }
  }

  Future<void> _send(int windowId, RemoteAssistBarState state) async {
    try {
      await MultiWindowManager.current.invokeMethodToWindow(
        windowId,
        _stateMethod,
        state.toJson(),
      );
    } on Object {
      // Starting up; it already has the state it was launched with.
    }
  }

  Future<void> _close() async {
    final windowId = _windowId;
    _windowId = null;
    if (windowId == null) return;
    _startup.end(windowId);
    try {
      await MultiWindowManager.fromWindowId(windowId).close();
    } on Object {
      // Already gone.
    }
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    MultiWindowManager.current.addListener(this);
    MultiWindowManager.current.activeWindows.addListener(_windowsChanged);
  }

  /// Closing the bar means "make this stop", not "stop telling me".
  void _windowsChanged() {
    final windowId = _windowId;
    if (windowId == null) return;
    final live = _startup.live(MultiWindowManager.current.activeWindows.value);
    if (live.contains(windowId)) return;
    _windowId = null;
    if (_state != null) onStop();
  }

  @override
  Future<dynamic> onEventFromWindow(
    String eventName,
    int fromWindowId,
    dynamic arguments,
  ) async {
    if (eventName != _actionMethod || fromWindowId != _windowId) return null;
    switch (arguments) {
      case 'stop':
        onStop();
      case 'pause':
        onControlChanged(false);
      case 'resume':
        onControlChanged(true);
      default:
        return false;
    }
    return true;
  }

  void dispose() {
    _state = null;
    unawaited(_close());
    if (!_listening) return;
    _listening = false;
    MultiWindowManager.current.removeListener(this);
    MultiWindowManager.current.activeWindows.removeListener(_windowsChanged);
  }
}

/// The bar window itself.
class DesktopRemoteAssistBarApp extends StatefulWidget {
  const DesktopRemoteAssistBarApp({super.key, required this.initial});
  final RemoteAssistBarState initial;

  @override
  State<DesktopRemoteAssistBarApp> createState() =>
      _DesktopRemoteAssistBarAppState();
}

class _DesktopRemoteAssistBarAppState extends State<DesktopRemoteAssistBarApp>
    with WindowListener {
  late RemoteAssistBarState _state = widget.initial;

  @override
  void initState() {
    super.initState();
    MultiWindowManager.current.addListener(this);
  }

  @override
  void dispose() {
    MultiWindowManager.current.removeListener(this);
    super.dispose();
  }

  @override
  Future<dynamic> onEventFromWindow(
    String eventName,
    int fromWindowId,
    dynamic arguments,
  ) async {
    if (eventName != _stateMethod || fromWindowId != 0) return null;
    final next = RemoteAssistBarState.tryParse(arguments);
    if (next == null || !mounted) return false;
    setState(() => _state = next);
    return true;
  }

  Future<void> _act(String action) async {
    try {
      await MultiWindowManager.current.invokeMethodToWindow(
        0,
        _actionMethod,
        action,
      );
    } on Object {
      // The main window is gone, and the call went with it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = _state.dark ? Brightness.dark : Brightness.light;
    final colors = _state.dark ? AppColors.dark : AppColors.light;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: AppLocalizations.localeFromTag(_state.localeTag),
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: AppLocalizations.resolveForApp,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(brightness: brightness, extensions: [colors]),
      home: DragToMoveArea(
        child: RemoteAssistBar(
          state: _state,
          onStop: () => unawaited(_act('stop')),
          onControlChanged: (value) =>
              unawaited(_act(value ? 'resume' : 'pause')),
        ),
      ),
    );
  }
}

/// Who is here, whether they can touch anything, and how to end it.
class RemoteAssistBar extends StatelessWidget {
  const RemoteAssistBar({
    super.key,
    required this.state,
    required this.onStop,
    required this.onControlChanged,
  });

  final RemoteAssistBarState state;
  final VoidCallback onStop;
  final ValueChanged<bool> onControlChanged;

  /// Buttons take what their words need, the sentence gets the rest.
  static const _buttonLimit = BoxConstraints(maxWidth: 180);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: AppTheme.tagRed,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                AppStrings.t(
                  state.controlling
                      ? AppStringKeys.remoteAssistControllingYou
                      : AppStringKeys.remoteAssistWatchingYou,
                  {'value1': state.name},
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote(c.textPrimary),
              ),
            ),
            if (state.canControl) ...[
              const SizedBox(width: AppSpacing.md),
              ConstrainedBox(
                constraints: _buttonLimit,
                child: RemoteAssistBarButton(
                  key: const ValueKey('remote-assist-bar-pause'),
                  icon: state.controlling
                      ? HeroAppIcons.pause
                      : HeroAppIcons.play,
                  label: AppStrings.t(
                    state.controlling
                        ? AppStringKeys.remoteAssistPauseControl
                        : AppStringKeys.remoteAssistResumeControl,
                  ),
                  onTap: () => onControlChanged(!state.controlling),
                ),
              ),
            ],
            const SizedBox(width: AppSpacing.md),
            ConstrainedBox(
              constraints: _buttonLimit,
              child: RemoteAssistBarButton(
                key: const ValueKey('remote-assist-bar-stop'),
                icon: HeroAppIcons.xmark,
                label: AppStrings.t(AppStringKeys.remoteAssistStop),
                destructive: true,
                onTap: onStop,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class RemoteAssistBarButton extends StatelessWidget {
  const RemoteAssistBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final AppIconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ink = destructive ? Colors.white : c.textPrimary;
    return AppInteractiveSurface(
      semanticLabel: label,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.settingsRowGap,
        ),
        decoration: BoxDecoration(
          color: destructive ? AppTheme.tagRed : c.insetFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 14, color: ink),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote(ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
