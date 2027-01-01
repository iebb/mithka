//
//  remote_assist_views.dart
//
//  What remote assistance puts on top of a call: the question to the person
//  being asked, the wait on the other side, and the remote screen itself.
//

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mithka_call/mithka_call.dart';

import '../../app/desktop/desktop_remote_assist_bar.dart';
import '../../components/app_dialog.dart';
import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/desktop_affordances.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../desktop_call_media.dart';
import 'remote_assist_controller.dart';
import 'remote_assist_input.dart';
import 'remote_assist_protocol.dart';

/// Everything remote assistance currently has to say, or nothing.
///
/// It sits above the navigator, where text fields have no overlay to put their
/// menus in, so it brings its own.
class RemoteAssistLayer extends StatelessWidget {
  const RemoteAssistLayer({
    super.key,
    required this.controller,
    required this.media,
  });

  final RemoteAssistController controller;
  final DesktopCallMedia media;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final session = controller.session;
      final failure = controller.failure;
      if (session == null && failure == null) return const SizedBox.shrink();
      final Widget child;
      if (session == null) {
        child = _Scrim(
          onEscape: controller.dismissFailure,
          child: _FailureCard(controller: controller, failure: failure!),
        );
      } else if (session.phase == RemoteAssistPhase.active) {
        child = session.role == RemoteAssistRole.controller
            ? RemoteScreenView(
                key: ValueKey('remote-screen-${session.id}'),
                controller: controller,
                video: media.video('remote'),
              )
            : _HostBanner(controller: controller, session: session);
      } else {
        child = _Scrim(
          // Escape never allows anything.
          onEscape: session.phase == RemoteAssistPhase.incoming
              ? controller.decline
              : controller.stop,
          child: switch (session.phase) {
            RemoteAssistPhase.incoming => RemoteAssistRequestCard(
              key: ValueKey('remote-assist-request-${session.id}'),
              controller: controller,
              session: session,
            ),
            _ => _WaitingCard(
              key: ValueKey('remote-assist-waiting-${session.id}'),
              controller: controller,
              session: session,
            ),
          },
        );
      }
      return _LocalOverlay(child: child);
    },
  );
}

class _LocalOverlay extends StatefulWidget {
  const _LocalOverlay({required this.child});
  final Widget child;

  @override
  State<_LocalOverlay> createState() => _LocalOverlayState();
}

class _LocalOverlayState extends State<_LocalOverlay> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(_LocalOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _entry.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class _Scrim extends StatelessWidget {
  const _Scrim({required this.onEscape, required this.child});
  final VoidCallback onEscape;
  final Widget child;

  @override
  Widget build(BuildContext context) => EscapeToDismiss(
    onDismiss: onEscape,
    child: ColoredBox(
      color: const Color(0x99000000),
      child: FocusScope(autofocus: true, child: child),
    ),
  );
}

/// Shown on the controlled computer's own window; the floating bar carries the
/// same thing outside it.
class _HostBanner extends StatelessWidget {
  const _HostBanner({required this.controller, required this.session});
  final RemoteAssistController controller;
  final RemoteAssistSession session;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Padding(
      padding: const EdgeInsets.only(top: 48),
      // The bar has the colour of a chat, so it needs an edge of its own.
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.card),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: SizedBox.fromSize(
            size: remoteAssistBarSize,
            child: RemoteAssistBar(
              key: const ValueKey('remote-assist-host-banner'),
              state: RemoteAssistBarState(
                name: session.peer.name,
                controlling: session.controlEnabled,
                canControl: controller.link.canBeControlled,
                localeTag: '',
                dark: false,
              ),
              onStop: controller.stop,
              onControlChanged: controller.setControlEnabled,
            ),
          ),
        ),
      ),
    ),
  );
}

