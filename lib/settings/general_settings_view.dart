//
//  general_settings_view.dart
//
//  Data and storage controls plus Mithka's separate chat-behavior settings.
//  Port of the Swift `GeneralSettingsView` / `GeneralSettingsViewModel`.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../auth/account_store.dart';
import '../chat/links_search/link_browser.dart';
import '../chat/links_search/link_preview_fixer.dart';
import '../components/app_icons.dart';
import '../components/settings_selection_row.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../media/media_metadata.dart';
import '../platform/adaptive_platform.dart';
import '../platform/external_links.dart';
import '../platform/ohos_support.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'downloads_storage/auto_download_media_controller.dart';
import 'downloads_storage/auto_download_settings_view.dart';
import 'downloads_storage/downloads_view.dart';
import 'downloads_storage/reset_database_settings_row.dart';
import 'downloads_storage/storage_usage_view.dart';
import 'network_proxy/network_usage_view.dart';
import 'video_playback_settings_view.dart';

class GeneralSettingsView extends StatefulWidget {
  const GeneralSettingsView({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<GeneralSettingsView> createState() => _GeneralSettingsViewState();
}

class _GeneralSettingsViewState extends State<GeneralSettingsView> {
  String _cacheSize = '—';
  bool _loadingCache = true;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  Future<void> _loadCache() async {
    setState(() => _loadingCache = true);
    try {
      final stats = await TdClient.shared.query({
        '@type': 'getStorageStatisticsFast',
      });
      _cacheSize = formatMediaByteSize(stats.int64('files_size') ?? 0);
    } catch (_) {
      _cacheSize = '—';
    }
    if (mounted) setState(() => _loadingCache = false);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStringKeys.settingsDataAndStorage,
      showBackButton: widget.showBackButton,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(children: [_storageCard(), _autoDownloadCard()]),
    );
  }

  Widget _autoDownloadCard() {
    final auto = context.watch<AutoDownloadMediaController>();
    final desktop = isDesktopTargetPlatform(Theme.of(context).platform);
    return SettingsSection(
      titleKey: AppStringKeys.generalAutoDownloadMedia,
      rows: [
        if (!desktop)
          SettingsSwitchRow(
            key: const ValueKey('general-auto-download-mobile'),
            title: AppStrings.t(AppStringKeys.generalAutoDownloadMobileData),
            subtitle: auto.mobileHighResImages
                ? AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages)
                : AppStrings.t(AppStringKeys.generalAutoDownloadDisabled),
            value: auto.mobileHighResImages,
            enabled: !auto.isApplying,
            leading: const SettingsLeadingIcon(
              icon: HeroAppIcons.mobileScreenButton,
            ),
            onChanged: (value) =>
                _setAutoDownload(() => auto.setMobileHighResImages(value)),
          ),
        SettingsSwitchRow(
          key: const ValueKey('general-auto-download-wifi'),
          title: AppStrings.t(AppStringKeys.generalAutoDownloadWifi),
          subtitle: auto.wifiHighResImages
              ? AppStrings.t(AppStringKeys.generalAutoDownloadHighResImages)
              : AppStrings.t(AppStringKeys.generalAutoDownloadDisabled),
          value: auto.wifiHighResImages,
          enabled: !auto.isApplying,
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.image),
          onChanged: (value) =>
              _setAutoDownload(() => auto.setWifiHighResImages(value)),
        ),
        SettingsRow(
          title: AppStrings.t(AppStringKeys.generalAdvancedAutomaticDownload),
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.gear),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AutoDownloadSettingsView()),
          ),
        ),
      ],
    );
  }

  Future<void> _setAutoDownload(Future<void> Function() update) async {
    try {
      await update();
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.generalAutoDownloadFailed),
        );
      }
    }
  }

  Widget _storageCard() {
    return SettingsSection(
      titleKey: AppStringKeys.generalStorage,
      rows: [
        SettingsRow(
          title: AppStrings.t(AppStringKeys.generalCacheSize),
          value: _loadingCache ? '' : _cacheSize,
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.folder),
          trailing: _loadingCache
              ? const AppActivityIndicator(size: AppIconSize.md)
              : null,
          showChevron: false,
        ),
        SettingsRow(
          title: AppStrings.t(AppStringKeys.generalDetailedStorageUsage),
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.compactDisc),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const StorageUsageView())),
        ),
        SettingsRow(
          title: AppStrings.t(AppStringKeys.generalDownloads),
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.download),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const DownloadsView())),
        ),
        SettingsRow(
          title: AppStrings.t(AppStringKeys.generalNetworkUsage),
          leading: const SettingsLeadingIcon(icon: HeroAppIcons.networkWired),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const NetworkUsageView())),
        ),
        // The destructive wipe belongs where a reader looks for storage, not
        // only behind the kept-messages switches. Same confirm, same run.
        const ResetDatabaseSettingsRow(),
      ],
    );
  }
}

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadOpenByDefault());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    // The cached Premium flag decides on the first frame, so the row never
    // shifts between enabled and locked after the account answers.
    final isPremium = context.watch<AccountStore?>()?.activeIsPremium ?? false;
    final supportsInternalBrowser = internalBrowserSupported(
      platform: Theme.of(context).platform,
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
          SettingsCard.rows(
            rows: [
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-enter-to-send'),
                title: AppStringKeys.generalSendMessageWithEnter,
                value: theme.enterToSend,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.reply),
                onChanged: (value) => theme.enterToSend = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-open-at-latest'),
                title: AppStringKeys.generalOpenChatAtLatestMessage,
                value: theme.openChatsAtLatest,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.download),
                onChanged: (value) => theme.openChatsAtLatest = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-saved-messages-identity'),
                title: AppStringKeys.generalShowSavedMessagesIdentity,
                value: theme.showSavedMessagesIdentity,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.bookmark),
                onChanged: (value) => theme.showSavedMessagesIdentity = value,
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
                key: const ValueKey('chat-behavior-media-metadata'),
                title: AppStringKeys.generalMediaMetadata,
                subtitle: AppStringKeys.generalMediaMetadataHint,
                value: theme.mediaMetadataEnabled,
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.circleInfo,
                ),
                onChanged: (value) => theme.mediaMetadataEnabled = value,
              ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-wide-channel-posts'),
                title: AppStringKeys.generalWideChannelPosts,
                subtitle: AppStringKeys.generalWideChannelPostsHint,
                value: theme.wideChannelPosts,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.expand),
                onChanged: (value) => theme.wideChannelPosts = value,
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
              // Only mobile composers offer a camera button, so only they can
              // put a capture in the system album.
              if (!isDesktopTargetPlatform(Theme.of(context).platform))
                SettingsSwitchRow(
                  key: const ValueKey('chat-behavior-save-captured-photos'),
                  title: AppStringKeys.generalSaveCapturedPhotos,
                  subtitle: AppStringKeys.generalSaveCapturedPhotosHint,
                  value: theme.saveCapturedPhotosToAlbum,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.camera),
                  onChanged: (value) => theme.saveCapturedPhotosToAlbum = value,
                ),
              // HarmonyOS always uses its system picker.
              if (!isDesktopTargetPlatform(Theme.of(context).platform) &&
                  !isOhos)
                SettingsSwitchRow(
                  key: const ValueKey('chat-behavior-system-photo-picker'),
                  title: AppStringKeys.generalSystemPhotoPicker,
                  subtitle: AppStringKeys.generalSystemPhotoPickerHint,
                  value: theme.useSystemPhotoPicker,
                  leading: const SettingsLeadingIcon(icon: HeroAppIcons.image),
                  onChanged: (value) => theme.useSystemPhotoPicker = value,
                ),
              SettingsSwitchRow(
                key: const ValueKey('chat-behavior-quick-replies'),
                title: AppStringKeys.businessToolsQuickReplies,
                value: theme.quickRepliesEnabled,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.message),
                onChanged: (value) => theme.quickRepliesEnabled = value,
              ),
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
              SettingsRow(
                key: const ValueKey('chat-behavior-video-playback'),
                title: AppStringKeys.videoPlaybackSettingsTitle,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.video),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const VideoPlaybackSettingsView(),
                  ),
                ),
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
}
