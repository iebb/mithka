//
//  appearance_view.dart
//

//  外观 is the hub for theme, interface, font, and app-icon settings. Each
//  interface surface owns its controls and a live account-backed preview.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/l10n/preview_texts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../app/ipad_window_chrome.dart';
import '../chat/appearance/chat_appearance_preview.dart';
import '../chat/appearance/chat_wallpaper.dart';
import '../chat/appearance/chat_wallpaper_view.dart';
import '../chat/messages/image_media_album_bubble.dart';
import '../chat/messages/message_action_menu.dart';
import '../chat/messages/message_bubble.dart';
import '../chat/messages/message_bubble_chat_preview.dart';
import '../chat/messages/message_double_tap_action.dart';
import '../chat/messages/quick_reaction_choice.dart';
import '../chat/stickers/emoji_store.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../platform/adaptive_platform.dart';
import '../platform/app_haptics.dart';
import '../platform/system_ui.dart';
import '../pro/mithka_pro_view.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/emoji_font_catalog.dart';
import '../theme/global_theme_view.dart';
import '../theme/message_bubble_background.dart';
import '../theme/message_name_colors.dart';
import '../theme/platform_font_defaults.dart';
import '../theme/system_font_catalog.dart';
import '../theme/theme_controller.dart';
import 'appearance/app_icon_controller.dart';
import 'appearance/content_size_settings_view.dart';
import 'appearance/interface_scale_control.dart';
import 'appearance/message_bubble_settings_view.dart';
import 'appearance/sticker_size_settings_view.dart';
import 'quick_reaction_settings_view.dart';

class AppearanceView extends StatelessWidget {
  const AppearanceView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final platform = Theme.of(context).platform;
    final showAppIconPicker = appIconPickerAvailableForPlatform(platform);
    final appIcons = showAppIconPicker
        ? context.watch<AppIconController>()
        : null;
    final currentIcon = appIcons?.currentVariant;
    // Picker artwork is pre-sized to 256px; decode the row preview at its
    // actual physical width rather than retaining the full bitmap.
    final appIconPreviewPx =
        (AppIconSize.nav * MediaQuery.devicePixelRatioOf(context)).ceil();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceTitle),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          // What the app looks like as a whole. No heading: it is the
          // first card, and a "Theme" heading over a "Theme" row only
          // says it twice.
          if (showAppIconPicker)
            _card(context, [
              _navigationRow(
                context,
                AppStrings.t(AppStringKeys.appIconTitle),
                null,
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const AppIconSettingsView(),
                  ),
                ),
                preview: currentIcon == null
                    ? null
                    // Plated icons (motifs) preview
                    // their real background, as in the picker; sticker icons
                    // keep their background-free art.
                    : currentIcon.isStandard
                    ? _PlatedAppIconImage(
                        key: const ValueKey('appearance-app-icon-preview'),
                        variant: currentIcon,
                        size: AppIconSize.nav,
                      )
                    : Image.asset(
                        currentIcon.pickerAsset,
                        key: const ValueKey('appearance-app-icon-preview'),
                        width: AppIconSize.nav,
                        height: AppIconSize.nav,
                        cacheWidth: appIconPreviewPx,
                        fit: BoxFit.contain,
                        filterQuality:
                            currentIcon.freeMotif ==
                                AppIconFreeMotif.pixelPenguin
                            ? FilterQuality.none
                            : FilterQuality.medium,
                      ),
              ),
            ]),
          SettingsSection(
            titleKey: AppStringKeys.featureBottomTabs,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('settings-liquid-glass-bottom-bar'),
                title: AppStringKeys.featureLiquidGlassBottomBar,
                subtitle: AppStringKeys.featureLiquidGlassBottomBarHint,
                value: theme.liquidGlassBottomBar,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.wandMagicSparkles,
                ),
                onChanged: (value) => theme.liquidGlassBottomBar = value,
              ),
            ],
          ),
          // One switch for every tick in the app. The row listens to the store
          // itself: the page only watches ThemeController, so a plain
          // StatelessWidget row would paint the old state after a tap.
          SettingsSection(
            titleKey: AppStringKeys.hapticsSection,
            rows: [
              ListenableBuilder(
                listenable: AppHaptics.shared,
                builder: (context, _) => SettingsSwitchRow(
                  key: const ValueKey('settings-haptics'),
                  title: AppStringKeys.hapticsTitle,
                  subtitle: AppStringKeys.hapticsHint,
                  value: AppHaptics.shared.enabled,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.flash),
                  onChanged: AppHaptics.shared.setEnabled,
                ),
              ),
            ],
          ),
          _label(context, AppStrings.t(AppStringKeys.appearanceSectionText)),
          _card(context, [
            KeyedSubtree(
              key: const ValueKey('appearance-scaling-settings-row'),
              child: _navigationRow(
                context,
                AppStrings.t(AppStringKeys.appearanceInterfaceSize),
                InterfaceScaleSteps.percent(theme.interfaceScale),
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const InterfaceSizeSettingsView(),
                  ),
                ),
                icon: HeroAppIcons.expand.data,
                minimumTapExtent: InterfaceScaleSteps.targetExtent(
                  theme.renderedInterfaceScale,
                ),
              ),
            ),
            KeyedSubtree(
              key: const ValueKey('appearance-font-settings-row'),
              child: _navigationRow(
                context,
                AppStrings.t(AppStringKeys.appearanceFont),
                theme.effectiveFontChainLabel,
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const FontSettingsView(),
                  ),
                ),
                icon: HeroAppIcons.font.data,
              ),
            ),
          ]),
          _label(context, AppStrings.t(AppStringKeys.appearanceSectionChat)),
          // Message Bubbles used to sit alone in an unlabelled card;
          // it belongs with the rest of what a conversation looks like.
          _card(context, [
            // Simple mode only reshapes the phone composer; the desktop
            // composer never changes, so the switch would do nothing there.
            if (!isDesktopTargetPlatform(Theme.of(context).platform))
              SettingsSwitchRow(
                key: const ValueKey('settings-simple-mode'),
                title: AppStringKeys.appearanceSimpleMode,
                subtitle: AppStringKeys.appearanceSimpleModeDescription,
                value: theme.simpleMode,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.comment),
                onChanged: (value) => theme.simpleMode = value,
              ),
            _chatViewNavigationRow(context),
            KeyedSubtree(
              key: const ValueKey('appearance-message-bubbles-row'),
              child: _navigationRow(
                context,
                AppStrings.t(AppStringKeys.appearanceMessageBubbles),
                _messageBubbleBackgroundLabel(theme),
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const MessageBubbleSettingsView(),
                  ),
                ),
                icon: HeroAppIcons.message.data,
              ),
            ),
          ]),
          _label(
            context,
            AppStrings.t(AppStringKeys.appearanceSectionChatList),
          ),
          _card(context, _chatListNavigationRows(context)),
          _label(
            context,
            AppStrings.t(AppStringKeys.appearanceAvatarsAndSidebar),
          ),
          _avatarsAndSidebarControls(context),
        ],
      ),
    );
  }
}

class ThemeSettingsView extends StatelessWidget {
  const ThemeSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceTheme),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            appearance._toggleRow(
              context,
              HeroAppIcons.wandMagicSparkles.data,
              AppStrings.t(AppStringKeys.appearanceEnableTheming),
              theme.themingEnabled,
              (value) => theme.themingEnabled = value,
            ),
            appearance._toggleRow(
              context,
              HeroAppIcons.users.data,
              AppStrings.t(AppStringKeys.appearancePerAccountTheming),
              theme.usePerAccountTheming,
              (value) => theme.usePerAccountTheming = value,
            ),
          ]),
          if (theme.themingEnabled) ...[
            appearance._label(
              context,
              AppStrings.t(AppStringKeys.appearanceTheme),
            ),
            // Theme and background are judged together, so they preview
            // together — the same call Telegram makes, where the chat
            // preview sits between the theme picker and the background
            // row rather than each hiding behind its own screen.
            AnimatedBuilder(
              animation: ChatWallpaperController.shared,
              builder: (context, _) {
                final dark = Theme.of(context).brightness == Brightness.dark;
                final bubbles = context.watch<ThemeController>();
                final wallpaperController = ChatWallpaperController.shared;
                final selectedWallpaper = selectGlobalChatWallpaper(
                  defaultWallpaper: wallpaperController.defaultWallpaper(
                    dark: dark,
                  ),
                  cloudThemeWallpaper: bubbles
                      .cloudThemeFor(dark ? Brightness.dark : Brightness.light)
                      ?.wallpaper,
                  globalThemeWallpaper: wallpaperController
                      .globalThemeWallpaperFor(dark: dark),
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: MessageBubbleChatPreview(
                    incomingBackground: bubbles
                        .effectiveMessageBubbleBackgroundSpecFor(
                          outgoing: false,
                        ),
                    outgoingBackground: bubbles
                        .effectiveMessageBubbleBackgroundSpecFor(
                          outgoing: true,
                        ),
                    wallpaper: selectedWallpaper == null
                        ? null
                        : wallpaperController.resolvedWallpaper(
                            selectedWallpaper,
                          ),
                  ),
                );
              },
            ),
            appearance._card(context, [
              appearance._navigationRow(
                context,
                AppStrings.t(AppStringKeys.appearanceTheme),
                theme.cloudTheme?.displayTitle ??
                    AppStrings.t(AppStringKeys.globalThemeDefault),
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const GlobalThemeView(),
                  ),
                ),
                icon: HeroAppIcons.palette.data,
              ),
              appearance._navigationRow(
                context,
                AppStrings.t(AppStringKeys.groupAppearanceWallpaper),
                null,
                () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => ChatWallpaperView.global(
                      chatTitle: AppStrings.t(
                        AppStringKeys.chatWallpaperGlobalPreview,
                      ),
                      forDarkTheme:
                          Theme.of(context).brightness == Brightness.dark,
                    ),
                  ),
                ),
                icon: HeroAppIcons.image.data,
              ),
            ]),
          ],
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceMode),
          ),
          appearance._card(context, [
            for (final mode in AppearanceMode.values)
              appearance._choiceRow(
                context,
                mode.icon,
                mode.label,
                theme.mode == mode,
                () => theme.mode = mode,
              ),
          ]),
        ],
      ),
    );
  }
}

class AppIconSettingsView extends StatefulWidget {
  const AppIconSettingsView({super.key});

  @override
  State<AppIconSettingsView> createState() => _AppIconSettingsViewState();
}

class _AppIconSettingsViewState extends State<AppIconSettingsView> {
  // The key of the tile whose switch is in flight; null when idle. Null means
  // every tile is enabled; a key disables all tiles (one switch at a time) and
  // paints the spinner on exactly that tile.
  String? _switchingKey;
  bool _changeFailed = false;

  Future<void> _select(AppIconVariant icon) async {
    if (_switchingKey != null) return;
    final controller = context.read<AppIconController>();
    if (!controller.supported || controller.loading) return;
    // Retaining the actual applied icon is never a purchase or native change,
    // including an expired paid choice. Other paid choices still use the
    // controller's unchanged entitlement-first verification below.
    if (controller.isCurrent(icon)) return;
    setState(() {
      _switchingKey = icon.key;
      _changeFailed = false;
    });
    final freeToday = controller.dailyPenguin == icon;
    try {
      var applied = await controller.setVariant(icon);
      if (!mounted) return;
      // A locked supporter icon is not a failure: it opens the supporter page
      // and, once the entitlement lands, the same tap applies the icon.
      if (!applied &&
          !freeToday &&
          icon.requiresSupporter &&
          !controller.activeSupporter) {
        final unlocked = await Navigator.of(context).push<bool>(
          AppPageRoute<bool>(
            pageBuilder: (_, _, _) => MithkaProView(
              service: controller.proService,
              returnOnEntitlement: true,
            ),
          ),
        );
        if (!mounted || unlocked != true) return;
        // The route result is not authority: recheck native state at selection.
        applied = await controller.setVariant(icon);
      }
      if (!mounted) return;
      if (!applied) {
        setState(() => _changeFailed = true);
        showToast(context, AppStringKeys.appIconChangeFailed);
      }
    } finally {
      if (mounted) setState(() => _switchingKey = null);
    }
  }