class _FailureCard extends StatelessWidget {
  const _FailureCard({required this.controller, required this.failure});
  final RemoteAssistController controller;
  final RemoteAssistFailure failure;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final needsScreen = failure == RemoteAssistFailure.screenPermission;
    return AppDialogSurface(
      title: AppStrings.t(AppStringKeys.remoteAssistTitle),
      content: Text(
        AppStrings.t(switch (failure) {
          RemoteAssistFailure.refused =>
            AppStringKeys.remoteAssistFailedRefused,
          RemoteAssistFailure.busy => AppStringKeys.remoteAssistFailedBusy,
          RemoteAssistFailure.noAnswer =>
            AppStringKeys.remoteAssistFailedNoAnswer,
          RemoteAssistFailure.peerUnsupported =>
            AppStringKeys.remoteAssistFailedPeerUnsupported,
          RemoteAssistFailure.peerPermission =>
            AppStringKeys.remoteAssistFailedPeerPermission,
          RemoteAssistFailure.screenPermission =>
            AppStringKeys.remoteAssistNeedsScreenPermission,
          RemoteAssistFailure.interrupted =>
            AppStringKeys.remoteAssistFailedInterrupted,
        }),
        key: const ValueKey('remote-assist-failure'),
        textAlign: TextAlign.center,
        style: AppTextStyle.body(c.textSecondary).copyWith(height: 1.35),
      ),
      actions: [
        AppDialogAction(
          label: AppStrings.t(AppStringKeys.confirmOk),
          primary: !needsScreen,
          onTap: controller.dismissFailure,
        ),
        if (needsScreen)
          AppDialogAction(
            label: AppStrings.t(AppStringKeys.remoteAssistOpenSettings),
            primary: true,
            onTap: () {
              controller.link
                ..requestPermission(CallPermission.screen)
                ..openPermissionSettings(CallPermission.screen);
              controller.dismissFailure();
            },
          ),
      ],
    );
  }
}

class _PasswordField extends StatelessWidget {
  const _PasswordField({
    super.key,
    required this.controller,
    required this.hint,
    this.autofocus = false,
    this.enabled = true,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool autofocus;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.insetFill,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        enabled: enabled,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        maxLength: 128,
        style: AppTextStyle.body(c.dialogText),
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppTextStyle.body(c.textTertiary),
          counterText: '',
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.settingsRowGap,
          ),
        ),
      ),
    );
  }
}

