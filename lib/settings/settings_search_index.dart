//
//  settings_search_index.dart
//
//  A static index of the individual settings controls, so the settings search
//  finds a specific option (a toggle, a selection) — not just the page that
//  happens to host it. Each entry carries the localized title key (matched in
//  the user's language), English synonyms for cross-language discovery, the
//  top-level destination it belongs to (for the breadcrumb and navigation),
//  and an optional opener for settings that live in a second-level page.
//
//  Keep this in sync when adding/renaming a settings row: the title key is the
//  same one the row renders, so the search result and the reveal target line up.
//

import 'package:flutter/widgets.dart';

import '../config/build_flags.dart';
import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../platform/ohos_support.dart';
import 'appearance/app_icon_controller.dart';
import 'appearance/appearance_view.dart';
import 'privacy_security/auto_delete_view.dart';

/// Platform gates shared with the pages that render the rows: a search hit
/// must not point at a setting the host page does not draw on this platform.
bool _mobile(TargetPlatform platform) => !isDesktopTargetPlatform(platform);
bool _mobileNonOhos(TargetPlatform platform) =>
    !isDesktopTargetPlatform(platform) && !isOhos;
bool _android(TargetPlatform platform) => platform == TargetPlatform.android;
bool _appIconPicker(TargetPlatform platform) =>
    appIconPickerAvailableForPlatform(platform);
bool _tosGuarded(TargetPlatform _) => allowTelegramTosViolations;

class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.titleKey,
    required this.destinationId,
    this.searchTerms = const [],
    this.open,
    this.available,
  });

  /// The setting's own label key — matched localized, and used as the reveal
  /// target so tapping the result scrolls the page to this row.
  final String titleKey;

  /// The top-level settings destination this setting belongs to. Drives the
  /// breadcrumb shown on the result and the fallback navigation target.
  final String destinationId;

  /// English synonyms so a query in another language still lands here.
  final List<String> searchTerms;

  /// Opens a second-level page directly when the setting is not on the
  /// top-level destination itself (e.g. the chat-view appearance controls).
  final Widget Function()? open;

  /// When set, the hit is only offered on platforms where the host page
  /// actually draws the row. Mirrors the host page's own platform condition.
  final bool Function(TargetPlatform platform)? available;
}

Widget _chatViewAppearance() => const ChatViewAppearanceSettingsView();
Widget _chatListAppearance() => const ChatListAppearanceSettingsView();
Widget _autoDelete() => const AutoDeleteView();