  Widget _heading(String key, String textKey) => Text(
    AppStrings.t(textKey),
    key: ValueKey(key),
    style: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: context.colors.textPrimary,
    ),
  );

  // Rows hug their tallest actual label; no nested scrollable, implicit
  // MediaQuery padding, fixed two-line reservation, or catalogue-size math.
  Widget _choices(
    AppIconController controller,
    List<AppIconVariant> icons,
    int columns,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var start = 0; start < icons.length; start += columns) ...[
        if (start != 0) const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var column = 0; column < columns; column++) ...[
              if (column != 0) const SizedBox(width: 12),
              Expanded(
                child: start + column >= icons.length
                    ? const SizedBox.shrink()
                    : _AppIconVariantTile(
                        key: ValueKey(icons[start + column].key),
                        variant: icons[start + column],
                        selected: controller.isCurrent(icons[start + column]),
                        locked: controller.isLocked(icons[start + column]),
                        enabled:
                            controller.supported &&
                            !controller.loading &&
                            _switchingKey == null,
                        switching: _switchingKey == icons[start + column].key,
                        horizontal: columns == 1,
                        onTap: () => unawaited(_select(icons[start + column])),
                      ),
              ),
            ],
          ],
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppIconController>();
    final icons = controller.availableVariants;
    final retained = controller.unlistedCurrent;
    // Null for active Supporters and where the 48 are not offered.
    final c = context.colors;
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appIconTitle),
      onBack: () => Navigator.of(context).pop(),
      // NavHeader owns the top inset. This is the body's only safe-area owner.
      child: SafeArea(
        top: false,
        child: Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = textScale >= 2.4 || constraints.maxWidth < 220
                    ? 1
                    : constraints.maxWidth < 360 || textScale >= 1.6
                    ? 2
                    : 3;
                return ListView(
                  key: const ValueKey('app-icon-scroll'),
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    if (!controller.supported)
                      SettingsNote(
                        text: AppStrings.t(AppStringKeys.appIconUnsupported),
                      ),
                    // Unknown current IDs use approved generic retention copy
                    // only: no invented name, foreground, or unsupported claim.
                    if (retained != null ||
                        controller.currentVariant == null) ...[
                      _RetainedAppIconStatus(
                        key: ValueKey(
                          'app-icon-current-${controller.currentKey}',
                        ),
                        variant: retained,
                      ),
                      const SizedBox(height: 8),
                    ],
                    _heading(
                      'app-icon-standard-heading',
                      AppStringKeys.appIconFreeHeading,
                    ),
                    const SizedBox(height: 12),
                    _choices(
                      controller,
                      icons.where((icon) => !icon.requiresSupporter).toList(),
                      columns,
                    ),
                    // Android applies a deferred icon switch when the user
                    // leaves the app, so no restart notice is needed any more.
                    if (controller.supported &&
                        controller.supporterAvailable &&
                        icons.any((icon) => icon.requiresSupporter)) ...[
                      const SizedBox(height: 20),
                      _heading(
                        'app-icon-penguin-heading',
                        AppStringKeys.appIconPenguinHeading,
                      ),
                      const SizedBox(height: 12),
                      _choices(
                        controller,
                        icons.where((icon) => icon.requiresSupporter).toList(),
                        columns,
                      ),
                    ],
                  ],
                );
              },
            ),
            // Keep the established toast and expose the same localized failure
            // as a visible live region with a real semantic rect. Overlaying it
            // changes no list extent, choice geometry, or retained scroll offset.
            if (_changeFailed)
              PositionedDirectional(
                start: 16,
                end: 16,
                bottom: 24,
                child: IgnorePointer(
                  key: const ValueKey('app-icon-failure-pointer-pass-through'),
                  child: Semantics(
                    key: const ValueKey('app-icon-change-failure'),
                    container: true,
                    excludeSemantics: true,
                    liveRegion: true,
                    label: AppStrings.t(AppStringKeys.appIconChangeFailed),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.groupedBackground,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        AppStrings.t(AppStringKeys.appIconChangeFailed),
                        style: TextStyle(
                          fontSize: 13,
                          height: 18 / 13,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// A retained identity is status, not an extra choice or an entitlement action.
// The single semantic node preserves heading → actual localized name → note.
class _RetainedAppIconStatus extends StatelessWidget {
  const _RetainedAppIconStatus({super.key, required this.variant});

  final AppIconVariant? variant;

  @override
  Widget build(BuildContext context) {
    final icon = variant;
    final c = context.colors;
    final heading = AppStrings.t(AppStringKeys.appIconCurrentHeading);
    final name = icon == null ? null : AppStrings.t(icon.labelKey);
    final note = AppStrings.t(AppStringKeys.appIconCurrentNote);
    return Semantics(
      key: const ValueKey('app-icon-current-status'),
      container: true,
      excludeSemantics: true,
      label: name == null ? '$heading\n$note' : '$heading\n$name\n$note',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: Row(
          children: [
            if (icon != null) ...[
              Image.asset(
                icon.pickerAsset,
                key: const ValueKey('app-icon-current-art'),
                width: 56,
                height: 56,
                cacheWidth: (56 * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    heading,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  if (name != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 13,
                        height: 17 / 13,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    note,
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      color: c.textSecondary,
                    ),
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

// One focusable, pressable app-icon choice: a single semantics node with the
// shared 0.72 press opacity, keyboard activation and focus underline.
class _AppIconChoice extends StatefulWidget {
  const _AppIconChoice({
    required this.semanticsKey,
    required this.pressKey,
    required this.label,
    required this.hint,
    required this.selected,
    required this.enabled,
    required this.onTap,
    required this.builder,
  });

  final Key semanticsKey;
  final Key pressKey;
  final String label;
  final String? hint;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final Widget Function(bool focusHighlight) builder;

  @override
  State<_AppIconChoice> createState() => _AppIconChoiceState();
}

class _AppIconChoiceState extends State<_AppIconChoice> {
  bool _pressed = false;
  bool _focused = false;
  bool _focusHighlight = false;

  void _press(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(covariant _AppIconChoice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final target = InterfaceScaleSteps.targetExtent(
      context.watch<ThemeController>().renderedInterfaceScale,
    );
    return Semantics(
      key: widget.semanticsKey,
      container: true,
      excludeSemantics: true,
      button: true,
      enabled: enabled,
      focusable: enabled,
      focused: _focused,
      selected: widget.selected,
      label: widget.label,
      hint: widget.hint,
      onTap: enabled ? widget.onTap : null,
      child: FocusableActionDetector(
        enabled: enabled,
        includeFocusSemantics: false,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onFocusChange: (value) => setState(() => _focused = value),
        onShowFocusHighlight: (value) =>
            setState(() => _focusHighlight = value),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
              ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
              ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              if (enabled) widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: enabled ? widget.onTap : null,
          onTapDown: enabled ? (_) => _press(true) : null,
          onTapUp: enabled ? (_) => _press(false) : null,
          onTapCancel: enabled ? () => _press(false) : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: target, minHeight: target),
            child: AnimatedOpacity(
              key: widget.pressKey,
              duration: const Duration(milliseconds: 120),
              opacity: _pressed && enabled ? 0.72 : 1,
              child: widget.builder(_focusHighlight),
            ),
          ),
        ),
      ),
    );
  }
}

// A plated icon's opaque Home Screen image (motif),
// clipped to the icon shape with a faint inner edge so Neutral stays visible on
// a page of its own colour.
class _PlatedAppIconImage extends StatelessWidget {
  const _PlatedAppIconImage({
    super.key,
    required this.variant,
    required this.size,
  });

  final AppIconVariant variant;
  final double size;

  @override
  Widget build(BuildContext context) {
    // 18pt at the picker's 80pt; the same proportion at any other size.
    final radius = BorderRadius.circular(size * 18 / 80);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: radius,
              child: Image.asset(
                variant.standardPickerAsset(Theme.of(context).brightness),
                width: size,
                height: size,
                fit: BoxFit.cover,
                filterQuality:
                    variant.freeMotif == AppIconFreeMotif.pixelPenguin
                    ? FilterQuality.none
                    : FilterQuality.medium,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                excludeFromSemantics: true,
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: context.colors.textPrimary.withValues(alpha: 0.12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// The 88pt art shared by grid tiles and the Free today card. Plated icons
// (motif plates) draw their real background
// at 80pt, inset so the selected ring (radius 22) keeps a 2pt gap of page
// colour; sticker icons keep their background-free art.
class _AppIconArt extends StatelessWidget {
  const _AppIconArt({
    required this.variant,
    required this.selected,
    required this.locked,
    this.switching = false,
  });

  final AppIconVariant variant;
  final bool selected;
  final bool locked;
  // The switch on this tile is in flight: its badge slot shows a spinner
  // instead of the check/lock glyph, same pattern as the emoji-font rows.
  final bool switching;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final plated = variant.isStandard;
    return SizedBox(
      key: ValueKey('icon-art-${variant.key}'),
      width: 88,
      height: 88,
      child: Stack(
        children: [
          if (plated)
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: _PlatedAppIconImage(variant: variant, size: 80),
              ),
            )
          else
            Image.asset(
              variant.pickerAsset,
              width: 88,
              height: 88,
              fit: BoxFit.contain,
              // Pixel art stays crisp, as in the other previews.
              filterQuality: variant.freeMotif == AppIconFreeMotif.pixelPenguin
                  ? FilterQuality.none
                  : FilterQuality.medium,
              cacheWidth: (88 * MediaQuery.devicePixelRatioOf(context)).ceil(),
              excludeFromSemantics: true,
            ),
          // Overlay the outline so it never pads, clips, or shrinks the art.
          Positioned.fill(
            child: DecoratedBox(
              key: ValueKey('icon-outline-${variant.key}'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(plated ? 22 : 16),
                border: selected
                    ? Border.all(color: AppTheme.brand, width: 2)
                    : null,
              ),
            ),
          ),
          if (selected || locked || switching)
            PositionedDirectional(
              end: 0,
              bottom: 0,
              child: Container(
                key: ValueKey(
                  switching
                      ? 'icon-switching-${variant.key}'
                      : selected
                      ? 'icon-selected-${variant.key}'
                      : 'icon-locked-${variant.key}',
                ),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: selected || switching
                      ? AppTheme.brand
                      : dark
                      ? const Color(0xFFEDEDED)
                      : const Color(0xFF1A1A1A),
                  shape: BoxShape.circle,
                  border: Border.all(color: c.groupedBackground, width: 2),
                ),
                alignment: Alignment.center,
                child: switching
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : AppIcon(
                        selected ? HeroAppIcons.check : HeroAppIcons.lock,
                        size: 13,
                        color: selected || !dark
                            ? Colors.white
                            : const Color(0xFF1A1A1A),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

// Marks today's free penguin for non-Supporters. Brand tint, never brand text.
class _AppIconVariantTile extends StatelessWidget {
  const _AppIconVariantTile({
    super.key,
    required this.variant,
    required this.selected,
    required this.locked,
    required this.enabled,
    required this.horizontal,
    required this.onTap,
    this.switching = false,
  });

  final AppIconVariant variant;
  final bool selected;
  final bool locked;
  final bool enabled;
  final bool horizontal;
  final VoidCallback onTap;
  // The switch on this tile is in flight: its badge slot shows a spinner
  // instead of the check/lock glyph, same pattern as the emoji-font rows.
  final bool switching;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final stateKey = selected
        ? AppStringKeys.supporterIconSelected
        : locked
        ? AppStringKeys.supporterIconRequired
        : AppStringKeys.supporterIconAvailable;
    final art = _AppIconArt(
      variant: variant,
      selected: selected,
      locked: locked,
      switching: switching,
    );
    // Final copy 699 / design 712: background label at every adaptive width,
    // full motif + background name in semantics; natural wrapping, never ellipsis.
    final semanticNameKey = variant.fullSemanticNameKey;
    final visibleNameKey = variant.pickerLabelKey ?? variant.labelKey;
    return _AppIconChoice(
      semanticsKey: ValueKey('app-icon-${variant.key}'),
      pressKey: ValueKey('icon-press-${variant.key}'),
      label: AppStrings.t(AppStringKeys.supporterIconAccessibility, {
        'value1': AppStrings.t(semanticNameKey),
        'value2': AppStrings.t(stateKey),
      }),
      hint: locked ? AppStrings.t(AppStringKeys.supporterIconLockedHint) : null,
      selected: selected,
      enabled: enabled,
      onTap: onTap,
      builder: (focusHighlight) {
        final label = Text(
          AppStrings.t(visibleNameKey),
          key: ValueKey('icon-label-${variant.key}'),
          textAlign: horizontal ? TextAlign.start : TextAlign.center,
          softWrap: true,
          style: TextStyle(
            fontSize: 13,
            height: 17 / 13,
            fontWeight: FontWeight.w400,
            color: c.textPrimary,
            decoration: focusHighlight ? TextDecoration.underline : null,
          ),
        );
        return horizontal
            ? Row(
                children: [
                  art,
                  const SizedBox(width: 12),
                  Expanded(child: label),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [art, const SizedBox(height: 4), label],
              );
      },
    );
  }
}

class InterfaceSizeSettingsView extends StatelessWidget {
  const InterfaceSizeSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final colors = context.colors;
    final target = InterfaceScaleSteps.targetExtent(
      theme.renderedInterfaceScale,
    );
    final navigator = Navigator.of(context);
    final pointerDense = isDesktopTargetPlatform();
    final canGoBack =
        navigator.canPop() && !SettingsSplitPaneScope.isRootRoute(context);
    // Only this adjustment page needs a scale-aware header. The shared header's
    // 44 virtual-point back target shrinks below 44 screen points at 50%.
    return AnnotatedRegion(
      value: systemUiOverlayStyleForSurface(colors.navBar),
      child: Scaffold(
        backgroundColor: colors.groupedBackground,
        body: Column(
          children: [
            Container(
              constraints: BoxConstraints(
                minHeight: theme.navHeaderHeight + topChromeInsetOf(context),
              ),
              padding: headerChromePaddingOf(context),
              decoration: BoxDecoration(
                color: colors.navBar,
                border: Border(
                  bottom: BorderSide(
                    color: colors.divider,
                    width: AppMetric.divider,
                  ),
                ),
              ),
              child: Padding(
                padding: AppInsets.navHeader,
                child: Row(
                  children: [
                    if (canGoBack)
                      AppInteractiveSurface(
                        key: const ValueKey('interface-scale-back'),
                        semanticLabel: AppStrings.t(
                          AppStringKeys.navigationBack,
                        ),
                        onTap: navigator.pop,
                        child: SizedBox(
                          width: target,
                          height: target,
                          child: Center(
                            child: AppIcon(
                              HeroAppIcons.chevronLeft,
                              size: pointerDense
                                  ? AppIconSize.lg
                                  : AppIconSize.nav,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.md,
                        ),
                        child: Text(
                          AppStrings.t(AppStringKeys.appearanceInterfaceSize),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pointerDense
                              ? AppTextStyle.bodyLarge(
                                  colors.textPrimary,
                                  weight: AppTextWeight.medium,
                                )
                              : AppTextStyle.title(colors.textPrimary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SettingsListView(
                children: [
                  const AppearanceView()._interfaceSizeCard(context, theme),
                  const SizedBox(height: AppSpacing.xl),
                  const AppearanceView()._interfaceSizePreview(context, theme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SenderNameReadabilitySettingsView extends StatelessWidget {
  const SenderNameReadabilitySettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceSenderNameReadability),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          const _SenderNameReadabilityPreview(),
          const SizedBox(height: AppSpacing.xl),
          const AppearanceView()._card(context, [
            for (final mode in SenderNameReadabilityMode.values)
              const AppearanceView()._choiceRow(
                context,
                switch (mode) {
                  SenderNameReadabilityMode.background =>
                    HeroAppIcons.idBadge.data,
                  SenderNameReadabilityMode.blend => HeroAppIcons.droplet.data,
                  SenderNameReadabilityMode.none => HeroAppIcons.eyeSlash.data,
                },
                switch (mode) {
                  SenderNameReadabilityMode.background =>
                    AppStringKeys.appearanceSenderNameReadabilityBackground,
                  SenderNameReadabilityMode.blend =>
                    AppStringKeys.appearanceSenderNameReadabilityBlend,
                  SenderNameReadabilityMode.none =>
                    AppStringKeys.appearanceSenderNameReadabilityNone,
                },
                theme.senderNameReadabilityMode == mode,
                () => theme.senderNameReadabilityMode = mode,
              ),
          ]),
        ],
      ),
    );
  }
}

/// Every name colour a sender can be assigned, over the background they will
/// actually be read on.
///
/// One treatment can be legible on the palette's dark blue and lost on its
/// yellow, so the choice is only answerable by seeing all of them at once
/// against the current wallpaper rather than one sample name.
class _SenderNameReadabilityPreview extends StatelessWidget {
  const _SenderNameReadabilityPreview();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: ChatWallpaperController.shared,
      builder: (context, _) {
        final wallpaperController = ChatWallpaperController.shared;
        final cloudTheme = theme.cloudThemeFor(
          dark ? Brightness.dark : Brightness.light,
        );
        final selected = selectGlobalChatWallpaper(
          defaultWallpaper: wallpaperController.defaultWallpaper(dark: dark),
          cloudThemeWallpaper: cloudTheme?.wallpaper,
          globalThemeWallpaper: wallpaperController.globalThemeWallpaperFor(
            dark: dark,
          ),
        );
        final incomingBackground = theme
            .effectiveMessageBubbleBackgroundSpecFor(outgoing: false);
        final bubbleColor =
            incomingBackground.backgroundColor ??
            cloudTheme?.incomingColor ??
            c.bubbleIncoming;
        // Blend meets this halfway, so the preview has to read it from the
        // same place a real incoming bubble does.
        final bubbleTextColor =
            incomingBackground.foregroundColor ?? c.bubbleIncomingText;
        final colors = messageNameColorsForTheme(cloudTheme);
        final sample = AppStrings.t(AppStringKeys.appearancePreviewUsersSample);
        // The wallpaper expands to its constraints, and a settings list gives
        // its children unbounded height, so wrapping the names in it forces an
        // infinite height and the page lays out blank. It fills behind them
        // instead, leaving the names to decide how tall the preview is.
        return ClipRRect(
          key: const ValueKey('senderNameReadabilityPreview'),
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: Stack(
            children: [
              Positioned.fill(
                child: ChatWallpaperBackground(
                  wallpaper: selected == null
                      ? null
                      : wallpaperController.resolvedWallpaper(selected),
                  fallbackColor: c.chatBackground,
                  brightness: Theme.of(context).brightness,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.xxl,
                ),
                child: Wrap(
                  spacing: AppSpacing.lg,
                  runSpacing: AppSpacing.lg,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final color in colors)
                      SenderIdentityPills(
                        readabilityMode: theme.senderNameReadabilityMode,
                        bubbleColor: bubbleColor,
                        textColor: bubbleTextColor,
                        name: sample,
                        nameStyle: TextStyle(fontSize: 12, color: color),
                        // The background treatment is a tag joined to the name,
                        // so previewing it without a tag would hide half of what
                        // is being chosen.
                        role:
                            theme.senderNameReadabilityMode ==
                                SenderNameReadabilityMode.background
                            ? MemberRole.admin
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class DisplaySettingsView extends StatelessWidget {
  const DisplaySettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    const appearance = AppearanceView();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceSize),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            appearance._chatViewNavigationRow(context),
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceSectionChatList),
          ),
          appearance._card(
            context,
            appearance._chatListNavigationRows(context),
          ),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceAvatarsAndSidebar),
          ),
          appearance._avatarsAndSidebarControls(context),
        ],
      ),
    );
  }
}

class MobileMessageActionMenuSettingsView extends StatelessWidget {
  const MobileMessageActionMenuSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    return SettingsPageScaffold(
      key: const ValueKey('mobile-message-action-menu-style-page'),
      title: AppStrings.t(AppStringKeys.appearanceMessageActionMenu),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            for (final style in MobileMessageActionMenuStyle.values)
              KeyedSubtree(
                key: ValueKey('mobile-message-action-menu-style-${style.name}'),
                child: appearance._choiceRow(
                  context,
                  style.icon.data,
                  AppStrings.t(style.label),
                  theme.mobileMessageActionMenuStyle == style,
                  () => theme.mobileMessageActionMenuStyle = style,
                ),
              ),
          ]),
        ],
      ),
    );
  }
}

class ChannelBottomBarSettingsView extends StatelessWidget {
  const ChannelBottomBarSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    return SettingsPageScaffold(
      key: const ValueKey('channel-bottom-bar-settings-page'),
      title: AppStrings.t(AppStringKeys.channelBottomBar),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            for (final mode in ChannelBottomBarMode.values)
              KeyedSubtree(
                key: ValueKey('channel-bottom-bar-${mode.name}'),
                child: appearance._choiceRow(
                  context,
                  mode.icon.data,
                  AppStrings.t(mode.label),
                  theme.channelBottomBarMode == mode,
                  () => theme.channelBottomBarMode = mode,
                ),
              ),
          ]),
          SettingsNote(text: AppStrings.t(AppStringKeys.channelBottomBarNote)),
        ],
      ),
    );
  }
}

class ChatViewAppearanceSettingsView extends StatelessWidget {
  const ChatViewAppearanceSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final desktop = isDesktopTargetPlatform(Theme.of(context).platform);
    const appearance = AppearanceView();
    return _DisplaySectionPage(
      title: AppStrings.t(AppStringKeys.appearanceChatView),
      preview: const _ChatViewSettingsPreview(),
      controls: appearance._card(context, [
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.stickerSizeTitle),
          '${(theme.stickerMediaScale * 100).round()}%',
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) => const StickerSizeSettingsView(),
            ),
          ),
          icon: HeroAppIcons.faceSmile.data,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.reply.data,
          AppStrings.t(AppStringKeys.appearanceReplySenderStyle),
          theme.replyQuoteSenderStyle,
          (value) => theme.replyQuoteSenderStyle = value,
          subtitle: AppStrings.t(AppStringKeys.appearanceReplySenderStyleNote),
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.images.data,
          AppStrings.t(AppStringKeys.appearanceMergeConsecutiveImages),
          theme.groupImageMessages,
          (value) => theme.groupImageMessages = value,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.listCheck.data,
          AppStrings.t(AppStringKeys.appearanceShowGroupMemberTitles),
          theme.showMemberTags,
          (value) => theme.showMemberTags = value,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.idBadge.data,
          AppStrings.t(AppStringKeys.appearanceShowPlainMemberRoleTags),
          theme.showPlainMemberRoleTags,
          (value) => theme.showPlainMemberRoleTags = value,
        ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.appearanceSenderNameReadability),
          AppStrings.t(switch (theme.senderNameReadabilityMode) {
            SenderNameReadabilityMode.background =>
              AppStringKeys.appearanceSenderNameReadabilityBackground,
            SenderNameReadabilityMode.blend =>
              AppStringKeys.appearanceSenderNameReadabilityBlend,
            SenderNameReadabilityMode.none =>
              AppStringKeys.appearanceSenderNameReadabilityNone,
          }),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) =>
                  const SenderNameReadabilitySettingsView(),
            ),
          ),
          icon: HeroAppIcons.eye.data,
        ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.appearanceShowNameColors),
          _nameColorSummary(
            theme.chatNameColorAudience,
            theme.chatStatusEmojiMode,
          ),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) => const NameColorSettingsView(
                surface: NameColorSettingsSurface.chat,
              ),
            ),
          ),
          icon: HeroAppIcons.solidFaceSmile.data,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.clock.data,
          AppStrings.t(AppStringKeys.appearanceAlwaysShowMessageTime),
          theme.alwaysShowMessageTime,
          (value) => theme.alwaysShowMessageTime = value,
        ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.channelBottomBar),
          AppStrings.t(theme.channelBottomBarMode.label),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) => const ChannelBottomBarSettingsView(),
            ),
          ),
          icon: HeroAppIcons.bell.data,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.eye.data,
          AppStrings.t(AppStringKeys.channelPostStats),
          theme.showChannelPostStats,
          (value) => theme.showChannelPostStats = value,
        ),
        if (!desktop)
          KeyedSubtree(
            key: const ValueKey('mobile-message-action-menu-style-row'),
            child: appearance._navigationRow(
              context,
              AppStrings.t(AppStringKeys.appearanceMessageActionMenu),
              AppStrings.t(theme.mobileMessageActionMenuStyle.label),
              () => Navigator.of(context).push(
                AppPageRoute<void>(
                  pageBuilder: (_, _, _) =>
                      const MobileMessageActionMenuSettingsView(),
                ),
              ),
              icon: HeroAppIcons.listCheck.data,
            ),
          ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.quickReactionsTitle),
          AppStrings.t(AppStringKeys.quickReactionsCount, {
            'value1': theme.quickReactions.length,
          }),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) => const QuickReactionSettingsView(),
            ),
          ),
          icon: HeroAppIcons.thumbsUp.data,
        ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.doubleTapIncoming),
          AppStrings.t(theme.doubleTapIncoming.label),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) =>
                  const DoubleTapActionSettingsView(outgoing: false),
            ),
          ),
          icon: HeroAppIcons.faceSmile.data,
        ),
        appearance._navigationRow(
          context,
          AppStrings.t(AppStringKeys.doubleTapOutgoing),
          AppStrings.t(theme.doubleTapOutgoing.label),
          () => Navigator.of(context).push(
            AppPageRoute<void>(
              pageBuilder: (_, _, _) =>
                  const DoubleTapActionSettingsView(outgoing: true),
            ),
          ),
          icon: HeroAppIcons.paperPlane.data,
        ),
        appearance._toggleRow(
          context,
          HeroAppIcons.circleUser.data,
          AppStrings.t(AppStringKeys.appearanceAvatarOnlineStatus),
          theme.showAvatarOnlineStatus,
          (value) => theme.showAvatarOnlineStatus = value,
          subtitle: AppStrings.t(
            AppStringKeys.appearanceAvatarOnlineStatusNote,
          ),
        ),
      ]),
    );
  }
}