class _CheckLine extends StatelessWidget {
  const _CheckLine({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            children: [
              AppCheckbox(
                value: value,
                enabled: onChanged != null,
                size: 18,
                onChanged: (next) => onChanged?.call(next),
              ),
              const SizedBox(width: AppSpacing.settingsRowGap),
              Expanded(
                child: Text(
                  label,
                  style: AppTextStyle.body(
                    onChanged == null ? c.textTertiary : c.dialogText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The question. Nothing happens until the person here answers it.
class RemoteAssistRequestCard extends StatefulWidget {
  const RemoteAssistRequestCard({
    super.key,
    required this.controller,
    required this.session,
    this.settleTime = const Duration(milliseconds: 700),
  });

  final RemoteAssistController controller;
  final RemoteAssistSession session;

  /// How long Allow stays inert. The card appears without warning, and a click
  /// meant for whatever was underneath must not land on it.
  final Duration settleTime;

  @override
  State<RemoteAssistRequestCard> createState() =>
      _RemoteAssistRequestCardState();
}

class _RemoteAssistRequestCardState extends State<RemoteAssistRequestCard>
    with WidgetsBindingObserver {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  late final Timer _settle;
  late bool _allowInput = _isGranted(CallPermission.input) || !_canControl;
  bool _settled = false;
  bool _always = false;
  bool _working = false;
  String? _error;

  bool get _hosting => widget.session.role == RemoteAssistRole.host;
  bool get _canControl => widget.controller.link.canBeControlled;

  bool _isGranted(CallPermission kind) =>
      widget.controller.link.permission(kind) == CallPermissionState.granted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settle = Timer(widget.settleTime, () => setState(() => _settled = true));
  }

  /// Coming back from System Settings, where a permission may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settle.cancel();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _allow() async {
    String? password;
    if (_hosting && _always) {
      password = _password.text;
      if (password.length < RemoteAssistSecret.minimumLength) {
        setState(
          () => _error = AppStrings.t(
            AppStringKeys.remoteAssistPasswordTooShort,
            {'value1': RemoteAssistSecret.minimumLength},
          ),
        );
        return;
      }
      if (password != _repeat.text) {
        setState(
          () =>
              _error = AppStrings.t(AppStringKeys.remoteAssistPasswordMismatch),
        );
        return;
      }
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.controller.allow(
        control: !_hosting || (_allowInput && _canControl),
        password: password,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = AppStrings.t(AppStringKeys.remoteAssistPasswordSaveFailed);
      });
    }
  }

  void _askFor(CallPermission kind) {
    widget.controller.link
      ..requestPermission(kind)
      ..openPermissionSettings(kind);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final name = widget.session.peer.name;
    String named(String key) => AppStrings.t(key, {'value1': name});
    final needsScreen = _hosting && !_isGranted(CallPermission.screen);
    final needsInput =
        _hosting && _canControl && !_isGranted(CallPermission.input);
    return AppDialogSurface(
      maxWidth: 400,
      title: named(
        _hosting
            ? AppStringKeys.remoteAssistIncomingControlTitle
            : AppStringKeys.remoteAssistIncomingInviteTitle,
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t(
              _hosting
                  ? AppStringKeys.remoteAssistIncomingControlBody
                  : AppStringKeys.remoteAssistIncomingInviteBody,
            ),
            textAlign: TextAlign.center,
            style: AppTextStyle.body(c.textSecondary).copyWith(height: 1.35),
          ),
          if (needsScreen)
            _PermissionNote(
              noteKey: AppStringKeys.remoteAssistNeedsScreenPermission,
              onOpen: () => _askFor(CallPermission.screen),
            ),
          if (_hosting && _canControl) ...[
            const SizedBox(height: AppSpacing.lg),
            _CheckLine(
              key: const ValueKey('remote-assist-allow-input'),
              label: AppStrings.t(AppStringKeys.remoteAssistAllowInput),
              value: _allowInput && !needsInput,
              onChanged: needsInput || _working
                  ? null
                  : (value) => setState(() => _allowInput = value),
            ),
            if (needsInput)
              _PermissionNote(
                noteKey: AppStringKeys.remoteAssistNeedsInputPermission,
                onOpen: () {
                  _allowInput = true;
                  _askFor(CallPermission.input);
                },
              ),
            if (_allowInput && widget.controller.link.systemPicksScreen)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Text(
                  AppStrings.t(AppStringKeys.remoteAssistSystemAsks),
                  key: const ValueKey('remote-assist-system-asks'),
                  style: AppTextStyle.footnote(c.textTertiary),
                ),
              ),
          ],
          if (_hosting) ...[
            _CheckLine(
              key: const ValueKey('remote-assist-always'),
              label: named(AppStringKeys.remoteAssistAlwaysAllow),
              value: _always,
              onChanged: _working
                  ? null
                  : (value) => setState(() {
                      _always = value;
                      _error = null;
                    }),
            ),
            if (_always) ...[
              const SizedBox(height: AppSpacing.xs),
              _PasswordField(
                key: const ValueKey('remote-assist-new-password'),
                controller: _password,
                hint: AppStrings.t(AppStringKeys.remoteAssistPassword),
                autofocus: true,
                enabled: !_working,
              ),
              const SizedBox(height: AppSpacing.md),
              _PasswordField(
                key: const ValueKey('remote-assist-repeat-password'),
                controller: _repeat,
                hint: AppStrings.t(AppStringKeys.remoteAssistPasswordRepeat),
                enabled: !_working,
                onSubmitted: _settled && !needsScreen
                    ? () => unawaited(_allow())
                    : null,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                AppStrings.t(AppStringKeys.remoteAssistAlwaysAllowNote, {
                  'value1': name,
                }),
                style: AppTextStyle.footnote(c.textTertiary),
              ),
            ],
          ],
          if (_error case final error?) ...[
            const SizedBox(height: AppSpacing.md),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                key: const ValueKey('remote-assist-error'),
                style: AppTextStyle.footnote(AppTheme.tagRed),
              ),
            ),
          ],
        ],
      ),
      actions: [
        AppDialogAction(
          key: const ValueKey('remote-assist-decline'),
          label: AppStrings.t(AppStringKeys.callDecline),
          onTap: widget.controller.decline,
        ),
        AppDialogAction(
          key: const ValueKey('remote-assist-allow'),
          label: AppStrings.t(
            _hosting
                ? AppStringKeys.remoteAssistAllow
                : AppStringKeys.callAccept,
          ),
          primary: true,
          enabled: _settled && !_working && !needsScreen,
          onTap: () => unawaited(_allow()),
        ),
      ],
    );
  }
}