const List<SettingsSearchEntry> kSettingsSearchEntries = [
  // ── 聊天行为 ──────────────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalSendMessageWithEnter,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['enter', 'send', 'return key'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalRepeatPreserveSender,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['repeat', 'forward', 'sender'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalForwardRichMarkdown,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['markdown', 'rich text', 'forward'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.businessToolsQuickReplies,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['quick replies', 'business'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalOpenChatAtLatestMessage,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['open chat', 'latest', 'bottom'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.chatListLocalPinEnabled,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['pin', 'pinned', 'unlimited pins'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.advancedUnlimitedFavorites,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['sticker', 'favorite', 'unlimited stickers'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.linkBrowserOpenLinksIn,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['link', 'browser', 'open links'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.linkOpenTmeInMithka,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['t.me', 'telegram link', 'open in app'],
    available: _android,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalFixLinkPreviews,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['link preview', 'fix'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalMediaMetadata,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['media', 'metadata', 'exif'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalSaveCapturedPhotos,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['save photo', 'camera', 'gallery'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalSystemPhotoPicker,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['photo picker', 'system', 'gallery'],
    available: _mobileNonOhos,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.videoPlaybackAndroidCompatibility,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['video', 'compatibility', 'playback'],
    available: _android,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.videoPlaybackHorizontalSwipe,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['video', 'swipe', 'seek', 'horizontal'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.videoPlaybackLeftVerticalSwipe,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['video', 'swipe', 'vertical', 'brightness', 'volume'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.videoPlaybackRightVerticalSwipe,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['video', 'swipe', 'vertical', 'brightness', 'volume'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.videoPlaybackWhenFinished,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['video', 'finished', 'loop', 'completion'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceMessageActionMenu,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['action menu', 'long press', 'message menu'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.quickReactionsTitle,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['quick reactions', 'reaction'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.doubleTapIncoming,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['double tap', 'incoming', 'reaction'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.doubleTapOutgoing,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['double tap', 'outgoing', 'reaction'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalPanguOnReceive,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['pangu', 'spacing', 'receive'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalPanguOnSend,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['pangu', 'spacing', 'send'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalPanguOnEdit,
    destinationId: 'mithka-chat-behavior',
    searchTerms: ['pangu', 'spacing', 'edit'],
  ),

  // ── 外观（hub 内联）──────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceEnableTheming,
    destinationId: 'mithka-appearance',
    searchTerms: ['theme', 'theming', 'custom theme'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearancePerAccountTheming,
    destinationId: 'mithka-appearance',
    searchTerms: ['per account', 'theme'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceTheme,
    destinationId: 'mithka-appearance',
    searchTerms: ['theme', 'color theme'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.groupAppearanceWallpaper,
    destinationId: 'mithka-appearance',
    searchTerms: ['wallpaper', 'background', 'chat background'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appIconTitle,
    destinationId: 'mithka-appearance',
    searchTerms: ['app icon', 'icon', 'launcher'],
    available: _appIconPicker,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.featureLiquidGlassBottomBar,
    destinationId: 'mithka-appearance',
    searchTerms: ['liquid glass', 'bottom bar', 'tab bar'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.hapticsTitle,
    destinationId: 'mithka-appearance',
    searchTerms: ['haptics', 'vibration', 'feedback'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceInterfaceSize,
    destinationId: 'mithka-appearance',
    searchTerms: ['interface size', 'scale', 'ui size'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceFont,
    destinationId: 'mithka-appearance',
    searchTerms: ['font', 'typeface', 'text'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceMessageBubbles,
    destinationId: 'mithka-appearance',
    searchTerms: ['bubble', 'message bubble'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceRoundGroupAvatars,
    destinationId: 'mithka-appearance',
    searchTerms: ['round avatar', 'group avatar', 'circular'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceAnimateAvatars,
    destinationId: 'mithka-appearance',
    searchTerms: ['animate avatar', 'video avatar'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalShowSavedMessagesIdentity,
    destinationId: 'mithka-appearance',
    searchTerms: ['saved messages', 'favorites', 'profile'],
  ),

  // ── 外观 › 聊天界面 ──────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceSimpleMode,
    destinationId: 'mithka-appearance',
    searchTerms: ['simple mode', 'compact', 'composer'],
    open: _chatViewAppearance,
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceReplySenderStyle,
    destinationId: 'mithka-appearance',
    searchTerms: ['reply', 'quote', 'sender style'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceMergeConsecutiveImages,
    destinationId: 'mithka-appearance',
    searchTerms: ['merge images', 'album', 'group images'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceAlwaysShowMessageTime,
    destinationId: 'mithka-appearance',
    searchTerms: ['message time', 'timestamp', 'always show'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.stickerSizeTitle,
    destinationId: 'mithka-appearance',
    searchTerms: ['sticker size', 'emoji size'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceShowGroupMemberTitles,
    destinationId: 'mithka-appearance',
    searchTerms: ['member title', 'admin tag', 'group'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceShowPlainMemberRoleTags,
    destinationId: 'mithka-appearance',
    searchTerms: ['role tag', 'member role'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceSenderNameReadability,
    destinationId: 'mithka-appearance',
    searchTerms: ['name readability', 'sender name', 'contrast'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceAvatarOnlineStatus,
    destinationId: 'mithka-appearance',
    searchTerms: ['online status', 'avatar dot', 'presence'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.channelBottomBar,
    destinationId: 'mithka-appearance',
    searchTerms: ['channel bottom bar', 'channel bar'],
    open: _chatViewAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.generalWideChannelPosts,
    destinationId: 'mithka-appearance',
    searchTerms: ['wide channel', 'channel post width'],
    open: _chatViewAppearance,
  ),

  SettingsSearchEntry(
    titleKey: AppStringKeys.channelPostStats,
    destinationId: 'mithka-appearance',
    searchTerms: ['channel post stats', 'view count', 'forward count'],
    open: _chatViewAppearance,
  ),

  // ── 外观 › 聊天列表 ──────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.gesturesChatListSwipe,
    destinationId: 'mithka-appearance',
    searchTerms: ['chat list swipe', 'swipe action'],
    open: _chatListAppearance,
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceArchivedChats,
    destinationId: 'mithka-appearance',
    searchTerms: ['archived chats', 'archive'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceShowChatListSearch,
    destinationId: 'mithka-appearance',
    searchTerms: ['chat list search', 'search bar'],
    open: _chatListAppearance,
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.chatFolderDisplayModeTitle,
    destinationId: 'mithka-appearance',
    searchTerms: ['folder display', 'folder mode', 'tabs'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceHideAllChatsFolder,
    destinationId: 'mithka-appearance',
    searchTerms: ['hide all chats', 'all chats folder'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceOpenLastFolder,
    destinationId: 'mithka-appearance',
    searchTerms: ['open last folder', 'restore folder', 'launch'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.featureHidePlaylistFolder,
    destinationId: 'mithka-appearance',
    searchTerms: ['playlist folder', 'hide playlist'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceShowFolderBadges,
    destinationId: 'mithka-appearance',
    searchTerms: ['folder badge', 'unread badge'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceNameColorAudience,
    destinationId: 'mithka-appearance',
    searchTerms: ['name color', 'name colour'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceStatusDisplay,
    destinationId: 'mithka-appearance',
    searchTerms: ['status emoji', 'status display'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceShowUnreadChatCount,
    destinationId: 'mithka-appearance',
    searchTerms: ['unread count', 'chat count'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceCapUnreadCountAt99,
    destinationId: 'mithka-appearance',
    searchTerms: ['cap unread', '99', 'unread limit'],
    open: _chatListAppearance,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appearanceRoundUnreadCounts,
    destinationId: 'mithka-appearance',
    searchTerms: ['round unread', 'unread number'],
    open: _chatListAppearance,
  ),

  // ── 隐私与安全 ────────────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyPhoneNumber,
    destinationId: 'telegram-privacy',
    searchTerms: ['phone number', 'phone'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyLastSeen,
    destinationId: 'telegram-privacy',
    searchTerms: ['last seen', 'online'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyProfilePhoto,
    destinationId: 'telegram-privacy',
    searchTerms: ['profile photo', 'avatar'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyBio,
    destinationId: 'telegram-privacy',
    searchTerms: ['bio', 'about'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyBirthDate,
    destinationId: 'telegram-privacy',
    searchTerms: ['birthday', 'birth date'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyForwardedMessages,
    destinationId: 'telegram-privacy',
    searchTerms: ['forwarded messages', 'forward'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyCalls,
    destinationId: 'telegram-privacy',
    searchTerms: ['calls', 'voice call'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyVoiceMessages,
    destinationId: 'telegram-privacy',
    searchTerms: ['voice messages'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyGroupsAndChannels,
    destinationId: 'telegram-privacy',
    searchTerms: ['groups', 'channels', 'add me'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyLoggedInDevices,
    destinationId: 'telegram-privacy',
    searchTerms: ['devices', 'sessions', 'active sessions'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.passkeysTitle,
    destinationId: 'telegram-privacy',
    searchTerms: ['passkeys', 'passkey'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.appLockTitle,
    destinationId: 'telegram-privacy',
    searchTerms: ['app lock', 'pin', 'biometrics', 'face id', 'fingerprint'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacySensitiveContent,
    destinationId: 'telegram-privacy',
    searchTerms: ['sensitive content', '18+'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.chatInfoAutoDeleteMessages,
    destinationId: 'telegram-privacy',
    searchTerms: ['auto delete', 'scheduled deletion', 'disappearing'],
    open: _autoDelete,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.accountSecurityDeleteAccountIfAwayFor,
    destinationId: 'telegram-privacy',
    searchTerms: ['delete account if away', 'inactivity'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.privacyDeleteTelegramAccount,
    destinationId: 'telegram-privacy',
    searchTerms: ['delete account'],
  ),

  // ── 通知 ──────────────────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.notificationInAppSounds,
    destinationId: 'notifications',
    searchTerms: ['in-app sound', 'notification sound'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.notificationInAppVibrate,
    destinationId: 'notifications',
    searchTerms: ['in-app vibrate', 'vibration'],
    available: _mobile,
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.notificationInAppPreview,
    destinationId: 'notifications',
    searchTerms: ['in-app preview', 'notification preview'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.notificationNamesOnLockScreen,
    destinationId: 'notifications',
    searchTerms: ['lock screen', 'names', 'privacy'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.notificationShowNotificationsFrom,
    destinationId: 'notifications',
    searchTerms: ['accounts', 'notifications from'],
  ),

  // ── 高级 ──────────────────────────────────────────────────────────────
  SettingsSearchEntry(
    titleKey: AppStringKeys.richTextRelayBotTitle,
    destinationId: 'mithka-advanced',
    searchTerms: ['relay bot', 'rich text', 'markdown bot'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.loginBotApiEndpoint,
    destinationId: 'mithka-advanced',
    searchTerms: ['bot api', 'endpoint', 'server'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.transferBoostTitle,
    destinationId: 'mithka-advanced',
    searchTerms: ['transfer boost', 'upload speed'],
  ),
  SettingsSearchEntry(
    titleKey: AppStringKeys.keptSettingsTitle,
    destinationId: 'mithka-advanced',
    searchTerms: ['experimental', 'kept messages', 'ghost mode'],
    available: _tosGuarded,
  ),
];