/// Incoming / outgoing double-tap action picker (the reference client `DoubleTapIncoming`
/// / `DoubleTapOutgoing`).
class DoubleTapActionSettingsView extends StatelessWidget {
  const DoubleTapActionSettingsView({super.key, required this.outgoing});

  final bool outgoing;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    final selected = outgoing
        ? theme.doubleTapOutgoing
        : theme.doubleTapIncoming;
    return SettingsPageScaffold(
      key: ValueKey('double-tap-action-page-${outgoing ? 'out' : 'in'}'),
      title: AppStrings.t(
        outgoing
            ? AppStringKeys.doubleTapOutgoing
            : AppStringKeys.doubleTapIncoming,
      ),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            for (final action in MessageDoubleTapAction.values)
              KeyedSubtree(
                key: ValueKey(
                  'double-tap-${outgoing ? 'out' : 'in'}-${action.name}',
                ),
                child: appearance._choiceRow(
                  context,
                  action.icon,
                  AppStrings.t(action.label),
                  selected == action,
                  () {
                    if (outgoing) {
                      theme.doubleTapOutgoing = action;
                    } else {
                      theme.doubleTapIncoming = action;
                    }
                  },
                ),
              ),
          ]),
        ],
      ),
    );
  }
}

class ChatListAppearanceSettingsView extends StatelessWidget {
  const ChatListAppearanceSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    final platform = Theme.of(context).platform;
    final desktop = isDesktopTargetPlatform(platform);
    final archiveMode = theme.archivedChatsDisplayMode.effectiveForPlatform(
      platform: platform,
    );
    return _DisplaySectionPage(
      title: AppStrings.t(AppStringKeys.appearanceChatList),
      controls: Column(
        key: const ValueKey('chat-list-merged-controls'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          appearance._card(context, [
            appearance._navigationRow(
              context,
              AppStrings.t(AppStringKeys.appearanceChatFolders),
              AppStrings.t(theme.chatFolderDisplayMode.label),
              () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const ChatFolderSettingsView(),
                ),
              ),
              icon: HeroAppIcons.folder.data,
            ),
            if (!desktop)
              KeyedSubtree(
                key: const ValueKey('chat-list-swipe-settings-row'),
                child: appearance._navigationRow(
                  context,
                  AppStrings.t(AppStringKeys.gesturesChatListSwipe),
                  AppStrings.t(theme.chatListSwipeMode.label),
                  () => Navigator.of(context).push(
                    AppPageRoute<void>(
                      pageBuilder: (_, _, _) =>
                          const ChatListGestureSettingsView(),
                    ),
                  ),
                  icon: HeroAppIcons.arrowsRightLeft.data,
                ),
              ),
            appearance._navigationRow(
              context,
              AppStrings.t(AppStringKeys.appearanceArchivedChats),
              AppStrings.t(archiveMode.label),
              () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const ArchivedChatsSettingsView(),
                ),
              ),
              icon: HeroAppIcons.inbox.data,
            ),
            if (!desktop)
              appearance._toggleRow(
                context,
                HeroAppIcons.magnifyingGlass.data,
                AppStrings.t(AppStringKeys.appearanceShowChatListSearch),
                theme.showChatListSearch,
                (value) => theme.showChatListSearch = value,
              ),
            appearance._navigationRow(
              context,
              AppStrings.t(AppStringKeys.appearanceShowNameColors),
              _nameColorSummary(
                theme.chatListNameColorAudience,
                theme.chatListStatusEmojiMode,
              ),
              () => Navigator.of(context).push(
                AppPageRoute<void>(
                  pageBuilder: (_, _, _) => const NameColorSettingsView(
                    surface: NameColorSettingsSurface.chatList,
                  ),
                ),
              ),
              icon: HeroAppIcons.wandMagicSparkles.data,
            ),
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceUnreadBadge),
          ),
          KeyedSubtree(
            key: const ValueKey('unread-badge-controls'),
            child: appearance._card(context, [
              appearance._toggleRow(
                context,
                HeroAppIcons.message.data,
                AppStrings.t(AppStringKeys.appearanceShowUnreadChatCount),
                theme.unreadBadgeShowsChatCount,
                (value) => theme.unreadBadgeShowsChatCount = value,
              ),
              appearance._toggleRow(
                context,
                HeroAppIcons.solidBell.data,
                AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99),
                theme.capUnreadBadgeAt99,
                (value) => theme.capUnreadBadgeAt99 = value,
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _DisplaySectionPage extends StatelessWidget {
  const _DisplaySectionPage({
    required this.title,
    required this.controls,
    this.preview,
  });

  final String title;
  final Widget? preview;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: title,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          if (preview != null) ...[
            preview!,
            const SizedBox(height: AppSpacing.xl),
          ],
          controls,
        ],
      ),
    );
  }
}

String _nameColorSummary(
  NameColorAudience audience,
  StatusEmojiDisplayMode status,
) => '${AppStrings.t(audience.label)} · ${AppStrings.t(status.label)}';

String _messageBubbleBackgroundLabel(ThemeController theme) {
  if (!theme.messageBubblesEnabled) {
    return AppStrings.t(AppStringKeys.privacyDisabled);
  }
  return AppStrings.t(switch (theme.messageBubbleBackground) {
    MessageBubbleBackground.standard => AppStringKeys.messageBubbleDefault,
    MessageBubbleBackground.midnightAurora =>
      AppStringKeys.messageBubbleMidnightAurora,
    MessageBubbleBackground.solarPorcelain =>
      AppStringKeys.messageBubbleSolarPorcelain,
    MessageBubbleBackground.berryOrbit => AppStringKeys.messageBubbleBerryOrbit,
    MessageBubbleBackground.arcticBlueprint =>
      AppStringKeys.messageBubbleArcticBlueprint,
    MessageBubbleBackground.emberArcade =>
      AppStringKeys.messageBubbleEmberArcade,
    MessageBubbleBackground.lilacConstellation =>
      AppStringKeys.messageBubbleLilacConstellation,
    MessageBubbleBackground.forestFamiliar =>
      AppStringKeys.messageBubbleForestFamiliar,
    MessageBubbleBackground.inkWanderer =>
      AppStringKeys.messageBubbleInkWanderer,
    MessageBubbleBackground.pixelCadet => AppStringKeys.messageBubblePixelCadet,
    MessageBubbleBackground.cosmicMechanic =>
      AppStringKeys.messageBubbleCosmicMechanic,
    MessageBubbleBackground.pastryPal => AppStringKeys.messageBubblePastryPal,
    MessageBubbleBackground.noirDetective =>
      AppStringKeys.messageBubbleNoirDetective,
    MessageBubbleBackground.custom => AppStringKeys.messageBubbleCustom,
  });
}

class _ChatViewSettingsPreview extends StatefulWidget {
  const _ChatViewSettingsPreview();

  @override
  State<_ChatViewSettingsPreview> createState() =>
      _ChatViewSettingsPreviewState();
}