class _PermissionNote extends StatelessWidget {
  const _PermissionNote({required this.noteKey, required this.onOpen});
  final String noteKey;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: c.insetFill,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(noteKey),
            style: AppTextStyle.footnote(
              c.textSecondary,
            ).copyWith(height: 1.35),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppInteractiveSurface(
            onTap: onOpen,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Text(
              AppStrings.t(AppStringKeys.remoteAssistOpenSettings),
              style: AppTextStyle.footnote(c.linkBlue),
            ),
          ),
        ],
      ),
    );
  }
}

/// The asking side: waiting, or typing the password that answers instead.
class _WaitingCard extends StatefulWidget {
  const _WaitingCard({
    super.key,
    required this.controller,
    required this.session,
  });
  final RemoteAssistController controller;
  final RemoteAssistSession session;

  @override
  State<_WaitingCard> createState() => _WaitingCardState();
}

class _WaitingCardState extends State<_WaitingCard> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isEmpty) return;
    unawaited(widget.controller.submitPassword(_password.text));
    _password.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final session = widget.session;
    final name = {'value1': session.peer.name};
    final asksPassword = session.challenge != null;
    final left = session.attemptsLeft;
    return AppDialogSurface(
      title: AppStrings.t(AppStringKeys.remoteAssistTitle),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            session.phase == RemoteAssistPhase.starting
                ? AppStrings.t(AppStringKeys.remoteAssistStarting)
                : AppStrings.t(
                    asksPassword
                        ? AppStringKeys.remoteAssistEnterPassword
                        : AppStringKeys.remoteAssistWaiting,
                    name,
                  ),
            textAlign: TextAlign.center,
            style: AppTextStyle.body(c.textSecondary).copyWith(height: 1.35),
          ),
          const SizedBox(height: AppSpacing.xl),
          if (asksPassword)
            _PasswordField(
              key: const ValueKey('remote-assist-password'),
              controller: _password,
              hint: AppStrings.t(AppStringKeys.remoteAssistPassword),
              autofocus: true,
              enabled: !session.checkingPassword,
              onSubmitted: _submit,
            )
          else
            const Center(child: AppActivityIndicator()),
          if (left != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              left > 0
                  ? AppStrings.t(AppStringKeys.remoteAssistWrongPassword, {
                      'value1': left,
                    })
                  : AppStrings.t(
                      AppStringKeys.remoteAssistPasswordLocked,
                      name,
                    ),
              key: const ValueKey('remote-assist-attempts'),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(AppTheme.tagRed),
            ),
          ],
        ],
      ),
      actions: [
        AppDialogAction(
          key: const ValueKey('remote-assist-cancel'),
          label: AppStrings.t(AppStringKeys.confirmCancel),
          onTap: widget.controller.stop,
        ),
        if (asksPassword)
          AppDialogAction(
            key: const ValueKey('remote-assist-connect'),
            label: AppStrings.t(AppStringKeys.remoteAssistConnect),
            primary: true,
            enabled: !session.checkingPassword,
            onTap: _submit,
          ),
      ],
    );
  }
}

