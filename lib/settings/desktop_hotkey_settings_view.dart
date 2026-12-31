import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/desktop/desktop_utility_window.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'desktop_hotkey_controller.dart';

class DesktopHotkeySettingsView extends StatefulWidget {
  const DesktopHotkeySettingsView({
    super.key,
    this.controller,
    this.showBackButton = true,
  });

  final DesktopHotkeyController? controller;
  final bool showBackButton;

  @override
  State<DesktopHotkeySettingsView> createState() =>
      _DesktopHotkeySettingsViewState();
}

class _DesktopHotkeySettingsViewState extends State<DesktopHotkeySettingsView> {
  DesktopHotkeyController? _controller;
  Future<DesktopHotkeyController>? _controllerFuture;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? DesktopHotkeyController.maybeShared;
    if (_controller == null) {
      _controllerFuture = SharedPreferences.getInstance().then(
        DesktopHotkeyController.initializeShared,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) return _content(context, controller);
    return FutureBuilder<DesktopHotkeyController>(
      future: _controllerFuture,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        if (loaded != null) return _content(context, loaded);
        return SettingsPageScaffold(
          title: AppStringKeys.desktopHotkeysTitle,
          showBackButton: widget.showBackButton,
          onBack: () => Navigator.of(context).pop(),
          child: const Center(child: AppActivityIndicator()),
        );
      },
    );
  }

  Widget _content(BuildContext context, DesktopHotkeyController controller) {
    final desktopDense = !kIsWeb && controller.available;
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      key: const ValueKey('desktop-hotkey-settings'),
      title: AppStringKeys.desktopHotkeysTitle,
      showBackButton: widget.showBackButton,
      onBack: () => Navigator.of(context).pop(),
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) => SettingsListView(
          children: [
            const SettingsNote(text: AppStringKeys.desktopHotkeysDescription),
            SizedBox(height: desktopDense ? 10 : 16),
            SettingsCard.rows(
              rows: [
                for (final action in DesktopHotkeyAction.values)
                  _hotkeyRow(
                    context,
                    controller,
                    action,
                    desktopDense: desktopDense,
                  ),
              ],
            ),
            SizedBox(height: desktopDense ? 10 : 16),
            SettingsCard(children: [_resetRow(context, controller)]),
            const SettingsSectionHeader(
              AppStringKeys.desktopHotkeysSendSection,
            ),
            SettingsCard(children: [_enterToSendRow(context, theme)]),
          ],
        ),
      ),
    );
  }

  Widget _hotkeyRow(
    BuildContext context,
    DesktopHotkeyController controller,
    DesktopHotkeyAction action, {
    required bool desktopDense,
  }) {
    final gesture = controller.bindingFor(action);
    return SettingsRow(
      key: ValueKey('desktop-hotkey-${action.name}'),
      title: _actionTitleKey(action),
      leading: SettingsLeadingIcon(icon: _actionIcon(action)),
      showChevron: false,
      onTap: () => unawaited(_record(context, controller, action)),
      trailing: _shortcutPill(
        context,
        gesture.label(platform: controller.platform),
        desktopDense: desktopDense,
      ),
    );
  }

  Widget _resetRow(BuildContext context, DesktopHotkeyController controller) =>
      SettingsRow(
        key: const ValueKey('desktop-hotkeys-reset'),
        title: AppStringKeys.desktopHotkeysResetDefaults,
        titleColor: AppTheme.brand,
        leading: const SettingsLeadingIcon(icon: HeroAppIcons.restore),
        showChevron: false,
        onTap: controller.resetDefaults,
      );

  Widget _enterToSendRow(BuildContext context, ThemeController theme) {
    return SettingsSwitchRow(
      key: const ValueKey('desktop-hotkeys-enter-to-send'),
      title: AppStringKeys.generalSendMessageWithEnter,
      subtitle: AppStrings.t(
        theme.enterToSend
            ? AppStringKeys.desktopHotkeysEnterSendDetail
            : AppStringKeys.desktopHotkeysControlEnterDetail,
        {
          'value1':
              // Shift+Enter starts a new line either way; Command+Enter always
              // sends on a Mac.
              theme.enterToSend
              ? 'Shift'
              : defaultTargetPlatform == TargetPlatform.macOS
              ? '⌘'
              : 'Ctrl',
        },
      ),
      value: theme.enterToSend,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.reply),
      onChanged: (value) => theme.enterToSend = value,
    );
  }

  Widget _shortcutPill(
    BuildContext context,
    String label, {
    required bool desktopDense,
  }) => Container(
    constraints: BoxConstraints(minHeight: desktopDense ? 25 : 30),
    padding: EdgeInsets.symmetric(
      horizontal: desktopDense ? 8 : 10,
      vertical: desktopDense ? 3 : 5,
    ),
    decoration: BoxDecoration(
      color: context.colors.insetFill,
      borderRadius: BorderRadius.circular(AppRadius.md),
      border: Border.all(color: context.colors.divider),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: context.colors.textSecondary,
        fontSize: desktopDense ? 12 : 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.15,
      ),
    ),
  );

  Future<void> _record(
    BuildContext context,
    DesktopHotkeyController controller,
    DesktopHotkeyAction action,
  ) async {
    final owner = Object();
    controller.setRecording(owner, true);
    try {
      await DesktopUtilityWindowService.instance.setHotkeyRecording(true);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => _DesktopHotkeyRecorderDialog(
          controller: controller,
          action: action,
          titleKey: _actionTitleKey(action),
        ),
      );
    } finally {
      controller.setRecording(owner, false);
      await DesktopUtilityWindowService.instance.setHotkeyRecording(false);
    }
  }

  String _actionTitleKey(DesktopHotkeyAction action) => switch (action) {
    DesktopHotkeyAction.openSettings => AppStringKeys.desktopHotkeyOpenSettings,
    DesktopHotkeyAction.newChat => AppStringKeys.desktopHotkeyNewChat,
    DesktopHotkeyAction.focusSearch => AppStringKeys.desktopHotkeyFocusSearch,
    DesktopHotkeyAction.previousChat => AppStringKeys.desktopPreviousChat,
    DesktopHotkeyAction.nextChat => AppStringKeys.desktopNextChat,
    DesktopHotkeyAction.reopenChat => AppStringKeys.desktopReopenChat,
    DesktopHotkeyAction.screenshot => AppStringKeys.composerScreenshot,
  };

  AppIconData _actionIcon(DesktopHotkeyAction action) => switch (action) {
    DesktopHotkeyAction.openSettings => HeroAppIcons.gear,
    DesktopHotkeyAction.newChat => HeroAppIcons.penToSquare,
    DesktopHotkeyAction.focusSearch => HeroAppIcons.magnifyingGlass,
    DesktopHotkeyAction.previousChat => HeroAppIcons.chevronUp,
    DesktopHotkeyAction.nextChat => HeroAppIcons.chevronDown,
    DesktopHotkeyAction.reopenChat => HeroAppIcons.restore,
    DesktopHotkeyAction.screenshot => HeroAppIcons.crop,
  };
}