class _ChatViewSettingsPreviewState extends State<_ChatViewSettingsPreview> {
  static final List<ChatMessage> _albumMessages = [
    ChatMessage(
      id: -9101,
      isOutgoing: false,
      text: '',
      date: 1785862260,
      senderId: 42,
      senderName: AppStrings.t(AppStringKeys.appearancePreviewAlbumSenderName),
      senderRole: MemberRole.member,
      senderTitle: AppStrings.t(
        AppStringKeys.appearancePreviewAlbumSenderTitle,
      ),
      senderAccentColorId: 3,
      contentType: 'messagePhoto',
      mediaAlbumId: 91,
      imageWidth: 1600,
      imageHeight: 1200,
      image: TdFileRef(
        id: -9101,
        miniThumb: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAADAAAAAkCAYAAADPRbkKAAABoElEQVR42tXPDWsMABzH8f/LQ0Ye8pCHPOQhjzNmbYZ7vt3D7mH3uNt2u+127nbNJIkkkkjakkQSSSStSSKJ9PV/G7938PkYiwH+XQ3ydyHIn26I3/MhfnXC/GyH+dGK8H0uwrdmlK+zUVYbMVamY3ypx/k8FefTxAgfayN8GE/wvprgXTnJ21KSN8UUrwspXuXTvMyleZEd5XlmlGfpDMupDEvJLE8TWZ7EczyO5XgUzfMwkudBaIz7wTHuBQrcvVzgzsUit4eL3LpQ4uZQmRuDZa4PVLh2vsJif5WFc1VMGd/tG8eU8Z0zHlDGt3trmDK+ddoDyvjmyQlMGT9zwgPK+MbxSUwZXz/mAWX85NEpTBlfO+IBZXz1cB1TxlcOeUAZXzo4jSnjCwc8oIzP729gyvjcPg8o4zN7ZzBlfHqPB5Txyd2zmDI+scsDyvj4ziamjI/u8IAyPrx9DlPGB7d5QBkf2NrClPGXtnhAGT+8+QqmjB/a5AFl/ODGNqaMH9jgAWV8f08HU8afXe8BZXzfunlMGd+71gPK+FNruvwHhyS2QTVTO4sAAAAASUVORK5CYII=',
        ),
      ),
    ),
    ChatMessage(
      id: -9102,
      isOutgoing: false,
      text: AppStrings.t(AppStringKeys.appearancePreviewAlbumCaption),
      date: 1785862260,
      senderId: 42,
      senderName: AppStrings.t(AppStringKeys.appearancePreviewAlbumSenderName),
      senderRole: MemberRole.member,
      senderTitle: AppStrings.t(
        AppStringKeys.appearancePreviewAlbumSenderTitle,
      ),
      senderAccentColorId: 3,
      contentType: 'messagePhoto',
      mediaAlbumId: 91,
      imageWidth: 1200,
      imageHeight: 1600,
      image: TdFileRef(
        id: -9102,
        miniThumb: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAADAAAAAkCAYAAADPRbkKAAABh0lEQVR42tXP5y7DYQCF8f/V0Gq1WrP26l0QI0aMIEaMIEaMGEGMUKu0qCpapaUown0d572M8+H5/nss/18W/t8sGn8+0fj9iYavDzRk2cc76t9ZJoP6twzq0iz1htoX9vyK2qdX1CTSqImzhzSq71OojqVQdfeCqlsWeUblDbtOojKcREWIXT6hPMjOEyg/S8B3GofvmAXiKDt6RNnhI0oPHlC6z/buUbLLdmIo2Y6heItt3qFog61HUbQWReHqLSxlfOEKB5Tx3uUIB4Tx3iUOKOO9i2ZAGO9ZuOGAMN4zzwFlvGfumgPC+IJZMyCML5i5gqWMd0+bAWG8e4oDynj3ZJgDwnjXhBkQxrvGQ7CU8a4xMyCMzx+95IAwPn+EA8p45/AFB4TxziEOKOOdg2ZAGO8YCHJAGO/o54Ay3tF3zgFhfF6vGRDG5/WcwVLG27vNgDDe3sUBZby985QDwnhbhxkQxtvaT2Ap421tZkAYn9t6zAFhfG4LB5TxOc0BDgjjc5oC+Acf2nhjj5N6ogAAAABJRU5ErkJggg==',
        ),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    return Container(
      key: const ValueKey('chat-view-preview'),
      decoration: BoxDecoration(
        color: c.chatBackground,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(color: c.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: RepaintBoundary(
        child: ExcludeSemantics(
          child: TickerMode(
            enabled: false,
            child: SizedBox(
              height: 280,
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: theme.groupImageMessages
                    ? ImageMediaAlbumBubble(
                        key: const ValueKey('chat-view-preview-album'),
                        messages: _albumMessages,
                        peerTitle: AppStrings.t(
                          AppStringKeys.appearancePreviewGroupTitle,
                        ),
                        isGroup: true,
                        meName: 'You',
                        imageBuilder: _previewAlbumImage,
                        onLongPress: _showQuickReactions,
                      )
                    : Column(
                        children: [
                          for (final message in _albumMessages)
                            MessageBubble(
                              key: ValueKey(
                                'chat-view-preview-message-${message.id}',
                              ),
                              message: message,
                              peerTitle: AppStrings.t(
                                AppStringKeys.appearancePreviewGroupTitle,
                              ),
                              isGroup: true,
                              meName: 'You',
                              onLongPress: _showQuickReactions,
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  OverlayEntry? _quickReactionOverlay;

  void _showQuickReactions(
    ChatMessage message,
    Rect? globalBounds,
    MessageActionSource _,
  ) {
    _dismissQuickReactions();
    EmojiStore.shared.loadIfNeeded();

    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    final anchorRect = globalBounds != null && overlayBox?.hasSize == true
        ? MessageActionMenu.rectInOverlay(
            globalBounds,
            globalToLocal: overlayBox!.globalToLocal,
          )
        : null;
    late final OverlayEntry entry;
    void dismiss() {
      if (_quickReactionOverlay != entry) return;
      entry.remove();
      _quickReactionOverlay = null;
    }

    entry = OverlayEntry(
      builder: (context) => _ChatViewQuickReactionOverlay(
        anchorRect: anchorRect,
        outgoing: message.isOutgoing,
        onDismiss: dismiss,
        onReaction: (_) => dismiss(),
        onExpand: dismiss,
      ),
    );
    _quickReactionOverlay = entry;
    overlay.insert(entry);
  }

  void _dismissQuickReactions() {
    _quickReactionOverlay?.remove();
    _quickReactionOverlay = null;
  }

  @override
  void dispose() {
    _dismissQuickReactions();
    super.dispose();
  }

  static Widget _previewAlbumImage(
    BuildContext context,
    ChatMessage message,
    double width,
    double height,
  ) => Image.memory(
    message.image!.miniThumb!,
    fit: BoxFit.cover,
    gaplessPlayback: true,
  );
}

class _ChatViewQuickReactionOverlay extends StatelessWidget {
  const _ChatViewQuickReactionOverlay({
    required this.anchorRect,
    required this.outgoing,
    required this.onDismiss,
    required this.onReaction,
    required this.onExpand,
  });

  final Rect? anchorRect;
  final bool outgoing;
  final VoidCallback onDismiss;
  final ValueChanged<QuickReactionChoice> onReaction;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topSafe = media.padding.top + AppSpacing.sm;
    final bottomSafe = media.size.height - media.padding.bottom - AppSpacing.sm;
    final barHeight = QuickReactionBar.heightFor(context);
    final top = anchorRect == null
        ? (media.size.height - barHeight) / 2
        : (anchorRect!.top - barHeight - AppSpacing.sm).clamp(
            topSafe,
            bottomSafe - barHeight,
          );
    final alignment = outgoing ? Alignment.centerRight : Alignment.centerLeft;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('chat-view-preview-reaction-dismiss'),
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            top: top,
            left: 10,
            right: 10,
            child: AnimatedBuilder(
              animation: EmojiStore.shared,
              builder: (context, _) => Align(
                alignment: alignment,
                child: QuickReactionBar(
                  reactions: effectiveQuickReactions(
                    context.watch<ThemeController>().quickReactions,
                    allowCustomEmoji: EmojiStore.shared.isPremium,
                  ),
                  onReaction: onReaction,
                  onExpand: onExpand,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum NameColorSettingsSurface { chat, chatList }

class NameColorSettingsView extends StatelessWidget {
  const NameColorSettingsView({required this.surface, super.key});

  final NameColorSettingsSurface surface;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final isChatList = surface == NameColorSettingsSurface.chatList;
    final audience = isChatList
        ? theme.chatListNameColorAudience
        : theme.chatNameColorAudience;
    final status = isChatList
        ? theme.chatListStatusEmojiMode
        : theme.chatStatusEmojiMode;

    return SettingsPageScaffold(
      title: AppStrings.t(
        isChatList
            ? AppStringKeys.appearanceChatListNameColorsTitle
            : AppStringKeys.appearanceChatNameColorsTitle,
      ),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          const AppearanceView()._label(
            context,
            AppStrings.t(AppStringKeys.appearanceNameColorAudience),
          ),
          const AppearanceView()._card(context, [
            for (final option in NameColorAudience.values)
              const AppearanceView()._choiceRow(
                context,
                option.icon,
                option.label,
                audience == option,
                () {
                  if (isChatList) {
                    theme.chatListNameColorAudience = option;
                  } else {
                    theme.chatNameColorAudience = option;
                  }
                },
              ),
          ]),
          const AppearanceView()._label(
            context,
            AppStrings.t(AppStringKeys.appearanceStatusDisplay),
          ),
          const AppearanceView()._card(context, [
            for (final option in StatusEmojiDisplayMode.values)
              const AppearanceView()._choiceRow(
                context,
                option.icon,
                option.label,
                status == option,
                () {
                  if (isChatList) {
                    theme.chatListStatusEmojiMode = option;
                  } else {
                    theme.chatStatusEmojiMode = option;
                  }
                },
              ),
          ]),
        ],
      ),
    );
  }
}

class ChatFolderSettingsView extends StatelessWidget {
  const ChatFolderSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceChatFolders),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          const AppearanceView()._card(context, [
            for (final mode in ChatFolderDisplayMode.values)
              const AppearanceView()._choiceRow(
                context,
                mode.icon,
                mode.label,
                theme.chatFolderDisplayMode == mode,
                () => theme.chatFolderDisplayMode = mode,
              ),
          ]),
          if (theme.chatFolderDisplayMode != ChatFolderDisplayMode.hidden)
            const AppearanceView()._card(context, [
              const AppearanceView()._toggleRow(
                context,
                HeroAppIcons.eyeSlash.data,
                AppStrings.t(AppStringKeys.appearanceHideAllChatsFolder),
                theme.hideAllChatsFolder,
                (value) => theme.hideAllChatsFolder = value,
              ),
            ]),
          const AppearanceView()._label(
            context,
            AppStrings.t(AppStringKeys.appearanceUnreadBadge),
          ),
          const AppearanceView()._card(context, [
            const AppearanceView()._toggleRow(
              context,
              HeroAppIcons.solidBell.data,
              AppStrings.t(AppStringKeys.appearanceShowFolderBadges),
              theme.showFolderUnreadBadges,
              (value) => theme.showFolderUnreadBadges = value,
            ),
            const AppearanceView()._toggleRow(
              context,
              HeroAppIcons.solidBell.data,
              AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99),
              theme.capUnreadBadgeAt99,
              (value) => theme.capUnreadBadgeAt99 = value,
            ),
          ]),
        ],
      ),
    );
  }
}

class ChatListGestureSettingsView extends StatelessWidget {
  const ChatListGestureSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.gesturesChatListSwipe),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          appearance._card(context, [
            for (final mode in ChatListSwipeMode.values)
              _modeRow(context, theme, mode),
          ]),
        ],
      ),
    );
  }

  Widget _modeRow(
    BuildContext context,
    ThemeController theme,
    ChatListSwipeMode mode,
  ) {
    final c = context.colors;
    final selected = theme.chatListSwipeMode == mode;
    final label = AppStrings.t(mode.label);
    final description = AppStrings.t(mode.description);
    return Semantics(
      button: true,
      selected: selected,
      label: '$label. $description',
      child: GestureDetector(
        key: ValueKey('chat-list-swipe-mode-${mode.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => theme.chatListSwipeMode = mode,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 80),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xxl,
              vertical: AppSpacing.md,
            ),
            child: Row(
              children: [
                AppIcon(mode.icon, size: AppIconSize.xl, color: AppTheme.brand),
                const SizedBox(width: AppSpacing.xl),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: AppTextSize.footnote,
                          height: 1.25,
                          color: c.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                if (selected)
                  AppIcon(
                    HeroAppIcons.check,
                    size: AppIconSize.lg,
                    color: AppTheme.brand,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ArchivedChatsSettingsView extends StatelessWidget {
  const ArchivedChatsSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final platform = Theme.of(context).platform;
    final desktop = isDesktopTargetPlatform(platform);
    final selectedMode = theme.archivedChatsDisplayMode.effectiveForPlatform(
      platform: platform,
    );
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceArchivedChats),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          const AppearanceView()._card(context, [
            for (final mode in ArchivedChatsDisplayMode.values)
              if (!desktop || mode != ArchivedChatsDisplayMode.pullDown)
                const AppearanceView()._choiceRow(
                  context,
                  mode.icon,
                  mode.label,
                  selectedMode == mode,
                  () => theme.archivedChatsDisplayMode = mode,
                ),
          ]),
        ],
      ),
    );
  }
}

extension _DisplayAppearanceHelpers on AppearanceView {
  /// What a single conversation looks like.
  Widget _chatViewNavigationRow(BuildContext context) => KeyedSubtree(
    key: const ValueKey('chat-view-settings-row'),
    child: _navigationRow(
      context,
      AppStrings.t(AppStringKeys.appearanceChatView),
      null,
      () => Navigator.of(context).push(
        AppPageRoute<void>(
          pageBuilder: (_, _, _) => const ChatViewAppearanceSettingsView(),
        ),
      ),
      icon: HeroAppIcons.message.data,
    ),
  );

  List<Widget> _chatListNavigationRows(BuildContext context) => [
    KeyedSubtree(
      key: const ValueKey('chat-list-settings-row'),
      child: _navigationRow(
        context,
        AppStrings.t(AppStringKeys.appearanceChatList),
        null,
        () => Navigator.of(context).push(
          AppPageRoute<void>(
            pageBuilder: (_, _, _) => const ChatListAppearanceSettingsView(),
          ),
        ),
        icon: HeroAppIcons.listCheck.data,
      ),
    ),
  ];

  Widget _avatarsAndSidebarControls(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return KeyedSubtree(
      key: const ValueKey('avatars-sidebar-controls'),
      child: _card(context, [
        _toggleRow(
          context,
          HeroAppIcons.users.data,
          AppStrings.t(AppStringKeys.appearanceRoundGroupAvatars),
          theme.circularGroupAvatars,
          (value) => theme.circularGroupAvatars = value,
        ),
        _toggleRow(
          context,
          HeroAppIcons.play.data,
          AppStrings.t(AppStringKeys.appearanceAnimateAvatars),
          theme.animateAvatars,
          (value) => theme.animateAvatars = value,
        ),
      ]),
    );
  }

  Widget _interfaceSizeCard(BuildContext context, ThemeController theme) {
    return SettingsPanel(
      clipBehavior: Clip.antiAlias,
      child: InterfaceScaleControl(
        value: theme.interfaceScale,
        renderedScale: theme.renderedInterfaceScale,
        onChanged: (value) => theme.interfaceScale = value,
      ),
    );
  }

  Widget _interfaceSizePreview(BuildContext context, ThemeController theme) {
    final c = context.colors;
    return _previewCard(
      context,
      title: AppStrings.t(AppStringKeys.appearanceInterfaceSize),
      value: theme.interfaceScale,
      valueLabel: InterfaceScaleSteps.percent(theme.interfaceScale),
      child: Container(
        decoration: BoxDecoration(
          color: c.groupedBackground,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(color: c.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    AppIcon(
                      HeroAppIcons.chevronLeft,
                      size: AppIconSize.lg,
                      color: c.textPrimary,
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(
                      child: Text(
                        AppStrings.t(AppStringKeys.appearanceTitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const InsetDivider(leadingInset: 0),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppTheme.brand.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(
                      HeroAppIcons.solidMessage,
                      size: AppIconSize.xl,
                      color: AppTheme.brand,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(AppStringKeys.savedMessages),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          AppStrings.t(AppStringKeys.appearanceChatView),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.footnote,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Text(
                    '10:42',
                    style: TextStyle(
                      fontSize: AppTextSize.caption,
                      color: c.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewCard(
    BuildContext context, {
    required String title,
    required double value,
    String? valueLabel,
    required Widget child,
  }) {
    final c = context.colors;
    return SettingsPanel(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTextSize.footnote,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Text(
                valueLabel ?? '${(value * 100).round()}%',
                style: TextStyle(
                  fontSize: AppTextSize.footnote,
                  color: AppTheme.brand,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          child,
        ],
      ),
    );
  }

  Widget _label(BuildContext _, String t) => SettingsSectionHeader.text(t);

  Widget _card(BuildContext _, List<Widget> rows) {
    return SettingsCard.rows(rows: rows);
  }

  Widget _choiceRow(
    BuildContext _,
    IconData icon,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return SettingsRow(
      title: label,
      leading: SettingsLeadingIcon(icon: AppIconData(icon)),
      onTap: onTap,
      showChevron: false,
      trailing: selected
          ? AppIcon(
              HeroAppIcons.check,
              size: AppIconSize.lg,
              color: AppTheme.brand,
            )
          : null,
    );
  }

  Widget _toggleRow(
    BuildContext context,
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool>? onChanged, {
    String? subtitle,
  }) {
    final enabled = onChanged != null;
    return SettingsSwitchRow(
      title: label,
      subtitle: subtitle,
      value: value,
      leading: SettingsLeadingIcon(
        icon: AppIconData(icon),
        color: enabled ? AppTheme.brand : context.colors.textTertiary,
      ),
      enabled: enabled,
      onChanged: onChanged ?? (_) {},
    );
  }

  Widget _navigationRow(
    BuildContext _,
    String label,
    String? value,
    VoidCallback onTap, {
    IconData? icon,
    Widget? preview,
    double? minimumTapExtent,
  }) {
    Widget? leading;
    if (icon != null) {
      leading = SettingsLeadingIcon(icon: AppIconData(icon));
    } else if (preview != null) {
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: preview,
      );
    }
    final row = SettingsRow(
      title: label,
      value: value ?? '',
      leading: leading,
      onTap: minimumTapExtent == null ? onTap : null,
    );
    if (minimumTapExtent == null) return row;
    return AppInteractiveSurface(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minimumTapExtent),
        child: IgnorePointer(child: row),
      ),
    );
  }
}

class FontSettingsView extends StatelessWidget {
  const FontSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceFont),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsCard.rows(
            dividerInset: AppMetric.settingsTextDividerInset,
            rows: [
              SettingsRow(
                title: AppStrings.t(AppStringKeys.contentSizeTitle),
                value: contentSizeValue(theme.fontScale),
                onTap: () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const ContentSizeSettingsView(),
                  ),
                ),
              ),
              SettingsRow(
                title: AppStrings.t(AppStringKeys.appearanceTextFont),
                value: theme.effectiveFontChainLabel,
                onTap: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const TextFontView())),
              ),
              SettingsRow(
                title: AppStrings.t(AppStringKeys.appearanceMonospaceFont),
                value: theme.effectiveMonospaceFontLabel,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MonospaceFontPickerView(),
                  ),
                ),
              ),
              SettingsRow(
                title: AppStrings.t(AppStringKeys.appearanceEmojiFont),
                value: theme.emojiFontChoice.label,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const EmojiFontPickerView(),
                  ),
                ),
              ),
              SettingsRow(
                title: AppStrings.t(AppStringKeys.appearanceFontCache),
                value: AppStrings.t(AppStringKeys.appearanceManage),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const FontCacheManagementView(),
                  ),
                ),
              ),
            ],
          ),
          SettingsNote(
            text: AppStrings.t(AppStringKeys.appearanceFontChainDescription),
          ),
        ],
      ),
    );
  }
}