/// The other computer's screen, with this one's mouse and keyboard on it.
class RemoteScreenView extends StatefulWidget {
  const RemoteScreenView({
    super.key,
    required this.controller,
    required this.video,
  });

  final RemoteAssistController controller;
  final DesktopCallVideo video;

  @override
  State<RemoteScreenView> createState() => _RemoteScreenViewState();
}

class _RemoteScreenViewState extends State<RemoteScreenView> {
  late final _encoder = RemoteInputEncoder(widget.controller.sendInput);
  final _focus = FocusNode(debugLabel: 'remote screen');
  final _surface = GlobalKey();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _encoder.releaseAll();
  }

  @override
  void dispose() {
    _encoder
      ..releaseAll()
      ..dispose();
    _focus
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  bool get _controls => widget.controller.session?.controlEnabled ?? false;

  void _pointer(PointerEvent event) {
    if (!_controls) return;
    final picture = widget.video.value;
    final box = _surface.currentContext?.findRenderObject();
    if (picture == null || box is! RenderBox) return;
    final at = RemoteInputEncoder.project(
      box.globalToLocal(event.position),
      box.size,
      picture.uprightSize,
      // A drag that leaves the picture still has to end somewhere.
      clamp: _encoder.isDragging,
    );
    if (at == null) return;
    _encoder.pointer(at, event is PointerUpEvent ? 0 : event.buttons);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_controls) return KeyEventResult.ignored;
    _encoder.key(event.physicalKey.usbHidUsage, event is! KeyUpEvent);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.controller.session;
    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          _RemoteToolbar(
            title: session?.peer.name ?? '',
            note: _controls
                ? null
                : AppStrings.t(AppStringKeys.remoteAssistControlPaused, {
                    'value1': session?.peer.name ?? '',
                  }),
            onStop: widget.controller.stop,
          ),
          Expanded(
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _key,
              child: Listener(
                key: _surface,
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) {
                  _focus.requestFocus();
                  _pointer(event);
                },
                onPointerMove: _pointer,
                onPointerHover: _pointer,
                onPointerUp: _pointer,
                onPointerCancel: (_) => _encoder.releaseAll(),
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent && _controls) {
                    _encoder.scroll(event.scrollDelta.dx, event.scrollDelta.dy);
                  }
                },
                onPointerPanZoomUpdate: (event) {
                  if (_controls) {
                    _encoder.scroll(-event.panDelta.dx, -event.panDelta.dy);
                  }
                },
                child: SizedBox.expand(
                  child: DesktopCallVideoView(video: widget.video),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteToolbar extends StatelessWidget {
  const _RemoteToolbar({
    required this.title,
    required this.note,
    required this.onStop,
  });
  final String title;
  final String? note;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    return Container(
      height: 44,
      color: const Color(0xFF16191D),
      // Clear of the window's own buttons at either end.
      padding: const EdgeInsets.symmetric(horizontal: 92),
      child: Row(
        children: [
          const AppIcon(HeroAppIcons.computer, size: 16, color: Colors.white70),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * (note == null ? 1 : 0.4),
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(Colors.white),
                    ),
                  ),
                  // The note gets all the room the name leaves.
                  if (note != null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: AppSpacing.lg,
                        ),
                        child: Text(
                          note,
                          key: const ValueKey('remote-screen-note'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote(Colors.white60),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          RemoteAssistBarButton(
            key: const ValueKey('remote-screen-stop'),
            icon: HeroAppIcons.xmark,
            label: AppStrings.t(AppStringKeys.remoteAssistStop),
            destructive: true,
            onTap: onStop,
          ),
        ],
      ),
    );
  }
}
