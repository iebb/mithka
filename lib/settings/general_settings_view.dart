//
//  general_settings_view.dart
//
//  Mithka's chat-behavior settings. Data and storage live in StorageUsageView;
//  the legacy GeneralSettingsView duplicate was removed so each setting has a
//  single home. Gestures and message actions belong here too — they are what
//  the chat DOES, not how it looks — and the video-playback choices sit inline
//  instead of behind their own page.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../auth/account_store.dart';
import '../chat/favorite_sticker_store.dart';
import '../chat/links_search/link_browser.dart';
import '../chat/links_search/link_preview_fixer.dart';
import '../chat/media/video_playback_preferences.dart';
import '../chat/messages/message_double_tap_action.dart';
import '../chats/local_pin_store.dart';
import '../components/app_icons.dart';
import '../components/settings_selection_row.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../media/video_view_compatibility.dart';
import '../platform/adaptive_platform.dart';
import '../platform/external_links.dart';
import '../platform/ohos_support.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_motion.dart';
import '../theme/theme_controller.dart';
import 'quick_reaction_settings_view.dart';

/// Mithka-only chat behavior that was previously mixed into data and storage.
class ChatBehaviorSettingsView extends StatefulWidget {
  const ChatBehaviorSettingsView({super.key});

  @override
  State<ChatBehaviorSettingsView> createState() =>
      _ChatBehaviorSettingsViewState();
}