class FontCacheManagementView extends StatefulWidget {
  const FontCacheManagementView({super.key});

  @override
  State<FontCacheManagementView> createState() =>
      _FontCacheManagementViewState();
}

class _FontCacheManagementViewState extends State<FontCacheManagementView> {
  late Future<_FontCacheSnapshot> _snapshot = _loadSnapshot();
  _FontCacheOperation? _operation;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceFontCache),
      onBack: () => Navigator.of(context).pop(),
      child: FutureBuilder<_FontCacheSnapshot>(
        future: _snapshot,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: AppActivityIndicator(size: 24));
          }
          final data = snapshot.data!;
          return SettingsListView(
            children: [
              _summaryCard(context, data),
              const SizedBox(height: AppSpacing.xl),
              _actionCard(context, data),
              const SizedBox(height: AppSpacing.xl),
              _fontFilesCard(context, data),
              SettingsNote(
                text: AppStrings.t(
                  AppStringKeys.appearanceFontCacheDescription,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<_FontCacheSnapshot> _loadSnapshot() async {
    final theme = context.read<ThemeController>();
    final supportDir = await getApplicationSupportDirectory();
    final activeFamilies = _activeGoogleFamilies(theme);
    final byFamily = <String, _FontCacheEntry>{};
    if (await supportDir.exists()) {
      await for (final entity in supportDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final entry = await _FontCacheEntry.tryFromFile(entity, activeFamilies);
        if (entry == null) continue;
        final key = entry.normalizedDisplayName;
        final current = byFamily[key];
        byFamily[key] = current == null ? entry : current.merged(entry);
      }
    }
    final entries = byFamily.values.toList();
    entries.sort((a, b) {
      if (a.active != b.active) return a.active ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return _FontCacheSnapshot(entries);
  }

  Set<String> _activeGoogleFamilies(ThemeController theme) {
    final googleFamilies = GoogleFonts.asMap().keys.toSet();
    final active = <String>{};
    void addIfGoogle(String? family, {bool explicitGoogle = false}) {
      final value = family?.trim();
      if (value == null || value.isEmpty) return;
      if (explicitGoogle) {
        if (googleFamilies.contains(value)) active.add(value);
        return;
      }
      final decoded = decodeGoogleFontFamily(value);
      if (decoded != null) {
        if (googleFamilies.contains(decoded)) active.add(decoded);
        return;
      }
      if (theme.isLocalFontFamily(value)) return;
      if (googleFamilies.contains(value)) active.add(value);
    }

    for (final family in theme.fontFallbackChain) {
      addIfGoogle(family);
    }
    addIfGoogle(theme.monospaceFontChoice.googleFamily, explicitGoogle: true);
    if (theme.monospaceFontChoice.isCustom) {
      addIfGoogle(theme.customMonospaceFontFamily);
    }
    return active;
  }

  Widget _summaryCard(BuildContext context, _FontCacheSnapshot data) {
    return _cacheCard(context, [
      _plainRow(
        context,
        AppStrings.t(AppStringKeys.appearanceCacheFiles),
        AppStrings.t(AppStringKeys.appearanceFileCount, {
          'value1': data.entries.length,
        }),
      ),
      _plainRow(
        context,
        AppStrings.t(AppStringKeys.appearanceTotalSize),
        _formatBytes(data.totalBytes),
      ),
      _plainRow(
        context,
        AppStrings.t(AppStringKeys.appearanceInUseSize),
        AppStrings.t(AppStringKeys.appearanceFileCount, {
          'value1': data.activeCount,
        }),
      ),
      _plainRow(
        context,
        AppStrings.t(AppStringKeys.appearanceCleanableSize),
        AppStrings.t(AppStringKeys.appearanceFileCount, {
          'value1': data.unusedCount,
        }),
      ),
    ]);
  }

  Widget _actionCard(BuildContext context, _FontCacheSnapshot data) {
    final busy = _operation != null;
    return _cacheCard(context, [
      _actionRow(
        context,
        AppStrings.t(AppStringKeys.appearanceRefreshCacheList),
        HeroAppIcons.arrowsRotate.data,
        busy ? null : _refreshSnapshot,
        busy: _operation == _FontCacheOperation.refreshing,
        status: _operation == _FontCacheOperation.refreshed
            ? AppStrings.t(AppStringKeys.appearanceCacheRefreshed)
            : null,
      ),
      _actionRow(
        context,
        AppStrings.t(AppStringKeys.appearanceCleanUnusedFonts),
        HeroAppIcons.trash.data,
        busy || data.unusedCount == 0 ? null : () => _deleteUnused(data),
        destructive: true,
        busy: _operation == _FontCacheOperation.deletingUnused,
        status: _operation == _FontCacheOperation.deletedUnused
            ? AppStrings.t(AppStringKeys.appearanceCacheCleaned)
            : data.unusedCount == 0
            ? AppStrings.t(AppStringKeys.appearanceNoCleanableFonts)
            : null,
      ),
    ]);
  }

  Widget _fontFilesCard(BuildContext context, _FontCacheSnapshot data) {
    final c = context.colors;
    if (data.entries.isEmpty) {
      return SettingsPanel(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xxl,
          vertical: AppSpacing.xxl,
        ),
        child: Text(
          AppStrings.t(AppStringKeys.appearanceNoDownloadedFontCache),
          style: TextStyle(fontSize: AppTextSize.body, color: c.textSecondary),
        ),
      );
    }
    return _cacheCard(context, [
      for (final entry in data.entries) _fileRow(context, entry),
    ]);
  }

  Widget _cacheCard(BuildContext context, List<Widget> rows) {
    return SettingsCard(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1)
            const InsetDivider(leadingInset: AppSpacing.xxl),
        ],
      ],
    );
  }

  Widget _plainRow(BuildContext context, String label, String value) {
    final c = context.colors;
    return SizedBox(
      height: AppMetric.menuRowHeight + AppSpacing.xxs,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: AppTextSize.bodyLarge,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: c.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionRow(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback? onTap, {
    bool destructive = false,
    bool busy = false,
    String? status,
  }) {
    final c = context.colors;
    final enabled = onTap != null && !busy;
    final color = destructive ? AppTheme.unreadBadge : AppTheme.brand;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.xxs,
        child: Opacity(
          opacity: enabled || busy || status != null ? 1 : 0.35,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: Row(
              children: [
                Icon(icon, size: AppIconSize.xl, color: color),
                const SizedBox(width: AppSpacing.lg),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTextSize.bodyLarge,
                    color: color,
                  ),
                ),
                const Spacer(),
                if (busy)
                  SizedBox(
                    width: AppIconSize.lg,
                    height: AppIconSize.lg,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: destructive
                          ? AppTheme.unreadBadge
                          : AppTheme.brand,
                    ),
                  )
                else if (status != null)
                  Text(
                    status,
                    style: TextStyle(
                      fontSize: AppTextSize.footnote,
                      color: c.textTertiary,
                    ),
                  )
                else
                  AppIcon(
                    HeroAppIcons.chevronRight,
                    size: AppIconSize.lg,
                    color: enabled && !destructive
                        ? c.textTertiary
                        : Colors.transparent,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _fileRow(BuildContext context, _FontCacheEntry entry) {
    final c = context.colors;
    return SizedBox(
      height: AppMetric.menuRowHeight + AppSpacing.md,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppTextSize.bodyLarge,
                      color: c.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_formatBytes(entry.bytes)} · ${entry.modifiedLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppTextSize.footnote,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(
              entry.active
                  ? AppStrings.t(AppStringKeys.appearanceFontInUse)
                  : AppStrings.t(AppStringKeys.appearanceFontUnused),
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: AppTextSize.footnote,
                color: entry.active ? AppTheme.brand : c.textTertiary,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: entry.active ? null : () => _deleteEntry(entry),
              child: SizedBox(
                width: AppMetric.hitTarget,
                height: AppMetric.hitTarget,
                child: Opacity(
                  opacity: entry.active ? 0.2 : 1,
                  child: Center(
                    child: AppIcon(
                      HeroAppIcons.trash,
                      size: AppIconSize.xl,
                      color: entry.active
                          ? c.textTertiary
                          : AppTheme.unreadBadge,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refreshSnapshot() async {
    if (_operation != null) return;
    setState(() {
      _operation = _FontCacheOperation.refreshing;
    });
    final snapshot = await _loadSnapshot();
    if (!mounted) return;
    setState(() {
      _snapshot = Future.value(snapshot);
      _operation = _FontCacheOperation.refreshed;
    });
    _clearOperationSoon(_FontCacheOperation.refreshed);
  }

  Future<void> _deleteUnused(_FontCacheSnapshot data) async {
    if (_operation != null) return;
    setState(() {
      _operation = _FontCacheOperation.deletingUnused;
    });
    for (final entry in data.entries.where((entry) => !entry.active)) {
      try {
        await entry.deleteFiles();
      } catch (_) {
        // The cache may have been removed by the font loader or the OS.
      }
    }
    if (!mounted) return;
    final snapshot = await _loadSnapshot();
    if (!mounted) return;
    setState(() {
      _snapshot = Future.value(snapshot);
      _operation = _FontCacheOperation.deletedUnused;
    });
    _clearOperationSoon(_FontCacheOperation.deletedUnused);
  }

  Future<void> _deleteEntry(_FontCacheEntry entry) async {
    try {
      await entry.deleteFiles();
    } catch (_) {
      // The cache may have been removed by the font loader or the OS.
    }
    if (!mounted) return;
    final snapshot = await _loadSnapshot();
    if (!mounted) return;
    setState(() {
      _snapshot = Future.value(snapshot);
    });
  }

  void _clearOperationSoon(_FontCacheOperation operation) {
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (!mounted || _operation != operation) return;
      setState(() {
        _operation = null;
      });
    });
  }

  String _formatBytes(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    if (unit == 0) return '$bytes ${units[unit]}';
    return '${value.toStringAsFixed(value >= 10 ? 1 : 2)} ${units[unit]}';
  }
}

class _FontCacheSnapshot {
  const _FontCacheSnapshot(this.entries);

  final List<_FontCacheEntry> entries;

  int get totalBytes =>
      entries.fold<int>(0, (total, entry) => total + entry.bytes);
  int get activeCount => entries.where((entry) => entry.active).length;
  int get unusedCount => entries.length - activeCount;
}

enum _FontCacheOperation {
  refreshing,
  refreshed,
  deletingUnused,
  deletedUnused,
}

class _FontCacheEntry {
  const _FontCacheEntry({
    required this.files,
    required this.displayName,
    required this.bytes,
    required this.modified,
    required this.active,
  });

  static final _cacheFilePattern = RegExp(r'^(.+)_([a-fA-F0-9]{16,128})\.ttf$');

  final List<File> files;
  final String displayName;
  final int bytes;
  final DateTime modified;
  final bool active;

  String get normalizedDisplayName => _normalize(displayName);

  String get modifiedLabel {
    final local = modified.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  static Future<_FontCacheEntry?> tryFromFile(
    File file,
    Set<String> activeGoogleFamilies,
  ) async {
    final name = file.uri.pathSegments.isEmpty
        ? file.path
        : file.uri.pathSegments.last;
    final match = _cacheFilePattern.firstMatch(name);
    if (match == null) return null;
    final rawFamily = match.group(1)!;
    final displayName = _displayName(rawFamily);
    final stat = await file.stat();
    final normalizedFile = _normalize(rawFamily);
    final active = activeGoogleFamilies.any((family) {
      final normalizedFamily = _normalize(family);
      return normalizedFile.contains(normalizedFamily) ||
          normalizedFamily.contains(normalizedFile);
    });
    return _FontCacheEntry(
      files: [file],
      displayName: displayName,
      bytes: stat.size,
      modified: stat.modified,
      active: active,
    );
  }

  _FontCacheEntry merged(_FontCacheEntry other) {
    return _FontCacheEntry(
      files: [...files, ...other.files],
      displayName: displayName,
      bytes: bytes + other.bytes,
      modified: modified.isAfter(other.modified) ? modified : other.modified,
      active: active || other.active,
    );
  }

  Future<void> deleteFiles() async {
    for (final file in files) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Individual cache files can disappear while the list is open.
      }
    }
  }

  static String _displayName(String rawFamily) {
    final value = rawFamily
        .replaceAll(RegExp(r'_(regular|italic)$', caseSensitive: false), '')
        .replaceAll(
          RegExp(r'_(100|200|300|400|500|600|700|800|900)(italic)?$'),
          '',
        )
        .replaceAll('_', ' ');
    return value.trim().isEmpty ? rawFamily : value.trim();
  }

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
}

Future<Set<String>> _cachedGoogleFontFamilies() async {
  final googleFamilies = GoogleFonts.asMap().keys.toList();
  final byNormalized = {
    for (final family in googleFamilies)
      _FontCacheEntry._normalize(family): family,
  };
  final supportDir = await getApplicationSupportDirectory();
  final cached = <String>{};
  if (!await supportDir.exists()) return cached;
  await for (final entity in supportDir.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.isEmpty
        ? entity.path
        : entity.uri.pathSegments.last;
    final match = _FontCacheEntry._cacheFilePattern.firstMatch(name);
    if (match == null) continue;
    final rawFamily = match.group(1)!;
    final normalizedFile = _FontCacheEntry._normalize(rawFamily);
    final exact = byNormalized[normalizedFile];
    if (exact != null) {
      cached.add(exact);
      continue;
    }
    for (final entry in byNormalized.entries) {
      if (normalizedFile.contains(entry.key) ||
          entry.key.contains(normalizedFile)) {
        cached.add(entry.value);
        break;
      }
    }
  }
  return cached;
}

ThemeController? _maybeThemeController(BuildContext context) {
  try {
    return Provider.of<ThemeController>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

List<String> _fontTitleFallback([BuildContext? context]) {
  if (context == null) return PlatformFontDefaults.effectiveFontChain();
  final theme = _maybeThemeController(context);
  return PlatformFontDefaults.effectiveFontChain(
    appLocale:
        theme?.effectiveTypographyLocale ??
        Localizations.maybeLocaleOf(context),
    systemLocale: WidgetsBinding.instance.platformDispatcher.locale,
  );
}

TextStyle _buildFontCandidateStyle(
  String family,
  TextStyle base, {
  BuildContext? context,
  String? googleFamily,
  bool googleLoaded = false,
}) {
  final fallback = _fontTitleFallback(context);
  if (googleFamily != null && googleLoaded) {
    return GoogleFonts.getFont(
      googleFamily,
      textStyle: base,
    ).copyWith(fontFamilyFallback: fallback);
  }
  if (googleFamily != null) return base.copyWith(fontFamilyFallback: fallback);
  return base.copyWith(
    fontFamily: AppFontChoice.resolvePlatformFontFamily(family),
    fontFamilyFallback: fallback,
  );
}

TextStyle _fontTitleStyle(
  String family,
  TextStyle base, {
  BuildContext? context,
  String? googleFamily,
  bool googleLoaded = false,
}) => _buildFontCandidateStyle(
  family,
  base,
  context: context,
  googleFamily: googleFamily,
  googleLoaded: googleLoaded,
);

TextStyle _fontPreviewStyle(
  String family,
  TextStyle base, {
  BuildContext? context,
  String? googleFamily,
  bool googleLoaded = false,
}) => _buildFontCandidateStyle(
  family,
  base,
  context: context,
  googleFamily: googleFamily,
  googleLoaded: googleLoaded,
);

String _fontPreviewSample() => appFontPreviewText;

int _popularSystemFontPriority(
  String family, {
  Locale? appLocale,
  Locale? systemLocale,
}) => PlatformFontDefaults.rankSystemFontFamily(
  family,
  appLocale: appLocale,
  systemLocale: systemLocale,
);

const _googleMonospaceFamilies = {
  'Anonymous Pro',
  'Azeret Mono',
  'B612 Mono',
  'Chivo Mono',
  'Courier Prime',
  'Cousine',
  'Cutive Mono',
  'DM Mono',
  'Datatype',
  'Fira Code',
  'Fira Mono',
  'Fragment Mono',
  'Geist Mono',
  'Google Sans Code',
  'IBM Plex Mono',
  'Inconsolata',
  'Intel One Mono',
  'Iosevka Charon',
  'Iosevka Charon Mono',
  'JetBrains Mono',
  'Kode Mono',
  'LXGW WenKai Mono TC',
  'Lekton',
  'Libertinus Mono',
  'Lilex',
  'M PLUS 1 Code',
  'M PLUS Code Latin',
  'Major Mono Display',
  'Martian Mono',
  'Monofett',
  'Nanum Gothic Coding',
  'Noto Sans Mono',
  'Nova Mono',
  'Overpass Mono',
  'Oxygen Mono',
  'PT Mono',
  'Red Hat Mono',
  'Reddit Mono',
  'Roboto Mono',
  'Rubik Mono One',
  'Share Tech Mono',
  'Sixtyfour',
  'Sixtyfour Convergence',
  'Sometype Mono',
  'Sono',
  'Source Code Pro',
  'Space Mono',
  'Spline Sans Mono',
  'Syne Mono',
  'Ubuntu Mono',
  'Ubuntu Sans Mono',
  'VT323',
  'Victor Mono',
  'Workbench',
  'Xanh Mono',
};

bool _isSystemMonospaceFontFamily(String family) {
  final normalized = family.toLowerCase();
  return normalized.contains('mono') ||
      normalized.contains('menlo') ||
      normalized.contains('monaco') ||
      normalized.contains('courier') ||
      normalized.contains('consolas') ||
      normalized.contains('cascadia') ||
      normalized.contains('lucida console') ||
      normalized.contains('fira code') ||
      normalized.contains('source code') ||
      normalized.contains('inconsolata');
}

bool _isSystemMonospaceEntry(SystemFontEntry entry) =>
    entry.isMonospace ?? _isSystemMonospaceFontFamily(entry.family);

/// Consumes any error from a reload future assigned to a `FutureBuilder` so
/// refreshing local fonts never emits an unhandled async error on a derived
/// future, while still clearing loading state once it settles.
Future<void> _consumeFontReload<T>(
  Future<T> future,
  VoidCallback onSettled,
) async {
  try {
    await future;
  } catch (_) {
    // FutureBuilder surfaces snapshot errors from [future] directly.
  } finally {
    onSettled();
  }
}

class _VirtualCardRow extends StatelessWidget {
  const _VirtualCardRow({
    required this.first,
    required this.last,
    required this.child,
  });

  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(AppRadius.card);
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: first ? radius : Radius.zero,
        bottom: last ? radius : Radius.zero,
      ),
      child: ColoredBox(color: context.colors.card, child: child),
    );
  }
}

class _FontEmptyOrErrorPanel extends StatelessWidget {
  const _FontEmptyOrErrorPanel({
    required this.message,
    this.onRetry,
    this.onSwitchOnline,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onSwitchOnline;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListView(
      padding: AppInsets.screen.copyWith(top: AppSpacing.sm),
      children: [
        SettingsPanel(
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: c.textSecondary,
                ),
              ),
              if (onRetry != null || onSwitchOnline != null) ...[
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.sm,
                  children: [
                    if (onRetry != null)
                      SettingsFilterChip(
                        label: AppStrings.t(
                          AppStringKeys.appearanceReloadFonts,
                        ),
                        selected: false,
                        onTap: onRetry!,
                      ),
                    if (onSwitchOnline != null)
                      SettingsFilterChip(
                        label: AppStrings.t(
                          AppStringKeys.appearanceOnlineFonts,
                        ),
                        selected: true,
                        onTap: onSwitchOnline!,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

enum _FontSourceTab { local, online }

class _FontSourceFilterBar extends StatelessWidget {
  const _FontSourceFilterBar({
    required this.selected,
    required this.localCount,
    required this.onlineCount,
    required this.onSelected,
    this.onRefreshLocal,
    this.isRefreshingLocal = false,
  });

  final _FontSourceTab selected;
  final int localCount;
  final int onlineCount;
  final ValueChanged<_FontSourceTab> onSelected;
  final VoidCallback? onRefreshLocal;
  final bool isRefreshingLocal;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  SettingsFilterChip(
                    label: AppStrings.t(AppStringKeys.appearanceLocalFonts),
                    trailingLabel: '$localCount',
                    selected: selected == _FontSourceTab.local,
                    onTap: () => onSelected(_FontSourceTab.local),
                  ),
                  SettingsFilterChip(
                    label: AppStrings.t(AppStringKeys.appearanceOnlineFonts),
                    trailingLabel: '$onlineCount',
                    selected: selected == _FontSourceTab.online,
                    onTap: () => onSelected(_FontSourceTab.online),
                  ),
                ],
              ),
            ),
            if (selected == _FontSourceTab.local && onRefreshLocal != null)
              AppInteractiveSurface(
                onTap: () {
                  if (!isRefreshingLocal) onRefreshLocal!();
                },
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isRefreshingLocal) ...[
                        const AppActivityIndicator(size: 12),
                        const SizedBox(width: AppSpacing.xs),
                      ],
                      Text(
                        AppStrings.t(AppStringKeys.appearanceReloadFonts),
                        style: AppTextStyle.footnote(
                          isRefreshingLocal ? c.textTertiary : c.linkBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          AppStrings.t(
            selected == _FontSourceTab.local
                ? AppStringKeys.appearanceLocalFontsDescription
                : AppStringKeys.appearanceOnlineFontsDescription,
          ),
          style: AppTextStyle.footnote(c.textTertiary).copyWith(height: 1.35),
        ),
      ],
    );
  }
}

class TextFontView extends StatelessWidget {
  const TextFontView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final fonts = theme.fontFallbackChain;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceTextFont),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          _chainCard(context, fonts),
          const SizedBox(height: AppSpacing.xl),
          _actionCard(context, theme),
          SettingsNote(
            text: AppStrings.t(AppStringKeys.appearanceTextFontOrderHint),
          ),
        ],
      ),
    );
  }

  Widget _chainCard(BuildContext context, List<String> fonts) {
    final c = context.colors;
    if (fonts.isEmpty) {
      return SettingsPanel(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xxl,
          vertical: AppSpacing.xxl,
        ),
        child: Text(
          AppStrings.t(AppStringKeys.appearanceTextFontUnsetHint),
          style: TextStyle(fontSize: AppTextSize.body, color: c.textSecondary),
        ),
      );
    }
    return SettingsPanel(
      clipBehavior: Clip.antiAlias,
      child: ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: fonts.length,
        onReorderItem: context.read<ThemeController>().moveFontInFallbackChain,
        itemBuilder: (context, index) {
          final family = fonts[index];
          return Column(
            key: ValueKey('font-chain-$family-$index'),
            children: [
              _chainRow(context, family, index),
              if (index < fonts.length - 1)
                const InsetDivider(leadingInset: AppSpacing.xxl),
            ],
          );
        },
      ),
    );
  }

  Widget _chainRow(BuildContext context, String family, int index) {
    final c = context.colors;
    final googleFamily = decodeGoogleFontFamily(family);
    final displayFamily = displayStoredFontFamily(family);

    return SizedBox(
      height: AppMetric.menuRowHeight + AppSpacing.md,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: AppIcon(
                HeroAppIcons.bars,
                size: AppIconSize.xl,
                color: c.textTertiary,
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayFamily,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _fontTitleStyle(
                      family,
                      TextStyle(
                        fontSize: AppTextSize.bodyLarge,
                        color: c.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                      context: context,
                      googleFamily: googleFamily,
                      googleLoaded: googleFamily != null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _fontPreviewSample(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _fontPreviewStyle(
                      family,
                      TextStyle(
                        fontSize: AppTextSize.footnote,
                        color: c.textSecondary,
                      ),
                      context: context,
                      googleFamily: googleFamily,
                      googleLoaded: googleFamily != null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => context
                  .read<ThemeController>()
                  .removeFontFromFallbackChainAt(index),
              child: SizedBox(
                width: AppMetric.hitTarget,
                height: AppMetric.hitTarget,
                child: Center(
                  child: AppIcon(
                    HeroAppIcons.trash,
                    size: AppIconSize.xl,
                    color: c.textTertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionCard(BuildContext context, ThemeController theme) {
    return SettingsCard(
      children: [
        _actionRow(
          context,
          AppStrings.t(AppStringKeys.appearanceAddTextFont),
          HeroAppIcons.plus.data,
          () async {
            final family = await Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => const FontAddView()),
            );
            if (family == null || !context.mounted) return;
            context.read<ThemeController>().addFontToFallbackChain(
              family,
              isLocal: decodeGoogleFontFamily(family) == null,
            );
          },
        ),
        if (theme.fontFallbackChain.isNotEmpty) ...[
          const InsetDivider(leadingInset: AppSpacing.xxl),
          _actionRow(
            context,
            AppStrings.t(AppStringKeys.appearanceClearTextFonts),
            HeroAppIcons.xmark.data,
            () => context.read<ThemeController>().setFontFallbackChain(
              const <String>[],
            ),
            destructive: true,
          ),
        ],
      ],
    );
  }

  Widget _actionRow(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback onTap, {
    bool destructive = false,
  }) {
    final c = context.colors;
    final color = destructive ? AppTheme.unreadBadge : AppTheme.brand;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.xxs,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Row(
            children: [
              Icon(icon, size: AppIconSize.xl, color: color),
              const SizedBox(width: AppSpacing.lg),
              Text(
                title,
                style: TextStyle(fontSize: AppTextSize.bodyLarge, color: color),
              ),
              const Spacer(),
              AppIcon(
                HeroAppIcons.chevronRight,
                size: AppIconSize.lg,
                color: destructive ? Colors.transparent : c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EmojiFontPickerView extends StatefulWidget {
  const EmojiFontPickerView({super.key, this.manifestOverride});

  /// Test seam: serve the picker from a fixed manifest instead of the
  /// network. Production always leaves this null.
  final Future<List<EmojiFontManifestEntry>>? manifestOverride;

  @override
  State<EmojiFontPickerView> createState() => _EmojiFontPickerViewState();
}

class _EmojiFontPickerViewState extends State<EmojiFontPickerView> {
  static const _previewAssets = {
    'apple': 'assets/emoji_preview/apple.png',
    'noto': 'assets/emoji_preview/noto.svg',
    'noto-mono': 'assets/emoji_preview/noto-mono.svg',
    'blobmoji': 'assets/emoji_preview/blobmoji.svg',
    'twemoji': 'assets/emoji_preview/twemoji.svg',
    'openmoji': 'assets/emoji_preview/openmoji.svg',
    'emojitwo': 'assets/emoji_preview/emojitwo.svg',
    'tossface': 'assets/emoji_preview/tossface.svg',
  };
  static const _appleKey = 'apple';

  late final Future<List<EmojiFontManifestEntry>> _fonts =
      widget.manifestOverride ?? EmojiFontCatalog.shared.loadManifest();
  String? _loadingKey;
  String? _failedKey;

  /// 0..1 while the current download reports progress; null renders the
  /// indeterminate spinner (pre-flight steps, unknown total size).
  double? _loadingProgress;
  // Cache sizes per key, refreshed after every download/delete so the row
  // captions flip between 未下载 / 已下载 · size live.
  Map<String, int>? _downloadedSizes;

  @override
  void initState() {
    super.initState();
    _refreshDownloadedSizes();
  }

  Future<void> _refreshDownloadedSizes() async {
    final entries = await _fonts;
    final sizes = <String, int>{};
    for (final entry in entries) {
      final size = await EmojiFontCatalog.shared.cachedFontSize(entry.key);
      if (size != null) sizes[entry.key] = size;
    }
    if (mounted) setState(() => _downloadedSizes = sizes);
  }

  /// 系统默认 first, Apple second (the default face), everything else
  /// alphabetically by label.
  List<EmojiFontManifestEntry> _sorted(List<EmojiFontManifestEntry> entries) {
    final apple = <EmojiFontManifestEntry>[];
    final rest = <EmojiFontManifestEntry>[];
    for (final entry in entries) {
      (entry.key == _appleKey ? apple : rest).add(entry);
    }
    rest.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return [...apple, ...rest];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceEmojiFont),
      onBack: () => Navigator.of(context).pop(),
      child: FutureBuilder<List<EmojiFontManifestEntry>>(
        future: _fonts,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: AppActivityIndicator(size: 24));
          }
          if (snapshot.hasError && !snapshot.hasData) {
            return Center(
              child: Text(
                AppStrings.t(AppStringKeys.appearanceFontLoadFailed),
                style: TextStyle(
                  fontSize: AppTextSize.bodyLarge,
                  color: c.textSecondary,
                ),
              ),
            );
          }
          final entries = _sorted(
            snapshot.data ?? const <EmojiFontManifestEntry>[],
          );
          return SettingsListView(
            children: [
              SettingsCard.rows(
                dividerInset: AppMetric.settingsTextDividerInset,
                rows: [
                  _systemRow(context, theme),
                  for (final entry in entries) _entryRow(context, entry, theme),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _systemRow(BuildContext context, ThemeController theme) {
    return _row(
      context,
      key: 'system',
      title: EmojiFontChoice.system.label,
      subtitle: AppStrings.t(AppStringKeys.appearanceSystemEmojiFont),
      preview: const _PenguinFallbackIcon(),
      // The selection itself is the render policy — no override switch.
      selected: theme.emojiFontChoice.isSystem,
      loading: false,
      loadingProgress: null,
      failed: false,
      downloadedBytes: null,
      deletable: false,
      onTap: () {
        context.read<ThemeController>().useSystemEmojiFont();
        setState(() {
          _loadingKey = null;
          _failedKey = null;
        });
      },
    );
  }

  Widget _entryRow(
    BuildContext context,
    EmojiFontManifestEntry entry,
    ThemeController theme,
  ) {
    final downloadedBytes = _downloadedSizes?[entry.key];
    return _row(
      context,
      key: entry.key,
      title: entry.label,
      preview: _EntryEmojiPreview(
        asset: _previewAssetForKey(entry.key),
        entry: entry,
      ),
      selected: theme.emojiFontChoice.key == entry.key,
      loading: _loadingKey == entry.key,
      loadingProgress: _loadingKey == entry.key ? _loadingProgress : null,
      failed: _failedKey == entry.key,
      // Every pack except the system row downloads on demand: the caption
      // carries 未下载 / 已下载 · size so the storage cost is visible before
      // the tap.
      downloadedBytes: downloadedBytes,
      deletable: downloadedBytes != null,
      onTap: () async {
        if (_loadingKey != null) return;
        setState(() {
          _loadingKey = entry.key;
          _loadingProgress = null;
          _failedKey = null;
        });
        try {
          await context.read<ThemeController>().setEmojiFont(
            entry,
            onProgress: (progress) {
              if (!mounted || _loadingKey != entry.key) return;
              setState(() => _loadingProgress = progress);
            },
          );
          await _refreshDownloadedSizes();
        } catch (_) {
          if (mounted) setState(() => _failedKey = entry.key);
        } finally {
          if (mounted) {
            setState(() {
              _loadingKey = null;
              _loadingProgress = null;
            });
          }
        }
      },
      onSwipeDelete: downloadedBytes == null
          ? null
          : () async {
              await EmojiFontCatalog.shared.deleteCachedFont(entry.key);
              await _refreshDownloadedSizes();
            },
    );
  }

  Widget _row(
    BuildContext context, {
    required String key,
    required String title,
    String? subtitle,
    required Widget preview,
    required bool selected,
    required bool loading,
    required double? loadingProgress,
    required bool failed,
    required int? downloadedBytes,
    required bool deletable,
    required VoidCallback onTap,
    VoidCallback? onSwipeDelete,
  }) {
    final c = context.colors;
    late final String caption;
    if (failed) {
      caption = AppStrings.t(AppStringKeys.appearanceFontDownloadFailedName, {
        'value1': title,
      });
    } else if (subtitle != null && subtitle.isNotEmpty) {
      caption = subtitle;
    } else if (downloadedBytes != null) {
      caption = _bytesLabel(downloadedBytes);
    } else {
      caption = AppStrings.t(AppStringKeys.emojiFontNotDownloaded);
    }
    final swipeRow = _EmojiFontSwipeRow(
      rowKey: key,
      deleteEnabled: onSwipeDelete != null,
      onDelete: onSwipeDelete,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: AppMetric.menuRowHeight + AppSpacing.md,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: Semantics(
                    label: AppStringKeys.emojiPreviewFaceWithTearsOfJoy.l10n(
                      context,
                    ),
                    image: true,
                    child: ExcludeSemantics(child: preview),
                  ),
                ),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title.l10n(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          color: c.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (caption.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.footnote,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (loading)
                  SizedBox(
                    width: AppIconSize.lg,
                    height: AppIconSize.lg,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      // A determinate ring once the first poll reports
                      // bytes; null keeps the indeterminate spin for the
                      // message/metadata phase.
                      value: loadingProgress,
                    ),
                  )
                else if (selected)
                  AppIcon(
                    HeroAppIcons.check,
                    size: AppIconSize.lg,
                    color: AppTheme.brand,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return swipeRow;
  }

  String _bytesLabel(int bytes) {
    final downloaded = AppStrings.t(AppStringKeys.emojiFontDownloaded);
    final size = formatByteSize(bytes);
    return '$downloaded · $size';
  }

  /// Keys the bundled asset map never heard of get no bundled picture —
  /// they preview through the channel image or the system 🐧 emoji.
  String? _previewAssetForKey(String key) => _previewAssets[key];
}

/// Formats a byte count the way the update dialog does (1 KB / 9.8 MB …).
String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 1 : 0)} GB';
}

/// One row of the emoji font list: swipe LEFT on a downloaded pack to reveal
/// a 删除 block that clears its cached font file. Reuses the chat-list swipe
/// geometry (flush full-height block, snaps open/closed) at a smaller width.
class _EmojiFontSwipeRow extends StatefulWidget {
  const _EmojiFontSwipeRow({
    required this.rowKey,
    required this.deleteEnabled,
    required this.onDelete,
    required this.child,
  });

  final String rowKey;
  final bool deleteEnabled;
  final VoidCallback? onDelete;
  final Widget child;

  @override
  State<_EmojiFontSwipeRow> createState() => _EmojiFontSwipeRowState();
}

class _EmojiFontSwipeRowState extends State<_EmojiFontSwipeRow>
    with SingleTickerProviderStateMixin {
  static const double _buttonWidth = 72;
  // Created eagerly in initState so the Ticker is bound while the context is
  // active (a lazy late initializer would run first in dispose and crash on
  // a deactivated-ancestor TickerMode lookup).
  late final AnimationController _controller;
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.responsive,
    );
  }

  void _animateTo(double target) {
    _controller
      ..stop()
      ..value = 0
      ..addStatusListener(_onceCompleted);
    _controller.animateTo(target == 0 ? 0 : 1, curve: Curves.easeOutCubic);
  }

  void _onceCompleted(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _controller.removeStatusListener(_onceCompleted);
      if (!mounted) return;
      setState(() => _offset = _targetFor(_controller.value));
    }
  }

  double _targetFor(double t) => -_buttonWidth * t;

  void _settle(double velocity) {
    if (velocity < -520 ||
        (velocity <= 360 && _offset < -_buttonWidth * 0.38)) {
      _animateTo(-_buttonWidth);
    } else {
      _animateTo(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.deleteEnabled) return widget.child;
    final actionsRevealed = _offset != 0;
    return ClipRect(
      child: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) {},
            onHorizontalDragUpdate: (details) {
              setState(
                () => _offset = (_offset + details.delta.dx).clamp(
                  -_buttonWidth,
                  0.0,
                ),
              );
            },
            onHorizontalDragEnd: (details) =>
                _settle(details.primaryVelocity ?? 0),
            child: Transform.translate(
              offset: Offset(_offset, 0),
              child: widget.child,
            ),
          ),
          // Must sit ABOVE the row's opaque gesture detector: below it, the
          // row swallowed every tap and the revealed 删除 block never fired.
          if (actionsRevealed)
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: _buttonWidth,
                  child: GestureDetector(
                    onTap: () {
                      widget.onDelete?.call();
                      _animateTo(0);
                    },
                    child: Container(
                      width: _buttonWidth,
                      color: const Color(0xFFFA5151),
                      alignment: Alignment.center,
                      child: Text(
                        AppStrings.t(AppStringKeys.chatDelete),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: AppTextSize.body,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Draws the preview glyph with the platform emoji font itself, so the row
/// shows what the system default actually looks like instead of a bundled
/// picture of somebody else's emoji set.
class _SystemEmojiPreview extends StatelessWidget {
  const _SystemEmojiPreview({this.glyph = _faceWithTearsOfJoy});

  static const _faceWithTearsOfJoy = '\u{1F602}';
  static const penguin = '\u{1F427}';

  /// The glyph drawn with the platform emoji font.
  final String glyph;

  @override
  Widget build(BuildContext context) {
    final families = EmojiFontChoice.platformEmojiFontFallback();
    return SizedBox(
      width: 26,
      height: 26,
      child: Center(
        child: Text(
          glyph,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            height: 1,
            fontFamily: families.firstOrNull,
            fontFamilyFallback: families.skip(1).toList(),
          ),
        ),
      ),
    );
  }
}

/// The last-resort preview face: the system's own 🐧 emoji glyph — a
/// penguin, but drawn by the platform emoji font, never the app logo.
class _PenguinFallbackIcon extends StatelessWidget {
  const _PenguinFallbackIcon();

  @override
  Widget build(BuildContext context) {
    return const _SystemEmojiPreview(glyph: _SystemEmojiPreview.penguin);
  }
}

/// A row preview that prefers the pack's real channel preview image (the
/// @mithka_metadata preview PNG named by the catalog message) and falls back
/// to the bundled asset map — the system 🐧 emoji when even that misses.
/// This is what keeps channel-served packs with keys the bundled map never
/// heard of (blob, google, cursed…) from rendering as a branded logo.
class _EntryEmojiPreview extends StatefulWidget {
  const _EntryEmojiPreview({required this.asset, required this.entry});

  final String? asset;
  final EmojiFontManifestEntry entry;

  @override
  State<_EntryEmojiPreview> createState() => _EntryEmojiPreviewState();
}

class _EntryEmojiPreviewState extends State<_EntryEmojiPreview> {
  String? _channelPath;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    _loadChannelPreview();
  }

  Future<void> _loadChannelPreview() async {
    final file = await EmojiFontCatalog.shared.channelPreviewFile(widget.entry);
    if (!mounted) return;
    setState(() {
      _resolved = true;
      if (file != null) _channelPath = file.path;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_resolved) {
      return const SizedBox(width: 26, height: 26);
    }
    final channelPath = _channelPath;
    if (channelPath != null) {
      return Image.file(
        File(channelPath),
        width: 26,
        height: 26,
        errorBuilder: (_, _, _) => const _PenguinFallbackIcon(),
      );
    }
    // No channel preview: always fall back to the system 🐧 emoji, never a
    // bundled branded asset (which may render 😂 etc.).
    return const _PenguinFallbackIcon();
  }
}

class FontAddView extends StatefulWidget {
  const FontAddView({super.key});

  @override
  State<FontAddView> createState() => _FontAddViewState();
}

class _FontAddViewState extends State<FontAddView> {
  Future<List<_FontCandidate>>? _fonts;
  bool _reloadingLocalFonts = false;
  _FontSourceTab _sourceTab = _FontSourceTab.local;
  String _query = '';
  String? _loadingGoogleFamily;
  String? _failedGoogleFamily;
  Timer? _searchDebounce;
  final TextEditingController _searchController = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fonts ??= _loadFontsForContext();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _reloadLocalFonts() {
    if (_reloadingLocalFonts) return;
    final next = _loadFontsForContext();
    setState(() {
      _reloadingLocalFonts = true;
      _fonts = next;
    });
    unawaited(
      _consumeFontReload(next, () {
        if (mounted) setState(() => _reloadingLocalFonts = false);
      }),
    );
  }

  Future<List<_FontCandidate>> _loadFontsForContext() {
    final theme = _maybeThemeController(context);
    return _loadFonts(
      appLocale:
          theme?.effectiveTypographyLocale ??
          Localizations.maybeLocaleOf(context),
      systemLocale: WidgetsBinding.instance.platformDispatcher.locale,
    );
  }

  Future<List<_FontCandidate>> _loadFonts({
    Locale? appLocale,
    Locale? systemLocale,
  }) async {
    final systemEntries = await SystemFontCatalog.loadFontEntries();
    final cachedGoogleFamilies = await _cachedGoogleFontFamilies();
    final candidates = <_FontCandidate>[
      for (final entry in systemEntries)
        _FontCandidate(
          label: entry.displayName != entry.family
              ? '${entry.displayName} (${entry.family})'
              : entry.displayName,
          family: entry.family,
          preview: _fontPreviewSample(),
          source: AppStringKeys.appearanceSystem,
          priority: _popularSystemFontPriority(
            entry.family,
            appLocale: appLocale,
            systemLocale: systemLocale,
          ),
        ),
      for (final family in GoogleFonts.asMap().keys)
        _FontCandidate(
          label: family,
          family: family,
          preview: _fontPreviewSample(),
          source: 'Google',
          google: true,
          downloaded: cachedGoogleFamilies.contains(family),
        ),
    ];
    return candidates..sort((a, b) {
      final sourceCompare = a.sourceOrder.compareTo(b.sourceOrder);
      if (sourceCompare != 0) return sourceCompare;
      final priorityCompare = a.priority.compareTo(b.priority);
      if (priorityCompare != 0) return priorityCompare;
      return a.lowerLabel.compareTo(b.lowerLabel);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceAddFont),
      onBack: () => Navigator.of(context).pop(),
      child: FutureBuilder<List<_FontCandidate>>(
        future: _fonts,
        builder: (context, snapshot) {
          final allCandidates = snapshot.data ?? const <_FontCandidate>[];
          final query = _query.toLowerCase();
          final localMatches = <_FontCandidate>[];
          final onlineMatches = <_FontCandidate>[];
          var totalLocalCount = 0;
          for (final font in allCandidates) {
            if (!font.google) totalLocalCount++;
            final matches =
                query.isEmpty ||
                font.lowerLabel.contains(query) ||
                font.lowerFamily.contains(query);
            if (!matches) continue;
            (font.google ? onlineMatches : localMatches).add(font);
          }
          final visibleFonts = _sourceTab == _FontSourceTab.local
              ? localMatches
              : onlineMatches;
          return Column(
            children: [
              Padding(
                padding: AppInsets.screen.copyWith(bottom: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SettingsSearchField(
                      controller: _searchController,
                      hintText: AppStringKeys.appearanceSearchFont,
                      // Each filter pass scans the ~1900 Google families; a
                      // keystroke burst should only pay for the query the user
                      // settles on.
                      onChanged: (value) {
                        final next = value.trim();
                        _searchDebounce?.cancel();
                        if (next == _query) return;
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 150),
                          () => setState(() => _query = next),
                        );
                      },
                    ),
                    if (snapshot.hasData) ...[
                      const SizedBox(height: AppSpacing.md),
                      _FontSourceFilterBar(
                        selected: _sourceTab,
                        localCount: localMatches.length,
                        onlineCount: onlineMatches.length,
                        onSelected: (tab) => setState(() => _sourceTab = tab),
                        onRefreshLocal: _reloadLocalFonts,
                        isRefreshingLocal: _reloadingLocalFonts,
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: snapshot.hasError && !snapshot.hasData
                    ? _FontEmptyOrErrorPanel(
                        message: AppStrings.t(
                          AppStringKeys.appearanceNoLocalFonts,
                        ),
                        onRetry: _reloadLocalFonts,
                      )
                    : !snapshot.hasData
                    ? const Center(child: AppActivityIndicator(size: 24))
                    : _fontList(
                        context,
                        visibleFonts,
                        hasAnyLocalFonts: totalLocalCount > 0,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _fontList(
    BuildContext context,
    List<_FontCandidate> fonts, {
    required bool hasAnyLocalFonts,
  }) {
    final c = context.colors;
    if (fonts.isEmpty) {
      final isMissingLocal =
          _sourceTab == _FontSourceTab.local && !hasAnyLocalFonts;
      return _FontEmptyOrErrorPanel(
        message: AppStrings.t(
          isMissingLocal
              ? AppStringKeys.appearanceNoLocalFonts
              : AppStringKeys.appearanceNoMatchingFonts,
        ),
        onRetry: isMissingLocal ? _reloadLocalFonts : null,
        onSwitchOnline: isMissingLocal
            ? () => setState(() => _sourceTab = _FontSourceTab.online)
            : null,
      );
    }
    return ListView.separated(
      padding: AppInsets.screen.copyWith(top: AppSpacing.sm),
      itemCount: fonts.length,
      itemBuilder: (context, index) => _VirtualCardRow(
        first: index == 0,
        last: index == fonts.length - 1,
        child: _fontRow(context, fonts[index]),
      ),
      separatorBuilder: (context, index) => ColoredBox(
        color: c.card,
        child: const InsetDivider(leadingInset: AppSpacing.xxl),
      ),
    );
  }

  Widget _fontRow(BuildContext context, _FontCandidate font) {
    final c = context.colors;
    final loading = font.google && _loadingGoogleFamily == font.family;
    final failed = font.google && _failedGoogleFamily == font.family;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectFont(context, font),
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.md,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      font.label.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: font.titleStyle(
                        context,
                        TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          color: c.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      font.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: font.previewStyle(
                        context,
                        TextStyle(
                          fontSize: AppTextSize.footnote,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Text(
                failed
                    ? AppStrings.t(AppStringKeys.appearanceDownloadFailed)
                    : font.google && font.downloaded
                    ? AppStrings.t(AppStringKeys.appearanceGoogleDownloaded)
                    : font.source.l10n(context),
                style: TextStyle(
                  fontSize: AppTextSize.footnote,
                  color: c.textTertiary,
                ),
              ),
              if (loading) ...[
                const SizedBox(width: AppSpacing.md),
                SizedBox(
                  width: 48,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: AppTheme.brand,
                    backgroundColor: c.divider,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _selectFont(BuildContext context, _FontCandidate font) async {
    if (!font.google) {
      Navigator.of(context).pop(font.selectionFamily);
      return;
    }
    if (_loadingGoogleFamily != null) return;
    setState(() {
      _loadingGoogleFamily = font.family;
      _failedGoogleFamily = null;
    });
    try {
      GoogleFonts.getFont(font.family, textStyle: const TextStyle());
      await GoogleFonts.pendingFonts();
      if (!context.mounted) return;
      Navigator.of(context).pop(font.selectionFamily);
    } catch (_) {
      if (!mounted || _loadingGoogleFamily != font.family) return;
      setState(() => _failedGoogleFamily = font.family);
    } finally {
      if (mounted && _loadingGoogleFamily == font.family) {
        setState(() => _loadingGoogleFamily = null);
      }
    }
  }
}

class _FontCandidate {
  _FontCandidate({
    required this.label,
    required this.family,
    required this.preview,
    required this.source,
    this.google = false,
    this.downloaded = false,
    this.priority = 0,
  }) : lowerLabel = label.toLowerCase(),
       lowerFamily = family.toLowerCase();

  final String label;
  final String family;
  // Search keys for the ~1900 candidates, folded once at construction instead
  // of twice per candidate per keystroke.
  final String lowerLabel;
  final String lowerFamily;
  final String preview;
  final String source;
  final bool google;
  final bool downloaded;
  final int priority;

  String get selectionFamily =>
      google ? encodeGoogleFontFamily(family) : family;

  TextStyle titleStyle(BuildContext context, TextStyle base) {
    return _fontTitleStyle(
      family,
      base,
      context: context,
      googleFamily: google ? family : null,
      googleLoaded: downloaded,
    );
  }

  TextStyle previewStyle(BuildContext context, TextStyle base) {
    return _fontPreviewStyle(
      family,
      base,
      context: context,
      googleFamily: google ? family : null,
      googleLoaded: downloaded,
    );
  }

  int get sourceOrder => switch (source) {
    AppStringKeys.appearanceSystem => 0,
    'Google' => 1,
    _ => 4,
  };
}

class _MonoFontCandidate {
  const _MonoFontCandidate({
    required this.label,
    required this.family,
    required this.preview,
    required this.source,
    this.choice,
    this.google = false,
    this.downloaded = false,
    required this.priority,
  });

  final String label;
  final String family;
  final String preview;
  final String source;
  final AppMonospaceFontChoice? choice;
  final bool google;
  final bool downloaded;
  final int priority;

  String get selectionKey {
    final selectedChoice = choice;
    if (selectedChoice != null && !google) {
      return 'choice:${selectedChoice.name}';
    }
    if (google) return 'google:$family';
    return 'system:$family';
  }

  TextStyle previewStyle(
    BuildContext context,
    TextStyle base, {
    required bool selected,
  }) {
    return _fontPreviewStyle(
      family,
      base,
      context: context,
      googleFamily: google ? family : null,
      googleLoaded: selected || downloaded,
    );
  }

  TextStyle titleStyle(
    BuildContext context,
    TextStyle base, {
    required bool selected,
  }) {
    return _fontTitleStyle(
      family,
      base,
      context: context,
      googleFamily: google ? family : null,
      googleLoaded: selected || downloaded,
    );
  }
}

class MonospaceFontPickerView extends StatefulWidget {
  const MonospaceFontPickerView({super.key});

  @override
  State<MonospaceFontPickerView> createState() =>
      _MonospaceFontPickerViewState();
}

class _MonospaceFontPickerViewState extends State<MonospaceFontPickerView> {
  late Future<List<_MonoFontCandidate>> _fonts = _loadFonts();
  bool _reloadingLocalFonts = false;
  _FontSourceTab? _sourceTab;
  String? _loadingGoogleFamily;
  String? _failedGoogleFamily;

  void _reloadLocalFonts() {
    if (_reloadingLocalFonts) return;
    final next = _loadFonts();
    setState(() {
      _reloadingLocalFonts = true;
      _fonts = next;
    });
    unawaited(
      _consumeFontReload(next, () {
        if (mounted) setState(() => _reloadingLocalFonts = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final selectedKey = _selectedKey(theme);
    final activeTab =
        _sourceTab ??
        (selectedKey.startsWith('google:')
            ? _FontSourceTab.online
            : _FontSourceTab.local);
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceMonospaceFont),
      onBack: () => Navigator.of(context).pop(),
      child: FutureBuilder<List<_MonoFontCandidate>>(
        future: _fonts,
        builder: (context, snapshot) {
          if (snapshot.hasError && !snapshot.hasData) {
            return _FontEmptyOrErrorPanel(
              message: AppStrings.t(AppStringKeys.appearanceNoLocalFonts),
              onRetry: _reloadLocalFonts,
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: AppActivityIndicator(size: 24));
          }
          final allFonts = snapshot.data!;
          final localFonts = <_MonoFontCandidate>[];
          final onlineFonts = <_MonoFontCandidate>[];
          for (final font in allFonts) {
            (font.google ? onlineFonts : localFonts).add(font);
          }
          final visibleFonts = activeTab == _FontSourceTab.local
              ? localFonts
              : onlineFonts;
          return Column(
            children: [
              Padding(
                padding: AppInsets.screen.copyWith(bottom: AppSpacing.sm),
                child: _FontSourceFilterBar(
                  selected: activeTab,
                  localCount: localFonts.length,
                  onlineCount: onlineFonts.length,
                  onSelected: (tab) => setState(() => _sourceTab = tab),
                  onRefreshLocal: _reloadLocalFonts,
                  isRefreshingLocal: _reloadingLocalFonts,
                ),
              ),
              Expanded(
                child: _fontList(
                  context,
                  visibleFonts,
                  selectedKey,
                  isLocalTab: activeTab == _FontSourceTab.local,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<List<_MonoFontCandidate>> _loadFonts() async {
    final systemEntries = await SystemFontCatalog.loadFontEntries();
    final cachedGoogleFamilies = await _cachedGoogleFontFamilies();
    final preferredLocal = _preferredPlatformMonospaceFonts();
    final seenLocalFamilies = {
      for (final item in preferredLocal)
        if (item.choice != AppMonospaceFontChoice.system)
          item.family.toLowerCase(),
    };
    final candidates = <_MonoFontCandidate>[
      ...preferredLocal,
      ..._googleMonospaceFonts(cachedGoogleFamilies),
      for (final entry in systemEntries.where(_isSystemMonospaceEntry))
        if (seenLocalFamilies.add(entry.family.toLowerCase()))
          _MonoFontCandidate(
            label: entry.displayName != entry.family
                ? '${entry.displayName} (${entry.family})'
                : entry.displayName,
            family: entry.family,
            preview: appMonospaceFontPreviewText,
            source: AppStringKeys.appearanceSystem,
            priority: _systemMonospacePriority(entry.family),
          ),
    ];
    final byKey = <String, _MonoFontCandidate>{};
    for (final candidate in candidates) {
      byKey.putIfAbsent(candidate.selectionKey, () => candidate);
    }
    return byKey.values.toList()..sort((a, b) {
      final priorityCompare = a.priority.compareTo(b.priority);
      if (priorityCompare != 0) return priorityCompare;
      final sourceCompare = a.source.compareTo(b.source);
      if (sourceCompare != 0) return sourceCompare;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
  }

  List<_MonoFontCandidate> _preferredPlatformMonospaceFonts() {
    final choices = switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        AppMonospaceFontChoice.system,
        AppMonospaceFontChoice.sfMono,
        AppMonospaceFontChoice.menlo,
        AppMonospaceFontChoice.courierNew,
      ],
      TargetPlatform.android => const [
        AppMonospaceFontChoice.system,
        AppMonospaceFontChoice.courierNew,
      ],
      _ => const [
        AppMonospaceFontChoice.system,
        AppMonospaceFontChoice.courierNew,
      ],
    };
    return [
      for (var i = 0; i < choices.length; i++)
        _MonoFontCandidate(
          label: choices[i].label,
          family: choices[i].fontFamily,
          preview: choices[i].previewText,
          source: AppStringKeys.appearanceSystem,
          choice: choices[i],
          priority: i,
        ),
    ];
  }

  List<_MonoFontCandidate> _googleMonospaceFonts(
    Set<String> cachedGoogleFamilies,
  ) {
    final families =
        GoogleFonts.asMap().keys
            .where(_googleMonospaceFamilies.contains)
            .toList()
          ..sort((a, b) {
            final priorityCompare = _googleMonospacePriority(
              a,
            ).compareTo(_googleMonospacePriority(b));
            if (priorityCompare != 0) return priorityCompare;
            return a.toLowerCase().compareTo(b.toLowerCase());
          });
    return [
      for (final family in families)
        _MonoFontCandidate(
          label: family,
          family: family,
          preview: appMonospaceFontPreviewText,
          source: 'Google',
          google: true,
          downloaded: cachedGoogleFamilies.contains(family),
          priority: 100 + _googleMonospacePriority(family),
        ),
    ];
  }

  int _systemMonospacePriority(String family) {
    final priorities = switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        'SF Mono',
        'Menlo',
        'Courier',
        'Courier New',
      ],
      TargetPlatform.android => const [
        'monospace',
        'Roboto Mono',
        'Noto Sans Mono',
      ],
      TargetPlatform.windows => const [
        'Consolas',
        'Cascadia Mono',
        'Cascadia Code',
        'Courier New',
        'Lucida Console',
      ],
      TargetPlatform.linux => const [
        'monospace',
        'DejaVu Sans Mono',
        'Liberation Mono',
        'Ubuntu Mono',
        'Noto Sans Mono',
      ],
      _ => const ['monospace', 'Courier New'],
    };
    final exact = priorities.indexWhere((value) => value == family);
    if (exact >= 0) return 10 + exact;
    final prefix = priorities.indexWhere((value) => family.startsWith(value));
    if (prefix >= 0) return 10 + prefix;
    return 50;
  }

  int _googleMonospacePriority(String family) {
    const priorities = [
      'Roboto Mono',
      'Source Code Pro',
      'JetBrains Mono',
      'Fira Code',
      'IBM Plex Mono',
      'Noto Sans Mono',
      'Space Mono',
      'Inconsolata',
      'Ubuntu Mono',
      'Anonymous Pro',
      'DM Mono',
      'Red Hat Mono',
      'Geist Mono',
      'Courier Prime',
    ];
    final index = priorities.indexOf(family);
    return index >= 0 ? index : 60;
  }

  String _selectedKey(ThemeController theme) {
    final selected = theme.monospaceFontChoice;
    if (selected.isCustom) {
      final customFamily = theme.customMonospaceFontFamily.trim();
      final googleFamily = decodeGoogleFontFamily(customFamily);
      if (googleFamily != null) return 'google:$googleFamily';
      if (customFamily.isNotEmpty) return 'system:$customFamily';
      return 'choice:${AppMonospaceFontChoice.system.name}';
    }
    if (selected.googleFamily != null) return 'google:${selected.googleFamily}';
    return 'choice:${selected.name}';
  }

  Widget _fontList(
    BuildContext context,
    List<_MonoFontCandidate> fonts,
    String selectedKey, {
    required bool isLocalTab,
  }) {
    final c = context.colors;
    if (fonts.isEmpty) {
      return _FontEmptyOrErrorPanel(
        message: AppStrings.t(
          isLocalTab
              ? AppStringKeys.appearanceNoLocalFonts
              : AppStringKeys.appearanceNoMatchingFonts,
        ),
        onRetry: isLocalTab ? _reloadLocalFonts : null,
        onSwitchOnline: isLocalTab
            ? () => setState(() => _sourceTab = _FontSourceTab.online)
            : null,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xl,
        AppSpacing.lg,
        AppSpacing.section,
      ),
      itemCount: fonts.length,
      itemBuilder: (context, index) {
        final font = fonts[index];
        return _VirtualCardRow(
          first: index == 0,
          last: index == fonts.length - 1,
          child: _fontRow(
            context,
            font,
            selected: selectedKey == font.selectionKey,
            loading: font.google && _loadingGoogleFamily == font.family,
            failed: font.google && _failedGoogleFamily == font.family,
            onTap: () {
              final theme = context.read<ThemeController>();
              final choice = font.choice;
              if (choice != null && !font.google) {
                theme.monospaceFontChoice = choice;
                _trackGoogleFontLoad(null);
                return;
              }
              theme.setCustomMonospaceFont(
                font.google ? encodeGoogleFontFamily(font.family) : font.family,
                isLocal: !font.google,
              );
              _trackGoogleFontLoad(font.google ? font.family : null);
            },
          ),
        );
      },
      separatorBuilder: (context, index) => ColoredBox(
        color: c.card,
        child: const InsetDivider(leadingInset: AppSpacing.xxl),
      ),
    );
  }

  Widget _fontRow(
    BuildContext context,
    _MonoFontCandidate font, {
    required bool selected,
    required bool loading,
    required bool failed,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.md,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      font.label.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: font.titleStyle(
                        context,
                        TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          color: c.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                        selected: selected,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      font.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: font.previewStyle(
                        context,
                        TextStyle(
                          fontSize: AppTextSize.footnote,
                          color: c.textSecondary,
                        ),
                        selected: selected,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Text(
                failed
                    ? AppStrings.t(AppStringKeys.appearanceDownloadFailed)
                    : font.google && font.downloaded
                    ? AppStrings.t(AppStringKeys.appearanceGoogleDownloaded)
                    : font.source.l10n(context),
                style: TextStyle(
                  fontSize: AppTextSize.footnote,
                  color: c.textTertiary,
                ),
              ),
              if (loading) ...[
                const SizedBox(width: AppSpacing.md),
                SizedBox(
                  width: 48,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: AppTheme.brand,
                    backgroundColor: c.divider,
                  ),
                ),
              ],
              if (selected) ...[
                const SizedBox(width: AppSpacing.md),
                AppIcon(
                  HeroAppIcons.check,
                  size: AppIconSize.lg,
                  color: AppTheme.brand,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _trackGoogleFontLoad(String? googleFamily) {
    if (googleFamily == null) {
      if (_loadingGoogleFamily != null || _failedGoogleFamily != null) {
        setState(() {
          _loadingGoogleFamily = null;
          _failedGoogleFamily = null;
        });
      }
      return;
    }
    setState(() {
      _loadingGoogleFamily = googleFamily;
      _failedGoogleFamily = null;
    });
    try {
      GoogleFonts.getFont(googleFamily, textStyle: const TextStyle());
    } catch (_) {
      if (!mounted || _loadingGoogleFamily != googleFamily) return;
      setState(() {
        _loadingGoogleFamily = null;
        _failedGoogleFamily = googleFamily;
      });
      return;
    }
    GoogleFonts.pendingFonts().then(
      (_) {
        if (!mounted || _loadingGoogleFamily != googleFamily) return;
        setState(() => _loadingGoogleFamily = null);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!mounted || _loadingGoogleFamily != googleFamily) return;
        setState(() {
          _loadingGoogleFamily = null;
          _failedGoogleFamily = googleFamily;
        });
      },
    );
  }
}