class _DesktopHotkeyRecorderDialog extends StatefulWidget {
  const _DesktopHotkeyRecorderDialog({
    required this.controller,
    required this.action,
    required this.titleKey,
  });

  final DesktopHotkeyController controller;
  final DesktopHotkeyAction action;
  final String titleKey;

  @override
  State<_DesktopHotkeyRecorderDialog> createState() =>
      _DesktopHotkeyRecorderDialogState();
}

class _DesktopHotkeyRecorderDialogState
    extends State<_DesktopHotkeyRecorderDialog> {
  final FocusNode _focusNode = FocusNode();
  DesktopHotkeyGesture? _candidate;
  String? _errorKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (isDesktopHotkeyModifier(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final gesture = DesktopHotkeyGesture(
      key: event.logicalKey,
      control: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      meta: keyboard.isMetaPressed,
    );
    setState(() {
      _candidate = gesture;
      _errorKey = switch (widget.controller.assign(widget.action, gesture)) {
        DesktopHotkeyAssignmentResult.assigned => null,
        DesktopHotkeyAssignmentResult.duplicate =>
          AppStringKeys.desktopHotkeysConflict,
        DesktopHotkeyAssignmentResult.invalid =>
          AppStringKeys.desktopHotkeysRequiresModifier,
      };
    });
    if (_errorKey == null) Navigator.of(context).pop();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final candidate = _candidate;
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: Material(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    AppStringKeys.desktopHotkeysRecordPrompt.l10n(context),
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.titleKey.l10n(context),
                    style: TextStyle(color: c.textSecondary, fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    key: const ValueKey('desktop-hotkey-recorder'),
                    constraints: const BoxConstraints(minHeight: 72),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.insetFill,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      border: Border.all(
                        color: _errorKey == null ? c.divider : AppTheme.tagRed,
                      ),
                    ),
                    child: Text(
                      candidate?.label(platform: widget.controller.platform) ??
                          AppStringKeys.desktopHotkeysRecordHint.l10n(context),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: candidate == null
                            ? c.textTertiary
                            : c.textPrimary,
                        fontSize: candidate == null ? 14 : 18,
                        fontWeight: candidate == null
                            ? FontWeight.w400
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (_errorKey != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _errorKey!.l10n(context),
                      style: const TextStyle(
                        color: Color(0xFFFF3B30),
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: AppInteractiveSurface(
                      key: const ValueKey('desktop-hotkey-cancel'),
                      semanticLabel: AppStringKeys.confirmCancel.l10n(context),
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Text(
                          AppStringKeys.confirmCancel.l10n(context),
                          style: TextStyle(
                            color: c.linkBlue,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