class _ChatBehaviorSettingsViewState extends State<ChatBehaviorSettingsView>
    with WidgetsBindingObserver {
  /// Android 12+ only; null until read, and on other platforms.
  OpenByDefaultState? _openByDefault;
  VideoPlaybackPreferences _video = const VideoPlaybackPreferences();

  /// The server's pin cap, for the unlimited-pins switch's explanatory line.
  int _serverPinLimit = 5;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LocalPinStore.shared.addListener(_handleLocalStoresChanged);
    FavoriteStickerStore.shared.addListener(_handleLocalStoresChanged);
    unawaited(_loadOpenByDefault());
    unawaited(_loadVideoPreferences());
    unawaited(_refreshServerPinLimit());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LocalPinStore.shared.removeListener(_handleLocalStoresChanged);
    FavoriteStickerStore.shared.removeListener(_handleLocalStoresChanged);
    super.dispose();
  }

  void _handleLocalStoresChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshServerPinLimit() async {
    try {
      final option = await TdClient.shared.query({
        '@type': 'getOption',
        'name': 'pinned_chat_count_max',
      });
      final value = option.integer('value');
      if (mounted && value != null && value > 0) {
        setState(() => _serverPinLimit = value);
      }
    } catch (_) {
      // Keep the server default until the option answers.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have just added t.me in Android's settings screen.
    if (state == AppLifecycleState.resumed) unawaited(_loadOpenByDefault());
  }

  Future<void> _loadOpenByDefault() async {
    final state = await ExternalLinksPlatform.openByDefaultState();
    if (mounted) setState(() => _openByDefault = state);
  }

  Future<void> _loadVideoPreferences() async {
    final preferences = await VideoPlaybackPreferences.load();
    if (mounted) setState(() => _video = preferences);
  }

  Future<void> _setSwipeAction(VideoHorizontalSwipeAction action) async {
    setState(() => _video = _video.copyWith(horizontalSwipeAction: action));
    await VideoPlaybackPreferences.saveHorizontalSwipeAction(action);
  }

  Future<void> _setLeftVerticalSwipeAction(
    VideoVerticalSwipeAction action,
  ) async {
    setState(() => _video = _video.copyWith(leftVerticalSwipeAction: action));
    await VideoPlaybackPreferences.saveLeftVerticalSwipeAction(action);
  }

  Future<void> _setRightVerticalSwipeAction(
    VideoVerticalSwipeAction action,
  ) async {
    setState(() => _video = _video.copyWith(rightVerticalSwipeAction: action));
    await VideoPlaybackPreferences.saveRightVerticalSwipeAction(action);
  }

  Future<void> _setCompletionAction(VideoCompletionAction action) async {
    setState(() => _video = _video.copyWith(completionAction: action));
    await VideoPlaybackPreferences.saveCompletionAction(action);
  }

  Future<void> _setAndroidVideoCompatibility(bool enabled) async {
    await VideoPlaybackPreferences.saveAndroidVideoCompatibility(enabled);
    await initializeCompatibleVideoViewType();
    if (!mounted) return;
    setState(
      () => _video = _video.copyWith(androidVideoCompatibility: enabled),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    // The cached Premium flag decides on the first frame, so the row never
    // shifts between enabled and locked after the account answers.
    final isPremium = context.watch<AccountStore?>()?.activeIsPremium ?? false;
    final platform = Theme.of(context).platform;
    final desktop = isDesktopTargetPlatform(platform);
    final supportsInternalBrowser = internalBrowserSupported(
      platform: platform,
    );
    final selectedLinkMode = supportsInternalBrowser
        ? theme.linkOpenMode
        : LinkOpenMode.defaultBrowser;
    final linkModes = supportsInternalBrowser
        ? const [
            LinkOpenMode.askEveryTime,
            LinkOpenMode.internalBrowser,
            LinkOpenMode.defaultBrowser,
          ]
        : const [LinkOpenMode.defaultBrowser];
    return SettingsPageScaffold(
      title: AppStringKeys.settingsChatBehavior,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsSection(
            titleKey: AppStringKeys.chatBehaviorSend,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-enter-to-send'),
                title: AppStringKeys.generalSendMessageWithEnter,
                value: theme.enterToSend,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.reply),
                onChanged: (value) => theme.enterToSend = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-preserve-sender'),
                title: AppStringKeys.generalRepeatPreserveSender,
                value: theme.preserveSenderWhenRepeating,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.arrowsRotate,
                ),
                onChanged: (value) => theme.preserveSenderWhenRepeating = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-forward-rich-markdown'),
                title: AppStringKeys.generalForwardRichMarkdown,
                subtitle: isPremium
                    ? AppStringKeys.generalForwardRichMarkdownHint
                    : AppStringKeys.chatForwardRenderMarkdownPremium,
                value: theme.forwardRichMarkdown,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.code),
                enabled: isPremium,
                // Locked off for non-Premium instead of silently storing the
                // preference, so the switch the user sees is the live state.
                onChanged: (value) => theme.forwardRichMarkdown = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-quick-replies'),
                title: AppStringKeys.businessToolsQuickReplies,
                value: theme.quickRepliesEnabled,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.message),
                onChanged: (value) => theme.quickRepliesEnabled = value,
              ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.chatBehaviorOpen,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-open-at-latest'),
                title: AppStringKeys.generalOpenChatAtLatestMessage,
                value: theme.openChatsAtLatest,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.download),
                onChanged: (value) => theme.openChatsAtLatest = value,
              ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.chatBehaviorPinsAndFavorites,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('local-pins-unlimited'),
                title: AppStringKeys.chatListLocalPinEnabled,
                subtitle: AppStrings.t(AppStringKeys.chatListLocalPinAbout, {
                  'value1': '$_serverPinLimit',
                }),
                value: LocalPinStore.shared.unlimitedEnabled,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.pin),
                onChanged: (value) =>
                    unawaited(LocalPinStore.shared.setUnlimitedEnabled(value)),
              ),
              SettingsSwitchRow(
                key: const ValueKey('fave-stickers-unlimited'),
                title: AppStringKeys.advancedUnlimitedFavorites,
                subtitle: AppStringKeys.advancedUnlimitedFavoritesAbout,
                value: FavoriteStickerStore.shared.unlimitedEnabled,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.star),
                onChanged: (value) => unawaited(
                  FavoriteStickerStore.shared.setUnlimitedEnabled(value),
                ),
              ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.chatBehaviorLinks,
            rows: [
              SettingsSelectionRow<LinkOpenMode>(
                key: const ValueKey('chat-behavior-link-browser'),
                title: AppStrings.t(AppStringKeys.linkBrowserOpenLinksIn),
                value: AppStrings.t(selectedLinkMode.label),
                menuTitle: AppStringKeys.linkBrowserOpenLinksIn,
                menuKey: const ValueKey('link-browser-setting-menu'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.globe),
                enabled: supportsInternalBrowser,
                options: [
                  for (final mode in linkModes)
                    SettingsSelectionOption<LinkOpenMode>(
                      id: 'link-browser-mode-${mode.name}',
                      value: mode,
                      label: AppStrings.t(mode.label),
                      subtitle: AppStrings.t(mode.description),
                      icon: mode.icon,
                    ),
                ],
                isSelected: (mode) => mode == selectedLinkMode,
                onSelected: (mode) => theme.linkOpenMode = mode,
              ),
              // Android 12+: unverified t.me links reach Mithka only after the
              // user adds t.me under the system's "Open by default" screen.
              if (_openByDefault?.supported == true)
                SettingsRow(
                  key: const ValueKey('chat-behavior-open-tme-in-mithka'),
                  title: AppStrings.t(AppStringKeys.linkOpenTmeInMithka),
                  subtitle: AppStrings.t(AppStringKeys.linkOpenTmeInMithkaHint),
                  // Both sentences matter: the second one (turn off
                  // Telegram's link opening first) must not be cut off.
                  subtitleMaxLines: null,
                  value: switch (_openByDefault?.tmeApproved) {
                    true => AppStrings.t(AppStringKeys.privacyEnabled),
                    false => AppStrings.t(AppStringKeys.privacyDisabled),
                    null => '',
                  },
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.link),
                  onTap: () => unawaited(
                    ExternalLinksPlatform.openOpenByDefaultSettings(),
                  ),
                ),
              // Reads its own preference store, so the row rebuilds when the
              // switch is flipped from another surface.
              ListenableBuilder(
                listenable: LinkPreviewFixer.shared,
                builder: (context, _) => SettingsSwitchRow(
                  key: const ValueKey('chat-behavior-fix-link-previews'),
                  title: AppStringKeys.generalFixLinkPreviews,
                  subtitle: AppStringKeys.generalFixLinkPreviewsHint,
                  value: LinkPreviewFixer.shared.enabled,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.link),
                  onChanged: (value) =>
                      unawaited(LinkPreviewFixer.shared.setEnabled(value)),
                ),
              ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.chatBehaviorMedia,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-media-metadata'),
                title: AppStringKeys.generalMediaMetadata,
                subtitle: AppStringKeys.generalMediaMetadataHint,
                value: theme.mediaMetadataEnabled,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.circleInfo,
                ),
                onChanged: (value) => theme.mediaMetadataEnabled = value,
              ),
              // Only mobile composers offer a camera button, so only they can
              // put a capture in the system album.
              if (!desktop)
                SettingsSwitchRow(
                  key: const ValueKey('chat-behavior-save-captured-photos'),
                  title: AppStringKeys.generalSaveCapturedPhotos,
                  subtitle: AppStringKeys.generalSaveCapturedPhotosHint,
                  value: theme.saveCapturedPhotosToAlbum,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.camera),
                  onChanged: (value) => theme.saveCapturedPhotosToAlbum = value,
                ),
              // HarmonyOS always uses its system picker.
              if (!desktop && !isOhos)
                SettingsSwitchRow(
                  key: const ValueKey('chat-behavior-system-photo-picker'),
                  title: AppStringKeys.generalSystemPhotoPicker,
                  subtitle: AppStringKeys.generalSystemPhotoPickerHint,
                  value: theme.useSystemPhotoPicker,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.image),
                  onChanged: (value) => theme.useSystemPhotoPicker = value,
                ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.videoPlaybackSettingsTitle,
            rows: [
              if (platform == TargetPlatform.android)
                SettingsSwitchRow(
                  key: const ValueKey('android-video-compatibility-toggle'),
                  title: AppStringKeys.videoPlaybackAndroidCompatibility,
                  subtitle: AppStringKeys.videoPlaybackAndroidCompatibilityHint,
                  value: _video.androidVideoCompatibility,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.video),
                  onChanged: (value) =>
                      unawaited(_setAndroidVideoCompatibility(value)),
                ),
              if (!desktop) ...[
                SettingsSelectionRow<VideoHorizontalSwipeAction>(
                  key: const ValueKey('video-playback-horizontal-swipe'),
                  title: AppStrings.t(
                    AppStringKeys.videoPlaybackHorizontalSwipe,
                  ),
                  value: AppStrings.t(
                    _swipeLabel(_video.horizontalSwipeAction),
                  ),
                  menuTitle: AppStringKeys.videoPlaybackHorizontalSwipe,
                  menuKey: const ValueKey(
                    'video-playback-horizontal-swipe-menu',
                  ),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.arrowsRightLeft,
                  ),
                  options: [
                    for (final action in VideoHorizontalSwipeAction.values)
                      SettingsSelectionOption<VideoHorizontalSwipeAction>(
                        id: 'video-horizontal-swipe-${action.name}',
                        value: action,
                        label: AppStrings.t(_swipeLabel(action)),
                      ),
                  ],
                  isSelected: (action) =>
                      action == _video.horizontalSwipeAction,
                  onSelected: (action) => unawaited(_setSwipeAction(action)),
                ),
                SettingsSelectionRow<VideoVerticalSwipeAction>(
                  key: const ValueKey('video-playback-left-vertical-swipe'),
                  title: AppStrings.t(
                    AppStringKeys.videoPlaybackLeftVerticalSwipe,
                  ),
                  value: AppStrings.t(
                    _verticalSwipeLabel(_video.leftVerticalSwipeAction),
                  ),
                  menuTitle: AppStringKeys.videoPlaybackLeftVerticalSwipe,
                  menuKey: const ValueKey(
                    'video-playback-left-vertical-swipe-menu',
                  ),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.arrowUp,
                  ),
                  options: [
                    for (final action in VideoVerticalSwipeAction.values)
                      SettingsSelectionOption<VideoVerticalSwipeAction>(
                        id: 'video-left-vertical-swipe-${action.name}',
                        value: action,
                        label: AppStrings.t(_verticalSwipeLabel(action)),
                      ),
                  ],
                  isSelected: (action) =>
                      action == _video.leftVerticalSwipeAction,
                  onSelected: (action) =>
                      unawaited(_setLeftVerticalSwipeAction(action)),
                ),
                SettingsSelectionRow<VideoVerticalSwipeAction>(
                  key: const ValueKey('video-playback-right-vertical-swipe'),
                  title: AppStrings.t(
                    AppStringKeys.videoPlaybackRightVerticalSwipe,
                  ),
                  value: AppStrings.t(
                    _verticalSwipeLabel(_video.rightVerticalSwipeAction),
                  ),
                  menuTitle: AppStringKeys.videoPlaybackRightVerticalSwipe,
                  menuKey: const ValueKey(
                    'video-playback-right-vertical-swipe-menu',
                  ),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.arrowDown,
                  ),
                  options: [
                    for (final action in VideoVerticalSwipeAction.values)
                      SettingsSelectionOption<VideoVerticalSwipeAction>(
                        id: 'video-right-vertical-swipe-${action.name}',
                        value: action,
                        label: AppStrings.t(_verticalSwipeLabel(action)),
                      ),
                  ],
                  isSelected: (action) =>
                      action == _video.rightVerticalSwipeAction,
                  onSelected: (action) =>
                      unawaited(_setRightVerticalSwipeAction(action)),
                ),
              ],
              SettingsSelectionRow<VideoCompletionAction>(
                key: const ValueKey('video-playback-completion'),
                title: AppStrings.t(AppStringKeys.videoPlaybackWhenFinished),
                value: AppStrings.t(_completionLabel(_video.completionAction)),
                menuTitle: AppStringKeys.videoPlaybackWhenFinished,
                menuKey: const ValueKey('video-playback-completion-menu'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.check),
                options: [
                  for (final action in VideoCompletionAction.values)
                    SettingsSelectionOption<VideoCompletionAction>(
                      id: 'video-completion-${action.name}',
                      value: action,
                      label: AppStrings.t(_completionLabel(action)),
                    ),
                ],
                isSelected: (action) => action == _video.completionAction,
                onSelected: (action) => unawaited(_setCompletionAction(action)),
              ),
            ],
          ),
          // Gestures and message actions: what a press, a hold or a double
          // tap DOES belongs with the rest of chat behavior, not with the
          // chat's appearance.
          SettingsSection(
            titleKey: AppStringKeys.appearanceChatViewGestures,
            rows: [
              if (!desktop)
                SettingsSelectionRow<MobileMessageActionMenuStyle>(
                  key: const ValueKey('mobile-message-action-menu-style-row'),
                  title: AppStrings.t(
                    AppStringKeys.appearanceMessageActionMenu,
                  ),
                  value: AppStrings.t(theme.mobileMessageActionMenuStyle.label),
                  menuTitle: AppStringKeys.appearanceMessageActionMenu,
                  menuKey: const ValueKey(
                    'mobile-message-action-menu-style-menu',
                  ),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.listCheck,
                  ),
                  options: [
                    for (final style in MobileMessageActionMenuStyle.values)
                      SettingsSelectionOption<MobileMessageActionMenuStyle>(
                        id: 'mobile-message-action-menu-style-${style.name}',
                        value: style,
                        label: AppStrings.t(style.label),
                        icon: style.icon,
                      ),
                  ],
                  isSelected: (style) =>
                      style == theme.mobileMessageActionMenuStyle,
                  onSelected: (style) =>
                      theme.mobileMessageActionMenuStyle = style,
                ),
              SettingsRow(
                key: const ValueKey('chat-behavior-quick-reactions'),
                title: AppStrings.t(AppStringKeys.quickReactionsTitle),
                value: AppStrings.t(AppStringKeys.quickReactionsCount, {
                  'value1': theme.quickReactions.length,
                }),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.thumbsUp),
                onTap: () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const QuickReactionSettingsView(),
                  ),
                ),
              ),
              SettingsSelectionRow<MessageDoubleTapAction>(
                key: const ValueKey('double-tap-incoming-row'),
                title: AppStrings.t(
                  desktop
                      ? AppStringKeys.doubleClickIncoming
                      : AppStringKeys.doubleTapIncoming,
                ),
                value: AppStrings.t(theme.doubleTapIncoming.label),
                menuTitle: desktop
                    ? AppStringKeys.doubleClickIncoming
                    : AppStringKeys.doubleTapIncoming,
                menuKey: const ValueKey('double-tap-incoming-menu'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.faceSmile,
                ),
                options: [
                  for (final action in MessageDoubleTapAction.values)
                    SettingsSelectionOption<MessageDoubleTapAction>(
                      id: 'double-tap-in-${action.name}',
                      value: action,
                      label: AppStrings.t(action.label),
                      icon: AppIconData(action.icon),
                    ),
                ],
                isSelected: (action) => action == theme.doubleTapIncoming,
                onSelected: (action) => theme.doubleTapIncoming = action,
              ),
              SettingsSelectionRow<MessageDoubleTapAction>(
                key: const ValueKey('double-tap-outgoing-row'),
                title: AppStrings.t(
                  desktop
                      ? AppStringKeys.doubleClickOutgoing
                      : AppStringKeys.doubleTapOutgoing,
                ),
                value: AppStrings.t(theme.doubleTapOutgoing.label),
                menuTitle: desktop
                    ? AppStringKeys.doubleClickOutgoing
                    : AppStringKeys.doubleTapOutgoing,
                menuKey: const ValueKey('double-tap-outgoing-menu'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.paperPlane,
                ),
                options: [
                  for (final action in MessageDoubleTapAction.values)
                    SettingsSelectionOption<MessageDoubleTapAction>(
                      id: 'double-tap-out-${action.name}',
                      value: action,
                      label: AppStrings.t(action.label),
                      icon: AppIconData(action.icon),
                    ),
                ],
                isSelected: (action) => action == theme.doubleTapOutgoing,
                onSelected: (action) => theme.doubleTapOutgoing = action,
              ),
            ],
          ),
          // 盘古之白: spacing between CJK and half-width text. Receiving only
          // repaints, while sending and editing change what the other side
          // gets, so the three stay independent switches.
          SettingsSection(
            titleKey: AppStringKeys.generalPanguSpacing,
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-pangu-receive'),
                title: AppStringKeys.generalPanguOnReceive,
                value: theme.panguOnReceive,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.inbox),
                onChanged: (value) => theme.panguOnReceive = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-pangu-send'),
                title: AppStringKeys.generalPanguOnSend,
                value: theme.panguOnSend,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.paperPlane,
                ),
                onChanged: (value) => theme.panguOnSend = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-pangu-edit'),
                title: AppStringKeys.generalPanguOnEdit,
                value: theme.panguOnEdit,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.penToSquare,
                ),
                onChanged: (value) => theme.panguOnEdit = value,
              ),
            ],
          ),
          const SettingsNote(text: AppStringKeys.generalPanguSpacingNote),
        ],
      ),
    );
  }

  String _swipeLabel(VideoHorizontalSwipeAction action) => switch (action) {
    VideoHorizontalSwipeAction.disabled =>
      AppStringKeys.videoPlaybackSwipeDisabled,
    VideoHorizontalSwipeAction.adjustProgress =>
      AppStringKeys.videoPlaybackSwipeAdjustProgress,
    VideoHorizontalSwipeAction.changeVideo =>
      AppStringKeys.videoPlaybackSwipeChangeVideo,
    VideoHorizontalSwipeAction.skipTenSeconds =>
      AppStringKeys.videoPlaybackSwipeSkipTenSeconds,
  };

  String _verticalSwipeLabel(VideoVerticalSwipeAction action) =>
      switch (action) {
        VideoVerticalSwipeAction.disabled =>
          AppStringKeys.videoPlaybackSwipeDisabled,
        VideoVerticalSwipeAction.brightness =>
          AppStringKeys.videoPlaybackSwipeAdjustBrightness,
        VideoVerticalSwipeAction.volume =>
          AppStringKeys.videoPlaybackSwipeAdjustVolume,
      };

  String _completionLabel(VideoCompletionAction action) => switch (action) {
    VideoCompletionAction.prompt => AppStringKeys.videoPlaybackFinishedAsk,
    VideoCompletionAction.autoplayNext =>
      AppStringKeys.videoPlaybackFinishedAutoplayNext,
    VideoCompletionAction.replay => AppStringKeys.videoPlaybackFinishedReplay,
    VideoCompletionAction.returnToChat =>
      AppStringKeys.videoPlaybackFinishedReturnToChat,
  };
}
