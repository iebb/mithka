import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'error_text.dart';
import 'locale_catalogue.dart';

class AppLocalizations {
  const AppLocalizations(this.locale);

  final Locale locale;

  static const fallbackLocale = Locale('en');

  static const simplifiedChinese = Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hans',
  );

  /// Traditional Chinese with Taiwan wording and Taiwan glyph standards.
  static const traditionalChineseTaiwan = Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hant',
    countryCode: 'TW',
  );

  /// Traditional Chinese with Hong Kong wording and the Hong Kong glyph
  /// standard (常用字字形表). Macau follows it too.
  static const traditionalChineseHongKong = Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hant',
    countryCode: 'HK',
  );

  static const supportedLocales = [
    simplifiedChinese,
    traditionalChineseTaiwan,
    traditionalChineseHongKong,
    Locale('ja'),
    Locale('ko'),
    Locale('en'),
    Locale('fr'),
    Locale('es'),
    Locale('de'),
  ];

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static bool isSupportedLocale(Locale locale) => supportedLocales.any(
    (supported) => supported.languageCode == locale.languageCode,
  );

  static bool _isHongKongRegion(String? countryCode) =>
      countryCode == 'HK' || countryCode == 'MO';

  /// Maps any locale onto one of [supportedLocales].
  ///
  /// Chinese: an explicit `Hans` script is Simplified; `Hant`, or a bare `zh`
  /// with region TW/HK/MO, is Traditional. Traditional with region HK or MO is
  /// Hong Kong, every other Traditional form (including a region-less
  /// `zh-Hant`) is Taiwan. Anything else is Simplified.
  static Locale resolve(Locale locale) {
    if (locale.languageCode == 'zh') {
      final script = locale.scriptCode;
      final country = locale.countryCode;
      final isTraditional =
          script == 'Hant' ||
          (script == null && (country == 'TW' || _isHongKongRegion(country)));
      if (!isTraditional) return simplifiedChinese;
      return _isHongKongRegion(country)
          ? traditionalChineseHongKong
          : traditionalChineseTaiwan;
    }
    return supportedLocales.firstWhere(
      (supported) => supported.languageCode == locale.languageCode,
      orElse: () => fallbackLocale,
    );
  }

  /// The locale name to hand package:intl — [Intl.defaultLocale],
  /// `DateFormat`, `NumberFormat`.
  ///
  /// intl ignores script subtags: it reads `zh-Hant-TW` as plain `zh` and
  /// would format Traditional Chinese with Simplified symbols (周 for 週).
  /// Chinese therefore maps onto intl's own data — `zh_TW`, `zh_HK`, and `zh`
  /// for Simplified, which is what `zh-Hans` already fell back to. Other
  /// languages pass through as their language tag.
  static String intlLocaleFor(Locale locale) {
    if (locale.languageCode != 'zh') return locale.toLanguageTag();
    final resolved = resolve(locale);
    if (resolved == traditionalChineseHongKong) return 'zh_HK';
    if (resolved == traditionalChineseTaiwan) return 'zh_TW';
    return 'zh';
  }

  /// The [WidgetsApp.localeResolutionCallback] every window installs, so the
  /// Localizations locale — which [RichText] and [EditableText] pass to the
  /// engine as their paragraph locale — is always one of [supportedLocales].
  /// Flutter's default matcher would turn a region-only `zh-TW` or `zh-HK`
  /// into the first `zh` entry, Simplified Chinese.
  static Locale resolveForApp(Locale? locale, Iterable<Locale> _) =>
      locale == null ? fallbackLocale : resolve(locale);

  /// Resolves a stored language preference.
  ///
  /// Before Hong Kong Chinese existed the picker stored a region-less
  /// `zh-Hant`. That choice becomes Hong Kong when the system region is HK or
  /// MO and Taiwan otherwise, so the migration is decided by [systemLocale]
  /// alone and never by the order of anything else.
  static Locale resolveStored(Locale stored, {Locale? systemLocale}) {
    if (stored.languageCode == 'zh' &&
        stored.scriptCode == 'Hant' &&
        stored.countryCode == null) {
      return _isHongKongRegion(systemLocale?.countryCode)
          ? traditionalChineseHongKong
          : traditionalChineseTaiwan;
    }
    return resolve(stored);
  }

  static Locale? localeFromTag(String? tag) {
    final normalized = tag?.trim().replaceAll('_', '-');
    if (normalized == null || normalized.isEmpty || normalized == 'system') {
      return null;
    }
    final parts = normalized
        .split('-')
        .where((part) => part.trim().isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;

    final language = parts.first.toLowerCase();
    String? script;
    String? country;
    for (final part in parts.skip(1)) {
      if (part.length == 4 && script == null) {
        script =
            part.substring(0, 1).toUpperCase() +
            part.substring(1).toLowerCase();
      } else if ((part.length == 2 || part.length == 3) && country == null) {
        country = part.toUpperCase();
      }
    }

    return Locale.fromSubtags(
      languageCode: language,
      scriptCode: script,
      countryCode: country,
    );
  }

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations) ??
      const AppLocalizations(fallbackLocale);

  static String localeKeyFor(Locale locale) {
    if (locale.languageCode == 'zh') {
      final resolved = resolve(locale);
      if (resolved == traditionalChineseHongKong) return 'zhHantHK';
      if (resolved == traditionalChineseTaiwan) return 'zhHant';
      return 'zhHans';
    }
    return locale.languageCode;
  }

  String get _key => localeKeyFor(locale);

  String t(String key, [Map<String, Object?> placeholders = const {}]) =>
      AppStrings.tForLocale(_key, key, placeholders);

  String format(String key, String value) =>
      t(key, {'value1': value, 'value': value});
}

extension LocalizedString on String {
  String l10n(BuildContext context) => AppLocalizations.of(context).t(this);
}

extension AppLocalizationsContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

abstract final class AppStringKeys {
  static const accountBackupNoticeMac = 'accountBackupNoticeMac';
  static const accountBackupNow = 'accountBackupNow';
  static const accountNoticeAppeal = 'accountNoticeAppeal';
  static const accountNoticeBotConnected = 'accountNoticeBotConnected';
  static const accountNoticeDisconnect = 'accountNoticeDisconnect';
  static const accountNoticeFrozen = 'accountNoticeFrozen';
  static const accountNoticeFrozenDeletion = 'accountNoticeFrozenDeletion';
  static const accountNoticeFrozenMessage = 'accountNoticeFrozenMessage';
  static const accountNoticeLoggedOutMessage = 'accountNoticeLoggedOutMessage';
  static const accountNoticeLoggedOutTitle = 'accountNoticeLoggedOutTitle';
  static const accountNoticeNewLogin = 'accountNoticeNewLogin';
  static const accountNoticeNewLoginFor = 'accountNoticeNewLoginFor';
  static const accountNoticeNotMe = 'accountNoticeNotMe';
  static const accountNoticeTermsAge = 'accountNoticeTermsAge';
  static const accountNoticeTermsAgree = 'accountNoticeTermsAgree';
  static const accountNoticeTermsDeclineMessage =
      'accountNoticeTermsDeclineMessage';
  static const accountNoticeTermsDeclineTitle =
      'accountNoticeTermsDeclineTitle';
  static const accountNoticeTermsTitle = 'accountNoticeTermsTitle';
  static const accountNoticeWasMe = 'accountNoticeWasMe';
  static const accountSecurityPasswordPending =
      'accountSecurityPasswordPending';
  static const addMembersNotAllowed = 'addMembersNotAllowed';
  static const advancedLimitsSection = 'advancedLimitsSection';
  static const appearanceAvatarPreviewMenuDescriptionDesktop =
      'appearanceAvatarPreviewMenuDescriptionDesktop';
  static const appearanceLargeUnreadCounts = 'appearanceLargeUnreadCounts';
  static const autoDownloadSettingsTheseSettingsAreAppliedDirectlyToTDLibFor =
      'autoDownloadSettingsTheseSettingsAreAppliedDirectlyToTDLibFor';
  static const avatarCropDesktopHint = 'avatarCropDesktopHint';
  static const avatarCropHint = 'avatarCropHint';
  static const botLoginQuestion = 'botLoginQuestion';
  static const botPasswordExplain = 'botPasswordExplain';
  static const botShareChatAddsBot = 'botShareChatAddsBot';
  static const botShareChatMakesAdmin = 'botShareChatMakesAdmin';
  static const botShareChatQuestion = 'botShareChatQuestion';
  static const botShareLimit = 'botShareLimit';
  static const botShareNoChats = 'botShareNoChats';
  static const botShareWith = 'botShareWith';
  static const callIncomingVideo = 'callIncomingVideo';
  static const callIncomingVoice = 'callIncomingVoice';
  static const chatAdministratorManageTopics = 'chatAdministratorManageTopics';
  static const chatClearHistoryFailed = 'chatClearHistoryFailed';
  static const chatDeleteChat = 'chatDeleteChat';
  static const chatDeleteForEveryoneNote = 'chatDeleteForEveryoneNote';
  static const chatDeleteOptionForEveryone = 'chatDeleteOptionForEveryone';
  static const chatDeleteSelectedForEveryone = 'chatDeleteSelectedForEveryone';
  static const chatForwardOptionCancel = 'chatForwardOptionCancel';
  static const chatJumpToLatest = 'chatJumpToLatest';
  static const chatLeaveFinalQuestion = 'chatLeaveFinalQuestion';
  static const chatListLocalPinAbout = 'chatListLocalPinAbout';
  static const chatMembersOnline = 'chatMembersOnline';
  static const chatNoticeBlockQuestion = 'chatNoticeBlockQuestion';
  static const chatNoticeBlocked = 'chatNoticeBlocked';
  static const chatNoticeBotInvite = 'chatNoticeBotInvite';
  static const chatNoticeJoinRequestAdmin = 'chatNoticeJoinRequestAdmin';
  static const chatNoticeJoinRequests = 'chatNoticeJoinRequests';
  static const chatNoticeLiveStream = 'chatNoticeLiveStream';
  static const chatNoticeVideoChat = 'chatNoticeVideoChat';
  static const chatReportPickMessage = 'chatReportPickMessage';
  static const chatSearchOlderMessages = 'chatSearchOlderMessages';
  static const chatSelectMessage = 'chatSelectMessage';
  static const chatServiceActor = 'chatServiceActor';
  static const chatStickerPacksAddAllMessage = 'chatStickerPacksAddAllMessage';
  static const chatStickerPacksAddAllTitle = 'chatStickerPacksAddAllTitle';
  static const chatUserAddedUsers = 'chatUserAddedUsers';
  static const chatUserRemovedUser = 'chatUserRemovedUser';
  static const checklistComposerPremiumRequired =
      'checklistComposerPremiumRequired';
  static const composerAttachmentsLeftOut = 'composerAttachmentsLeftOut';
  static const composerSendFilesQuestion = 'composerSendFilesQuestion';
  static const confirmApproveAllMessage = 'confirmApproveAllMessage';
  static const confirmDeclineAllMessage = 'confirmDeclineAllMessage';
  static const contactShareConfirmAction = 'contactShareConfirmAction';
  static const contactShareConfirmMessage = 'contactShareConfirmMessage';
  static const contactShareConfirmTitle = 'contactShareConfirmTitle';
  static const discardDraftConfirm = 'discardDraftConfirm';
  static const discardDraftKeep = 'discardDraftKeep';
  static const discardDraftMessage = 'discardDraftMessage';
  static const discardDraftTitle = 'discardDraftTitle';
  static const doubleClickIncoming = 'doubleClickIncoming';
  static const doubleClickOutgoing = 'doubleClickOutgoing';
  static const errorConnection = 'errorConnection';
  static const errorGeneric = 'errorGeneric';
  static const errorRateLimited = 'errorRateLimited';
  static const errorSaveSetting = 'errorSaveSetting';
  static const featureShowSafetyNotice = 'featureShowSafetyNotice';
  static const featureSidebarTabs = 'featureSidebarTabs';
  static const fileDetailTitle = 'fileDetailTitle';
  static const filterRulePackDownloadFailed = 'filterRulePackDownloadFailed';
  static const filterRulePackMeta = 'filterRulePackMeta';
  static const filterRulePacksBroad = 'filterRulePacksBroad';
  static const filterRulePacksDescription = 'filterRulePacksDescription';
  static const filterRulePacksDownload = 'filterRulePacksDownload';
  static const filterRulePacksEmpty = 'filterRulePacksEmpty';
  static const filterRulePacksEnabledCount = 'filterRulePacksEnabledCount';
  static const filterRulePacksLoadFailed = 'filterRulePacksLoadFailed';
  static const filterRulePacksTargeted = 'filterRulePacksTargeted';
  static const filterRulePacksTitle = 'filterRulePacksTitle';
  static const filterRulePacksUpdate = 'filterRulePacksUpdate';
  static const filterRuleRiskHigh = 'filterRuleRiskHigh';
  static const filterRuleRiskLow = 'filterRuleRiskLow';
  static const filterRuleRiskMedium = 'filterRuleRiskMedium';
  static const filteredChatsEmpty = 'filteredChatsEmpty';
  static const filteredMessageHint = 'filteredMessageHint';
  static const folderInviteDone = 'folderInviteDone';
  static const folderInviteExplain = 'folderInviteExplain';
  static const folderInviteJoin = 'folderInviteJoin';
  static const folderInviteNothingNew = 'folderInviteNothingNew';
  static const globalThemeCustomColor = 'globalThemeCustomColor';
  static const groupAdministrationStatAverageStoryViews =
      'groupAdministrationStatAverageStoryViews';
  static const groupAdministrationStatPeriod = 'groupAdministrationStatPeriod';
  static const groupManagementLogChangedSetting =
      'groupManagementLogChangedSetting';
  static const groupManagementLogStoppedPoll = 'groupManagementLogStoppedPoll';
  static const groupManagementLogTurnedOff = 'groupManagementLogTurnedOff';
  static const groupManagementLogTurnedOn = 'groupManagementLogTurnedOn';
  static const imageEditOpenFailed = 'imageEditOpenFailed';
  static const linkHandlerAuctionEnded = 'linkHandlerAuctionEnded';
  static const liveLocation = 'liveLocation';
  static const liveLocationEnded = 'liveLocationEnded';
  static const liveLocationNoEnd = 'liveLocationNoEnd';
  static const liveLocationPreview = 'liveLocationPreview';
  static const liveLocationUntil = 'liveLocationUntil';
  static const locationPickerMyLocation = 'locationPickerMyLocation';
  static const loginEmailExplain = 'loginEmailExplain';
  static const loginEmailExplainCurrent = 'loginEmailExplainCurrent';
  static const loginEmailSaved = 'loginEmailSaved';
  static const loginEmailTitle = 'loginEmailTitle';
  static const mapCredit = 'mapCredit';
  static const messageActionResend = 'messageActionResend';
  static const messageBubbleRepoEmpty = 'messageBubbleRepoEmpty';
  static const messageFactCheck = 'messageFactCheck';
  static const messageFilterExemptManaged = 'messageFilterExemptManaged';
  static const messageFilterExemptManagedHint =
      'messageFilterExemptManagedHint';
  static const messageFilterExemptPrivate = 'messageFilterExemptPrivate';
  static const messageFilterExemptPrivateHint =
      'messageFilterExemptPrivateHint';
  static const messageFilterSection = 'messageFilterSection';
  static const messageFilterShowFiltered = 'messageFilterShowFiltered';
  static const messageFilterShowFilteredHint = 'messageFilterShowFilteredHint';
  static const messageGiveawayPremiumMonths = 'messageGiveawayPremiumMonths';
  static const messageGiveawayStars = 'messageGiveawayStars';
  static const messageGiveawayTitle = 'messageGiveawayTitle';
  static const messageGiveawayWinners = 'messageGiveawayWinners';
  static const messageNotPlayed = 'messageNotPlayed';
  static const messagePaidMediaItems = 'messagePaidMediaItems';
  static const messagePaidMediaTitle = 'messagePaidMediaTitle';
  static const messageSendFailedLabel = 'messageSendFailedLabel';
  static const messageSendOptionsLess = 'messageSendOptionsLess';
  static const messageSendOptionsMore = 'messageSendOptionsMore';
  static const miniAppRemoveEmojiStatus = 'miniAppRemoveEmojiStatus';
  static const miniAppSetEmojiStatus = 'miniAppSetEmojiStatus';
  static const momentsComments = 'momentsComments';
  static const momentsLike = 'momentsLike';
  static const paidReaction = 'paidReaction';
  static const paidReactionViewOnly = 'paidReactionViewOnly';
  static const paymentReceipt = 'paymentReceipt';
  static const peerTrustFake = 'peerTrustFake';
  static const peerTrustFakeExplain = 'peerTrustFakeExplain';
  static const peerTrustScam = 'peerTrustScam';
  static const peerTrustScamExplain = 'peerTrustScamExplain';
  static const peerTrustVerified = 'peerTrustVerified';
  static const pollComposerCorrectAnswer = 'pollComposerCorrectAnswer';
  static const privacyDeviceLastActive = 'privacyDeviceLastActive';
  static const privacySessionUnconfirmed = 'privacySessionUnconfirmed';
  static const profileDetailStartSecretChat = 'profileDetailStartSecretChat';
  static const reminderLoginEmailAdd = 'reminderLoginEmailAdd';
  static const reminderLoginEmailTitle = 'reminderLoginEmailTitle';
  static const reminderPasswordForgotten = 'reminderPasswordForgotten';
  static const reminderPasswordMessage = 'reminderPasswordMessage';
  static const reminderPasswordRight = 'reminderPasswordRight';
  static const reminderPasswordTitle = 'reminderPasswordTitle';
  static const reminderPhoneMessage = 'reminderPhoneMessage';
  static const reminderPhoneTitle = 'reminderPhoneTitle';
  static const reminderPhoneYes = 'reminderPhoneYes';
  static const reminderSetPasswordMessage = 'reminderSetPasswordMessage';
  static const reminderSetPasswordTitle = 'reminderSetPasswordTitle';
  static const roleBadgeMember = 'roleBadgeMember';
  static const savedTags = 'savedTags';
  static const savedTagsHint = 'savedTagsHint';
  static const imageShareFailed = 'imageShareFailed';
  static const scheduledMessagesDesktopHint = 'scheduledMessagesDesktopHint';
  static const settingsResetAction = 'settingsResetAction';
  static const settingsResetDatabaseDescription =
      'settingsResetDatabaseDescription';
  static const sharedContactNotOnTelegram = 'sharedContactNotOnTelegram';
  static const stickerAddToFavorites = 'stickerAddToFavorites';
  static const stickerMaskChin = 'stickerMaskChin';
  static const stickerMaskEyes = 'stickerMaskEyes';
  static const stickerMaskForehead = 'stickerMaskForehead';
  static const stickerMaskMouth = 'stickerMaskMouth';
  static const stickerStudioReorderHintDesktop =
      'stickerStudioReorderHintDesktop';
  static const storePurchaseComplete = 'storePurchaseComplete';
  static const storePurchaseFailed = 'storePurchaseFailed';
  static const storePurchaseRetryNote = 'storePurchaseRetryNote';
  static const storePurchaseWaiting = 'storePurchaseWaiting';
  static const storyAreaEditorDesktopHint = 'storyAreaEditorDesktopHint';
  static const storyAuthoringPartlyPublished = 'storyAuthoringPartlyPublished';
  static const storyUploadFailed = 'storyUploadFailed';
  static const storyUploading = 'storyUploading';
  static const supporterBuyOnPhone = 'supporterBuyOnPhone';
  static const tdMessageAppDataReceived = 'tdMessageAppDataReceived';
  static const tdMessageAppDataSent = 'tdMessageAppDataSent';
  static const tdMessageBotCreated = 'tdMessageBotCreated';
  static const tdMessageBotInvited = 'tdMessageBotInvited';
  static const tdMessageBotMayWrite = 'tdMessageBotMayWrite';
  static const tdMessageChecklistAdded = 'tdMessageChecklistAdded';
  static const tdMessageChecklistDone = 'tdMessageChecklistDone';
  static const tdMessageChecklistUndone = 'tdMessageChecklistUndone';
  static const tdMessageExpiredVideoMessage = 'tdMessageExpiredVideoMessage';
  static const tdMessageExpiredVoice = 'tdMessageExpiredVoice';
  static const tdMessageFreeByLink = 'tdMessageFreeByLink';
  static const tdMessageGameScore = 'tdMessageGameScore';
  static const tdMessageGeneralTopicHidden = 'tdMessageGeneralTopicHidden';
  static const tdMessageGeneralTopicShown = 'tdMessageGeneralTopicShown';
  static const tdMessageGroupCall = 'tdMessageGroupCall';
  static const tdMessageGroupCallMissed = 'tdMessageGroupCallMissed';
  static const tdMessageInvitedToVideoChat = 'tdMessageInvitedToVideoChat';
  static const tdMessageJoinedFromCommunity = 'tdMessageJoinedFromCommunity';
  static const tdMessageOwnerChanged = 'tdMessageOwnerChanged';
  static const tdMessageOwnerLeft = 'tdMessageOwnerLeft';
  static const tdMessagePaid = 'tdMessagePaid';
  static const tdMessagePaidMessagesRefunded = 'tdMessagePaidMessagesRefunded';
  static const tdMessagePassportData = 'tdMessagePassportData';
  static const tdMessagePaymentReceived = 'tdMessagePaymentReceived';
  static const tdMessagePaymentRefunded = 'tdMessagePaymentRefunded';
  static const tdMessagePollOptionAdded = 'tdMessagePollOptionAdded';
  static const tdMessagePollOptionDeleted = 'tdMessagePollOptionDeleted';
  static const tdMessageProtectionOffRequested =
      'tdMessageProtectionOffRequested';
  static const tdMessageProximity = 'tdMessageProximity';
  static const tdMessageScreenshotTaken = 'tdMessageScreenshotTaken';
  static const tdMessageSharedChat = 'tdMessageSharedChat';
  static const tdMessageSharedPeople = 'tdMessageSharedPeople';
  static const tdMessageSuggestedBirthday = 'tdMessageSuggestedBirthday';
  static const tdMessageSuggestedPhoto = 'tdMessageSuggestedPhoto';
  static const tdMessageVideoChatScheduled = 'tdMessageVideoChatScheduled';
  static const tdMessageWalletRequest = 'tdMessageWalletRequest';
  static const telegramInvoiceCheckoutTipLimit =
      'telegramInvoiceCheckoutTipLimit';
  static const telegramMiniAppBiometricPromptSubtitle =
      'telegramMiniAppBiometricPromptSubtitle';
  static const telegramMiniAppBiometricPromptTitle =
      'telegramMiniAppBiometricPromptTitle';
  static const topicChatViewAsChat = 'topicChatViewAsChat';
  static const topicSearchNothing = 'topicSearchNothing';
  static const topicSearchPrompt = 'topicSearchPrompt';
  static const unreadPollVotes = 'unreadPollVotes';
  static const uploadTone = 'uploadTone';
  static const imageWatermark = 'imageWatermark';
  static const messageRemindMe = 'messageRemindMe';
  static const messageReminderScheduled = 'messageReminderScheduled';
  static const desktopPreviousChat = 'desktopPreviousChat';
  static const desktopNextChat = 'desktopNextChat';
  static const desktopReopenChat = 'desktopReopenChat';
  static const desktopPinImage = 'desktopPinImage';
  static const downloadsPrioritize = 'downloadsPrioritize';
  static const imageExtractText = 'imageExtractText';
  static const imageAutoMask = 'imageAutoMask';
  static const imageNoText = 'imageNoText';
  static const imageScanFailed = 'imageScanFailed';
  static const imageMaskReview = 'imageMaskReview';
  static const imageMaskNone = 'imageMaskNone';
  static const searchDateRange = 'searchDateRange';
  static const imageStitch = 'imageStitch';
  static const imageStitchFailed = 'imageStitchFailed';
  static const archiveSettingsTitle = 'archiveSettingsTitle';
  static const archiveSettingsOpen = 'archiveSettingsOpen';
  static const archiveSettingsUnmutedChats = 'archiveSettingsUnmutedChats';
  static const archiveSettingsUnmutedChatsAlways =
      'archiveSettingsUnmutedChatsAlways';
  static const archiveSettingsUnmutedChatsInfo =
      'archiveSettingsUnmutedChatsInfo';
  static const archiveSettingsFolderChats = 'archiveSettingsFolderChats';
  static const archiveSettingsFolderChatsAlways =
      'archiveSettingsFolderChatsAlways';
  static const archiveSettingsFolderChatsInfo =
      'archiveSettingsFolderChatsInfo';
  static const archiveSettingsUnknownChats = 'archiveSettingsUnknownChats';
  static const archiveSettingsUnknownChatsAlways =
      'archiveSettingsUnknownChatsAlways';
  static const archiveSettingsUnknownChatsInfo =
      'archiveSettingsUnknownChatsInfo';
  static const archiveSettingsSaveFailed = 'archiveSettingsSaveFailed';
  static const archiveSettingsLoadFailed = 'archiveSettingsLoadFailed';
  static const archiveSettingsStale = 'archiveSettingsStale';
  static const archiveSearchPlaceholder = 'archiveSearchPlaceholder';
  static const archiveSettingsRetry = 'archiveSettingsRetry';
  static const autoDownloadChatTypesTitle = 'autoDownloadChatTypesTitle';
  static const autoDownloadChatTypesDetail = 'autoDownloadChatTypesDetail';
  static const autoDownloadChatContacts = 'autoDownloadChatContacts';
  static const autoDownloadChatPrivate = 'autoDownloadChatPrivate';
  static const autoDownloadChatGroups = 'autoDownloadChatGroups';
  static const autoDownloadChatChannels = 'autoDownloadChatChannels';
  static const storageDownloadLocation = 'storageDownloadLocation';
  static const storageDownloadCacheLocation = 'storageDownloadCacheLocation';
  static const storageDownloadSaveFolder = 'storageDownloadSaveFolder';
  static const storageDownloadShared = 'storageDownloadShared';
  static const storageDownloadPrivate = 'storageDownloadPrivate';
  static const storageDownloadRestart = 'storageDownloadRestart';
  static const storageDownloadSaveHint = 'storageDownloadSaveHint';
  static const storageDownloadMigrationFailed =
      'storageDownloadMigrationFailed';
  static const storageDownloadLocationFailed = 'storageDownloadLocationFailed';
  static const storageDownloadFolderNotSelected =
      'storageDownloadFolderNotSelected';
  static const storageDownloadCurrent = 'storageDownloadCurrent';

  static const appIconBackgroundNeutral = 'appIconBackgroundNeutral';
  static const appIconBackgroundPinkPurple = 'appIconBackgroundPinkPurple';
  static const appIconBackgroundTelegramBlue = 'appIconBackgroundTelegramBlue';
  static const appIconFreeHeading = 'appIconFreeHeading';
  static const appIconLetterMNeutral = 'appIconLetterMNeutral';
  static const appIconLetterMPinkPurple = 'appIconLetterMPinkPurple';
  static const appIconLetterMTelegramBlue = 'appIconLetterMTelegramBlue';
  static const appIconPenguinHeading = 'appIconPenguinHeading';
  static const appIconPenguinNeutral = 'appIconPenguinNeutral';
  static const appIconPenguinPinkPurple = 'appIconPenguinPinkPurple';
  static const appIconPenguinTelegramBlue = 'appIconPenguinTelegramBlue';
  static const appIconPixelPenguinNeutral = 'appIconPixelPenguinNeutral';
  static const appIconPixelPenguinPinkPurple = 'appIconPixelPenguinPinkPurple';
  static const appIconPixelPenguinTelegramBlue =
      'appIconPixelPenguinTelegramBlue';
  static const appIconUse = 'appIconUse';

  static const appIconCurrentHeading = 'appIconCurrentHeading';
  static const appIconCurrentNote = 'appIconCurrentNote';

  static const appIconBasketball = 'appIconBasketball';
  static const appIconBubblegum = 'appIconBubblegum';
  static const appIconChef = 'appIconChef';
  static const appIconChoir = 'appIconChoir';
  static const appIconDance = 'appIconDance';
  static const appIconDragon = 'appIconDragon';
  static const appIconDrummer = 'appIconDrummer';
  static const appIconFootball = 'appIconFootball';
  static const appIconGardener = 'appIconGardener';
  static const appIconGuitar = 'appIconGuitar';
  static const appIconHighFive = 'appIconHighFive';
  static const appIconHug = 'appIconHug';
  static const appIconIceCream = 'appIconIceCream';
  static const appIconMagician = 'appIconMagician';
  static const appIconMailCarrier = 'appIconMailCarrier';
  static const appIconMotifLetterM = 'appIconMotifLetterM';
  static const appIconMotifPenguin = 'appIconMotifPenguin';
  static const appIconMotifPixelPenguin = 'appIconMotifPixelPenguin';
  static const appIconNinja = 'appIconNinja';
  static const appIconNoodles = 'appIconNoodles';
  static const appIconPainter = 'appIconPainter';
  static const appIconPaperPlanes = 'appIconPaperPlanes';
  static const appIconParade = 'appIconParade';
  static const appIconPhotographer = 'appIconPhotographer';
  static const appIconPicnic = 'appIconPicnic';
  static const appIconPillowFight = 'appIconPillowFight';
  static const appIconPirate = 'appIconPirate';
  static const appIconRaincoat = 'appIconRaincoat';
  static const appIconReader = 'appIconReader';
  static const appIconScientist = 'appIconScientist';
  static const appIconSeesaw = 'appIconSeesaw';
  static const appIconSkateboard = 'appIconSkateboard';
  static const appIconSkiing = 'appIconSkiing';
  static const appIconSnowball = 'appIconSnowball';
  static const appIconStack = 'appIconStack';
  static const appIconStargazing = 'appIconStargazing';
  static const appIconSunflower = 'appIconSunflower';
  static const appIconSurfboard = 'appIconSurfboard';
  static const appIconTennis = 'appIconTennis';

  static const appearancePreviewChatTextSample =
      'appearancePreviewChatTextSample';
  static const appearancePreviewMessageSample =
      'appearancePreviewMessageSample';
  static const appearancePreviewUsersSample = 'appearancePreviewUsersSample';
  static const appearanceShowFolderBadges = 'appearanceShowFolderBadges';
  static const appearanceHideAllChatsFolder = 'appearanceHideAllChatsFolder';
  static const chatInputResizeMessageInput = 'chatInputResizeMessageInput';
  static const chatMembersRemovedTitle = 'chatMembersRemovedTitle';
  static const chatMembersSubscribersTitleWithCount =
      'chatMembersSubscribersTitleWithCount';
  static const chatMembersUnban = 'chatMembersUnban';
  static const chatMembersUnbanConfirmation = 'chatMembersUnbanConfirmation';
  static const debugBubblePreviewExperimental =
      'debugBubblePreviewExperimental';
  static const debugBubblePreviewGenres = 'debugBubblePreviewGenres';
  static const groupManagementChannelName = 'groupManagementChannelName';
  static const groupManagementChannelSubscribers =
      'groupManagementChannelSubscribers';
  static const groupManagementRemovedUsers = 'groupManagementRemovedUsers';
  static const groupManagementRetry = 'groupManagementRetry';
  static const hiddenSendersEmpty = 'hiddenSendersEmpty';
  static const hiddenSendersEverywhere = 'hiddenSendersEverywhere';
  static const hiddenSendersNote = 'hiddenSendersNote';
  static const hiddenSendersShow = 'hiddenSendersShow';
  static const hiddenSendersShown = 'hiddenSendersShown';
  static const hiddenSendersTitle = 'hiddenSendersTitle';
  static const hideSenderDone = 'hideSenderDone';
  static const hideSenderEverywhere = 'hideSenderEverywhere';
  static const hideSenderInThisGroup = 'hideSenderInThisGroup';
  static const hideSenderMessage = 'hideSenderMessage';
  static const hideSenderTitle = 'hideSenderTitle';
  static const mainTabResizeSidebar = 'mainTabResizeSidebar';
  static const messageBubbleApply = 'messageBubbleApply';
  static const messageBubbleRepoApplied = 'messageBubbleRepoApplied';
  static const messageBubbleRepoDownloadFailed =
      'messageBubbleRepoDownloadFailed';
  static const messageBubbleRepoPreview = 'messageBubbleRepoPreview';
  static const messageBubbleRepoSizeRule = 'messageBubbleRepoSizeRule';
  static const messageBubbleRepoTitle = 'messageBubbleRepoTitle';
  static const messageBubbleSettingsAllMessages =
      'messageBubbleSettingsAllMessages';
  static const messageBubbleSettingsApplyTo = 'messageBubbleSettingsApplyTo';
  static const messageBubbleSettingsOpenFailed =
      'messageBubbleSettingsOpenFailed';
  static const messageBubbleSettingsOpenRepo = 'messageBubbleSettingsOpenRepo';
  static const messageBubbleSettingsOwnMessages =
      'messageBubbleSettingsOwnMessages';
  static const messageBubbleSettingsRepoDescription =
      'messageBubbleSettingsRepoDescription';
  static const navigationBack = 'navigationBack';
  static const aboutReportProblem = 'aboutReportProblem';
  static const aboutReportProblemDetail = 'aboutReportProblemDetail';
  static const aboutCommunityChat = 'aboutCommunityChat';
  static const aboutTelegramChannel = 'aboutTelegramChannel';
  static const aboutTitle = 'aboutTitle';
  static const aboutVersion = 'aboutVersion';
  static const feedbackReportDescription = 'feedbackReportDescription';
  static const feedbackReportFailed = 'feedbackReportFailed';
  static const feedbackReportPlaceholder = 'feedbackReportPlaceholder';
  static const feedbackReportPrivacy = 'feedbackReportPrivacy';
  static const feedbackReportSend = 'feedbackReportSend';
  static const feedbackReportSending = 'feedbackReportSending';
  static const feedbackReportSent = 'feedbackReportSent';
  static const feedbackReportTitle = 'feedbackReportTitle';
  static const accentColorPickerSave = 'accentColorPickerSave';
  static const accountBackupCopied = 'accountBackupCopied';
  static const accountBackupCopyGramJsMessage =
      'accountBackupCopyGramJsMessage';
  static const accountBackupCopyGramJsSession =
      'accountBackupCopyGramJsSession';
  static const accountBackupCopyGramJsTitle = 'accountBackupCopyGramJsTitle';
  static const accountBackupCopyPyrogramMessage =
      'accountBackupCopyPyrogramMessage';
  static const accountBackupCopyPyrogramSession =
      'accountBackupCopyPyrogramSession';
  static const accountBackupCopyPyrogramTitle =
      'accountBackupCopyPyrogramTitle';
  static const accountBackupCreate = 'accountBackupCreate';
  static const accountBackupDeleteInvalidSession =
      'accountBackupDeleteInvalidSession';
  static const accountBackupDeleteLocalMessage =
      'accountBackupDeleteLocalMessage';
  static const accountBackupDeleteMessage = 'accountBackupDeleteMessage';
  static const accountBackupDeleteTitle = 'accountBackupDeleteTitle';
  static const accountBackupEmpty = 'accountBackupEmpty';
  static const accountBackupEnabled = 'accountBackupEnabled';
  static const accountBackupFreshSessionCreate =
      'accountBackupFreshSessionCreate';
  static const accountBackupFreshSessionInteractive =
      'accountBackupFreshSessionInteractive';
  static const accountBackupFreshSessionMessage =
      'accountBackupFreshSessionMessage';
  static const accountBackupFreshSessionReady =
      'accountBackupFreshSessionReady';
  static const accountBackupFreshSessionTitle =
      'accountBackupFreshSessionTitle';
  static const accountBackupFreshSessionUseRestored =
      'accountBackupFreshSessionUseRestored';
  static const accountBackupFreshSessionWaiting =
      'accountBackupFreshSessionWaiting';
  static const accountBackupImported = 'accountBackupImported';
  static const accountBackupInvalidImportedMessage =
      'accountBackupInvalidImportedMessage';
  static const accountBackupInvalidMessage = 'accountBackupInvalidMessage';
  static const accountBackupInvalidTitle = 'accountBackupInvalidTitle';
  static const accountBackupIOSOnly = 'accountBackupIOSOnly';
  static const accountBackupLoginAndroid = 'accountBackupLoginAndroid';
  static const accountBackupLoginDescription = 'accountBackupLoginDescription';
  static const accountBackupLoginICloud = 'accountBackupLoginICloud';
  static const accountBackupLoadSession = 'accountBackupLoadSession';
  static const accountBackupLoadSessionConfirm =
      'accountBackupLoadSessionConfirm';
  static const accountBackupLoadSessionMessage =
      'accountBackupLoadSessionMessage';
  static const accountBackupLoadSessionPaste = 'accountBackupLoadSessionPaste';
  static const accountBackupLoadSessionPlaceholder =
      'accountBackupLoadSessionPlaceholder';
  static const accountBackupLoadSessionTitle = 'accountBackupLoadSessionTitle';
  static const accountBackupNoticeDeviceOnly = 'accountBackupNoticeDeviceOnly';
  static const accountBackupNoticeICloud = 'accountBackupNoticeICloud';
  static const accountBackupNoticeWithLocal = 'accountBackupNoticeWithLocal';
  static const accountBackupRestore = 'accountBackupRestore';
  static const accountBackupRestoreAccount = 'accountBackupRestoreAccount';
  static const accountBackupRestored = 'accountBackupRestored';
  static const accountBackupRestoreMessage = 'accountBackupRestoreMessage';
  static const accountBackupRestoreTitle = 'accountBackupRestoreTitle';
  static const accountBackupSaved = 'accountBackupSaved';
  static const accountBackupSaveOnDevice = 'accountBackupSaveOnDevice';
  static const accountBackupSessions = 'accountBackupSessions';
  static const accountBackupStorageAndroid = 'accountBackupStorageAndroid';
  static const accountBackupStorageICloud = 'accountBackupStorageICloud';
  static const accountBackupStorageOnDevice = 'accountBackupStorageOnDevice';
  static const accountBackupTitle = 'accountBackupTitle';
  static const accountBackupUnavailable = 'accountBackupUnavailable';
  static const accountBackupUserId = 'accountBackupUserId';
  static const accountPickerHasChat = 'accountPickerHasChat';
  static const accountPickerMessage = 'accountPickerMessage';
  static const accountPickerTitle = 'accountPickerTitle';
  static const appIconAstronaut = 'appIconAstronaut';
  static const appIconCoffee = 'appIconCoffee';
  static const appIconCrown = 'appIconCrown';
  static const appIconDetective = 'appIconDetective';
  static const appIconFishing = 'appIconFishing';
  static const appIconGamer = 'appIconGamer';
  static const appIconHeadphones = 'appIconHeadphones';
  static const appIconHeart = 'appIconHeart';
  static const appIconParty = 'appIconParty';
  static const appIconPilot = 'appIconPilot';
  static const appIconSleepy = 'appIconSleepy';
  static const appIconWinter = 'appIconWinter';
  static const supporterBillingNoticeGoogle = 'supporterBillingNoticeGoogle';
  static const supporterCancellation = 'supporterCancellation';
  static const supporterFunctionalAccess = 'supporterFunctionalAccess';
  static const supporterIconAccessibility = 'supporterIconAccessibility';
  static const supporterIconAvailable = 'supporterIconAvailable';
  static const supporterIconLockedHint = 'supporterIconLockedHint';
  static const supporterIconRequired = 'supporterIconRequired';
  static const supporterIconSelected = 'supporterIconSelected';
  static const supporterIconsBenefit = 'supporterIconsBenefit';
  static const supporterIconsMobileBenefit = 'supporterIconsMobileBenefit';
  static const supporterNothingToRestoreGoogle =
      'supporterNothingToRestoreGoogle';
  static const supporterPlanPrice = 'supporterPlanPrice';
  static const supporterPlansLoading = 'supporterPlansLoading';
  static const supporterPlansRetry = 'supporterPlansRetry';
  static const supporterPlansUnavailable = 'supporterPlansUnavailable';
  static const supporterPurchasePending = 'supporterPurchasePending';
  static const supporterReviewAppGallery = 'supporterReviewAppGallery';
  static const supporterAppGalleryUnavailable =
      'supporterAppGalleryUnavailable';
  static const supporterPurchaseSuccess = 'supporterPurchaseSuccess';
  static const supporterPurchasing = 'supporterPurchasing';
  static const supporterRestoreSuccess = 'supporterRestoreSuccess';
  static const supporterRestoring = 'supporterRestoring';
  static const mithkaProActive = 'mithkaProActive';
  static const mithkaProActiveUntil = 'mithkaProActiveUntil';
  static const mithkaProBestValue = 'mithkaProBestValue';
  static const mithkaProBillingNotice = 'mithkaProBillingNotice';
  static const mithkaProContinue = 'mithkaProContinue';
  static const mithkaProManagePlan = 'mithkaProManagePlan';
  static const mithkaProMonthly = 'mithkaProMonthly';
  static const mithkaProNothingToRestore = 'mithkaProNothingToRestore';
  static const mithkaProPerMonth = 'mithkaProPerMonth';
  static const mithkaProPerYear = 'mithkaProPerYear';
  static const mithkaProPurchaseFailed = 'mithkaProPurchaseFailed';
  static const mithkaProPrivacy = 'mithkaProPrivacy';
  static const mithkaProRestore = 'mithkaProRestore';
  static const mithkaProRestoreFailed = 'mithkaProRestoreFailed';
  static const mithkaProStoreUnavailable = 'mithkaProStoreUnavailable';
  static const mithkaProSupportDevelopment = 'mithkaProSupportDevelopment';
  static const mithkaProSupportDevelopmentDescription =
      'mithkaProSupportDevelopmentDescription';
  static const mithkaProSupportOnly = 'mithkaProSupportOnly';
  static const mithkaProTerms = 'mithkaProTerms';
  static const mithkaProTitle = 'mithkaProTitle';
  static const mithkaProYearly = 'mithkaProYearly';

  static const pushServiceStatusNotificationsOff =
      'pushServiceStatusNotificationsOff';

  static const pushServiceOpenNotificationSettings =
      'pushServiceOpenNotificationSettings';

  static const addMembersDone = 'addMembersDone';
  static const addMembersDoneWithCount = 'addMembersDoneWithCount';
  static const addMembersInviteMembersTitle = 'addMembersInviteMembersTitle';
  static const addMembersInvitePermissionError =
      'addMembersInvitePermissionError';
  static const addPeopleFindGroups = 'addPeopleFindGroups';
  static const addPeopleFindPeople = 'addPeopleFindPeople';
  static const addPeopleGroupNameOrLinkPlaceholder =
      'addPeopleGroupNameOrLinkPlaceholder';
  static const addPeopleNoGroupsOrChannelsFound =
      'addPeopleNoGroupsOrChannelsFound';
  static const addPeopleNoUsersFound = 'addPeopleNoUsersFound';
  static const addPeopleUsernameOrPhonePlaceholder =
      'addPeopleUsernameOrPhonePlaceholder';
  static const advancedInput = 'advancedInput';
  static const advancedNetwork = 'advancedNetwork';
  static const advancedTitle = 'advancedTitle';
  static const advancedUnlimitedFavorites = 'advancedUnlimitedFavorites';
  static const advancedUnlimitedFavoritesAbout =
      'advancedUnlimitedFavoritesAbout';
  static const historyChatLabel = 'historyChatLabel';
  static const historyChatNote = 'historyChatNote';
  static const historyClearedToast = 'historyClearedToast';
  static const historyClearAction = 'historyClearAction';
  static const historyClearAllConfirmTitle = 'historyClearAllConfirmTitle';
  static const historyClearChatConfirmTitle = 'historyClearChatConfirmTitle';
  static const historyDeletedLabel = 'historyDeletedLabel';
  static const historyEditEvent = 'historyEditEvent';
  static const historyEditedLabel = 'historyEditedLabel';
  static const historyEmpty = 'historyEmpty';
  static const historyExcludedNote = 'historyExcludedNote';
  static const historyExcludedTitle = 'historyExcludedTitle';
  static const historyFilterAll = 'historyFilterAll';
  static const historyKindAnimation = 'historyKindAnimation';
  static const historyKindAudio = 'historyKindAudio';
  static const historyKindContact = 'historyKindContact';
  static const historyKindDice = 'historyKindDice';
  static const historyKindDocument = 'historyKindDocument';
  static const historyKindLocation = 'historyKindLocation';
  static const historyKindPhoto = 'historyKindPhoto';
  static const historyKindPoll = 'historyKindPoll';
  static const historyKindSticker = 'historyKindSticker';
  static const historyKindUnknown = 'historyKindUnknown';
  static const historyKindVideo = 'historyKindVideo';
  static const historyKindVideoNote = 'historyKindVideoNote';
  static const historyKindVoice = 'historyKindVoice';
  static const historyNoExcludedChats = 'historyNoExcludedChats';
  static const historyNoMatches = 'historyNoMatches';
  static const historyOnlyNote = 'historyOnlyNote';
  static const historyReincludeAction = 'historyReincludeAction';
  static const historySearchHint = 'historySearchHint';
  static const historySettingsRow = 'historySettingsRow';
  static const historyTitle = 'historyTitle';
  static const apiCredentialsCustomClientApi = 'apiCredentialsCustomClientApi';
  static const apiCredentialsDescription = 'apiCredentialsDescription';
  static const apiCredentialsTitle = 'apiCredentialsTitle';
  static const apiCredentialsUserAgent = 'apiCredentialsUserAgent';
  static const aiInvalidEndpoint = 'aiInvalidEndpoint';
  static const aiInvalidModel = 'aiInvalidModel';
  static const aiAddModel = 'aiAddModel';
  static const aiAddProvider = 'aiAddProvider';
  static const aiAddProviderFirst = 'aiAddProviderFirst';
  static const aiBypassProxyForLocalNetworks = 'aiBypassProxyForLocalNetworks';
  static const aiBypassProxyForLocalNetworksDescription =
      'aiBypassProxyForLocalNetworksDescription';
  static const aiContextWindow = 'aiContextWindow';
  static const aiContextDetected = 'aiContextDetected';
  static const aiContextManual = 'aiContextManual';
  static const aiEditModel = 'aiEditModel';
  static const aiEditProvider = 'aiEditProvider';
  static const aiEndpointStyle = 'aiEndpointStyle';
  static const aiEndpointStyleAnthropicMessages =
      'aiEndpointStyleAnthropicMessages';
  static const aiEndpointStyleOllamaChat = 'aiEndpointStyleOllamaChat';
  static const aiEndpointStyleOpenAiChatCompletions =
      'aiEndpointStyleOpenAiChatCompletions';
  static const aiEndpointStyleOpenAiResponses =
      'aiEndpointStyleOpenAiResponses';
  static const aiDeleteProvider = 'aiDeleteProvider';
  static const aiDeleteModel = 'aiDeleteModel';
  static const aiEnterModelManually = 'aiEnterModelManually';
  static const aiModelProvider = 'aiModelProvider';
  static const aiModelCandidatesDescription = 'aiModelCandidatesDescription';
  static const aiModelConfiguration = 'aiModelConfiguration';
  static const aiModels = 'aiModels';
  static const aiModelsFailed = 'aiModelsFailed';
  static const aiModelsLoaded = 'aiModelsLoaded';
  static const aiNoProvider = 'aiNoProvider';
  static const aiNoModel = 'aiNoModel';
  static const aiOnDevicePrivacy = 'aiOnDevicePrivacy';
  static const aiOnDeviceUnavailableDescription =
      'aiOnDeviceUnavailableDescription';
  static const aiOutputLanguage = 'aiOutputLanguage';
  static const aiOutputSameLanguage = 'aiOutputSameLanguage';
  static const aiPccAvailable = 'aiPccAvailable';
  static const aiPccPrivacy = 'aiPccPrivacy';
  static const aiPccUnavailable = 'aiPccUnavailable';
  static const aiPccUnavailableDescription = 'aiPccUnavailableDescription';
  static const aiProcessingMode = 'aiProcessingMode';
  static const aiProviderApplePcc = 'aiProviderApplePcc';
  static const aiProviderAppleOnDevice = 'aiProviderAppleOnDevice';
  static const aiProviderTelegramCocoon = 'aiProviderTelegramCocoon';
  static const aiProviderOpenAiCompatible = 'aiProviderOpenAiCompatible';
  static const aiProviderName = 'aiProviderName';
  static const aiProviderNameHint = 'aiProviderNameHint';
  static const aiProviders = 'aiProviders';
  static const aiRefreshModels = 'aiRefreshModels';
  static const aiSave = 'aiSave';
  static const aiSaveModel = 'aiSaveModel';
  static const aiSaveProvider = 'aiSaveProvider';
  static const aiSaved = 'aiSaved';
  static const aiServerApiKey = 'aiServerApiKey';
  static const aiServerApiKeyOptional = 'aiServerApiKeyOptional';
  static const aiServerEndpoint = 'aiServerEndpoint';
  static const aiServerEndpointHelp = 'aiServerEndpointHelp';
  static const aiServerEndpointHint = 'aiServerEndpointHint';
  static const aiServerModel = 'aiServerModel';
  static const aiServerModelHint = 'aiServerModelHint';
  static const aiServerPrivacy = 'aiServerPrivacy';
  static const aiSettingsTitle = 'aiSettingsTitle';
  static const aiShowComposerButton = 'aiShowComposerButton';
  static const aiShowComposerButtonDescription =
      'aiShowComposerButtonDescription';
  static const aiSummaryActions = 'aiSummaryActions';
  static const aiSummaryAssembling = 'aiSummaryAssembling';
  static const aiSummaryButton = 'aiSummaryButton';
  static const aiSummaryChunkProgress = 'aiSummaryChunkProgress';
  static const aiSummaryDecisions = 'aiSummaryDecisions';
  static const aiSummaryDisclaimer = 'aiSummaryDisclaimer';
  static const aiSummaryFailed = 'aiSummaryFailed';
  static const aiSummaryFoundCount = 'aiSummaryFoundCount';
  static const aiSummaryHighlights = 'aiSummaryHighlights';
  static const aiSummaryHistoryIncomplete = 'aiSummaryHistoryIncomplete';
  static const aiSummaryIncomplete = 'aiSummaryIncomplete';
  static const aiSummaryLocalFallback = 'aiSummaryLocalFallback';
  static const aiSummaryNeedsReply = 'aiSummaryNeedsReply';
  static const aiSummaryNoContent = 'aiSummaryNoContent';
  static const aiSummaryNoUnread = 'aiSummaryNoUnread';
  static const aiSummaryOpenSettings = 'aiSummaryOpenSettings';
  static const aiSummaryOverview = 'aiSummaryOverview';
  static const aiSummaryPartialFailure = 'aiSummaryPartialFailure';
  static const aiSummaryProcessedCount = 'aiSummaryProcessedCount';
  static const aiSummaryPrivate = 'aiSummaryPrivate';
  static const aiSummaryQuestions = 'aiSummaryQuestions';
  static const aiSummaryReading = 'aiSummaryReading';
  static const aiSummaryReadingCount = 'aiSummaryReadingCount';
  static const aiSummaryRetry = 'aiSummaryRetry';
  static const aiSummaryRant = 'aiSummaryRant';
  static const aiSummaryRunningCount = 'aiSummaryRunningCount';
  static const aiSummarySampled = 'aiSummarySampled';
  static const aiSummaryThinking = 'aiSummaryThinking';
  static const aiSummaryTechnicalDetails = 'aiSummaryTechnicalDetails';
  static const aiSummaryTitle = 'aiSummaryTitle';
  static const aiSummaryTopics = 'aiSummaryTopics';
  static const aiSummaryUnavailable = 'aiSummaryUnavailable';
  static const aiSummaryUncertainties = 'aiSummaryUncertainties';
  static const aiUnreadSummary = 'aiUnreadSummary';
  static const aiUnreadSummaryDescription = 'aiUnreadSummaryDescription';
  static const aiTokenContext = 'aiTokenContext';
  static const aiTranslateUsing = 'aiTranslateUsing';
  static const aiSummarizeUsing = 'aiSummarizeUsing';
  static const aiReplyAction = 'aiReplyAction';
  static const aiReplyDraftReply = 'aiReplyDraftReply';
  static const aiReplyGenerate = 'aiReplyGenerate';
  static const aiReplyGuidance = 'aiReplyGuidance';
  static const aiReplyGuidanceHint = 'aiReplyGuidanceHint';
  static const aiReplyMode = 'aiReplyMode';
  static const aiReplyProcessChecking = 'aiReplyProcessChecking';
  static const aiReplyProcessReading = 'aiReplyProcessReading';
  static const aiReplyProcessTitle = 'aiReplyProcessTitle';
  static const aiReplyProcessWriting = 'aiReplyProcessWriting';
  static const aiReplyPrivacyNote = 'aiReplyPrivacyNote';
  static const aiReplyReplyingTo = 'aiReplyReplyingTo';
  static const aiReplyStale = 'aiReplyStale';
  static const aiReplyTitle = 'aiReplyTitle';
  static const aiReplyUnavailable = 'aiReplyUnavailable';
  static const aiReplyUseReply = 'aiReplyUseReply';
  static const aiReplyUsing = 'aiReplyUsing';
  static const aiReplyPrompts = 'aiReplyPrompts';
  static const aiSummarizePrompts = 'aiSummarizePrompts';
  static const aiTestFailed = 'aiTestFailed';
  static const aiTestModel = 'aiTestModel';
  static const aiTestPrompt = 'aiTestPrompt';
  static const aiTestPromptDefault = 'aiTestPromptDefault';
  static const aiTestPromptHint = 'aiTestPromptHint';
  static const aiTestResponse = 'aiTestResponse';
  static const appearanceAddFont = 'appearanceAddFont';
  static const appearanceAddTextFont = 'appearanceAddTextFont';
  static const appearanceAlwaysShowMessageTime =
      'appearanceAlwaysShowMessageTime';
  static const appearanceAvatarOnlineStatus = 'appearanceAvatarOnlineStatus';
  static const appearanceAvatarOnlineStatusNote =
      'appearanceAvatarOnlineStatusNote';
  static const appearanceAvatarPreviewMenu = 'appearanceAvatarPreviewMenu';
  static const appearanceAvatarPreviewMenuDescription =
      'appearanceAvatarPreviewMenuDescription';
  static const doubleTapActionNone = 'doubleTapActionNone';
  static const doubleTapActionSendReaction = 'doubleTapActionSendReaction';
  static const doubleTapIncoming = 'doubleTapIncoming';
  static const doubleTapOutgoing = 'doubleTapOutgoing';
  static const appearanceAnimateAvatars = 'appearanceAnimateAvatars';
  static const appearanceAnimateStatusEmoji = 'appearanceAnimateStatusEmoji';
  static const appearanceAvatarsAndSidebar = 'appearanceAvatarsAndSidebar';
  static const appearanceLivePreviewUnavailable =
      'appearanceLivePreviewUnavailable';
  static const appearanceArchivedChats = 'appearanceArchivedChats';
  static const appearanceArchivedChatsDesktopHint =
      'appearanceArchivedChatsDesktopHint';
  static const appearanceArchivedChatsHidden = 'appearanceArchivedChatsHidden';
  static const appearanceArchivedChatsPullDown =
      'appearanceArchivedChatsPullDown';
  static const appearanceCacheCleaned = 'appearanceCacheCleaned';
  static const appearanceCacheFiles = 'appearanceCacheFiles';
  static const appearanceCacheRefreshed = 'appearanceCacheRefreshed';
  static const appearanceCapUnreadCountAt99 = 'appearanceCapUnreadCountAt99';
  static const appearanceOpenLastFolder = 'appearanceOpenLastFolder';
  static const appearanceOpenLastFolderHint = 'appearanceOpenLastFolderHint';
  static const appearanceRoundUnreadCounts = 'appearanceRoundUnreadCounts';
  static const appearanceRoundUnreadCountsHint =
      'appearanceRoundUnreadCountsHint';
  static const appearanceChatFolders = 'appearanceChatFolders';
  static const appearanceChatFoldersHidden = 'appearanceChatFoldersHidden';
  static const appearanceChatFoldersMenu = 'appearanceChatFoldersMenu';
  static const appearanceChatFoldersTabs = 'appearanceChatFoldersTabs';
  static const appearanceChatList = 'appearanceChatList';
  static const appearanceChatListNameColorsTitle =
      'appearanceChatListNameColorsTitle';
  static const appearanceChatListFolderSwipeSwitching =
      'appearanceChatListFolderSwipeSwitching';
  static const appearanceChatView = 'appearanceChatView';
  static const appearanceChatViewBubbles = 'appearanceChatViewBubbles';
  static const appearanceChatViewChannel = 'appearanceChatViewChannel';
  static const appearanceChatViewGestures = 'appearanceChatViewGestures';
  static const appearanceChatViewMembers = 'appearanceChatViewMembers';
  static const chatBehaviorLinks = 'chatBehaviorLinks';
  static const chatBehaviorMedia = 'chatBehaviorMedia';
  static const chatBehaviorOpen = 'chatBehaviorOpen';
  static const chatBehaviorSend = 'chatBehaviorSend';
  static const appearanceSimpleMode = 'appearanceSimpleMode';
  static const appearanceSimpleModeDescription =
      'appearanceSimpleModeDescription';
  static const appearanceMessageBubbles = 'appearanceMessageBubbles';
  static const appearanceShowMessageBubbles = 'appearanceShowMessageBubbles';
  static const appearanceShowMessageBubblesDescription =
      'appearanceShowMessageBubblesDescription';
  static const appearanceChatNameColorsTitle = 'appearanceChatNameColorsTitle';
  static const appearanceCleanableSize = 'appearanceCleanableSize';
  static const appearanceCleanUnusedFonts = 'appearanceCleanUnusedFonts';
  static const appearanceClearTextFonts = 'appearanceClearTextFonts';
  static const appearanceColor = 'appearanceColor';
  static const appearanceDisableChatListSwipeActions =
      'appearanceDisableChatListSwipeActions';
  static const appearanceGestures = 'appearanceGestures';
  static const appearanceDownloadFailed = 'appearanceDownloadFailed';
  static const appearanceEmojiFont = 'appearanceEmojiFont';
  static const appearanceEnableTheming = 'appearanceEnableTheming';
  static const appearancePerAccountTheming = 'appearancePerAccountTheming';
  static const appearanceFileCount = 'appearanceFileCount';
  static const appearanceFont = 'appearanceFont';
  static const appearanceFontCache = 'appearanceFontCache';
  static const appearanceFontCacheDescription =
      'appearanceFontCacheDescription';
  static const appearanceFontChainDescription =
      'appearanceFontChainDescription';
  static const appearanceFontDownloadFailedName =
      'appearanceFontDownloadFailedName';
  static const appearanceFontInUse = 'appearanceFontInUse';
  static const appearanceFontLoadFailed = 'appearanceFontLoadFailed';
  static const appearanceFontSize = 'appearanceFontSize';
  static const appearanceFontUnused = 'appearanceFontUnused';
  static const appearanceGoogleDownloaded = 'appearanceGoogleDownloaded';
  static const gesturesChatActions = 'gesturesChatActions';
  static const gesturesChatActionsModeDescription =
      'gesturesChatActionsModeDescription';
  static const gesturesChatListSwipe = 'gesturesChatListSwipe';
  static const gesturesDoNothing = 'gesturesDoNothing';
  static const gesturesHoldSwipeActions = 'gesturesHoldSwipeActions';
  static const gesturesSwitchAccounts = 'gesturesSwitchAccounts';
  static const gesturesSwitchFolders = 'gesturesSwitchFolders';
  static const gesturesSwitchFoldersModeDescription =
      'gesturesSwitchFoldersModeDescription';
  static const gesturesThreeFingerSwipe = 'gesturesThreeFingerSwipe';
  static const ghostModeTitle = 'ghostModeTitle';
  static const ghostModeDescription = 'ghostModeDescription';
  static const ghostModeEnable = 'ghostModeEnable';
  static const ghostModeReadReceipts = 'ghostModeReadReceipts';
  static const ghostModeReadReceiptsDescription =
      'ghostModeReadReceiptsDescription';
  static const ghostModeStoryReads = 'ghostModeStoryReads';
  static const ghostModeStoryReadsDescription =
      'ghostModeStoryReadsDescription';
  static const ghostModeTyping = 'ghostModeTyping';
  static const ghostModeTypingDescription = 'ghostModeTypingDescription';
  static const ghostModeOnline = 'ghostModeOnline';
  static const ghostModeOnlineDescription = 'ghostModeOnlineDescription';
  static const ghostModeChatExceptions = 'ghostModeChatExceptions';
  static const ghostModeAddChatException = 'ghostModeAddChatException';
  static const ghostModeNoChatExceptions = 'ghostModeNoChatExceptions';
  static const ghostModeExceptionDefault = 'ghostModeExceptionDefault';
  static const ghostModeExceptionForceBlock = 'ghostModeExceptionForceBlock';
  static const ghostModeExceptionForceAllow = 'ghostModeExceptionForceAllow';
  static const ghostModeExceptionRemove = 'ghostModeExceptionRemove';
  static const appearanceGroupAssistantPosition =
      'appearanceGroupAssistantPosition';
  static const appearanceHideBlockedUserMessages =
      'appearanceHideBlockedUserMessages';
  static const appearanceHidePhoneInSidebar = 'appearanceHidePhoneInSidebar';
  static const appearanceInterfaceSize = 'appearanceInterfaceSize';
  static const appearanceInUseSize = 'appearanceInUseSize';
  static const appearanceLocalFonts = 'appearanceLocalFonts';
  static const appearanceLocalFontsDescription =
      'appearanceLocalFontsDescription';
  static const appearanceManage = 'appearanceManage';
  static const appearanceMergeConsecutiveImages =
      'appearanceMergeConsecutiveImages';
  static const appearanceMessageActionMenu = 'appearanceMessageActionMenu';
  static const appearanceMessageActionMenuDropdown =
      'appearanceMessageActionMenuDropdown';
  static const appearanceMessageActionMenuGrid =
      'appearanceMessageActionMenuGrid';
  static const appearanceMode = 'appearanceMode';
  static const appearanceNameColorAllUsers = 'appearanceNameColorAllUsers';
  static const appearanceNameColorAudience = 'appearanceNameColorAudience';
  static const appearanceNameColorNobody = 'appearanceNameColorNobody';
  static const appearanceNameColorPremium = 'appearanceNameColorPremium';
  static const appearanceMonospaceFont = 'appearanceMonospaceFont';
  static const appearanceNoCleanableFonts = 'appearanceNoCleanableFonts';
  static const appearanceNoDownloadedFontCache =
      'appearanceNoDownloadedFontCache';
  static const appearanceNoLocalFonts = 'appearanceNoLocalFonts';
  static const appearanceNoMatchingFonts = 'appearanceNoMatchingFonts';
  static const appearanceOnlineFonts = 'appearanceOnlineFonts';
  static const appearanceOnlineFontsDescription =
      'appearanceOnlineFontsDescription';
  static const appearanceRefreshCacheList = 'appearanceRefreshCacheList';
  static const appearanceReloadFonts = 'appearanceReloadFonts';
  static const appearanceRoundGroupAvatars = 'appearanceRoundGroupAvatars';
  static const appearanceSearchFont = 'appearanceSearchFont';
  static const appearanceSenderNameBackground =
      'appearanceSenderNameBackground';
  static const appearanceSenderNameReadability =
      'appearanceSenderNameReadability';
  static const appearanceSenderNameReadabilityBackground =
      'appearanceSenderNameReadabilityBackground';
  static const appearanceSenderNameReadabilityBlend =
      'appearanceSenderNameReadabilityBlend';
  static const appearanceSenderNameReadabilityNone =
      'appearanceSenderNameReadabilityNone';
  static const appearanceReplySenderStyle = 'appearanceReplySenderStyle';
  static const appearanceReplySenderStyleNote =
      'appearanceReplySenderStyleNote';
  static const appearanceShowChatListSearch = 'appearanceShowChatListSearch';
  static const appearanceShowEditAndReadMarks =
      'appearanceShowEditAndReadMarks';
  static const appearanceShowGroupMemberTitles =
      'appearanceShowGroupMemberTitles';
  static const appearanceShowPlainMemberRoleTags =
      'appearanceShowPlainMemberRoleTags';
  static const appearanceShowNameColors = 'appearanceShowNameColors';
  static const appearanceShowPremiumStatusEmoji =
      'appearanceShowPremiumStatusEmoji';
  static const appearanceShowUnreadChatCount = 'appearanceShowUnreadChatCount';
  static const appearanceSectionText = 'appearanceSectionText';
  static const appearanceSectionChat = 'appearanceSectionChat';
  static const appearanceSectionChatList = 'appearanceSectionChatList';
  static const appearanceSize = 'appearanceSize';
  static const appearanceSystem = 'appearanceSystem';
  static const appearanceSystemEmojiFont = 'appearanceSystemEmojiFont';
  static const appearanceStatusAnimated = 'appearanceStatusAnimated';
  static const appearanceStatusDisplay = 'appearanceStatusDisplay';
  static const appearanceStatusNone = 'appearanceStatusNone';
  static const appearanceStatusStatic = 'appearanceStatusStatic';
  static const appearanceTextFont = 'appearanceTextFont';
  static const appearanceTextFontOrderHint = 'appearanceTextFontOrderHint';
  static const appearanceTextFontUnsetHint = 'appearanceTextFontUnsetHint';
  static const appearanceTheme = 'appearanceTheme';
  static const appearanceTitle = 'appearanceTitle';
  static const appearanceTotalSize = 'appearanceTotalSize';
  static const appearanceUnreadBadge = 'appearanceUnreadBadge';
  static const appIconBlueGradient = 'appIconBlueGradient';
  static const appIconAurora = 'appIconAurora';
  static const appIconChangeFailed = 'appIconChangeFailed';
  static const appIconDefault = 'appIconDefault';
  static const appIconPixel = 'appIconPixel';
  static const appIconPrism = 'appIconPrism';
  static const appIconPurpleGradient = 'appIconPurpleGradient';
  static const appIconSignal = 'appIconSignal';
  static const appIconTitle = 'appIconTitle';
  static const appIconUnsupported = 'appIconUnsupported';
  static const appIconWhite = 'appIconWhite';
  static const appLockBiometricDescription = 'appLockBiometricDescription';
  static const appLockBiometricEnableReason = 'appLockBiometricEnableReason';
  static const appLockBiometricFailed = 'appLockBiometricFailed';
  static const appLockBiometricLockedOut = 'appLockBiometricLockedOut';
  static const appLockBiometricReason = 'appLockBiometricReason';
  static const appLockBiometricUnavailable = 'appLockBiometricUnavailable';
  static const appLockBiometrics = 'appLockBiometrics';
  static const appLockChangePin = 'appLockChangePin';
  static const appLockChooseMethod = 'appLockChooseMethod';
  static const appLockChooseMethodDescription =
      'appLockChooseMethodDescription';
  static const appLockConfirmGesture = 'appLockConfirmGesture';
  static const appLockConfirmPin = 'appLockConfirmPin';
  static const appLockCreateGesture = 'appLockCreateGesture';
  static const appLockCreatePin = 'appLockCreatePin';
  static const appLockDescription = 'appLockDescription';
  static const appLockAutoLock = 'appLockAutoLock';
  static const appLockAutoLockDescription = 'appLockAutoLockDescription';
  static const appLockAutoLockDisabled = 'appLockAutoLockDisabled';
  static const appLockAutoLockImmediately = 'appLockAutoLockImmediately';
  static const appLockAutoLockOneMinute = 'appLockAutoLockOneMinute';
  static const appLockAutoLockFiveMinutes = 'appLockAutoLockFiveMinutes';
  static const appLockAutoLockOneHour = 'appLockAutoLockOneHour';
  static const appLockAutoLockFiveHours = 'appLockAutoLockFiveHours';
  static const appLockDrawGesture = 'appLockDrawGesture';
  static const appLockEnabled = 'appLockEnabled';
  static const appLockEnterPin = 'appLockEnterPin';
  static const appLockFaceId = 'appLockFaceId';
  static const appLockFingerprint = 'appLockFingerprint';
  static const appLockFingerprintUnlock = 'appLockFingerprintUnlock';
  static const appLockForgotGesture = 'appLockForgotGesture';
  static const appLockForgotPin = 'appLockForgotPin';
  static const appLockFaceUnlock = 'appLockFaceUnlock';
  static const appLockGesture = 'appLockGesture';
  static const appLockGestureDescription = 'appLockGestureDescription';
  static const appLockGestureGrid = 'appLockGestureGrid';
  static const appLockGestureMismatch = 'appLockGestureMismatch';
  static const appLockGestureTooShort = 'appLockGestureTooShort';
  static const appLockPin = 'appLockPin';
  static const appLockPinDescription = 'appLockPinDescription';
  static const appLockPinMismatch = 'appLockPinMismatch';
  static const appLockResetGesture = 'appLockResetGesture';
  static const appLockSetupFailed = 'appLockSetupFailed';
  static const appLockTitle = 'appLockTitle';
  static const appLockTryBiometric = 'appLockTryBiometric';
  static const appLockBiometricUnlock = 'appLockBiometricUnlock';
  static const appLockDisable = 'appLockDisable';
  static const appLockLockNow = 'appLockLockNow';
  static const appLockUnlockMethod = 'appLockUnlockMethod';
  static const appLockUnlockTitle = 'appLockUnlockTitle';
  static const appLockUnlocked = 'appLockUnlocked';
  static const appLockUseBiometric = 'appLockUseBiometric';
  static const appLockVerifyTitle = 'appLockVerifyTitle';
  static const appLockWrongGesture = 'appLockWrongGesture';
  static const appLockWrongPin = 'appLockWrongPin';
  static const appLocaleArabic = 'appLocaleArabic';
  static const appLocaleEnglish = 'appLocaleEnglish';
  static const appLocaleFollowSystem = 'appLocaleFollowSystem';
  static const appLocaleFrench = 'appLocaleFrench';
  static const appLocaleGerman = 'appLocaleGerman';
  static const appLocaleHindi = 'appLocaleHindi';
  static const appLocaleIndonesian = 'appLocaleIndonesian';
  static const appLocaleItalian = 'appLocaleItalian';
  static const appLocaleJapanese = 'appLocaleJapanese';
  static const appLocaleKorean = 'appLocaleKorean';
  static const appLocaleMalay = 'appLocaleMalay';
  static const appLocalePortuguese = 'appLocalePortuguese';
  static const appLocaleRussian = 'appLocaleRussian';
  static const appLocaleSimplifiedChinese = 'appLocaleSimplifiedChinese';
  static const appLocaleSpanish = 'appLocaleSpanish';
  static const appLocaleThai = 'appLocaleThai';
  static const appLocaleTraditionalChinese = 'appLocaleTraditionalChinese';
  static const appLocaleTraditionalChineseHongKong =
      'appLocaleTraditionalChineseHongKong';
  static const appLocaleTurkish = 'appLocaleTurkish';
  static const appLocaleUkrainian = 'appLocaleUkrainian';
  static const appLocaleVietnamese = 'appLocaleVietnamese';
  static const archivedChatsGroupAssistant = 'archivedChatsGroupAssistant';
  static const audioSearchChatTab = 'audioSearchChatTab';
  static const audioSearchFailed = 'audioSearchFailed';
  static const audioSearchFetchingSource = 'audioSearchFetchingSource';
  static const audioSearchNoResults = 'audioSearchNoResults';
  static const audioSearchPlaceholder = 'audioSearchPlaceholder';
  static const audioSearchSendAudioFailed = 'audioSearchSendAudioFailed';
  static const audioSearchTelegramAudioTitle = 'audioSearchTelegramAudioTitle';
  static const authCodeExpiredRetry = 'authCodeExpiredRetry';
  static const authCodeSent = 'authCodeSent';
  static const authCodeSentByFlashCall = 'authCodeSentByFlashCall';
  static const authCodeSentByPhoneCall = 'authCodeSentByPhoneCall';
  static const authCodeSentBySms = 'authCodeSentBySms';
  static const authCodeSentToTelegramDevices = 'authCodeSentToTelegramDevices';
  static const authInvalidPassword = 'authInvalidPassword';
  static const authInvalidPhoneNumber = 'authInvalidPhoneNumber';
  static const authInvalidVerificationCode = 'authInvalidVerificationCode';
  static const autoDeleteAfterOneDay = 'autoDeleteAfterOneDay';
  static const autoDeleteAfterOneMonth = 'autoDeleteAfterOneMonth';
  static const autoDeleteAfterOneWeek = 'autoDeleteAfterOneWeek';
  static const autoDeleteDescription = 'autoDeleteDescription';
  static const blockByCountrySearchHint = 'blockByCountrySearchHint';
  static const blockByCountryTitle = 'blockByCountryTitle';
  static const businessSettingsAlwaysOpen = 'businessSettingsAlwaysOpen';
  static const businessSettingsChatLink = 'businessSettingsChatLink';
  static const businessSettingsChatLinks = 'businessSettingsChatLinks';
  static const businessSettingsChatLinksEmpty =
      'businessSettingsChatLinksEmpty';
  static const businessSettingsChatLinksSubtitle =
      'businessSettingsChatLinksSubtitle';
  static const businessSettingsDeleteLink = 'businessSettingsDeleteLink';
  static const businessSettingsEmojiStatus = 'businessSettingsEmojiStatus';
  static const businessSettingsEmojiStatusSet =
      'businessSettingsEmojiStatusSet';
  static const businessSettingsEntry = 'businessSettingsEntry';
  static const businessSettingsFriday = 'businessSettingsFriday';
  static const businessSettingsHoursSet = 'businessSettingsHoursSet';
  static const businessSettingsLinkDraft = 'businessSettingsLinkDraft';
  static const businessSettingsLinkDraftHint = 'businessSettingsLinkDraftHint';
  static const businessSettingsLinkTitle = 'businessSettingsLinkTitle';
  static const businessSettingsLinkTitleHint = 'businessSettingsLinkTitleHint';
  static const businessSettingsLocation = 'businessSettingsLocation';
  static const businessSettingsLocationAddressHint =
      'businessSettingsLocationAddressHint';
  static const businessSettingsLocationAddressRequired =
      'businessSettingsLocationAddressRequired';
  static const businessSettingsMonday = 'businessSettingsMonday';
  static const businessSettingsNotSet = 'businessSettingsNotSet';
  static const businessSettingsOpeningHours = 'businessSettingsOpeningHours';
  static const businessSettingsProfile = 'businessSettingsProfile';
  static const businessSettingsRemoveHours = 'businessSettingsRemoveHours';
  static const businessSettingsRemoveLocation =
      'businessSettingsRemoveLocation';
  static const businessSettingsRemoveStartPage =
      'businessSettingsRemoveStartPage';
  static const businessSettingsSaturday = 'businessSettingsSaturday';
  static const businessSettingsSaveFailed = 'businessSettingsSaveFailed';
  static const businessSettingsSetOnMap = 'businessSettingsSetOnMap';
  static const businessSettingsStartPage = 'businessSettingsStartPage';
  static const businessSettingsStartPageMessage =
      'businessSettingsStartPageMessage';
  static const businessSettingsStartPageMessageHint =
      'businessSettingsStartPageMessageHint';
  static const businessSettingsStartPageRequired =
      'businessSettingsStartPageRequired';
  static const businessSettingsStartPageTitle =
      'businessSettingsStartPageTitle';
  static const businessSettingsStartPageTitleHint =
      'businessSettingsStartPageTitleHint';
  static const businessSettingsSummary = 'businessSettingsSummary';
  static const businessSettingsSunday = 'businessSettingsSunday';
  static const businessSettingsThursday = 'businessSettingsThursday';
  static const businessSettingsTimeZone = 'businessSettingsTimeZone';
  static const businessSettingsTitle = 'businessSettingsTitle';
  static const businessSettingsTools = 'businessSettingsTools';
  static const businessSettingsTuesday = 'businessSettingsTuesday';
  static const businessSettingsWednesday = 'businessSettingsWednesday';
  static const callAccept = 'callAccept';
  static const callAlreadyInProgress = 'callAlreadyInProgress';
  static const callCamera = 'callCamera';
  static const callConnecting = 'callConnecting';
  static const callDecline = 'callDecline';
  static const callDisableVideo = 'callDisableVideo';
  static const callEnded = 'callEnded';
  static const callEnableVideo = 'callEnableVideo';
  static const callCameraNotAllowed = 'callCameraNotAllowed';
  static const messageStatusRead = 'messageStatusRead';
  static const messageStatusSent = 'messageStatusSent';
  static const menuServices = 'menuServices';
  static const menuHideApp = 'menuHideApp';
  static const menuHideOthers = 'menuHideOthers';
  static const menuShowAll = 'menuShowAll';
  static const menuShowApp = 'menuShowApp';
  static const menuQuitApp = 'menuQuitApp';
  static const menuEdit = 'menuEdit';
  static const menuUndo = 'menuUndo';
  static const menuRedo = 'menuRedo';
  static const menuCloseWindow = 'menuCloseWindow';
  static const menuCut = 'menuCut';
  static const menuPaste = 'menuPaste';
  static const menuPasteMatchStyle = 'menuPasteMatchStyle';
  static const menuSelectAll = 'menuSelectAll';
  static const menuView = 'menuView';
  static const menuWindow = 'menuWindow';
  static const menuMinimize = 'menuMinimize';
  static const menuZoom = 'menuZoom';
  static const menuBringAllToFront = 'menuBringAllToFront';
  static const menuHelp = 'menuHelp';
  static const callEndToEndEncrypted = 'callEndToEndEncrypted';
  static const callFrontCamera = 'callFrontCamera';
  static const callHangUp = 'callHangUp';
  static const callIncomingCallInvite = 'callIncomingCallInvite';
  static const callMute = 'callMute';
  static const callRearCamera = 'callRearCamera';
  static const callSelectCamera = 'callSelectCamera';
  static const callSpeakerphone = 'callSpeakerphone';
  static const callWaitingForInviteAccept = 'callWaitingForInviteAccept';
  static const callsEmpty = 'callsEmpty';
  static const callsIncoming = 'callsIncoming';
  static const callsLoadFailed = 'callsLoadFailed';
  static const callsOutgoing = 'callsOutgoing';
  static const callsRetry = 'callsRetry';
  static const callsTitle = 'callsTitle';
  static const callsUnavailableOnDesktop = 'callsUnavailableOnDesktop';
  static const callsUnknownConversation = 'callsUnknownConversation';
  static const callShareScreen = 'callShareScreen';
  static const callStopSharingScreen = 'callStopSharingScreen';
  static const callShareScreenFailed = 'callShareScreenFailed';
  static const callMinimize = 'callMinimize';
  static const callShowControls = 'callShowControls';
  static const callRestore = 'callRestore';
  static const callSwitchCamera = 'callSwitchCamera';
  static const remoteAssistTitle = 'remoteAssistTitle';
  static const remoteAssistRequestControl = 'remoteAssistRequestControl';
  static const remoteAssistInvite = 'remoteAssistInvite';
  static const remoteAssistInviteConfirm = 'remoteAssistInviteConfirm';
  static const remoteAssistInviteAction = 'remoteAssistInviteAction';
  static const remoteAssistIncomingControlTitle =
      'remoteAssistIncomingControlTitle';
  static const remoteAssistIncomingControlBody =
      'remoteAssistIncomingControlBody';
  static const remoteAssistIncomingInviteTitle =
      'remoteAssistIncomingInviteTitle';
  static const remoteAssistIncomingInviteBody =
      'remoteAssistIncomingInviteBody';
  static const remoteAssistAllow = 'remoteAssistAllow';
  static const remoteAssistAllowInput = 'remoteAssistAllowInput';
  static const remoteAssistAlwaysAllow = 'remoteAssistAlwaysAllow';
  static const remoteAssistAlwaysAllowNote = 'remoteAssistAlwaysAllowNote';
  static const remoteAssistPassword = 'remoteAssistPassword';
  static const remoteAssistPasswordRepeat = 'remoteAssistPasswordRepeat';
  static const remoteAssistPasswordTooShort = 'remoteAssistPasswordTooShort';
  static const remoteAssistPasswordMismatch = 'remoteAssistPasswordMismatch';
  static const remoteAssistPasswordSaveFailed =
      'remoteAssistPasswordSaveFailed';
  static const remoteAssistWaiting = 'remoteAssistWaiting';
  static const remoteAssistEnterPassword = 'remoteAssistEnterPassword';
  static const remoteAssistConnect = 'remoteAssistConnect';
  static const remoteAssistWrongPassword = 'remoteAssistWrongPassword';
  static const remoteAssistPasswordLocked = 'remoteAssistPasswordLocked';
  static const remoteAssistStarting = 'remoteAssistStarting';
  static const remoteAssistNeedsScreenPermission =
      'remoteAssistNeedsScreenPermission';
  static const remoteAssistNeedsInputPermission =
      'remoteAssistNeedsInputPermission';
  static const remoteAssistSystemAsks = 'remoteAssistSystemAsks';
  static const remoteAssistOpenSettings = 'remoteAssistOpenSettings';
  static const remoteAssistControllingYou = 'remoteAssistControllingYou';
  static const remoteAssistWatchingYou = 'remoteAssistWatchingYou';
  static const remoteAssistPauseControl = 'remoteAssistPauseControl';
  static const remoteAssistResumeControl = 'remoteAssistResumeControl';
  static const remoteAssistStop = 'remoteAssistStop';
  static const remoteAssistControlPaused = 'remoteAssistControlPaused';
  static const remoteAssistFailedRefused = 'remoteAssistFailedRefused';
  static const remoteAssistFailedBusy = 'remoteAssistFailedBusy';
  static const remoteAssistFailedNoAnswer = 'remoteAssistFailedNoAnswer';
  static const remoteAssistFailedPeerUnsupported =
      'remoteAssistFailedPeerUnsupported';
  static const remoteAssistFailedPeerPermission =
      'remoteAssistFailedPeerPermission';
  static const remoteAssistFailedInterrupted = 'remoteAssistFailedInterrupted';
  static const remoteAssistUnavailable = 'remoteAssistUnavailable';
  static const remoteAssistContactsNote = 'remoteAssistContactsNote';
  static const remoteAssistContactsEmpty = 'remoteAssistContactsEmpty';
  static const remoteAssistAnswerWhenAway = 'remoteAssistAnswerWhenAway';
  static const remoteAssistAnswerWhenAwayNote =
      'remoteAssistAnswerWhenAwayNote';
  static const remoteAssistChangePassword = 'remoteAssistChangePassword';
  static const remoteAssistChangePasswordFailed =
      'remoteAssistChangePasswordFailed';
  static const remoteAssistRemoveContact = 'remoteAssistRemoveContact';
  static const remoteAssistRemoveConfirm = 'remoteAssistRemoveConfirm';
  static const remoteAssistLocked = 'remoteAssistLocked';
  static const channelsFileAttachment = 'channelsFileAttachment';
  static const channelsFilterUnmuted = 'channelsFilterUnmuted';
  static const channelsLoading = 'channelsLoading';
  static const channelsNoTopicChannels = 'channelsNoTopicChannels';
  static const chatActionChoosingContact = 'chatActionChoosingContact';
  static const chatActionChoosingLocation = 'chatActionChoosingLocation';
  static const chatActionChoosingSticker = 'chatActionChoosingSticker';
  static const chatActionPlayingGame = 'chatActionPlayingGame';
  static const chatActionRecordingVideo = 'chatActionRecordingVideo';
  static const chatActionRecordingVideoNote = 'chatActionRecordingVideoNote';
  static const chatActionRecordingVoice = 'chatActionRecordingVoice';
  static const chatActionUploadingFile = 'chatActionUploadingFile';
  static const chatActionUploadingPhoto = 'chatActionUploadingPhoto';
  static const chatActionUploadingVideo = 'chatActionUploadingVideo';
  static const chatActionUploadingVideoNote = 'chatActionUploadingVideoNote';
  static const chatActionUploadingVoice = 'chatActionUploadingVoice';
  static const chatActionWatchingAnimations = 'chatActionWatchingAnimations';
  static const chatAdminAnonymous = 'chatAdminAnonymous';
  static const chatAdminDeleteMessages = 'chatAdminDeleteMessages';
  static const chatAdminManageChannel = 'chatAdminManageChannel';
  static const chatAdminManageChat = 'chatAdminManageChat';
  static const chatAdminManageLiveStreams = 'chatAdminManageLiveStreams';
  static const chatAdminManageVideoChats = 'chatAdminManageVideoChats';
  static const chatAdminPermissionChangeInfoChannel =
      'chatAdminPermissionChangeInfoChannel';
  static const chatAdminPermissionChangeInfoGroup =
      'chatAdminPermissionChangeInfoGroup';
  static const chatAdminPermissionDeleteMessagesOfOthers =
      'chatAdminPermissionDeleteMessagesOfOthers';
  static const chatAdminPermissionDeleteStories =
      'chatAdminPermissionDeleteStories';
  static const chatAdminPermissionEditMessages =
      'chatAdminPermissionEditMessages';
  static const chatAdminPermissionEditMessagesOfOthers =
      'chatAdminPermissionEditMessagesOfOthers';
  static const chatAdminPermissionEditStories =
      'chatAdminPermissionEditStories';
  static const chatAdminPermissionManageDirectMessages =
      'chatAdminPermissionManageDirectMessages';
  static const chatAdminPermissionManageTags = 'chatAdminPermissionManageTags';
  static const chatAdminPermissionPostMessages =
      'chatAdminPermissionPostMessages';
  static const chatAdminPermissionPostStories =
      'chatAdminPermissionPostStories';
  static const chatAdminPromoteMembers = 'chatAdminPromoteMembers';
  static const chatAdminRestrictMembers = 'chatAdminRestrictMembers';
  static const chatAdminSendWelcomeMessages = 'chatAdminSendWelcomeMessages';
  static const chatAdminsOnlyPosting = 'chatAdminsOnlyPosting';
  static const chatAllMembersMuted = 'chatAllMembersMuted';
  static const chatAndOthersCount = 'chatAndOthersCount';
  static const chatAutoDeleteCountdown = 'chatAutoDeleteCountdown';
  static const chatBlockUserConfirm = 'chatBlockUserConfirm';
  static const chatBlockUserDone = 'chatBlockUserDone';
  static const chatBlockUserFailed = 'chatBlockUserFailed';
  static const chatBlockUserMessage = 'chatBlockUserMessage';
  static const chatBlockUserTitle = 'chatBlockUserTitle';
  static const chatButtonUnsupported = 'chatButtonUnsupported';
  static const chatCannotSendMessages = 'chatCannotSendMessages';
  static const chatContactCallsOnly = 'chatContactCallsOnly';
  static const chatContextPaneHide = 'chatContextPaneHide';
  static const chatContextPaneShow = 'chatContextPaneShow';
  static const chatFirstContactNotContact = 'chatFirstContactNotContact';
  static const chatFirstContactNotOfficial = 'chatFirstContactNotOfficial';
  static const chatFirstContactOfficial = 'chatFirstContactOfficial';
  static const chatFirstContactPhoneCountry = 'chatFirstContactPhoneCountry';
  static const chatFirstContactRegistration = 'chatFirstContactRegistration';
  static const chatDelete = 'chatDelete';
  static const chatDeleteActionsDone = 'chatDeleteActionsDone';
  static const chatDeleteActionsFailed = 'chatDeleteActionsFailed';
  static const chatDeleteAllMembersDescription =
      'chatDeleteAllMembersDescription';
  static const chatDeleteBothSidesDescription =
      'chatDeleteBothSidesDescription';
  static const chatDeleteFinalQuestion = 'chatDeleteFinalQuestion';
  static const chatDeleteFinalWarning = 'chatDeleteFinalWarning';
  static const chatDeleteForAllMembers = 'chatDeleteForAllMembers';
  static const chatDeleteForBothSides = 'chatDeleteForBothSides';
  static const chatDeleteForMe = 'chatDeleteForMe';
  static const chatDeleteForMeDescription = 'chatDeleteForMeDescription';
  static const chatDeleteMessagesQuestion = 'chatDeleteMessagesQuestion';
  static const chatDeleteOptionBlockSender = 'chatDeleteOptionBlockSender';
  static const chatDeleteOptionDeleteAllFromSender =
      'chatDeleteOptionDeleteAllFromSender';
  static const chatDeleteOptionDeleteMessage = 'chatDeleteOptionDeleteMessage';
  static const chatDeleteOptionReportSpam = 'chatDeleteOptionReportSpam';
  static const chatDeleteScopeGroupDescription =
      'chatDeleteScopeGroupDescription';
  static const chatDeleteScopePrivateDescription =
      'chatDeleteScopePrivateDescription';
  static const chatDeleteSelectedMessagesConfirmation =
      'chatDeleteSelectedMessagesConfirmation';
  static const chatDeleteSingleMessageQuestion =
      'chatDeleteSingleMessageQuestion';
  static const chatDeleteUnavailable = 'chatDeleteUnavailable';
  static const chatDeletedAccountName = 'chatDeletedAccountName';
  static const chatEditMessageTitle = 'chatEditMessageTitle';
  static const chatEditPlainText = 'chatEditPlainText';
  static const chatForwardedToName = 'chatForwardedToName';
  static const chatForwardFailed = 'chatForwardFailed';
  static const chatForwardPending = 'chatForwardPending';
  static const chatForwardPendingCount = 'chatForwardPendingCount';
  static const chatForwardPendingMore = 'chatForwardPendingMore';
  static const chatForwardOptionsTitle = 'chatForwardOptionsTitle';
  static const chatForwardChangeRecipient = 'chatForwardChangeRecipient';
  static const chatForwardProtected = 'chatForwardProtected';
  static const chatForwardRemoveCaption = 'chatForwardRemoveCaption';
  static const chatForwardRemoveSender = 'chatForwardRemoveSender';
  static const chatReplyInAnotherChatTitle = 'chatReplyInAnotherChatTitle';
  static const chatForwardRenderMarkdown = 'chatForwardRenderMarkdown';
  static const chatForwardRenderMarkdownPremium =
      'chatForwardRenderMarkdownPremium';
  static const chatForwardToTitle = 'chatForwardToTitle';
  static const chatGoToMessage = 'chatGoToMessage';
  static const chatGoToMessageHint = 'chatGoToMessageHint';
  static const chatInfoAlbum = 'chatInfoAlbum';
  static const chatInfoAutoDeleteMessages = 'chatInfoAutoDeleteMessages';
  static const chatInfoAutoDeleteOff = 'chatInfoAutoDeleteOff';
  static const chatInfoAutoDeleteOneDay = 'chatInfoAutoDeleteOneDay';
  static const chatInfoAutoDeleteOneMonth = 'chatInfoAutoDeleteOneMonth';
  static const chatInfoAutoDeleteSevenDays = 'chatInfoAutoDeleteSevenDays';
  static const chatInfoChatFolders = 'chatInfoChatFolders';
  static const chatInfoClear = 'chatInfoClear';
  static const chatInfoClearHistory = 'chatInfoClearHistory';
  static const chatInfoClearHistoryDescription =
      'chatInfoClearHistoryDescription';
  static const chatInfoClearHistoryFinalQuestion =
      'chatInfoClearHistoryFinalQuestion';
  static const chatInfoClearHistoryIrreversibleWarning =
      'chatInfoClearHistoryIrreversibleWarning';
  static const chatInfoClearHistoryQuestion = 'chatInfoClearHistoryQuestion';
  static const chatInfoConfirmAgain = 'chatInfoConfirmAgain';
  static const chatInfoConfirmClearHistory = 'chatInfoConfirmClearHistory';
  static const chatInfoCreate = 'chatInfoCreate';
  static const chatInfoCreateFolderFailed = 'chatInfoCreateFolderFailed';
  static const chatInfoCreateFolderTitle = 'chatInfoCreateFolderTitle';
  static const chatInfoDisableExplicitFolderWarning =
      'chatInfoDisableExplicitFolderWarning';
  static const chatInfoFolderName = 'chatInfoFolderName';
  static const chatInfoFolderNameLabel = 'chatInfoFolderNameLabel';
  static const chatInfoGroupAlbum = 'chatInfoGroupAlbum';
  static const chatInfoGroupApps = 'chatInfoGroupApps';
  static const chatInfoChannelChat = 'chatInfoChannelChat';
  static const chatInfoChannelAlbum = 'chatInfoChannelAlbum';
  static const chatInfoChannelAnnouncement = 'chatInfoChannelAnnouncement';
  static const chatInfoChannelAnnouncementEmpty =
      'chatInfoChannelAnnouncementEmpty';
  static const chatInfoChannelApps = 'chatInfoChannelApps';
  static const chatInfoChannelFiles = 'chatInfoChannelFiles';
  static const chatInfoChannelRemark = 'chatInfoChannelRemark';
  static const chatInfoChannelVideos = 'chatInfoChannelVideos';
  static const chatInfoGroupChat = 'chatInfoGroupChat';
  static const chatInfoGroupFiles = 'chatInfoGroupFiles';
  static const chatInfoGroupId = 'chatInfoGroupId';
  static const chatInfoGroupAnnouncement = 'chatInfoGroupAnnouncement';
  static const chatInfoGroupAnnouncementEmpty =
      'chatInfoGroupAnnouncementEmpty';
  static const chatInfoGroupRemark = 'chatInfoGroupRemark';
  static const chatInfoGroupRemarkEmpty = 'chatInfoGroupRemarkEmpty';
  static const chatInfoGroupRemarkHint = 'chatInfoGroupRemarkHint';
  static const chatInfoGroupRemarkLocalOnly = 'chatInfoGroupRemarkLocalOnly';
  static const chatInfoGroupMembers = 'chatInfoGroupMembers';
  static const chatInfoGroupVideos = 'chatInfoGroupVideos';
  static const chatInfoLeaveGroup = 'chatInfoLeaveGroup';
  static const chatInfoLoadFoldersFailed = 'chatInfoLoadFoldersFailed';
  static const chatInfoManageChannel = 'chatInfoManageChannel';
  static const chatInfoManageGroup = 'chatInfoManageGroup';
  static const chatInfoMoveToGroupAssistant = 'chatInfoMoveToGroupAssistant';
  static const chatInfoNewFolder = 'chatInfoNewFolder';
  static const chatInfoNoFolders = 'chatInfoNoFolders';
  static const chatInfoNotSearchable = 'chatInfoNotSearchable';
  static const chatInfoPin = 'chatInfoPin';
  static const chatInfoPinChat = 'chatInfoPinChat';
  static const chatInfoPinFailed = 'chatInfoPinFailed';
  static const chatInfoPinFailedWithReason = 'chatInfoPinFailedWithReason';
  static const chatInfoPinLimit = 'chatInfoPinLimit';
  static const chatInfoPinLimitReachedError = 'chatInfoPinLimitReachedError';
  static const chatInfoPinnedHighlights = 'chatInfoPinnedHighlights';
  static const chatPinAlsoFor = 'chatPinAlsoFor';
  static const chatPinDialogMessage = 'chatPinDialogMessage';
  static const chatPinDialogTitle = 'chatPinDialogTitle';
  static const chatPinNotifyMembers = 'chatPinNotifyMembers';
  static const chatInfoRemove = 'chatInfoRemove';
  static const chatInfoSearchHistory = 'chatInfoSearchHistory';
  static const chatInfoTitle = 'chatInfoTitle';
  static const chatInlineSwitchButtonUnsupported =
      'chatInlineSwitchButtonUnsupported';
  static const chatJoinChannel = 'chatJoinChannel';
  static const chatJoinDeclined = 'chatJoinDeclined';
  static const chatJoinGroup = 'chatJoinGroup';
  static const chatJoinGuardBotApprovalRequired =
      'chatJoinGuardBotApprovalRequired';
  static const chatJoinRequestPending = 'chatJoinRequestPending';
  static const chatJoinRequestSent = 'chatJoinRequestSent';
  static const chatLeaveAndDeleteDescription = 'chatLeaveAndDeleteDescription';
  static const chatLeaveHistoryCleanupFailed = 'chatLeaveHistoryCleanupFailed';
  static const chatLeaveHistoryCleanupFailedChannel =
      'chatLeaveHistoryCleanupFailedChannel';
  static const chatLinkedChannel = 'chatLinkedChannel';
  static const chatListAddFriendOrGroup = 'chatListAddFriendOrGroup';
  static const chatListBlockedPlaceholder = 'chatListBlockedPlaceholder';
  static const chatListChannelName = 'chatListChannelName';
  static const chatListCreateChannel = 'chatListCreateChannel';
  static const chatListCreateChannelFailed = 'chatListCreateChannelFailed';
  static const chatListCreateGroup = 'chatListCreateGroup';
  static const chatListDeleteChatQuestion = 'chatListDeleteChatQuestion';
  static const chatListLeaveAndDeleteGroupConfirmation =
      'chatListLeaveAndDeleteGroupConfirmation';
  static const chatListLocalPinEnabled = 'chatListLocalPinEnabled';
  static const chatListLocalPinLimitReached = 'chatListLocalPinLimitReached';
  static const chatListMarkUnread = 'chatListMarkUnread';
  static const chatListMarkAllRead = 'chatListMarkAllRead';
  static const chatListSelectAll = 'chatListSelectAll';
  static const chatListSelectedCountValue1 = 'chatListSelectedCountValue1';
  static const desktopChatOpenSeparate = 'desktopChatOpenSeparate';
  static const desktopChatWindowUnavailable = 'desktopChatWindowUnavailable';
  static const desktopWindowClose = 'desktopWindowClose';
  static const desktopWindowMaximizeRestore = 'desktopWindowMaximizeRestore';
  static const desktopWindowMinimize = 'desktopWindowMinimize';
  static const chatListNoChats = 'chatListNoChats';
  static const chatListScanQrCode = 'chatListScanQrCode';
  static const chatListAddToFolder = 'chatListAddToFolder';
  static const chatListBlockUser = 'chatListBlockUser';
  static const chatListBlockUserDescription = 'chatListBlockUserDescription';
  static const chatListBlockUserDone = 'chatListBlockUserDone';
  static const chatListRemoveFromFolder = 'chatListRemoveFromFolder';
  static const chatListArchive = 'chatListArchive';
  static const chatListUnarchive = 'chatListUnarchive';
  static const chatListUnpin = 'chatListUnpin';
  static const chatLoadingTopics = 'chatLoadingTopics';
  static const chatMediaDelete = 'chatMediaDelete';
  static const chatMediaReplace = 'chatMediaReplace';
  static const chatMeLabel = 'chatMeLabel';
  static const chatMemberCount = 'chatMemberCount';
  static const chatMembersAdministratorsTitle =
      'chatMembersAdministratorsTitle';
  static const chatMembersAdminPermissions = 'chatMembersAdminPermissions';
  static const chatMembersAdminSave = 'chatMembersAdminSave';
  static const chatMembersDemote = 'chatMembersDemote';
  static const chatMembersDemoteConfirmation = 'chatMembersDemoteConfirmation';
  static const chatMembersNoResults = 'chatMembersNoResults';
  static const chatMembersPromote = 'chatMembersPromote';
  static const chatMembersPromoteFirst = 'chatMembersPromoteFirst';
  static const chatMembersRemoveFailedPermission =
      'chatMembersRemoveFailedPermission';
  static const chatMembersRemoveMemberConfirmation =
      'chatMembersRemoveMemberConfirmation';
  static const chatMembersRemoveMemberConfirmationChannel =
      'chatMembersRemoveMemberConfirmationChannel';
  static const chatMembersRemoveMemberTitle = 'chatMembersRemoveMemberTitle';
  static const chatMembersRestrict = 'chatMembersRestrict';
  static const chatMembersRestrictApply = 'chatMembersRestrictApply';
  static const chatMembersRestrictDuration = 'chatMembersRestrictDuration';
  static const chatMembersRestrictFailed = 'chatMembersRestrictFailed';
  static const chatMembersRestrictForever = 'chatMembersRestrictForever';
  static const chatMembersRestrictTitle = 'chatMembersRestrictTitle';
  static const chatMembersSearchHint = 'chatMembersSearchHint';
  static const chatMembersSetTitle = 'chatMembersSetTitle';
  static const chatMembersTitleWithCount = 'chatMembersTitleWithCount';
  static const chatMembersUnrestrict = 'chatMembersUnrestrict';
  static const chatMembersUpdateFailed = 'chatMembersUpdateFailed';
  static const chatMenu = 'chatMenu';
  static const chatMessageInputPlaceholder = 'chatMessageInputPlaceholder';
  static const chatMessageRequired = 'chatMessageRequired';
  static const chatMessagesForwardedCount = 'chatMessagesForwardedCount';
  static const chatMessagesSavedCount = 'chatMessagesSavedCount';
  static const chatMoreActionsUnsupported = 'chatMoreActionsUnsupported';
  static const chatMute = 'chatMute';
  static const chatMuteFor1Hour = 'chatMuteFor1Hour';
  static const chatMuteFor2Days = 'chatMuteFor2Days';
  static const chatMuteFor8Hours = 'chatMuteFor8Hours';
  static const chatMuteForever = 'chatMuteForever';
  static const chatNewMessagesCount = 'chatNewMessagesCount';
  static const chatNewMessagesDivider = 'chatNewMessagesDivider';
  static const chatUnreadMessagesCount = 'chatUnreadMessagesCount';
  static const chatNoTopics = 'chatNoTopics';
  static const chatPeopleDoingAction = 'chatPeopleDoingAction';
  static const chatPeopleTyping = 'chatPeopleTyping';
  static const chatPickerChooseChat = 'chatPickerChooseChat';
  static const chatReactionReportAction = 'chatReactionReportAction';
  static const chatReactionReportFailed = 'chatReactionReportFailed';
  static const chatReactionReportMessage = 'chatReactionReportMessage';
  static const chatReactionReportSent = 'chatReactionReportSent';
  static const chatReactionReportTitle = 'chatReactionReportTitle';
  static const chatReactionUsersCount = 'chatReactionUsersCount';
  static const chatReactionUsersLoadFailed = 'chatReactionUsersLoadFailed';
  static const chatReactionUsersRetry = 'chatReactionUsersRetry';
  static const chatReportConfirm = 'chatReportConfirm';
  static const chatReportFailed = 'chatReportFailed';
  static const chatReportSent = 'chatReportSent';
  static const chatReportTitle = 'chatReportTitle';
  static const chatRequestToJoin = 'chatRequestToJoin';
  static const chatRestrictedAcknowledge = 'chatRestrictedAcknowledge';
  static const chatRestrictedLeaveFailed = 'chatRestrictedLeaveFailed';
  static const chatRestrictedTelegramTosMessage =
      'chatRestrictedTelegramTosMessage';
  static const chatRestrictedTelegramTosMessageChannel =
      'chatRestrictedTelegramTosMessageChannel';
  static const chatUnavailableMessage = 'chatUnavailableMessage';
  static const chatRestrictedTitle = 'chatRestrictedTitle';
  static const chatSendFailedBlocked = 'chatSendFailedBlocked';
  static const chatSendFailedGeneric = 'chatSendFailedGeneric';
  static const chatSendFailedInsufficientStars =
      'chatSendFailedInsufficientStars';
  static const chatSendFailedMutualContact = 'chatSendFailedMutualContact';
  static const chatSendFailedPaid = 'chatSendFailedPaid';
  static const chatSendFailedPaidCount = 'chatSendFailedPaidCount';
  static const chatSendFailedPermission = 'chatSendFailedPermission';
  static const chatSendFailedPremium = 'chatSendFailedPremium';
  static const chatSendFailedPrivacy = 'chatSendFailedPrivacy';
  static const chatSendFailedRateLimited = 'chatSendFailedRateLimited';
  static const chatSendFailedTitle = 'chatSendFailedTitle';
  static const chatSendFailedUnavailable = 'chatSendFailedUnavailable';
  static const chatSavedToFolder = 'chatSavedToFolder';
  static const chatSavedToPhotos = 'chatSavedToPhotos';
  static const chatSavedToSavedMessages = 'chatSavedToSavedMessages';
  static const chatSaveFailed = 'chatSaveFailed';
  static const chatSaveFolderAccessFailed = 'chatSaveFolderAccessFailed';
  static const chatSaveNotEnoughDiskSpace = 'chatSaveNotEnoughDiskSpace';
  static const chatSaveToFolderFailed = 'chatSaveToFolderFailed';
  static const chatSaveToPhotosFailed = 'chatSaveToPhotosFailed';
  static const chatSaveToPhotosPermissionDenied =
      'chatSaveToPhotosPermissionDenied';
  static const chatSavingToPhotos = 'chatSavingToPhotos';
  static const chatSearchAllResults = 'chatSearchAllResults';
  static const chatSearchHistoryTitle = 'chatSearchHistoryTitle';
  static const chatSearchInThisChat = 'chatSearchInThisChat';
  static const chatSearchMatchCounter = 'chatSearchMatchCounter';
  static const chatSearchMessagePlaceholder = 'chatSearchMessagePlaceholder';
  static const chatSearchMessageResultLabel = 'chatSearchMessageResultLabel';
  static const chatSearchNewerMatch = 'chatSearchNewerMatch';
  static const chatSearchNoMessagesFound = 'chatSearchNoMessagesFound';
  static const chatSearchNoMessagesAtDate = 'chatSearchNoMessagesAtDate';
  static const chatSearchDateJumpFailed = 'chatSearchDateJumpFailed';
  static const chatSearchJumpToDate = 'chatSearchJumpToDate';
  static const chatSearchOlderMatch = 'chatSearchOlderMatch';
  static const chatSearchResultCount = 'chatSearchResultCount';
  static const chatSearchSearching = 'chatSearchSearching';
  static const chatSearchTokenFrom = 'chatSearchTokenFrom';
  static const chatSearchTokenHint = 'chatSearchTokenHint';
  static const chatSelectedMessagesCount = 'chatSelectedMessagesCount';
  static const chatSelectUntilHere = 'chatSelectUntilHere';
  static const chatsSearchBots = 'chatsSearchBots';
  static const chatsSearchNoResults = 'chatsSearchNoResults';
  static const chatsSearchPlaceholder = 'chatsSearchPlaceholder';
  static const chatsSearchPublicGroupsAndChannels =
      'chatsSearchPublicGroupsAndChannels';
  static const desktopSearchAll = 'desktopSearchAll';
  static const desktopSearchClear = 'desktopSearchClear';
  static const desktopSearchScopeIn = 'desktopSearchScopeIn';
  static const desktopSearchScopePlaceholder = 'desktopSearchScopePlaceholder';
  static const desktopSearchScopeRemove = 'desktopSearchScopeRemove';
  static const chatStickerAddSuccess = 'chatStickerAddSuccess';
  static const chatStickerPacksAddAll = 'chatStickerPacksAddAll';
  static const chatStickerPacksAddCount = 'chatStickerPacksAddCount';
  static const chatStickerPacksAdded = 'chatStickerPacksAdded';
  static const chatStickerPacksAddedCount = 'chatStickerPacksAddedCount';
  static const chatStickerPacksEmptyEmoji = 'chatStickerPacksEmptyEmoji';
  static const chatStickerPacksEmptyStickers = 'chatStickerPacksEmptyStickers';
  static const chatStickerPacksFilterHint = 'chatStickerPacksFilterHint';
  static const chatStickerPacksFinderTitle = 'chatStickerPacksFinderTitle';
  static const chatStickerPacksLoadingMore = 'chatStickerPacksLoadingMore';
  static const chatStickerPacksNoMatches = 'chatStickerPacksNoMatches';
  static const chatStickerPacksNoOlder = 'chatStickerPacksNoOlder';
  static const chatStickerPacksNoneFound = 'chatStickerPacksNoneFound';
  static const chatStickerPacksNotAdded = 'chatStickerPacksNotAdded';
  static const chatStickerPacksPauseScan = 'chatStickerPacksPauseScan';
  static const chatStickerPacksResumeScan = 'chatStickerPacksResumeScan';
  static const chatStickerPacksScanned = 'chatStickerPacksScanned';
  static const chatStickerPacksScannedGlobal = 'chatStickerPacksScannedGlobal';
  static const chatStickerPacksSortName = 'chatStickerPacksSortName';
  static const chatStickerPacksSortRecent = 'chatStickerPacksSortRecent';
  static const chatStickerPacksSortSize = 'chatStickerPacksSortSize';
  static const chatStickerPacksSortUsage = 'chatStickerPacksSortUsage';
  static const chatStickerPacksStats = 'chatStickerPacksStats';
  static const chatStickerPacksTabEmoji = 'chatStickerPacksTabEmoji';
  static const chatStickerPacksTabStickers = 'chatStickerPacksTabStickers';
  static const chatStickerPacksTitle = 'chatStickerPacksTitle';
  static const chatThemeApply = 'chatThemeApply';
  static const chatThemeChanged = 'chatThemeChanged';
  static const chatThemeChoose = 'chatThemeChoose';
  static const chatThemeSaveFailed = 'chatThemeSaveFailed';
  static const chatThemeTitle = 'chatThemeTitle';
  static const chatToBeginning = 'chatToBeginning';
  static const chatTodoSetFailed = 'chatTodoSetFailed';
  static const chatTodoSetSuccess = 'chatTodoSetSuccess';
  static const chatTodoUnsetFailed = 'chatTodoUnsetFailed';
  static const chatTodoUnsetSuccess = 'chatTodoUnsetSuccess';
  static const chatTranslationShowOriginal = 'chatTranslationShowOriginal';
  static const chatTranslationTranslateTo = 'chatTranslationTranslateTo';
  static const chatTranslateFailed = 'chatTranslateFailed';
  static const chatTyping = 'chatTyping';
  static const chatUnmute = 'chatUnmute';
  static const chatUserDoingAction = 'chatUserDoingAction';
  static const chatUserFallbackName = 'chatUserFallbackName';
  static const chatUserBoostedChannel = 'chatUserBoostedChannel';
  static const chatUserBoostedGroup = 'chatUserBoostedGroup';
  static const chatUserLeftChannel = 'chatUserLeftChannel';
  static const chatUserLeftGroup = 'chatUserLeftGroup';
  static const chatUsersJoinedChannel = 'chatUsersJoinedChannel';
  static const chatUsersJoinedGroup = 'chatUsersJoinedGroup';
  static const chatUserTyping = 'chatUserTyping';
  static const chatVideoPlaceholder = 'chatVideoPlaceholder';
  static const chatViewAsMoments = 'chatViewAsMoments';
  static const chatWallpaperApply = 'chatWallpaperApply';
  static const chatWallpaperApplyForBoth = 'chatWallpaperApplyForBoth';
  static const chatWallpaperApplyForMe = 'chatWallpaperApplyForMe';
  static const chatWallpaperBlur = 'chatWallpaperBlur';
  static const chatWallpaperBoostLevel = 'chatWallpaperBoostLevel';
  static const chatWallpaperBoostRequired = 'chatWallpaperBoostRequired';
  static const chatWallpaperChanged = 'chatWallpaperChanged';
  static const chatWallpaperChoose = 'chatWallpaperChoose';
  static const chatWallpaperColor = 'chatWallpaperColor';
  static const chatWallpaperColorTitle = 'chatWallpaperColorTitle';
  static const chatWallpaperCurrentTheme = 'chatWallpaperCurrentTheme';
  static const chatWallpaperDefault = 'chatWallpaperDefault';
  static const chatWallpaperGlobalPreview = 'chatWallpaperGlobalPreview';
  static const chatWallpaperGlobalTitle = 'chatWallpaperGlobalTitle';
  static const chatWallpaperGradient = 'chatWallpaperGradient';
  static const chatWallpaperIntensity = 'chatWallpaperIntensity';
  static const chatWallpaperMotion = 'chatWallpaperMotion';
  static const chatWallpaperNoTheme = 'chatWallpaperNoTheme';
  static const chatWallpaperPattern = 'chatWallpaperPattern';
  static const chatWallpaperPhoto = 'chatWallpaperPhoto';
  static const chatWallpaperPickFailed = 'chatWallpaperPickFailed';
  static const chatWallpaperPreviewIncoming = 'chatWallpaperPreviewIncoming';
  static const chatWallpaperPreviewOutgoing = 'chatWallpaperPreviewOutgoing';
  static const chatWallpaperSaveFailed = 'chatWallpaperSaveFailed';
  static const chatWallpaperSearch = 'chatWallpaperSearch';
  static const chatWallpaperSearchEmpty = 'chatWallpaperSearchEmpty';
  static const chatWallpaperSearchFailed = 'chatWallpaperSearchFailed';
  static const chatWallpaperSearchHint = 'chatWallpaperSearchHint';
  static const chatWallpaperSearchPowered = 'chatWallpaperSearchPowered';
  static const chatWallpaperSearchTitle = 'chatWallpaperSearchTitle';
  static const chatWallpaperSectionCommunity = 'chatWallpaperSectionCommunity';
  static const chatWallpaperSectionCustomize = 'chatWallpaperSectionCustomize';
  static const chatWallpaperSectionOfficial = 'chatWallpaperSectionOfficial';
  static const chatWallpaperSectionPatterns = 'chatWallpaperSectionPatterns';
  static const chatWallpaperSectionSaved = 'chatWallpaperSectionSaved';
  static const chatWallpaperTelegramCurrent = 'chatWallpaperTelegramCurrent';
  static const chatWallpaperTelegramThemes = 'chatWallpaperTelegramThemes';
  static const chatWallpaperThemesShared = 'chatWallpaperThemesShared';
  static const chatWallpaperThemesSharedWithChat =
      'chatWallpaperThemesSharedWithChat';
  static const chatWallpaperTitle = 'chatWallpaperTitle';
  static const chatYouAreMuted = 'chatYouAreMuted';
  static const chatYouAreMutedDaysClock = 'chatYouAreMutedDaysClock';
  static const chatYouAreMutedRemaining = 'chatYouAreMutedRemaining';
  static const chatYouWereRemovedFromChannel = 'chatYouWereRemovedFromChannel';
  static const chatYouWereRemovedFromGroup = 'chatYouWereRemovedFromGroup';
  static const checklistComposerAddTask = 'checklistComposerAddTask';
  static const checklistComposerNewChecklistTitle =
      'checklistComposerNewChecklistTitle';
  static const checklistComposerPremiumLimitHint =
      'checklistComposerPremiumLimitHint';
  static const checklistComposerTaskLabel = 'checklistComposerTaskLabel';
  static const checklistComposerTitleLabel = 'checklistComposerTitleLabel';
  static const cloudThemeApply = 'cloudThemeApply';
  static const cloudThemeLoadFailed = 'cloudThemeLoadFailed';
  static const cloudThemeOfficialDescription = 'cloudThemeOfficialDescription';
  static const cloudThemePreviewTitle = 'cloudThemePreviewTitle';
  static const communityChatAddedService = 'communityChatAddedService';
  static const communityChatAddedByService = 'communityChatAddedByService';
  static const communityChatAddedByChannelService =
      'communityChatAddedByChannelService';
  static const communityChatCount = 'communityChatCount';
  static const communityChatRemovedService = 'communityChatRemovedService';
  static const communityChatRemovedByService = 'communityChatRemovedByService';
  static const communityChatRemovedByChannelService =
      'communityChatRemovedByChannelService';
  static const communityChatsYouAreIn = 'communityChatsYouAreIn';
  static const communityChatsYouCanView = 'communityChatsYouCanView';
  static const communityEditAction = 'communityEditAction';
  static const communityEditChangePhoto = 'communityEditChangePhoto';
  static const communityEditChangePhotoHint = 'communityEditChangePhotoHint';
  static const communityEditNameLabel = 'communityEditNameLabel';
  static const communityEditNameTitle = 'communityEditNameTitle';
  static const communityEditPhotoSaveFailed = 'communityEditPhotoSaveFailed';
  static const communityEditPhotoUpdated = 'communityEditPhotoUpdated';
  static const communityEditSaveFailed = 'communityEditSaveFailed';
  static const communityEditSection = 'communityEditSection';
  static const communityEditTitle = 'communityEditTitle';
  static const communityEditUnsupported = 'communityEditUnsupported';
  static const communityNoChats = 'communityNoChats';
  static const communityShowAsOneChat = 'communityShowAsOneChat';
  static const communityShowAsOneChatDescription =
      'communityShowAsOneChatDescription';
  static const communityTitle = 'communityTitle';
  static const communityViewAction = 'communityViewAction';
  static const commonUiDraftBadge = 'commonUiDraftBadge';
  static const commonUiGroupOwner = 'commonUiGroupOwner';
  static const commonUiMentionedBySomeoneBadge =
      'commonUiMentionedBySomeoneBadge';
  static const commonUiMentionMeBadge = 'commonUiMentionMeBadge';
  static const commonUiNewFileBadge = 'commonUiNewFileBadge';
  static const composerAnimatedEmojiPreview = 'composerAnimatedEmojiPreview';
  static const composerAudio = 'composerAudio';
  static const composerCamera = 'composerCamera';
  static const composerEmoji = 'composerEmoji';
  static const composerChecklist = 'composerChecklist';
  static const composerClipboardNoImage = 'composerClipboardNoImage';
  static const composerEditInRichText = 'composerEditInRichText';
  static const composerFilePreview = 'composerFilePreview';
  static const composerFormat = 'composerFormat';
  static const composerFormatApply = 'composerFormatApply';
  static const composerFormatCodeBlock = 'composerFormatCodeBlock';
  static const composerFormatLink = 'composerFormatLink';
  static const composerFormatLinkPlaceholder = 'composerFormatLinkPlaceholder';
  static const composerFormatMonospace = 'composerFormatMonospace';
  static const composerGifSendFailed = 'composerGifSendFailed';
  static const composerGroupVideoCall = 'composerGroupVideoCall';
  static const composerGroupVoiceCall = 'composerGroupVoiceCall';
  static const composerHoldToTalk = 'composerHoldToTalk';
  static const composerDesktopVoiceHoldSpace = 'composerDesktopVoiceHoldSpace';
  static const composerDesktopVoiceRelease = 'composerDesktopVoiceRelease';
  static const composerRecordingDiscard = 'composerRecordingDiscard';
  static const composerRecordingFailed = 'composerRecordingFailed';
  static const composerRecordingFinishing = 'composerRecordingFinishing';
  static const composerRecordingPreparing = 'composerRecordingPreparing';
  static const composerRecordingLocked = 'composerRecordingLocked';
  static const composerRecordingPaused = 'composerRecordingPaused';
  static const composerRecordingReleasePreview =
      'composerRecordingReleasePreview';
  static const composerRecordingSendFailed = 'composerRecordingSendFailed';
  static const composerRecordingStop = 'composerRecordingStop';
  static const composerRecordingResume = 'composerRecordingResume';
  static const composerRecordingTrimStart = 'composerRecordingTrimStart';
  static const composerRecordingTrimEnd = 'composerRecordingTrimEnd';
  static const composerVoiceCaptionPlaceholder =
      'composerVoiceCaptionPlaceholder';
  static const composerAttachmentWaiting = 'composerAttachmentWaiting';
  static const composerCaptionTooLong = 'composerCaptionTooLong';
  static const composerImage = 'composerImage';
  static const composerImagePreview = 'composerImagePreview';
  static const composerScreenshot = 'composerScreenshot';
  static const composerMediaSelectionLimit = 'composerMediaSelectionLimit';
  static const composerLoadingEmoji = 'composerLoadingEmoji';
  static const composerLoadingGifs = 'composerLoadingGifs';
  static const composerLocation = 'composerLocation';
  static const composerLocationPreview = 'composerLocationPreview';
  static const composerLongMessageRichTextPrompt =
      'composerLongMessageRichTextPrompt';
  static const composerLongMessageTitle = 'composerLongMessageTitle';
  static const composerMarkdownSupportHint = 'composerMarkdownSupportHint';
  static const composerLinkPreviewTitle = 'composerLinkPreviewTitle';
  static const composerLinkPreviewAbove = 'composerLinkPreviewAbove';
  static const composerLinkPreviewBelow = 'composerLinkPreviewBelow';
  static const composerLinkPreviewOff = 'composerLinkPreviewOff';
  static const composerLinkPreviewEnable = 'composerLinkPreviewEnable';
  static const composerLinkPreviewDisable = 'composerLinkPreviewDisable';
  static const composerLinkPreviewOptionsSubtitle =
      'composerLinkPreviewOptionsSubtitle';
  static const composerLinkPreviewOptionDone = 'composerLinkPreviewOptionDone';
  static const composerReplyToName = 'composerReplyToName';
  static const composerReplyToQuoteName = 'composerReplyToQuoteName';
  static const composerReplyToExternalName = 'composerReplyToExternalName';
  static const composerReplyOptionsTitle = 'composerReplyOptionsTitle';
  static const composerReplyOptionsSubtitle = 'composerReplyOptionsSubtitle';
  static const composerReplyOptionsUpdateTitle =
      'composerReplyOptionsUpdateTitle';
  static const composerReplyOptionsUpdateSubtitle =
      'composerReplyOptionsUpdateSubtitle';
  static const composerReplyOptionQuote = 'composerReplyOptionQuote';
  static const composerReplyOptionAnotherChat =
      'composerReplyOptionAnotherChat';
  static const composerReplyOptionClearQuote = 'composerReplyOptionClearQuote';
  static const composerReplyOptionApply = 'composerReplyOptionApply';
  static const composerReplyOptionCancel = 'composerReplyOptionCancel';
  static const composerReplyOptionsHint = 'composerReplyOptionsHint';
  static const composerReplyTapHint = 'composerReplyTapHint';
  static const composerMessageExceedsRichTextLimit =
      'composerMessageExceedsRichTextLimit';
  static const composerMicrophonePermissionRequired =
      'composerMicrophonePermissionRequired';
  static const composerMicrophonePermissionSettings =
      'composerMicrophonePermissionSettings';
  static const composerNoEmoji = 'composerNoEmoji';
  static const composerNoGifs = 'composerNoGifs';
  static const composerOpenAttachmentFailed = 'composerOpenAttachmentFailed';
  static const composerOpenMenu = 'composerOpenMenu';
  static const composerCloseMenu = 'composerCloseMenu';
  static const composerMoreActions = 'composerMoreActions';
  static const composerShowKeyboard = 'composerShowKeyboard';
  static const composerPaidMessageCost = 'composerPaidMessageCost';
  static const composerPastedImageReadFailed = 'composerPastedImageReadFailed';
  static const composerPoll = 'composerPoll';
  static const composerReleaseFingerToCancel = 'composerReleaseFingerToCancel';
  static const composerReleaseToSendSlideToCancel =
      'composerReleaseToSendSlideToCancel';
  static const composerRichText = 'composerRichText';
  static const composerRichTextMessageTitle = 'composerRichTextMessageTitle';
  static const composerRichTextSendFailed = 'composerRichTextSendFailed';
  static const composerSend = 'composerSend';
  static const composerSendAsFile = 'composerSendAsFile';
  static const composerSendAsFileDescription = 'composerSendAsFileDescription';
  static const composerSendAsRichText = 'composerSendAsRichText';
  static const composerSendPaidMessageQuestion =
      'composerSendPaidMessageQuestion';
  static const composerStickers = 'composerStickers';
  static const composerVideoCall = 'composerVideoCall';
  static const composerVoiceCall = 'composerVoiceCall';
  static const composerVoicePreview = 'composerVoicePreview';
  static const confirmCancel = 'confirmCancel';
  static const confirmContinue = 'confirmContinue';
  static const confirmOk = 'confirmOk';
  static const contactsFriends = 'contactsFriends';
  static const contactsLoading = 'contactsLoading';
  static const contactsNoBots = 'contactsNoBots';
  static const contactsNoChannels = 'contactsNoChannels';
  static const contactsNoContacts = 'contactsNoContacts';
  static const contactsNoGroupChats = 'contactsNoGroupChats';
  static const contentSizeChatList = 'contentSizeChatList';
  static const contentSizeConversation = 'contentSizeConversation';
  static const contentSizeCustom = 'contentSizeCustom';
  static const contentSizeCustomSemantic = 'contentSizeCustomSemantic';
  static const contentSizeExplanation = 'contentSizeExplanation';
  static const contentSizeExtraLarge = 'contentSizeExtraLarge';
  static const contentSizeLarge = 'contentSizeLarge';
  static const contentSizeLargest = 'contentSizeLargest';
  static const contentSizePageValue = 'contentSizePageValue';
  static const contentSizePercent = 'contentSizePercent';
  static const contentSizePresetSemantic = 'contentSizePresetSemantic';
  static const contentSizePreview = 'contentSizePreview';
  static const contentSizePreviewIncoming = 'contentSizePreviewIncoming';
  static const contentSizePreviewLine1 = 'contentSizePreviewLine1';
  static const contentSizePreviewLine2 = 'contentSizePreviewLine2';
  static const contentSizePreviewLine3 = 'contentSizePreviewLine3';
  static const contentSizePreviewName1 = 'contentSizePreviewName1';
  static const contentSizePreviewName2 = 'contentSizePreviewName2';
  static const contentSizePreviewName3 = 'contentSizePreviewName3';
  static const contentSizePreviewOutgoing = 'contentSizePreviewOutgoing';
  static const contentSizeSaveFailed = 'contentSizeSaveFailed';
  static const contentSizeSmall = 'contentSizeSmall';
  static const contentSizeStandard = 'contentSizeStandard';
  static const contentSizeTitle = 'contentSizeTitle';
  static const contentSizeValue = 'contentSizeValue';
  static const contentSizeVeryLarge = 'contentSizeVeryLarge';
  static const countryAC = 'countryAC';
  static const countryAG = 'countryAG';
  static const countryAI = 'countryAI';
  static const countryAS = 'countryAS';
  static const countryAW = 'countryAW';
  static const countryAX = 'countryAX';
  static const countryBB = 'countryBB';
  static const countryBI = 'countryBI';
  static const countryBL = 'countryBL';
  static const countryBM = 'countryBM';
  static const countryBQ = 'countryBQ';
  static const countryBS = 'countryBS';
  static const countryCC = 'countryCC';
  static const countryCF = 'countryCF';
  static const countryCK = 'countryCK';
  static const countryCV = 'countryCV';
  static const countryCW = 'countryCW';
  static const countryCX = 'countryCX';
  static const countryDJ = 'countryDJ';
  static const countryDM = 'countryDM';
  static const countryDO = 'countryDO';
  static const countryEH = 'countryEH';
  static const countryER = 'countryER';
  static const countryFK = 'countryFK';
  static const countryFM = 'countryFM';
  static const countryFO = 'countryFO';
  static const countryGD = 'countryGD';
  static const countryGF = 'countryGF';
  static const countryGG = 'countryGG';
  static const countryGI = 'countryGI';
  static const countryGL = 'countryGL';
  static const countryGM = 'countryGM';
  static const countryGP = 'countryGP';
  static const countryGQ = 'countryGQ';
  static const countryGU = 'countryGU';
  static const countryGW = 'countryGW';
  static const countryIM = 'countryIM';
  static const countryIO = 'countryIO';
  static const countryJE = 'countryJE';
  static const countryJM = 'countryJM';
  static const countryKI = 'countryKI';
  static const countryKM = 'countryKM';
  static const countryKN = 'countryKN';
  static const countryKY = 'countryKY';
  static const countryLC = 'countryLC';
  static const countryLR = 'countryLR';
  static const countryLS = 'countryLS';
  static const countryMF = 'countryMF';
  static const countryMH = 'countryMH';
  static const countryMP = 'countryMP';
  static const countryMQ = 'countryMQ';
  static const countryMS = 'countryMS';
  static const countryNC = 'countryNC';
  static const countryNF = 'countryNF';
  static const countryNR = 'countryNR';
  static const countryNU = 'countryNU';
  static const countryPF = 'countryPF';
  static const countryPM = 'countryPM';
  static const countryPR = 'countryPR';
  static const countryPW = 'countryPW';
  static const countryRE = 'countryRE';
  static const countrySC = 'countrySC';
  static const countrySH = 'countrySH';
  static const countrySJ = 'countrySJ';
  static const countrySL = 'countrySL';
  static const countryST = 'countryST';
  static const countrySX = 'countrySX';
  static const countrySZ = 'countrySZ';
  static const countryTA = 'countryTA';
  static const countryTC = 'countryTC';
  static const countryTK = 'countryTK';
  static const countryTT = 'countryTT';
  static const countryTV = 'countryTV';
  static const countryVA = 'countryVA';
  static const countryVC = 'countryVC';
  static const countryVG = 'countryVG';
  static const countryVI = 'countryVI';
  static const countryWF = 'countryWF';
  static const countryYT = 'countryYT';
  static const countryAD = 'countryAD';
  static const countryAE = 'countryAE';
  static const countryAF = 'countryAF';
  static const countryAL = 'countryAL';
  static const countryAM = 'countryAM';
  static const countryAO = 'countryAO';
  static const countryAR = 'countryAR';
  static const countryAT = 'countryAT';
  static const countryAU = 'countryAU';
  static const countryAZ = 'countryAZ';
  static const countryBA = 'countryBA';
  static const countryBD = 'countryBD';
  static const countryBE = 'countryBE';
  static const countryBF = 'countryBF';
  static const countryBG = 'countryBG';
  static const countryBH = 'countryBH';
  static const countryBJ = 'countryBJ';
  static const countryBN = 'countryBN';
  static const countryBO = 'countryBO';
  static const countryBR = 'countryBR';
  static const countryBT = 'countryBT';
  static const countryBW = 'countryBW';
  static const countryBY = 'countryBY';
  static const countryBZ = 'countryBZ';
  static const countryCA = 'countryCA';
  static const countryCD = 'countryCD';
  static const countryCG = 'countryCG';
  static const countryCH = 'countryCH';
  static const countryCI = 'countryCI';
  static const countryCL = 'countryCL';
  static const countryCM = 'countryCM';
  static const countryCN = 'countryCN';
  static const countryCO = 'countryCO';
  static const countryCR = 'countryCR';
  static const countryCU = 'countryCU';
  static const countryCY = 'countryCY';
  static const countryCZ = 'countryCZ';
  static const countryDE = 'countryDE';
  static const countryDK = 'countryDK';
  static const countryDZ = 'countryDZ';
  static const countryEC = 'countryEC';
  static const countryEE = 'countryEE';
  static const countryEG = 'countryEG';
  static const countryES = 'countryES';
  static const countryET = 'countryET';
  static const countryFI = 'countryFI';
  static const countryFJ = 'countryFJ';
  static const countryFR = 'countryFR';
  static const countryGA = 'countryGA';
  static const countryGB = 'countryGB';
  static const countryGE = 'countryGE';
  static const countryGH = 'countryGH';
  static const countryGN = 'countryGN';
  static const countryGR = 'countryGR';
  static const countryGT = 'countryGT';
  static const countryGY = 'countryGY';
  static const countryHK = 'countryHK';
  static const countryHN = 'countryHN';
  static const countryHR = 'countryHR';
  static const countryHT = 'countryHT';
  static const countryHU = 'countryHU';
  static const countryID = 'countryID';
  static const countryIE = 'countryIE';
  static const countryIL = 'countryIL';
  static const countryIN = 'countryIN';
  static const countryIQ = 'countryIQ';
  static const countryIR = 'countryIR';
  static const countryIS = 'countryIS';
  static const countryIT = 'countryIT';
  static const countryJO = 'countryJO';
  static const countryJP = 'countryJP';
  static const countryKE = 'countryKE';
  static const countryKG = 'countryKG';
  static const countryKH = 'countryKH';
  static const countryKP = 'countryKP';
  static const countryKR = 'countryKR';
  static const countryKW = 'countryKW';
  static const countryKZ = 'countryKZ';
  static const countryLA = 'countryLA';
  static const countryLB = 'countryLB';
  static const countryLI = 'countryLI';
  static const countryLK = 'countryLK';
  static const countryLT = 'countryLT';
  static const countryLU = 'countryLU';
  static const countryLV = 'countryLV';
  static const countryLY = 'countryLY';
  static const countryMA = 'countryMA';
  static const countryMC = 'countryMC';
  static const countryMD = 'countryMD';
  static const countryME = 'countryME';
  static const countryMG = 'countryMG';
  static const countryMK = 'countryMK';
  static const countryML = 'countryML';
  static const countryMM = 'countryMM';
  static const countryMN = 'countryMN';
  static const countryMO = 'countryMO';
  static const countryMR = 'countryMR';
  static const countryMT = 'countryMT';
  static const countryMU = 'countryMU';
  static const countryMV = 'countryMV';
  static const countryMW = 'countryMW';
  static const countryMX = 'countryMX';
  static const countryMY = 'countryMY';
  static const countryMZ = 'countryMZ';
  static const countryNA = 'countryNA';
  static const countryNE = 'countryNE';
  static const countryNG = 'countryNG';
  static const countryNI = 'countryNI';
  static const countryNL = 'countryNL';
  static const countryNO = 'countryNO';
  static const countryNP = 'countryNP';
  static const countryNZ = 'countryNZ';
  static const countryOM = 'countryOM';
  static const countryPA = 'countryPA';
  static const countryPE = 'countryPE';
  static const countryPG = 'countryPG';
  static const countryPH = 'countryPH';
  static const countryPickerCancel = 'countryPickerCancel';
  static const countryPickerSearchPlaceholder =
      'countryPickerSearchPlaceholder';
  static const countryPickerSelectCountryOrRegion =
      'countryPickerSelectCountryOrRegion';
  static const countryPK = 'countryPK';
  static const countryPL = 'countryPL';
  static const countryPS = 'countryPS';
  static const countryPT = 'countryPT';
  static const countryPY = 'countryPY';
  static const countryQA = 'countryQA';
  static const countryRO = 'countryRO';
  static const countryRS = 'countryRS';
  static const countryRU = 'countryRU';
  static const countryRW = 'countryRW';
  static const countrySA = 'countrySA';
  static const countrySB = 'countrySB';
  static const countrySD = 'countrySD';
  static const countrySE = 'countrySE';
  static const countrySG = 'countrySG';
  static const countrySI = 'countrySI';
  static const countrySK = 'countrySK';
  static const countrySM = 'countrySM';
  static const countrySN = 'countrySN';
  static const countrySO = 'countrySO';
  static const countrySR = 'countrySR';
  static const countrySS = 'countrySS';
  static const countrySV = 'countrySV';
  static const countrySY = 'countrySY';
  static const countryTD = 'countryTD';
  static const countryTG = 'countryTG';
  static const countryTH = 'countryTH';
  static const countryTJ = 'countryTJ';
  static const countryTL = 'countryTL';
  static const countryTM = 'countryTM';
  static const countryTN = 'countryTN';
  static const countryTO = 'countryTO';
  static const countryTR = 'countryTR';
  static const countryTW = 'countryTW';
  static const countryTZ = 'countryTZ';
  static const countryUA = 'countryUA';
  static const countryUG = 'countryUG';
  static const countryUS = 'countryUS';
  static const countryUY = 'countryUY';
  static const countryUZ = 'countryUZ';
  static const countryVE = 'countryVE';
  static const countryVN = 'countryVN';
  static const countryVU = 'countryVU';
  static const countryWS = 'countryWS';
  static const countryXK = 'countryXK';
  static const countryYE = 'countryYE';
  static const countryZA = 'countryZA';
  static const countryZM = 'countryZM';
  static const countryZW = 'countryZW';
  static const createGroupFailed = 'createGroupFailed';
  static const createGroupOptionalLabel = 'createGroupOptionalLabel';
  static const createGroupStartGroupChat = 'createGroupStartGroupChat';
  static const developerModePiPBoundsOverlay = 'developerModePiPBoundsOverlay';
  static const developerModePiPBoundsOverlayDescription =
      'developerModePiPBoundsOverlayDescription';
  static const developerPerformanceFrameWork = 'developerPerformanceFrameWork';
  static const developerPerformanceImageCache =
      'developerPerformanceImageCache';
  static const developerPerformanceProcessMemory =
      'developerPerformanceProcessMemory';
  static const developerPerformanceProfiler = 'developerPerformanceProfiler';
  static const developerPerformanceProfilerDescription =
      'developerPerformanceProfilerDescription';
  static const developerPerformanceResetSamples =
      'developerPerformanceResetSamples';
  static const developerPerformanceSlowFrames =
      'developerPerformanceSlowFrames';
  static const developerPerformanceTrimCaches =
      'developerPerformanceTrimCaches';
  static const developerPerformanceWaitingForFrames =
      'developerPerformanceWaitingForFrames';
  static const developerModeTitle = 'developerModeTitle';
  static const developerModeUnlocked = 'developerModeUnlocked';
  static const editProfileAddPhoto = 'editProfileAddPhoto';
  static const editProfileAnimatedAvatar = 'editProfileAnimatedAvatar';
  static const editProfileAnimatedAvatarDescription =
      'editProfileAnimatedAvatarDescription';
  static const editProfileAnimatedAvatarPremiumRequired =
      'editProfileAnimatedAvatarPremiumRequired';
  static const editProfileAvatarUpdated = 'editProfileAvatarUpdated';
  static const editProfileAvatarUpdateFailed = 'editProfileAvatarUpdateFailed';
  static const editProfileBio = 'editProfileBio';
  static const editProfileBioPlaceholder = 'editProfileBioPlaceholder';
  static const editProfileBirthDay = 'editProfileBirthDay';
  static const editProfileBirthYear = 'editProfileBirthYear';
  static const editProfileChangeAvatar = 'editProfileChangeAvatar';
  static const editProfileChangeBio = 'editProfileChangeBio';
  static const editProfileChangeName = 'editProfileChangeName';
  static const editProfileChangeUsername = 'editProfileChangeUsername';
  static const editProfileChooseAvatarType = 'editProfileChooseAvatarType';
  static const editProfileClearBirthday = 'editProfileClearBirthday';
  static const editProfileDefault = 'editProfileDefault';
  static const editProfileInvalidAvatarFile = 'editProfileInvalidAvatarFile';
  static const editProfileLastName = 'editProfileLastName';
  static const editProfileNameColor = 'editProfileNameColor';
  static const editProfileNameColorDescription =
      'editProfileNameColorDescription';
  static const editProfileNoBirthYear = 'editProfileNoBirthYear';
  static const editProfileNotBound = 'editProfileNotBound';
  static const editProfilePhone = 'editProfilePhone';
  static const editProfilePhotoCurrent = 'editProfilePhotoCurrent';
  static const editProfilePhotoPublic = 'editProfilePhotoPublic';
  static const editProfileProfileColor = 'editProfileProfileColor';
  static const editProfileProfileColorDescription =
      'editProfileProfileColorDescription';
  static const editProfileProfileIcon = 'editProfileProfileIcon';
  static const editProfileProfileIconEmpty = 'editProfileProfileIconEmpty';
  static const editProfileSaveFailed = 'editProfileSaveFailed';
  static const editProfileSectionAbout = 'editProfileSectionAbout';
  static const editProfileSectionAccount = 'editProfileSectionAccount';
  static const editProfileSectionAppearance = 'editProfileSectionAppearance';
  static const editProfileSectionName = 'editProfileSectionName';
  static const editProfileSetUsername = 'editProfileSetUsername';
  static const editProfileStaticAvatar = 'editProfileStaticAvatar';
  static const editProfileStaticAvatarDescription =
      'editProfileStaticAvatarDescription';
  static const editProfileTapToFillBio = 'editProfileTapToFillBio';
  static const editProfileTapToSet = 'editProfileTapToSet';
  static const editProfileTitle = 'editProfileTitle';
  static const editProfileUsername = 'editProfileUsername';
  static const editProfileUsernameUnavailable =
      'editProfileUsernameUnavailable';
  static const editProfileUsernameUnsetHandle =
      'editProfileUsernameUnsetHandle';
  static const emojiCategoryActivitiesAndSports =
      'emojiCategoryActivitiesAndSports';
  static const emojiCategoryAnimalsAndNature = 'emojiCategoryAnimalsAndNature';
  static const emojiCategoryFoodAndDrink = 'emojiCategoryFoodAndDrink';
  static const emojiCategoryObjects = 'emojiCategoryObjects';
  static const emojiCategoryPeopleAndBody = 'emojiCategoryPeopleAndBody';
  static const emojiCategorySmileysAndEmotion =
      'emojiCategorySmileysAndEmotion';
  static const emojiCategorySymbols = 'emojiCategorySymbols';
  static const emojiCategoryTravelAndPlaces = 'emojiCategoryTravelAndPlaces';
  static const emojiFontCatalogSystemDefault = 'emojiFontCatalogSystemDefault';
  static const emojiFontDeleteFailed = 'emojiFontDeleteFailed';
  static const emojiFontDownloaded = 'emojiFontDownloaded';
  static const emojiFontNotDownloaded = 'emojiFontNotDownloaded';
  static const emojiPanelPreview = 'emojiPanelPreview';
  static const emojiPreviewFaceWithTearsOfJoy =
      'emojiPreviewFaceWithTearsOfJoy';
  static const emojiRecentsSection = 'emojiRecentsSection';
  static const emojiStatusClear = 'emojiStatusClear';
  static const emojiStatusNoAvailableStatuses =
      'emojiStatusNoAvailableStatuses';
  static const emojiStatusNoAvailableStatusesPremiumRequired =
      'emojiStatusNoAvailableStatusesPremiumRequired';
  static const emojiStatusSetRequiresPremiumFailed =
      'emojiStatusSetRequiresPremiumFailed';
  static const emojiStatusSetTitle = 'emojiStatusSetTitle';
  static const featureChatFolders = 'featureChatFolders';
  static const featureHidePlaylistFolder = 'featureHidePlaylistFolder';
  static const featureHidePlaylistFolderHint = 'featureHidePlaylistFolderHint';
  static const featureLiquidGlassBottomBar = 'featureLiquidGlassBottomBar';
  static const featureLiquidGlassBottomBarHint =
      'featureLiquidGlassBottomBarHint';
  static const featureHideBottomBar = 'featureHideBottomBar';
  static const featureHideBottomBarHint = 'featureHideBottomBarHint';
  static const featureBottomTabs = 'featureBottomTabs';
  static const featureCommunitiesEnabled = 'featureCommunitiesEnabled';
  static const featureDisableSafetyNotice = 'featureDisableSafetyNotice';
  static const featureSafety = 'featureSafety';
  static const featureTitle = 'featureTitle';
  static const fileDetailApkInstallGranted = 'fileDetailApkInstallGranted';
  static const fileDetailApkInstallMessage = 'fileDetailApkInstallMessage';
  static const fileDetailApkInstallOpenSettings =
      'fileDetailApkInstallOpenSettings';
  static const fileDetailApkInstallTitle = 'fileDetailApkInstallTitle';
  static const fileDetailDownloadProgress = 'fileDetailDownloadProgress';
  static const fileDetailNoAppCanOpenFile = 'fileDetailNoAppCanOpenFile';
  static const fileDetailOpen = 'fileDetailOpen';
  static const gallerySendLiveAsVideo = 'gallerySendLiveAsVideo';
  static const gallerySendOriginal = 'gallerySendOriginal';
  static const generalAutoDownloadDisabled = 'generalAutoDownloadDisabled';
  static const generalAutoDownloadFailed = 'generalAutoDownloadFailed';
  static const generalAutoDownloadHighResImages =
      'generalAutoDownloadHighResImages';
  static const generalAutoDownloadMedia = 'generalAutoDownloadMedia';
  static const generalAutoDownloadMobileData = 'generalAutoDownloadMobileData';
  static const generalAutoDownloadWifi = 'generalAutoDownloadWifi';
  static const generalAdvancedAutomaticDownload =
      'generalAdvancedAutomaticDownload';
  static const generalCacheSize = 'generalCacheSize';
  static const generalClearCache = 'generalClearCache';
  static const generalClearingCache = 'generalClearingCache';
  static const generalDetailedStorageUsage = 'generalDetailedStorageUsage';
  static const generalDownloads = 'generalDownloads';
  static const generalNetworkUsage = 'generalNetworkUsage';
  static const generalOpenChatAtLatestMessage =
      'generalOpenChatAtLatestMessage';
  static const generalRepeatPreserveSender = 'generalRepeatPreserveSender';
  static const generalFixLinkPreviews = 'generalFixLinkPreviews';
  static const generalFixLinkPreviewsHint = 'generalFixLinkPreviewsHint';
  static const generalForwardRichMarkdown = 'generalForwardRichMarkdown';
  static const generalForwardRichMarkdownHint =
      'generalForwardRichMarkdownHint';
  static const generalPanguSpacing = 'generalPanguSpacing';
  static const generalPanguSpacingNote = 'generalPanguSpacingNote';
  static const generalPanguOnReceive = 'generalPanguOnReceive';
  static const generalPanguOnSend = 'generalPanguOnSend';
  static const generalPanguOnEdit = 'generalPanguOnEdit';
  static const generalKeepChatContextPaneClosed =
      'generalKeepChatContextPaneClosed';
  static const generalKeepChatContextPaneClosedHint =
      'generalKeepChatContextPaneClosedHint';
  static const generalMediaMetadata = 'generalMediaMetadata';
  static const generalMediaMetadataHint = 'generalMediaMetadataHint';
  static const generalWideChannelPosts = 'generalWideChannelPosts';
  static const generalWideChannelPostsHint = 'generalWideChannelPostsHint';
  static const generalSaveCapturedPhotos = 'generalSaveCapturedPhotos';
  static const generalSaveCapturedPhotosHint = 'generalSaveCapturedPhotosHint';
  static const generalSystemPhotoPicker = 'generalSystemPhotoPicker';
  static const generalSystemPhotoPickerHint = 'generalSystemPhotoPickerHint';
  static const pickerSystemPicker = 'pickerSystemPicker';
  static const generalSendMessageWithEnter = 'generalSendMessageWithEnter';
  static const generalShowSavedMessagesIdentity =
      'generalShowSavedMessagesIdentity';
  static const generalStorage = 'generalStorage';
  static const generalTitle = 'generalTitle';
  static const globalThemeColors = 'globalThemeColors';
  static const globalThemeColorsFrom = 'globalThemeColorsFrom';
  static const globalThemeCommunity = 'globalThemeCommunity';
  static const globalThemeCommunityEmpty = 'globalThemeCommunityEmpty';
  static const globalThemeCustomize = 'globalThemeCustomize';
  static const globalThemeDay = 'globalThemeDay';
  static const globalThemeDefault = 'globalThemeDefault';
  static const globalThemeDescription = 'globalThemeDescription';
  static const globalThemeImport = 'globalThemeImport';
  static const globalThemeInstalled = 'globalThemeInstalled';
  static const globalThemeLoading = 'globalThemeLoading';
  static const globalThemeNight = 'globalThemeNight';
  static const globalThemeOfficial = 'globalThemeOfficial';
  static const globalThemePreview = 'globalThemePreview';
  static const globalThemeReset = 'globalThemeReset';
  static const globalThemeSwitchModeAction = 'globalThemeSwitchModeAction';
  static const globalThemeSwitchToDark = 'globalThemeSwitchToDark';
  static const globalThemeSwitchToLight = 'globalThemeSwitchToLight';
  static const globalThemeWallpaperApply = 'globalThemeWallpaperApply';
  static const globalThemeWallpaperKeep = 'globalThemeWallpaperKeep';
  static const globalThemeWallpaperPrompt = 'globalThemeWallpaperPrompt';
  static const globalThemeTitle = 'globalThemeTitle';
  static const globalThemeUseForUi = 'globalThemeUseForUi';
  static const globalThemeUseForUiDescription =
      'globalThemeUseForUiDescription';
  static const globalWallpaperTitle = 'globalWallpaperTitle';
  static const groupAdminAddPhoto = 'groupAdminAddPhoto';
  static const groupAdminAdvancedTitle = 'groupAdminAdvancedTitle';
  static const groupAdminAggressiveAntiSpam = 'groupAdminAggressiveAntiSpam';
  static const groupAdminAutomaticTranslation =
      'groupAdminAutomaticTranslation';
  static const groupAdminAvailableReactions = 'groupAdminAvailableReactions';
  static const groupAdminChangePhoto = 'groupAdminChangePhoto';
  static const groupAdminCommunitySection = 'groupAdminCommunitySection';
  static const groupAdminDescription = 'groupAdminDescription';
  static const groupAdminDescriptionHint = 'groupAdminDescriptionHint';
  static const groupAdminDiscussionGroup = 'groupAdminDiscussionGroup';
  static const groupAdminErrorAntiSpam = 'groupAdminErrorAntiSpam';
  static const groupAdminErrorDescription = 'groupAdminErrorDescription';
  static const groupAdminErrorForum = 'groupAdminErrorForum';
  static const groupAdminErrorHistory = 'groupAdminErrorHistory';
  static const groupAdminErrorLoad = 'groupAdminErrorLoad';
  static const groupAdminErrorMemberVisibility =
      'groupAdminErrorMemberVisibility';
  static const groupAdminErrorPhoto = 'groupAdminErrorPhoto';
  static const groupAdminErrorPhotoEmpty = 'groupAdminErrorPhotoEmpty';
  static const groupAdminErrorPhotoRemove = 'groupAdminErrorPhotoRemove';
  static const groupAdminErrorProtection = 'groupAdminErrorProtection';
  static const groupAdminErrorSenderProfiles = 'groupAdminErrorSenderProfiles';
  static const groupAdminErrorSignatures = 'groupAdminErrorSignatures';
  static const groupAdminErrorSlowMode = 'groupAdminErrorSlowMode';
  static const groupAdminErrorTopicLayout = 'groupAdminErrorTopicLayout';
  static const groupAdminErrorTranslation = 'groupAdminErrorTranslation';
  static const groupAdminHideMembers = 'groupAdminHideMembers';
  static const groupAdminHistoryForNewMembers =
      'groupAdminHistoryForNewMembers';
  static const groupAdminHour = 'groupAdminHour';
  static const groupAdminLinked = 'groupAdminLinked';
  static const groupAdminMinute = 'groupAdminMinute';
  static const groupAdminMinutes = 'groupAdminMinutes';
  static const groupAdminMessagesSection = 'groupAdminMessagesSection';
  static const groupAdminNotLinked = 'groupAdminNotLinked';
  static const groupAdminNotSet = 'groupAdminNotSet';
  static const groupAdminOff = 'groupAdminOff';
  static const groupAdminProfileSection = 'groupAdminProfileSection';
  static const groupAdminProtectContent = 'groupAdminProtectContent';
  static const groupAdminRefresh = 'groupAdminRefresh';
  static const groupAdminRemovePhoto = 'groupAdminRemovePhoto';
  static const groupAdminRemovePhotoConfirm = 'groupAdminRemovePhotoConfirm';
  static const groupAdminShowSenderProfiles = 'groupAdminShowSenderProfiles';
  static const groupAdminSignMessages = 'groupAdminSignMessages';
  static const groupAdminSlowMode = 'groupAdminSlowMode';
  static const groupAdminAllReactions = 'groupAdminAllReactions';
  static const groupAdminReactionCount = 'groupAdminReactionCount';
  static const groupAdminSeconds = 'groupAdminSeconds';
  static const groupAdminTopicTabs = 'groupAdminTopicTabs';
  static const groupAdminTopics = 'groupAdminTopics';
  static const groupAppearanceBoostLevel = 'groupAppearanceBoostLevel';
  static const groupAppearanceDescription = 'groupAppearanceDescription';
  static const groupAppearanceEmojiPack = 'groupAppearanceEmojiPack';
  static const groupAppearanceEmojiStatus = 'groupAppearanceEmojiStatus';
  static const groupAppearanceNone = 'groupAppearanceNone';
  static const groupAppearanceProfileIcon = 'groupAppearanceProfileIcon';
  static const groupAppearanceStickers = 'groupAppearanceStickers';
  static const groupAppearanceTitle = 'groupAppearanceTitle';
  static const groupAppearanceWallpaper = 'groupAppearanceWallpaper';
  static const groupManagementAdminApprovalRequired =
      'groupManagementAdminApprovalRequired';
  static const groupManagementBasicSection = 'groupManagementBasicSection';
  static const groupManagementDeleteChannel = 'groupManagementDeleteChannel';
  static const groupManagementDeleteGroup = 'groupManagementDeleteGroup';
  static const groupManagementEditable = 'groupManagementEditable';
  static const groupManagementEditFailed = 'groupManagementEditFailed';
  static const groupManagementGroupName = 'groupManagementGroupName';
  static const groupManagementInviteLinkQr = 'groupManagementInviteLinkQr';
  static const groupManagementJoinBeforePosting =
      'groupManagementJoinBeforePosting';
  static const groupManagementJoinSection = 'groupManagementJoinSection';
  static const groupManagementJoinSectionChannel =
      'groupManagementJoinSectionChannel';
  static const groupManagementLoadFailed = 'groupManagementLoadFailed';
  static const groupManagementLoadFailedChannel =
      'groupManagementLoadFailedChannel';
  static const groupManagementLogAdmin = 'groupManagementLogAdmin';
  static const groupManagementLogApprovedJoinRequest =
      'groupManagementLogApprovedJoinRequest';
  static const groupManagementLogApprovedJoinRequestChannel =
      'groupManagementLogApprovedJoinRequestChannel';
  static const groupManagementLogChangedAdmin =
      'groupManagementLogChangedAdmin';
  static const groupManagementLogChangedChannelDescription =
      'groupManagementLogChangedChannelDescription';
  static const groupManagementLogChangedChannelName =
      'groupManagementLogChangedChannelName';
  static const groupManagementLogChangedChannelPhoto =
      'groupManagementLogChangedChannelPhoto';
  static const groupManagementLogChangedGroupDescription =
      'groupManagementLogChangedGroupDescription';
  static const groupManagementLogChangedGroupName =
      'groupManagementLogChangedGroupName';
  static const groupManagementLogChangedGroupPhoto =
      'groupManagementLogChangedGroupPhoto';
  static const groupManagementLogChangedLinkedChat =
      'groupManagementLogChangedLinkedChat';
  static const groupManagementLogChangedMemberPermissions =
      'groupManagementLogChangedMemberPermissions';
  static const groupManagementLogChangedPostingPermissions =
      'groupManagementLogChangedPostingPermissions';
  static const groupManagementLogChangedPublicUsername =
      'groupManagementLogChangedPublicUsername';
  static const groupManagementLogChangedSlowMode =
      'groupManagementLogChangedSlowMode';
  static const groupManagementLogCreatedTopic =
      'groupManagementLogCreatedTopic';
  static const groupManagementLogClosedTopic = 'groupManagementLogClosedTopic';
  static const groupManagementLogReopenedTopic =
      'groupManagementLogReopenedTopic';
  static const groupManagementLogDeletedInviteLink =
      'groupManagementLogDeletedInviteLink';
  static const groupManagementLogDeletedMessage =
      'groupManagementLogDeletedMessage';
  static const groupManagementLogDeletedTopic =
      'groupManagementLogDeletedTopic';
  static const groupManagementLogEditedInviteLink =
      'groupManagementLogEditedInviteLink';
  static const groupManagementLogEditedMessage =
      'groupManagementLogEditedMessage';
  static const groupManagementLogEditedTopic = 'groupManagementLogEditedTopic';
  static const groupManagementLogEmpty = 'groupManagementLogEmpty';
  static const groupManagementLogEndedLiveStream =
      'groupManagementLogEndedLiveStream';
  static const groupManagementLogEndedVideoChat =
      'groupManagementLogEndedVideoChat';
  static const groupManagementLogGenericAdminAction =
      'groupManagementLogGenericAdminAction';
  static const groupManagementLogInvitedMember =
      'groupManagementLogInvitedMember';
  static const groupManagementLogJoinedByInviteLink =
      'groupManagementLogJoinedByInviteLink';
  static const groupManagementLogJoinedGroup = 'groupManagementLogJoinedGroup';
  static const groupManagementLogLeftChannel = 'groupManagementLogLeftChannel';
  static const groupManagementLogLeftGroup = 'groupManagementLogLeftGroup';
  static const groupManagementLogNoPermission =
      'groupManagementLogNoPermission';
  static const groupManagementLogNoPermissionChannel =
      'groupManagementLogNoPermissionChannel';
  static const groupManagementLogPinnedMessage =
      'groupManagementLogPinnedMessage';
  static const groupManagementLogRevokedInviteLink =
      'groupManagementLogRevokedInviteLink';
  static const groupManagementLogStartedLiveStream =
      'groupManagementLogStartedLiveStream';
  static const groupManagementLogStartedVideoChat =
      'groupManagementLogStartedVideoChat';
  static const groupManagementLogTitle = 'groupManagementLogTitle';
  static const groupManagementLogTitleChannel =
      'groupManagementLogTitleChannel';
  static const groupManagementLogUnknownActor =
      'groupManagementLogUnknownActor';
  static const groupManagementLogUnpinnedMessage =
      'groupManagementLogUnpinnedMessage';
  static const groupManagementMembers = 'groupManagementMembers';
  static const groupManagementMembersSection = 'groupManagementMembersSection';
  static const groupManagementNoEditInfoPermission =
      'groupManagementNoEditInfoPermission';
  static const groupManagementNoEditInfoPermissionChannel =
      'groupManagementNoEditInfoPermissionChannel';
  static const groupManagementNotSet = 'groupManagementNotSet';
  static const groupManagementPermissionCreateTopics =
      'groupManagementPermissionCreateTopics';
  static const groupManagementPermissionEditGroupInfo =
      'groupManagementPermissionEditGroupInfo';
  static const groupManagementPermissionEditOwnTag =
      'groupManagementPermissionEditOwnTag';
  static const groupManagementPermissionLinkPreviews =
      'groupManagementPermissionLinkPreviews';
  static const groupManagementPermissionPinMessages =
      'groupManagementPermissionPinMessages';
  static const groupManagementPermissionSendFiles =
      'groupManagementPermissionSendFiles';
  static const groupManagementPermissionSendMessages =
      'groupManagementPermissionSendMessages';
  static const groupManagementPermissionSendMusic =
      'groupManagementPermissionSendMusic';
  static const groupManagementPermissionSendPhotos =
      'groupManagementPermissionSendPhotos';
  static const groupManagementPermissionSendPolls =
      'groupManagementPermissionSendPolls';
  static const groupManagementPermissionSendReactions =
      'groupManagementPermissionSendReactions';
  static const groupManagementPermissionSendStickersAndGifs =
      'groupManagementPermissionSendStickersAndGifs';
  static const groupManagementPermissionSendVideoMessages =
      'groupManagementPermissionSendVideoMessages';
  static const groupManagementPermissionSendVideos =
      'groupManagementPermissionSendVideos';
  static const groupManagementPermissionSendVoice =
      'groupManagementPermissionSendVoice';
  static const groupManagementPermissionSetFailed =
      'groupManagementPermissionSetFailed';
  static const groupManagementPostingPermissions =
      'groupManagementPostingPermissions';
  static const groupManagementPublicUsername = 'groupManagementPublicUsername';
  static const groupManagementReadOnly = 'groupManagementReadOnly';
  static const groupManagementSetFailed = 'groupManagementSetFailed';
  static const groupManagementUpgradeConfirmMessage =
      'groupManagementUpgradeConfirmMessage';
  static const groupManagementUpgradeConfirmTitle =
      'groupManagementUpgradeConfirmTitle';
  static const groupManagementUpgradeFailed = 'groupManagementUpgradeFailed';
  static const groupManagementUpgradeToSupergroup =
      'groupManagementUpgradeToSupergroup';
  static const groupManagementUsernameUnavailableOrForbidden =
      'groupManagementUsernameUnavailableOrForbidden';
  static const imageEditAdd = 'imageEditAdd';
  static const imageEditAddText = 'imageEditAddText';
  static const imageEditArrow = 'imageEditArrow';
  static const imageEditBrush = 'imageEditBrush';
  static const imageEditCaptionInputPlaceholder =
      'imageEditCaptionInputPlaceholder';
  static const imageEditCrop = 'imageEditCrop';
  static const imageEditCropAvatar = 'imageEditCropAvatar';
  static const imageEditDescriptionPlaceholder =
      'imageEditDescriptionPlaceholder';
  static const imageEditEllipse = 'imageEditEllipse';
  static const imageEditFit = 'imageEditFit';
  static const imageEditHighlighter = 'imageEditHighlighter';
  static const imageEditMosaic = 'imageEditMosaic';
  static const imageEditMove = 'imageEditMove';
  static const imageEditNumber = 'imageEditNumber';
  static const imageEditObscure = 'imageEditObscure';
  static const imageEditProcessing = 'imageEditProcessing';
  static const imageEditRectangle = 'imageEditRectangle';
  static const imageEditRedo = 'imageEditRedo';
  static const imageEditRegion = 'imageEditRegion';
  static const imageEditResetCrop = 'imageEditResetCrop';
  static const imageEditRotate = 'imageEditRotate';
  static const imageEditSolid = 'imageEditSolid';
  static const imagePreviewTitle = 'imagePreviewTitle';
  static const imageEditTextTool = 'imageEditTextTool';
  static const imageEditTitle = 'imageEditTitle';
  static const imageEditUndo = 'imageEditUndo';
  static const instantViewTitle = 'instantViewTitle';
  static const instantViewTextSize = 'instantViewTextSize';
  static const instantViewExtracting = 'instantViewExtracting';
  static const instantViewOpenLocal = 'instantViewOpenLocal';
  static const instantViewPreviousMatch = 'instantViewPreviousMatch';
  static const instantViewNextMatch = 'instantViewNextMatch';
  static const instantViewSearch = 'instantViewSearch';
  static const instantViewOpenInBrowser = 'instantViewOpenInBrowser';
  static const instantViewLoadFailed = 'instantViewLoadFailed';
  static const instantViewShowMore = 'instantViewShowMore';
  static const instantViewShowLess = 'instantViewShowLess';
  static const instantViewRetry = 'instantViewRetry';
  static const keywordBlockerAddFromMessageTitle =
      'keywordBlockerAddFromMessageTitle';
  static const keywordBlockerDescription = 'keywordBlockerDescription';
  static const keywordBlockerDownload = 'keywordBlockerDownload';
  static const keywordBlockerDownloadFailed = 'keywordBlockerDownloadFailed';
  static const keywordBlockerInputPlaceholder =
      'keywordBlockerInputPlaceholder';
  static const keywordBlockerListUrl = 'keywordBlockerListUrl';
  static const keywordBlockerRuleAdded = 'keywordBlockerRuleAdded';
  static const keywordBlockerRulesAdded = 'keywordBlockerRulesAdded';
  static const keywordBlockerRulesUpToDate = 'keywordBlockerRulesUpToDate';
  static const keywordBlockerTitle = 'keywordBlockerTitle';
  static const languageMithkaLanguage = 'languageMithkaLanguage';
  static const languageTitle = 'languageTitle';
  static const linkBrowserAddress = 'linkBrowserAddress';
  static const linkBrowserAskEveryTime = 'linkBrowserAskEveryTime';
  static const linkBrowserAskEveryTimeDescription =
      'linkBrowserAskEveryTimeDescription';
  static const linkBrowserBack = 'linkBrowserBack';
  static const linkBrowserDefaultBrowser = 'linkBrowserDefaultBrowser';
  static const linkBrowserDefaultBrowserDescription =
      'linkBrowserDefaultBrowserDescription';
  static const linkBrowserForward = 'linkBrowserForward';
  static const linkBrowserMithkaBrowser = 'linkBrowserMithkaBrowser';
  static const linkBrowserMithkaBrowserDescription =
      'linkBrowserMithkaBrowserDescription';
  static const linkBrowserOpenInDefaultBrowser =
      'linkBrowserOpenInDefaultBrowser';
  static const linkBrowserOpenLinkWith = 'linkBrowserOpenLinkWith';
  static const linkBrowserOpenLinksIn = 'linkBrowserOpenLinksIn';
  static const linkBrowserReload = 'linkBrowserReload';
  static const linkBrowserTitle = 'linkBrowserTitle';
  static const linkHandlerGroupLabel = 'linkHandlerGroupLabel';
  static const linkHandlerJoin = 'linkHandlerJoin';
  static const linkHandlerJoinNamedGroupQuestion =
      'linkHandlerJoinNamedGroupQuestion';
  static const linkHandlerOpenTelegramLinkFailed =
      'linkHandlerOpenTelegramLinkFailed';
  static const linkHandlerQrLoginWarning = 'linkHandlerQrLoginWarning';
  static const linkHandlerUnsupportedTelegramLink =
      'linkHandlerUnsupportedTelegramLink';
  static const linkLogInToOpen = 'linkLogInToOpen';
  static const linkNotTelegramLink = 'linkNotTelegramLink';
  static const linkOpenTmeInMithka = 'linkOpenTmeInMithka';
  static const linkOpenTmeInMithkaHint = 'linkOpenTmeInMithkaHint';
  static const listSeparator = 'listSeparator';
  static const locationDetailFetchingLocation =
      'locationDetailFetchingLocation';
  static const locationPickerDragMapToChoose = 'locationPickerDragMapToChoose';
  static const botApiPrivacyWarning = 'botApiPrivacyWarning';
  static const botApiBotToBotWarning = 'botApiBotToBotWarning';
  static const botApiWarningDismiss = 'botApiWarningDismiss';
  static const loginBackToAccount = 'loginBackToAccount';
  static const loginBackToPreviousAccount = 'loginBackToPreviousAccount';
  static const loginBotAccountDescription = 'loginBotAccountDescription';
  static const loginBotAccountTitle = 'loginBotAccountTitle';
  static const loginBotApiEndpoint = 'loginBotApiEndpoint';
  static const loginBotApiEndpointHint = 'loginBotApiEndpointHint';
  static const loginBotFailed = 'loginBotFailed';
  static const loginBotSubmit = 'loginBotSubmit';
  static const loginBotToken = 'loginBotToken';
  static const loginCodeSentByEmail = 'loginCodeSentByEmail';
  static const loginCodeSentByFirebase = 'loginCodeSentByFirebase';
  static const loginCodeSentByFlashCall = 'loginCodeSentByFlashCall';
  static const loginCodeSentByFragment = 'loginCodeSentByFragment';
  static const loginCodeSentByMissedCall = 'loginCodeSentByMissedCall';
  static const loginCodeSentByPhoneCall = 'loginCodeSentByPhoneCall';
  static const loginCodeSentBySms = 'loginCodeSentBySms';
  static const loginCodeSentFallback = 'loginCodeSentFallback';
  static const loginCodeSentToTelegramDevices =
      'loginCodeSentToTelegramDevices';
  static const loginCodeWillBeSentToNumber = 'loginCodeWillBeSentToNumber';
  static const loginCompleteRegistration = 'loginCompleteRegistration';
  static const loginConfigureCustomApi = 'loginConfigureCustomApi';
  static const loginFirstName = 'loginFirstName';
  static const loginGetVerificationCode = 'loginGetVerificationCode';
  static const loginLastNameOptional = 'loginLastNameOptional';
  static const loginMethodPhoneNumber = 'loginMethodPhoneNumber';
  static const loginMethodQrCode = 'loginMethodQrCode';
  static const loginNewAccountNicknamePrompt = 'loginNewAccountNicknamePrompt';
  static const loginPasswordHint = 'loginPasswordHint';
  static const loginPhoneNumberWithCountryCode =
      'loginPhoneNumberWithCountryCode';
  static const loginQrCodeSubtitle = 'loginQrCodeSubtitle';
  static const loginQrCodeTitle = 'loginQrCodeTitle';
  static const loginReenterPhoneNumber = 'loginReenterPhoneNumber';
  static const loginRefreshQrCode = 'loginRefreshQrCode';
  static const loginResendVerificationCode = 'loginResendVerificationCode';
  static const loginSubmit = 'loginSubmit';
  static const loginSwitchAccount = 'loginSwitchAccount';
  static const loginTelegramAccountTitle = 'loginTelegramAccountTitle';
  static const loginTelegramApiCredentialsMissing =
      'loginTelegramApiCredentialsMissing';
  static const loginTelegramApiPortalInstructions =
      'loginTelegramApiPortalInstructions';
  static const loginTelegramApiSecretsInstructions =
      'loginTelegramApiSecretsInstructions';
  static const loginTermsAccept = 'loginTermsAccept';
  static const loginTermsBody = 'loginTermsBody';
  static const loginTermsButton = 'loginTermsButton';
  static const loginHidePassword = 'loginHidePassword';
  static const loginShowPassword = 'loginShowPassword';
  static const loginTermsOpenTelegram = 'loginTermsOpenTelegram';
  static const loginTermsTitle = 'loginTermsTitle';
  static const loginTwoStepPassword = 'loginTwoStepPassword';
  static const loginVerificationCode = 'loginVerificationCode';
  static const loginVerify = 'loginVerify';
  static const loginWithQrCode = 'loginWithQrCode';
  static const loginWithBotToken = 'loginWithBotToken';
  static const loginWithPasskey = 'loginWithPasskey';
  static const loginWithPhoneNumber = 'loginWithPhoneNumber';
  static const markdownLabel = 'markdownLabel';
  static const mediaSendPreviewTitle = 'mediaSendPreviewTitle';
  static const messageActionBlock = 'messageActionBlock';
  static const messageActionHideSender = 'messageActionHideSender';
  static const messageActionBlockKeyword = 'messageActionBlockKeyword';
  static const messageActionCopy = 'messageActionCopy';
  static const messageActionCopyImage = 'messageActionCopyImage';
  static const messageActionCopyImageFailed = 'messageActionCopyImageFailed';
  static const messageActionCopyMessageLink = 'messageActionCopyMessageLink';
  static const messageActionCopyLinkFailed = 'messageActionCopyLinkFailed';
  static const messageActionDisplayOriginal = 'messageActionDisplayOriginal';
  static const messageActionDisplayTranslation =
      'messageActionDisplayTranslation';
  static const messageActionEdit = 'messageActionEdit';
  static const messageActionFavorite = 'messageActionFavorite';
  static const messageActionForward = 'messageActionForward';
  static const messageActionMultiSelect = 'messageActionMultiSelect';
  static const messageActionPlayMuted = 'messageActionPlayMuted';
  static const messageActionQuote = 'messageActionQuote';
  static const messageActionRepeat = 'messageActionRepeat';
  static const messageActionReplies = 'messageActionReplies';
  static const messageActionReport = 'messageActionReport';
  static const messageActionSaveAs = 'messageActionSaveAs';
  static const messageActionSaveToPhotos = 'messageActionSaveToPhotos';

  static const imageViewerSaveAlbumTitle = 'imageViewerSaveAlbumTitle';

  static const imageViewerSaveAlbumMessage = 'imageViewerSaveAlbumMessage';

  static const imageViewerSaveAlbumOne = 'imageViewerSaveAlbumOne';

  static const imageViewerSaveAlbumAll = 'imageViewerSaveAlbumAll';
  static const messageActionSelectText = 'messageActionSelectText';
  static const messageActionSetTodo = 'messageActionSetTodo';
  static const messageActionSticker = 'messageActionSticker';
  static const messageActionTranslate = 'messageActionTranslate';
  static const messageActionUnsetTodo = 'messageActionUnsetTodo';
  static const messageBubbleCallCanceled = 'messageBubbleCallCanceled';
  static const messageBubbleCallDeclined = 'messageBubbleCallDeclined';
  static const messageBubbleCallDeclinedByOther =
      'messageBubbleCallDeclinedByOther';
  static const messageBubbleCallDuration = 'messageBubbleCallDuration';
  static const messageBubbleCallMissed = 'messageBubbleCallMissed';
  static const messageBubbleCallNoAnswer = 'messageBubbleCallNoAnswer';
  static const messageBubbleDefault = 'messageBubbleDefault';
  static const messageBubbleMidnightAurora = 'messageBubbleMidnightAurora';
  static const messageBubbleSolarPorcelain = 'messageBubbleSolarPorcelain';
  static const messageBubbleBerryOrbit = 'messageBubbleBerryOrbit';
  static const messageBubbleArcticBlueprint = 'messageBubbleArcticBlueprint';
  static const messageBubbleEmberArcade = 'messageBubbleEmberArcade';
  static const messageBubbleLilacConstellation =
      'messageBubbleLilacConstellation';
  static const messageBubbleForestFamiliar = 'messageBubbleForestFamiliar';
  static const messageBubbleInkWanderer = 'messageBubbleInkWanderer';
  static const messageBubblePixelCadet = 'messageBubblePixelCadet';
  static const messageBubbleCosmicMechanic = 'messageBubbleCosmicMechanic';
  static const messageBubblePastryPal = 'messageBubblePastryPal';
  static const messageBubbleNoirDetective = 'messageBubbleNoirDetective';
  static const messageBubbleGenreClassic = 'messageBubbleGenreClassic';
  static const messageBubbleGenreAbstract = 'messageBubbleGenreAbstract';
  static const messageBubbleGenreMinimal = 'messageBubbleGenreMinimal';
  static const messageBubbleGenreEditorial = 'messageBubbleGenreEditorial';
  static const messageBubbleGenreTechnical = 'messageBubbleGenreTechnical';
  static const messageBubbleGenreRetro = 'messageBubbleGenreRetro';
  static const messageBubbleGenreCelestial = 'messageBubbleGenreCelestial';
  static const messageBubbleGenreStorybook = 'messageBubbleGenreStorybook';
  static const messageBubbleGenreInkWash = 'messageBubbleGenreInkWash';
  static const messageBubbleGenrePixelArt = 'messageBubbleGenrePixelArt';
  static const messageBubbleGenreSciFi = 'messageBubbleGenreSciFi';
  static const messageBubbleGenreFoodArt = 'messageBubbleGenreFoodArt';
  static const messageBubbleGenreComicNoir = 'messageBubbleGenreComicNoir';
  static const messageBubbleGenreCustom = 'messageBubbleGenreCustom';
  static const messageBubbleExperimentalNotice =
      'messageBubbleExperimentalNotice';
  static const messageBubbleCustom = 'messageBubbleCustom';
  static const messageBubbleCustomImport = 'messageBubbleCustomImport';
  static const messageBubbleCustomReplace = 'messageBubbleCustomReplace';
  static const messageBubbleCustomRemove = 'messageBubbleCustomRemove';
  static const messageBubbleCustomDescription =
      'messageBubbleCustomDescription';
  static const messageBubbleCustomInvalidPng = 'messageBubbleCustomInvalidPng';
  static const messageBubbleCustomTooSmall = 'messageBubbleCustomTooSmall';
  static const messageBubbleCustomTooLarge = 'messageBubbleCustomTooLarge';
  static const messageBubbleCustomImportFailed =
      'messageBubbleCustomImportFailed';
  static const messageBubbleCustomRemoveTitle =
      'messageBubbleCustomRemoveTitle';
  static const messageBubbleCustomRemoveMessage =
      'messageBubbleCustomRemoveMessage';
  static const messageBubblePreviewLong = 'messageBubblePreviewLong';
  static const messageBubblePreviewShort = 'messageBubblePreviewShort';
  static const messageBubbleStretchDescription =
      'messageBubbleStretchDescription';
  static const messageBubbleCollapse = 'messageBubbleCollapse';
  static const messageBubbleExpandQuote = 'messageBubbleExpandQuote';
  static const messageBubbleForwardedFrom = 'messageBubbleForwardedFrom';
  static const messageBubbleViaBot = 'messageBubbleViaBot';
  static const messageBubbleTranslating = 'messageBubbleTranslating';
  static const messageRepliesEmpty = 'messageRepliesEmpty';
  static const messageLeaveAComment = 'messageLeaveAComment';
  static const messageRepliesTitle = 'messageRepliesTitle';
  static const messageRepliesUnavailable = 'messageRepliesUnavailable';
  static const messageViewInChat = 'messageViewInChat';
  static const miniAppCannotStart = 'miniAppCannotStart';
  static const miniAppClose = 'miniAppClose';
  static const miniAppName = 'miniAppName';
  static const miniAppNoMatches = 'miniAppNoMatches';
  static const miniAppOpenInBrowser = 'miniAppOpenInBrowser';
  static const miniAppRecentEmpty = 'miniAppRecentEmpty';
  static const miniAppRecentSection = 'miniAppRecentSection';
  static const miniAppReload = 'miniAppReload';
  static const momentsCommentCount = 'momentsCommentCount';
  static const momentsCommentPlaceholder = 'momentsCommentPlaceholder';
  static const momentsCreatePostTitle = 'momentsCreatePostTitle';
  static const momentsDetails = 'momentsDetails';
  static const momentsLiked = 'momentsLiked';
  static const momentsLikedByCount = 'momentsLikedByCount';
  static const momentsLikedByListWithOthers = 'momentsLikedByListWithOthers';
  static const momentsLikeFailed = 'momentsLikeFailed';
  static const momentsLoadingPosts = 'momentsLoadingPosts';
  static const momentsMore = 'momentsMore';
  static const momentsMusic = 'momentsMusic';
  static const momentsNewPostsCount = 'momentsNewPostsCount';
  static const momentsNoChannelContent = 'momentsNoChannelContent';
  static const momentsNoComments = 'momentsNoComments';
  static const momentsNoFriendPosts = 'momentsNoFriendPosts';
  static const momentsNoPostableChannels = 'momentsNoPostableChannels';
  static const momentsNoPostsFound = 'momentsNoPostsFound';
  static const momentsNoSearchableChannels = 'momentsNoSearchableChannels';
  static const momentsNotifySubscribers = 'momentsNotifySubscribers';
  static const momentsOpenOriginalMessage = 'momentsOpenOriginalMessage';
  static const momentsPickPhotoFailed = 'momentsPickPhotoFailed';
  static const momentsPostAction = 'momentsPostAction';
  static const momentsPostedTo = 'momentsPostedTo';
  static const momentsPostFailed = 'momentsPostFailed';
  static const momentsPublishTo = 'momentsPublishTo';
  static const momentsReplied = 'momentsReplied';
  static const momentsReplyFailed = 'momentsReplyFailed';
  static const momentsReplyPrefix = 'momentsReplyPrefix';
  static const momentsReplyToPlaceholder = 'momentsReplyToPlaceholder';
  static const momentsReplyToUser = 'momentsReplyToUser';
  static const momentsReplyToUserPlaceholder = 'momentsReplyToUserPlaceholder';
  static const momentsReplyUnavailable = 'momentsReplyUnavailable';
  static const momentsSearchChannelPosts = 'momentsSearchChannelPosts';
  static const momentsSearching = 'momentsSearching';
  static const momentsSearchJoinedChannelPosts =
      'momentsSearchJoinedChannelPosts';
  static const momentsSelectChannel = 'momentsSelectChannel';
  static const momentsShareSomethingPlaceholder =
      'momentsShareSomethingPlaceholder';
  static const momentsStories = 'momentsStories';
  static const sharedMediaMinDuration = 'sharedMediaMinDuration';
  static const storiesActiveCount = 'storiesActiveCount';
  static const storiesAdd = 'storiesAdd';
  static const storiesCountNew = 'storiesCountNew';
  static const storiesCountViewed = 'storiesCountViewed';
  static const storiesCreate = 'storiesCreate';
  static const storiesEmptyDescription = 'storiesEmptyDescription';
  static const storiesEmptyTitle = 'storiesEmptyTitle';
  static const storiesMy = 'storiesMy';
  static const storiesNew = 'storiesNew';
  static const storiesOpenFailed = 'storiesOpenFailed';
  static const storiesPhotoVideo = 'storiesPhotoVideo';
  static const storiesProfileArchive = 'storiesProfileArchive';
  static const storiesRecent = 'storiesRecent';
  static const storiesSeeAll = 'storiesSeeAll';
  static const storiesYourActive = 'storiesYourActive';
  static const storyManagementActions = 'storyManagementActions';
  static const storyManagementActive = 'storyManagementActive';
  static const storyManagementAlbumCount = 'storyManagementAlbumCount';
  static const storyManagementAlbumOpenFailed =
      'storyManagementAlbumOpenFailed';
  static const storyManagementAlbums = 'storyManagementAlbums';
  static const storyManagementArchive = 'storyManagementArchive';
  static const storyManagementArchivedCount = 'storyManagementArchivedCount';
  static const storyManagementEmptyActiveDescription =
      'storyManagementEmptyActiveDescription';
  static const storyManagementEmptyActiveTitle =
      'storyManagementEmptyActiveTitle';
  static const storyManagementEmptyArchiveDescription =
      'storyManagementEmptyArchiveDescription';
  static const storyManagementEmptyArchiveTitle =
      'storyManagementEmptyArchiveTitle';
  static const storyManagementHoursLeft = 'storyManagementHoursLeft';
  static const storyManagementLive = 'storyManagementLive';
  static const storyManagementLoadFailed = 'storyManagementLoadFailed';
  static const storyManagementNewAlbum = 'storyManagementNewAlbum';
  static const storyManagementNoAlbums = 'storyManagementNoAlbums';
  static const momentsUnknown = 'momentsUnknown';
  static const momentsUserLiked = 'momentsUserLiked';
  static const musicPlayerAdd = 'musicPlayerAdd';
  static const musicPlayerAddedToPlaylist = 'musicPlayerAddedToPlaylist';
  static const musicPlayerAddToPlaylist = 'musicPlayerAddToPlaylist';
  static const musicPlayerAlreadyInPlaylist = 'musicPlayerAlreadyInPlaylist';
  static const musicPlayerClear = 'musicPlayerClear';
  static const musicPlayerClose = 'musicPlayerClose';
  static const musicPlayerCreatePlaylist = 'musicPlayerCreatePlaylist';
  static const musicPlayerDownload = 'musicPlayerDownload';
  static const musicPlayerEmptyPlaylist = 'musicPlayerEmptyPlaylist';
  static const musicPlayerModeRepeatOne = 'musicPlayerModeRepeatOne';
  static const musicPlayerModeReverseSequence =
      'musicPlayerModeReverseSequence';
  static const musicPlayerModeSequence = 'musicPlayerModeSequence';
  static const musicPlayerModeShuffle = 'musicPlayerModeShuffle';
  static const musicPlayerNextTrack = 'musicPlayerNextTrack';
  static const musicPlayerNoPlaylists = 'musicPlayerNoPlaylists';
  static const musicPlayerPause = 'musicPlayerPause';
  static const musicPlayerPlay = 'musicPlayerPlay';
  static const musicPlayerPlayedChats = 'musicPlayerPlayedChats';
  static const musicPlayerPlaylistAddFailed = 'musicPlayerPlaylistAddFailed';
  static const musicPlayerPlaylistCreated = 'musicPlayerPlaylistCreated';
  static const musicPlayerPlaylistCreateFailed =
      'musicPlayerPlaylistCreateFailed';
  static const musicPlayerPlaylistLoadFailed = 'musicPlayerPlaylistLoadFailed';
  static const musicPlayerPlaylistName = 'musicPlayerPlaylistName';
  static const musicPlayerPlaylists = 'musicPlayerPlaylists';
  static const musicPlayerPreviousTrack = 'musicPlayerPreviousTrack';
  static const musicPlayerQueueTitleWithCount =
      'musicPlayerQueueTitleWithCount';
  static const musicPlayerRemovedFromPlaylist =
      'musicPlayerRemovedFromPlaylist';
  static const musicPlayerRemoveFromPlaylist = 'musicPlayerRemoveFromPlaylist';
  static const musicPlayerShowPlaylist = 'musicPlayerShowPlaylist';
  static const musicPlayerStartFailed = 'musicPlayerStartFailed';
  static const musicPlayerTrackCount = 'musicPlayerTrackCount';
  static const myAlbumNoPhotos = 'myAlbumNoPhotos';
  static const netemoMusicLabel = 'netemoMusicLabel';
  static const notificationAllAccounts = 'notificationAllAccounts';
  static const notificationAllAccountsDescription =
      'notificationAllAccountsDescription';
  static const notificationAllAccountsDescriptionOff =
      'notificationAllAccountsDescriptionOff';
  static const notificationAllStories = 'notificationAllStories';
  static const notificationAccounts = 'notificationAccounts';
  static const notificationAccountSelectionDescription =
      'notificationAccountSelectionDescription';
  static const notificationChannels = 'notificationChannels';
  static const notificationCurrentAccount = 'notificationCurrentAccount';
  static const notificationException = 'notificationException';
  static const notificationExceptionChatValue1 =
      'notificationExceptionChatValue1';
  static const notificationExceptionCustom = 'notificationExceptionCustom';
  static const notificationExceptionCustomSound =
      'notificationExceptionCustomSound';
  static const notificationExceptionEmpty = 'notificationExceptionEmpty';
  static const notificationExceptionLoadFailed =
      'notificationExceptionLoadFailed';
  static const notificationExceptionMentionsOff =
      'notificationExceptionMentionsOff';
  static const notificationExceptionMuted = 'notificationExceptionMuted';
  static const notificationExceptionPinnedOff =
      'notificationExceptionPinnedOff';
  static const notificationExceptionPreviewOff =
      'notificationExceptionPreviewOff';
  static const notificationExceptionPreviewOn =
      'notificationExceptionPreviewOn';
  static const notificationExceptionReset = 'notificationExceptionReset';
  static const notificationExceptionResetFailed =
      'notificationExceptionResetFailed';
  static const notificationExceptionRetry = 'notificationExceptionRetry';
  static const notificationExceptionSoundOff = 'notificationExceptionSoundOff';
  static const notificationExceptionStoriesMuted =
      'notificationExceptionStoriesMuted';
  static const notificationExceptionStoriesOn =
      'notificationExceptionStoriesOn';
  static const notificationExceptionStoryCustomSound =
      'notificationExceptionStoryCustomSound';
  static const notificationExceptionStoryPosterHidden =
      'notificationExceptionStoryPosterHidden';
  static const notificationExceptionStorySoundOff =
      'notificationExceptionStorySoundOff';
  static const notificationExceptionUnmuted = 'notificationExceptionUnmuted';
  static const notificationExceptions = 'notificationExceptions';
  static const notificationExceptionsTitle = 'notificationExceptionsTitle';
  static const notificationGroupMessages = 'notificationGroupMessages';
  static const notificationInAppBanners = 'notificationInAppBanners';
  static const notificationInAppPreview = 'notificationInAppPreview';
  static const notificationInAppSection = 'notificationInAppSection';
  static const notificationInAppSounds = 'notificationInAppSounds';
  static const notificationInAppVibrate = 'notificationInAppVibrate';
  static const notificationMentions = 'notificationMentions';
  static const notificationMessageNotifications =
      'notificationMessageNotifications';
  static const notificationNamesOnLockScreen = 'notificationNamesOnLockScreen';
  static const notificationNamesOnLockScreenDescription =
      'notificationNamesOnLockScreenDescription';
  static const notificationNewMessage = 'notificationNewMessage';
  static const notificationNoStories = 'notificationNoStories';
  static const notificationNotifications = 'notificationNotifications';
  static const notificationOnDeviceTitle = 'notificationOnDeviceTitle';
  static const notificationOptions = 'notificationOptions';
  static const notificationPinnedMessages = 'notificationPinnedMessages';
  static const notificationPreview = 'notificationPreview';
  static const notificationPrivateMessages = 'notificationPrivateMessages';
  static const notificationReactionMessages = 'notificationReactionMessages';
  static const notificationReactions = 'notificationReactions';
  static const notificationShowNotificationsFrom =
      'notificationShowNotificationsFrom';
  static const notificationSelectedAccounts = 'notificationSelectedAccounts';
  static const notificationSelectedAccountsDescription =
      'notificationSelectedAccountsDescription';
  static const notificationSound = 'notificationSound';
  static const notificationStories = 'notificationStories';
  static const notificationStoryPoster = 'notificationStoryPoster';
  static const notificationTitle = 'notificationTitle';
  static const notificationTopFive = 'notificationTopFive';
  static const notificationTopFiveDescription =
      'notificationTopFiveDescription';
  static const pinnedMessagesCountTitle = 'pinnedMessagesCountTitle';
  static const pinnedMessagesEmpty = 'pinnedMessagesEmpty';
  static const pinnedMessagesHide = 'pinnedMessagesHide';
  static const pinnedMessagesSentBy = 'pinnedMessagesSentBy';
  static const pinnedMessagesUnpinAll = 'pinnedMessagesUnpinAll';
  static const pollComposerAddOption = 'pollComposerAddOption';
  static const pollComposerCreatePollTitle = 'pollComposerCreatePollTitle';
  static const pollComposerOptionLabel = 'pollComposerOptionLabel';
  static const pollComposerQuestionRequired = 'pollComposerQuestionRequired';
  static const pollComposerSingleChoiceLimitHint =
      'pollComposerSingleChoiceLimitHint';
  static const premiumLabel = 'premiumLabel';
  static const passkeysAdded = 'passkeysAdded';
  static const passkeysAdd = 'passkeysAdd';
  static const passkeysCreatedOn = 'passkeysCreatedOn';
  static const passkeysDelete = 'passkeysDelete';
  static const passkeysDeleteMessage = 'passkeysDeleteMessage';
  static const passkeysDeleteTitle = 'passkeysDeleteTitle';
  static const passkeysDescription = 'passkeysDescription';
  static const passkeysEmpty = 'passkeysEmpty';
  static const passkeysErrorAlreadySignedIn = 'passkeysErrorAlreadySignedIn';
  static const passkeysErrorGeneric = 'passkeysErrorGeneric';
  static const passkeysErrorNoCredential = 'passkeysErrorNoCredential';
  static const passkeysErrorNotAllowed = 'passkeysErrorNotAllowed';
  static const passkeysErrorUnavailable = 'passkeysErrorUnavailable';
  static const passkeysLastUsedOn = 'passkeysLastUsedOn';
  static const passkeysRemoved = 'passkeysRemoved';
  static const passkeysTitle = 'passkeysTitle';
  static const passkeysUnknownName = 'passkeysUnknownName';
  static const privacyAddExceptions = 'privacyAddExceptions';
  static const privacyAddUsers = 'privacyAddUsers';
  static const privacyAlwaysShareWith = 'privacyAlwaysShareWith';
  static const privacyAutoRevealRestrictedMedia =
      'privacyAutoRevealRestrictedMedia';
  static const privacyAutoRevealRestrictedMediaHint =
      'privacyAutoRevealRestrictedMediaHint';
  static const privacyBio = 'privacyBio';
  static const privacyBirthDate = 'privacyBirthDate';
  static const privacyBlockedUsers = 'privacyBlockedUsers';
  static const privacyBlockedUsersEmpty = 'privacyBlockedUsersEmpty';
  static const privacyCalls = 'privacyCalls';
  static const privacyCurrentDevice = 'privacyCurrentDevice';
  static const privacyDangerZone = 'privacyDangerZone';
  static const privacyDeleteTelegramAccount = 'privacyDeleteTelegramAccount';
  static const privacyDeleteTelegramAccountMessage =
      'privacyDeleteTelegramAccountMessage';
  static const privacyDeleteTelegramAccountOpen =
      'privacyDeleteTelegramAccountOpen';
  static const privacyDeviceApp = 'privacyDeviceApp';
  static const privacyDisabled = 'privacyDisabled';
  static const privacyEnabled = 'privacyEnabled';
  static const privacyExceptionsHint = 'privacyExceptionsHint';
  static const privacyForwardedMessages = 'privacyForwardedMessages';
  static const privacyGroupsAndChannels = 'privacyGroupsAndChannels';
  static const privacyLastSeen = 'privacyLastSeen';
  static const privacyLoadFailed = 'privacyLoadFailed';
  static const privacyLoggedInDevices = 'privacyLoggedInDevices';
  static const privacyLoginQrAccepted = 'privacyLoginQrAccepted';
  static const privacyLoginQrAcceptFailed = 'privacyLoginQrAcceptFailed';
  static const privacyLoginQrInvalid = 'privacyLoginQrInvalid';
  static const privacyNeverShareWith = 'privacyNeverShareWith';
  static const privacyNoOtherDevices = 'privacyNoOtherDevices';
  static const privacyOtherDevices = 'privacyOtherDevices';
  static const privacyPeerToPeerCalls = 'privacyPeerToPeerCalls';
  static const privacyPeerToPeerHint = 'privacyPeerToPeerHint';
  static const privacyPhoneDiscoveryHint = 'privacyPhoneDiscoveryHint';
  static const privacyPhoneNumber = 'privacyPhoneNumber';
  static const privacyProfileAudio = 'privacyProfileAudio';
  static const privacyProfilePhoto = 'privacyProfilePhoto';
  static const privacyProfilePhotoVisibilityHint =
      'privacyProfilePhotoVisibilityHint';
  static const privacyPublicPhotoHint = 'privacyPublicPhotoHint';
  static const privacyPublicPhotoRemoved = 'privacyPublicPhotoRemoved';
  static const privacyPublicPhotoUpdated = 'privacyPublicPhotoUpdated';
  static const privacyPublicPhotoUpdateFailed =
      'privacyPublicPhotoUpdateFailed';
  static const privacyRemovePublicPhoto = 'privacyRemovePublicPhoto';
  static const privacyRemovePublicPhotoQuestion =
      'privacyRemovePublicPhotoQuestion';
  static const privacyRetry = 'privacyRetry';
  static const privacyScanLoginQr = 'privacyScanLoginQr';
  static const privacyScanLoginQrSubtitle = 'privacyScanLoginQrSubtitle';
  static const privacySectionTitle = 'privacySectionTitle';
  static const privacySecuritySectionTitle = 'privacySecuritySectionTitle';
  static const privacySecurityTitle = 'privacySecurityTitle';
  static const privacySensitiveContent = 'privacySensitiveContent';
  static const privacyShowReadDate = 'privacyShowReadDate';
  static const privacyShowReadDateHint = 'privacyShowReadDateHint';
  static const privacyTerminateAllOtherSessions =
      'privacyTerminateAllOtherSessions';
  static const privacyTerminateSession = 'privacyTerminateSession';
  static const privacyTerminateSessionMessage =
      'privacyTerminateSessionMessage';
  static const privacyTerminateSessionQuestion =
      'privacyTerminateSessionQuestion';
  static const privacyTwoStepVerification = 'privacyTwoStepVerification';
  static const privacyUnblock = 'privacyUnblock';
  static const privacyUpdatePublicPhoto = 'privacyUpdatePublicPhoto';
  static const privacyVisibilityContacts = 'privacyVisibilityContacts';
  static const privacyVisibilityEveryone = 'privacyVisibilityEveryone';
  static const privacyVisibilityNobody = 'privacyVisibilityNobody';
  static const privacyVoiceMessages = 'privacyVoiceMessages';
  static const privacyWhoCanFindByPhone = 'privacyWhoCanFindByPhone';
  static const privacyWhoCanSeeProfilePhoto = 'privacyWhoCanSeeProfilePhoto';
  static const profileAddAccount = 'profileAddAccount';
  static const profileDayMode = 'profileDayMode';
  static const profileDetailAddFriend = 'profileDetailAddFriend';
  static const profileCommonGroupsEmpty = 'profileCommonGroupsEmpty';
  static const profileCommonGroupsLoadFailed = 'profileCommonGroupsLoadFailed';
  static const profileCommonGroupsRetry = 'profileCommonGroupsRetry';
  static const profileCommonGroupsTitle = 'profileCommonGroupsTitle';
  static const profileDetailAddToGroup = 'profileDetailAddToGroup';
  static const profileDetailAddToGroupFailed = 'profileDetailAddToGroupFailed';
  static const profileDetailAddedToGroup = 'profileDetailAddedToGroup';
  static const profileDetailNote = 'profileDetailNote';
  static const profileDetailOpenApp = 'profileDetailOpenApp';
  static const profileDetailPersonalChannel = 'profileDetailPersonalChannel';
  static const profileDetailUnblockFailed = 'profileDetailUnblockFailed';
  static const editProfileEmojiStatus = 'editProfileEmojiStatus';
  static const editProfileMusic = 'editProfileMusic';
  static const editProfileName = 'editProfileName';
  static const editProfileNameFootnote = 'editProfileNameFootnote';
  static const editProfilePersonalChannel = 'editProfilePersonalChannel';
  static const editProfileRemovePersonalChannel =
      'editProfileRemovePersonalChannel';
  static const messageActionAddToProfileMusic =
      'messageActionAddToProfileMusic';
  static const messageActionAddToProfileMusicFailed =
      'messageActionAddToProfileMusicFailed';
  static const messageActionAddedToProfileMusic =
      'messageActionAddedToProfileMusic';
  static const profileMusicEmpty = 'profileMusicEmpty';
  static const profileMusicHint = 'profileMusicHint';
  static const profileMusicOnProfile = 'profileMusicOnProfile';
  static const profileUsernameActiveSection = 'profileUsernameActiveSection';
  static const profileUsernameCollectibleSection =
      'profileUsernameCollectibleSection';
  static const profileUsernameDisabledSection =
      'profileUsernameDisabledSection';
  static const profileUsernameManagerTitle = 'profileUsernameManagerTitle';
  static const botInfoBotFatherNote = 'botInfoBotFatherNote';
  static const botInfoDescription = 'botInfoDescription';
  static const botInfoDescriptionHint = 'botInfoDescriptionHint';
  static const botInfoEditTitle = 'botInfoEditTitle';
  static const botInfoShortDescription = 'botInfoShortDescription';
  static const botInfoShortDescriptionHint = 'botInfoShortDescriptionHint';
  static const personalChatPickerEmpty = 'personalChatPickerEmpty';
  static const profileDetailChannelSubscribers =
      'profileDetailChannelSubscribers';
  static const profileDetailAddFriendDone = 'profileDetailAddFriendDone';
  static const profileDetailAddFriendFailed = 'profileDetailAddFriendFailed';
  static const profileDetailArchivedPosts = 'profileDetailArchivedPosts';
  static const profileDetailAudioVideoCall = 'profileDetailAudioVideoCall';
  static const profileDetailBio = 'profileDetailBio';
  static const profileDetailBirthday = 'profileDetailBirthday';
  static const profileDetailBusinessHours = 'profileDetailBusinessHours';
  static const profileDetailCardLinkCopied = 'profileDetailCardLinkCopied';
  static const profileDetailCopied = 'profileDetailCopied';
  static const profileDetailCopyFailed = 'profileDetailCopyFailed';
  static const profileDetailCopyLink = 'profileDetailCopyLink';
  static const profileDetailTelegramId = 'profileDetailTelegramId';
  static const profileDetailCopyId = 'profileDetailCopyId';
  static const profileDetailCopyUsername = 'profileDetailCopyUsername';
  static const profileDetailCopyLinkAndroid = 'profileDetailCopyLinkAndroid';
  static const profileDetailCopyLinkIos = 'profileDetailCopyLinkIos';
  static const profileDetailChannel = 'profileDetailChannel';
  static const profileDetailFeaturedPhotos = 'profileDetailFeaturedPhotos';
  static const profileDetailGifts = 'profileDetailGifts';
  static const profileDetailLocation = 'profileDetailLocation';
  static const profileDetailMediaFiles = 'profileDetailMediaFiles';
  static const profileDetailMonthDayDate = 'profileDetailMonthDayDate';
  static const profileDetailMusic = 'profileDetailMusic';
  static const profileDetailPosts = 'profileDetailPosts';
  static const profileDetailRegistrationAroundValue1 =
      'profileDetailRegistrationAroundValue1';
  static const profileDetailSendMessage = 'profileDetailSendMessage';
  static const profileDetailYearMonthDate = 'profileDetailYearMonthDate';
  static const profileToolsAcceptGiftsFromChannels =
      'profileToolsAcceptGiftsFromChannels';
  static const profileToolsAcceptGiftsFromChannelsDescription =
      'profileToolsAcceptGiftsFromChannelsDescription';
  static const profileToolsAcceptLimitedGifts =
      'profileToolsAcceptLimitedGifts';
  static const profileToolsAcceptPremiumGifts =
      'profileToolsAcceptPremiumGifts';
  static const profileToolsAcceptPremiumGiftsDescription =
      'profileToolsAcceptPremiumGiftsDescription';
  static const profileToolsAcceptUnlimitedGifts =
      'profileToolsAcceptUnlimitedGifts';
  static const profileToolsAcceptUpgradedGifts =
      'profileToolsAcceptUpgradedGifts';
  static const profileToolsAcceptUpgradedGiftsDescription =
      'profileToolsAcceptUpgradedGiftsDescription';
  static const profileToolsActionFailed = 'profileToolsActionFailed';
  static const profileToolsChooseProfileChat = 'profileToolsChooseProfileChat';
  static const profileToolsCurrentPublicPhotoHistory =
      'profileToolsCurrentPublicPhotoHistory';
  static const profileToolsGiftsSection = 'profileToolsGiftsSection';
  static const profileToolsGiftSettingsUpdated =
      'profileToolsGiftSettingsUpdated';
  static const profileToolsKeepGiftActionsVisible =
      'profileToolsKeepGiftActionsVisible';
  static const profileToolsLimitedGiftsDescription =
      'profileToolsLimitedGiftsDescription';
  static const profileToolsLoadFailed = 'profileToolsLoadFailed';
  static const profileToolsManageProfilePhotos =
      'profileToolsManageProfilePhotos';
  static const profileToolsPersonalChatSection =
      'profileToolsPersonalChatSection';
  static const profileToolsPhotoChatSummary = 'profileToolsPhotoChatSummary';
  static const profileToolsPremiumRequired = 'profileToolsPremiumRequired';
  static const profileToolsProfileChatId = 'profileToolsProfileChatId';
  static const profileToolsProfileChatRemoved =
      'profileToolsProfileChatRemoved';
  static const profileToolsProfileChatUpdated =
      'profileToolsProfileChatUpdated';
  static const profileToolsProfilePhotosSection =
      'profileToolsProfilePhotosSection';
  static const profileToolsRefresh = 'profileToolsRefresh';
  static const profileToolsRegularGiftsWithoutSupplyLimit =
      'profileToolsRegularGiftsWithoutSupplyLimit';
  static const profileToolsRemoveProfileChat = 'profileToolsRemoveProfileChat';
  static const profileToolsShowChatOnProfile = 'profileToolsShowChatOnProfile';
  static const profileToolsShowGiftButton = 'profileToolsShowGiftButton';
  static const profileToolsStopShowingProfileChat =
      'profileToolsStopShowingProfileChat';
  static const profileToolsTitle = 'profileToolsTitle';
  static const profilePhotoDeleteFailed = 'profilePhotoDeleteFailed';
  static const profilePhotoDeleteMessage = 'profilePhotoDeleteMessage';
  static const profilePhotoDeleteTitle = 'profilePhotoDeleteTitle';
  static const profilePhotoDeleted = 'profilePhotoDeleted';
  static const profilePhotoSetAsAvatar = 'profilePhotoSetAsAvatar';
  static const profileLogOutAccount = 'profileLogOutAccount';
  static const profileLogOutAccountConfirm = 'profileLogOutAccountConfirm';
  static const profileNightMode = 'profileNightMode';
  static const profileRemoveAccount = 'profileRemoveAccount';
  static const profileRemoveAccountConfirm = 'profileRemoveAccountConfirm';
  static const profileSettings = 'profileSettings';
  static const proxyAddFailed = 'proxyAddFailed';
  static const proxyAddFromLink = 'proxyAddFromLink';
  static const proxyAddFromLinkHint = 'proxyAddFromLinkHint';
  static const proxyAddFromLinkTitle = 'proxyAddFromLinkTitle';
  static const proxyCheckAvailable = 'proxyCheckAvailable';
  static const proxyCheckFailed = 'proxyCheckFailed';
  static const proxyCheckLatency = 'proxyCheckLatency';
  static const proxyCheckTesting = 'proxyCheckTesting';
  static const proxyCheckTimeout = 'proxyCheckTimeout';
  static const proxyCheckUnavailable = 'proxyCheckUnavailable';
  static const proxyCheckUnknown = 'proxyCheckUnknown';
  static const proxyAddProxy = 'proxyAddProxy';
  static const proxyDeleteProxy = 'proxyDeleteProxy';
  static const proxyDeleteUnavailable = 'proxyDeleteUnavailable';
  static const proxyDeleteUnavailableMessage = 'proxyDeleteUnavailableMessage';
  static const proxyDescription = 'proxyDescription';
  static const proxyPreferIpv6 = 'proxyPreferIpv6';
  static const proxySystem = 'proxySystem';
  static const proxyCustom = 'proxyCustom';
  static const proxyChooseSaved = 'proxyChooseSaved';
  static const proxyChangeFailed = 'proxyChangeFailed';
  static const proxySystemUnavailable = 'proxySystemUnavailable';
  static const proxyDisabled = 'proxyDisabled';
  static const proxyHostOrIp = 'proxyHostOrIp';
  static const proxyOptional = 'proxyOptional';
  static const proxyPassword = 'proxyPassword';
  static const proxyPort = 'proxyPort';
  static const proxyPath = 'proxyPath';
  static const proxySecret = 'proxySecret';
  static const proxyServer = 'proxyServer';
  static const proxyStatusConnected = 'proxyStatusConnected';
  static const proxyStatusConnecting = 'proxyStatusConnecting';
  static const proxyStatusOff = 'proxyStatusOff';
  static const proxyStatusUnreachable = 'proxyStatusUnreachable';
  static const proxyTestAll = 'proxyTestAll';
  static const proxyTitle = 'proxyTitle';
  static const qrCodeGroupTitle = 'qrCodeGroupTitle';
  static const qrCodeMineTitle = 'qrCodeMineTitle';
  static const qrCodeNoGroupQrCode = 'qrCodeNoGroupQrCode';
  static const qrCodeScanToAddFriend = 'qrCodeScanToAddFriend';
  static const qrCodeScanToJoinGroup = 'qrCodeScanToJoinGroup';
  static const qrScannerCameraUnavailable = 'qrScannerCameraUnavailable';
  static const qrScannerCopied = 'qrScannerCopied';
  static const qrScannerCopy = 'qrScannerCopy';
  static const qrScannerDetailsTitle = 'qrScannerDetailsTitle';
  static const qrScannerHint = 'qrScannerHint';
  static const qrScannerLink = 'qrScannerLink';
  static const qrScannerMultipleHint = 'qrScannerMultipleHint';
  static const qrScannerMultipleTitle = 'qrScannerMultipleTitle';
  static const qrScannerOpen = 'qrScannerOpen';
  static const qrScannerText = 'qrScannerText';
  static const qrScannerTitle = 'qrScannerTitle';
  static const quickReactionsAvailable = 'quickReactionsAvailable';
  static const quickReactionsCount = 'quickReactionsCount';
  static const quickReactionsHint = 'quickReactionsHint';
  static const quickReactionsKeepOne = 'quickReactionsKeepOne';
  static const quickReactionsLimit = 'quickReactionsLimit';
  static const quickReactionsSelected = 'quickReactionsSelected';
  static const quickReactionsTitle = 'quickReactionsTitle';
  static const resetInterfaceScale = 'resetInterfaceScale';
  static const richTextBlockAnchor = 'richTextBlockAnchor';
  static const richTextBlockAnimation = 'richTextBlockAnimation';
  static const richTextBlockAudio = 'richTextBlockAudio';
  static const richTextBlockBlockQuotation = 'richTextBlockBlockQuotation';
  static const richTextBlockButtonRow = 'richTextBlockButtonRow';
  static const richTextBlockCollage = 'richTextBlockCollage';
  static const richTextBlockDetails = 'richTextBlockDetails';
  static const richTextBlockDivider = 'richTextBlockDivider';
  static const richTextBlockFooter = 'richTextBlockFooter';
  static const richTextBlockHeading = 'richTextBlockHeading';
  static const richTextBlockList = 'richTextBlockList';
  static const richTextBlockMap = 'richTextBlockMap';
  static const richTextBlockMathematicalExpression =
      'richTextBlockMathematicalExpression';
  static const richTextBlockParagraph = 'richTextBlockParagraph';
  static const richTextBlockPhoto = 'richTextBlockPhoto';
  static const richTextBlockPreformatted = 'richTextBlockPreformatted';
  static const richTextBlockPullQuotation = 'richTextBlockPullQuotation';
  static const richTextBlockSlideshow = 'richTextBlockSlideshow';
  static const richTextBlockTable = 'richTextBlockTable';
  static const richTextBlockThinking = 'richTextBlockThinking';
  static const richTextBlockVideo = 'richTextBlockVideo';
  static const richTextBlockVoiceNote = 'richTextBlockVoiceNote';
  static const richTextComposerAddColumn = 'richTextComposerAddColumn';
  static const richTextComposerAddRow = 'richTextComposerAddRow';
  static const richTextComposerAnchorName = 'richTextComposerAnchorName';
  static const richTextComposerButtonAdd = 'richTextComposerButtonAdd';
  static const richTextComposerButtonDefaultLabel =
      'richTextComposerButtonDefaultLabel';
  static const richTextComposerButtonInvalid = 'richTextComposerButtonInvalid';
  static const richTextComposerButtonLabel = 'richTextComposerButtonLabel';
  static const richTextComposerButtonRemove = 'richTextComposerButtonRemove';
  static const richTextComposerButtonStyleDanger =
      'richTextComposerButtonStyleDanger';
  static const richTextComposerButtonStyleDefault =
      'richTextComposerButtonStyleDefault';
  static const richTextComposerButtonStylePrimary =
      'richTextComposerButtonStylePrimary';
  static const richTextComposerButtonStyleSuccess =
      'richTextComposerButtonStyleSuccess';
  static const richTextComposerButtonUrl = 'richTextComposerButtonUrl';
  static const richTextComposerContentPlaceholder =
      'richTextComposerContentPlaceholder';
  static const richTextComposerDetailsContent =
      'richTextComposerDetailsContent';
  static const richTextComposerDetailsOpen = 'richTextComposerDetailsOpen';
  static const richTextComposerDetailsSummary =
      'richTextComposerDetailsSummary';
  static const richTextComposerFormatBold = 'richTextComposerFormatBold';
  static const richTextComposerFormatBoldMark =
      'richTextComposerFormatBoldMark';
  static const richTextComposerFormatCode = 'richTextComposerFormatCode';
  static const richTextComposerFormatItalic = 'richTextComposerFormatItalic';
  static const richTextComposerFormatItalicMark =
      'richTextComposerFormatItalicMark';
  static const richTextComposerFormatMarked = 'richTextComposerFormatMarked';
  static const richTextComposerFormatSpoiler = 'richTextComposerFormatSpoiler';
  static const richTextComposerFormatStrikethrough =
      'richTextComposerFormatStrikethrough';
  static const richTextComposerFormatStrikethroughMark =
      'richTextComposerFormatStrikethroughMark';
  static const richTextComposerFormatSubscript =
      'richTextComposerFormatSubscript';
  static const richTextComposerFormatSuperscript =
      'richTextComposerFormatSuperscript';
  static const richTextComposerFormatUnderline =
      'richTextComposerFormatUnderline';
  static const richTextComposerFormatUnderlineMark =
      'richTextComposerFormatUnderlineMark';
  static const richTextComposerInsert = 'richTextComposerInsert';
  static const richTextComposerInsertTable = 'richTextComposerInsertTable';
  static const richTextComposerLimitExceeded = 'richTextComposerLimitExceeded';
  static const richTextComposerMapLatitude = 'richTextComposerMapLatitude';
  static const richTextComposerMapLongitude = 'richTextComposerMapLongitude';
  static const richTextComposerMapZoom = 'richTextComposerMapZoom';
  static const richTextComposerMoveDown = 'richTextComposerMoveDown';
  static const richTextComposerMoveUp = 'richTextComposerMoveUp';
  static const richTextComposerPhotoVideo = 'richTextComposerPhotoVideo';
  static const richTextComposerRemoveBlock = 'richTextComposerRemoveBlock';
  static const richTextComposerRemoveColumn = 'richTextComposerRemoveColumn';
  static const richTextComposerRemoveRow = 'richTextComposerRemoveRow';
  static const richTextComposerRemoveTable = 'richTextComposerRemoveTable';
  static const richTextRelayBotConfigure = 'richTextRelayBotConfigure';
  static const richTextRelayBotConfigured = 'richTextRelayBotConfigured';
  static const richTextRelayBotConnected = 'richTextRelayBotConnected';
  static const richTextRelayBotCreateDescription =
      'richTextRelayBotCreateDescription';
  static const richTextRelayBotDescription = 'richTextRelayBotDescription';
  static const richTextRelayBotNotConfigured = 'richTextRelayBotNotConfigured';
  static const richTextRelayBotOpenBotFather = 'richTextRelayBotOpenBotFather';
  static const richTextRelayBotRemove = 'richTextRelayBotRemove';
  static const richTextRelayBotRemoved = 'richTextRelayBotRemoved';
  static const richTextRelayBotSave = 'richTextRelayBotSave';
  static const richTextRelayBotSaved = 'richTextRelayBotSaved';
  static const richTextRelayBotSetupDescription =
      'richTextRelayBotSetupDescription';
  static const richTextRelayBotSetupTitle = 'richTextRelayBotSetupTitle';
  static const richTextRelayBotStartRequired = 'richTextRelayBotStartRequired';
  static const richTextRelayBotTitle = 'richTextRelayBotTitle';
  static const richTextRelayForwardedWithSender =
      'richTextRelayForwardedWithSender';
  static const richTextRelayMediaPremiumRequired =
      'richTextRelayMediaPremiumRequired';
  static const richTextRelayPremiumOrBotRequired =
      'richTextRelayPremiumOrBotRequired';
  static const richTextRelayProgressCompose = 'richTextRelayProgressCompose';
  static const richTextRelayProgressForward = 'richTextRelayProgressForward';
  static const richTextRelayProgressUpload = 'richTextRelayProgressUpload';
  static const richTextRelayProgressWait = 'richTextRelayProgressWait';
  static const richTextSentFormattedOnly = 'richTextSentFormattedOnly';
  static const richTextTableAddColumnLeft = 'richTextTableAddColumnLeft';
  static const richTextTableAddColumnRight = 'richTextTableAddColumnRight';
  static const richTextTableAddRowAbove = 'richTextTableAddRowAbove';
  static const richTextTableAddRowBelow = 'richTextTableAddRowBelow';
  static const richTextTableAlignBottom = 'richTextTableAlignBottom';
  static const richTextTableAlignCenter = 'richTextTableAlignCenter';
  static const richTextTableAlignLeft = 'richTextTableAlignLeft';
  static const richTextTableAlignMiddle = 'richTextTableAlignMiddle';
  static const richTextTableAlignRight = 'richTextTableAlignRight';
  static const richTextTableAlignTop = 'richTextTableAlignTop';
  static const richTextTableBordered = 'richTextTableBordered';
  static const richTextTableBorderless = 'richTextTableBorderless';
  static const richTextTableChange = 'richTextTableChange';
  static const richTextTableHeader = 'richTextTableHeader';
  static const richTextTableStriped = 'richTextTableStriped';
  static const savedMessages = 'savedMessages';
  static const savedMessagesClear = 'savedMessagesClear';
  static const savedMessagesClearDescription = 'savedMessagesClearDescription';
  static const savedMessagesClearFinalQuestion =
      'savedMessagesClearFinalQuestion';
  static const savedMessagesClearQuestion = 'savedMessagesClearQuestion';
  static const secretChatClosed = 'secretChatClosed';
  static const secretChatSelfDestructTitle = 'secretChatSelfDestructTitle';
  static const secretChatStart = 'secretChatStart';
  static const secretChatStartFailed = 'secretChatStartFailed';
  static const secretChatStartMessage = 'secretChatStartMessage';
  static const secretChatStartTitle = 'secretChatStartTitle';
  static const secretChatWaiting = 'secretChatWaiting';
  static const sensitiveContentChoiceEnable = 'sensitiveContentChoiceEnable';
  static const sensitiveContentChoiceKeepOff = 'sensitiveContentChoiceKeepOff';
  static const sensitiveContentChoiceRevealOnce =
      'sensitiveContentChoiceRevealOnce';
  static const sensitiveContentUnblockConfirm =
      'sensitiveContentUnblockConfirm';
  static const sensitiveContentUnblockDone = 'sensitiveContentUnblockDone';
  static const sensitiveContentUnblockFailed = 'sensitiveContentUnblockFailed';
  static const sensitiveContentUnblockMessage =
      'sensitiveContentUnblockMessage';
  static const sensitiveContentUnblockTitle = 'sensitiveContentUnblockTitle';
  static const searchHistoryClearAction = 'searchHistoryClearAction';
  static const searchHistoryClearMessage = 'searchHistoryClearMessage';
  static const searchHistoryClearTitle = 'searchHistoryClearTitle';
  static const searchHistoryRemoveAction = 'searchHistoryRemoveAction';
  static const searchHistoryRemoveMessage = 'searchHistoryRemoveMessage';
  static const searchHistoryRemoveTitle = 'searchHistoryRemoveTitle';
  static const searchRecent = 'searchRecent';
  static const searchTabChats = 'searchTabChats';
  static const searchTokenFromTitle = 'searchTokenFromTitle';
  static const searchTokenHasTitle = 'searchTokenHasTitle';
  static const searchTokenHintsTitle = 'searchTokenHintsTitle';
  static const searchTokenInTitle = 'searchTokenInTitle';
  static const searchTabFiles = 'searchTabFiles';
  static const searchTabLinks = 'searchTabLinks';
  static const searchTabMedia = 'searchTabMedia';
  static const searchTabMessages = 'searchTabMessages';
  static const searchTabMiniApps = 'searchTabMiniApps';
  static const searchTabMusic = 'searchTabMusic';
  static const searchTabVoiceMessages = 'searchTabVoiceMessages';
  static const settingsAboutMithka = 'settingsAboutMithka';
  static const settingsChatBehavior = 'settingsChatBehavior';
  static const settingsContentFilters = 'settingsContentFilters';
  static const settingsDataAndStorage = 'settingsDataAndStorage';
  static const settingsLogOut = 'settingsLogOut';
  static const settingsNoResults = 'settingsNoResults';
  static const settingsScopeMithka = 'settingsScopeMithka';
  static const settingsScopeTelegram = 'settingsScopeTelegram';
  static const settingsSearchHint = 'settingsSearchHint';
  static const desktopHotkeysTitle = 'desktopHotkeysTitle';
  static const desktopHotkeysDescription = 'desktopHotkeysDescription';
  static const desktopHotkeyOpenSettings = 'desktopHotkeyOpenSettings';
  static const desktopHotkeyNewChat = 'desktopHotkeyNewChat';
  static const desktopHotkeyFocusSearch = 'desktopHotkeyFocusSearch';
  static const desktopHotkeysResetDefaults = 'desktopHotkeysResetDefaults';
  static const desktopHotkeysSendSection = 'desktopHotkeysSendSection';
  static const desktopHotkeysEnterSendDetail = 'desktopHotkeysEnterSendDetail';
  static const desktopHotkeysControlEnterDetail =
      'desktopHotkeysControlEnterDetail';
  static const desktopHotkeysRecordPrompt = 'desktopHotkeysRecordPrompt';
  static const desktopHotkeysRecordHint = 'desktopHotkeysRecordHint';
  static const desktopHotkeysConflict = 'desktopHotkeysConflict';
  static const desktopHotkeysRequiresModifier =
      'desktopHotkeysRequiresModifier';
  static const sharedMediaCacheDeleted = 'sharedMediaCacheDeleted';
  static const sharedMediaCacheDeleteFailed = 'sharedMediaCacheDeleteFailed';
  static const sharedMediaChatFiles = 'sharedMediaChatFiles';
  static const sharedMediaDeleteLocalCache = 'sharedMediaDeleteLocalCache';
  static const sharedMediaDownloadedSize = 'sharedMediaDownloadedSize';
  static const sharedMediaDownloadProgress = 'sharedMediaDownloadProgress';
  static const sharedMediaEmpty = 'sharedMediaEmpty';
  static const sharedMediaFilterAll = 'sharedMediaFilterAll';
  static const sharedMediaFilterDownloaded = 'sharedMediaFilterDownloaded';
  static const sharedMediaFilterDownloading = 'sharedMediaFilterDownloading';
  static const sharedMediaFilterPartial = 'sharedMediaFilterPartial';
  static const sharedMediaFilterNotDownloaded =
      'sharedMediaFilterNotDownloaded';
  static const sharedMediaFromSource = 'sharedMediaFromSource';
  static const sharedMediaLinks = 'sharedMediaLinks';
  static const sharedMediaNoMatches = 'sharedMediaNoMatches';
  static const sharedMediaNotDownloadedSize = 'sharedMediaNotDownloadedSize';
  static const sharedMediaPhotos = 'sharedMediaPhotos';
  static const sharedMediaPhotosAndVideos = 'sharedMediaPhotosAndVideos';
  static const sharedMediaSearchFilesHint = 'sharedMediaSearchFilesHint';
  static const sharedMediaSearchVideosHint = 'sharedMediaSearchVideosHint';
  static const sharedMediaVideos = 'sharedMediaVideos';
  static const sharedMediaVideoTitleWithDate = 'sharedMediaVideoTitleWithDate';
  static const sharedMediaVoice = 'sharedMediaVoice';
  static const sharedMediaVoiceMessages = 'sharedMediaVoiceMessages';
  static const startButton = 'startButton';
  static const stickerExportFailed = 'stickerExportFailed';
  static const stickerExportPreparing = 'stickerExportPreparing';
  static const stickerExportSavedToFiles = 'stickerExportSavedToFiles';
  static const stickerExportSaveToFiles = 'stickerExportSaveToFiles';
  static const stickerExportUnsupported = 'stickerExportUnsupported';
  static const stickerSetDetailActionFailed = 'stickerSetDetailActionFailed';
  static const stickerSetDetailAddSuccess = 'stickerSetDetailAddSuccess';
  static const stickerSetDetailRemoved = 'stickerSetDetailRemoved';
  static const stickerSetDetailSaveAllApng = 'stickerSetDetailSaveAllApng';
  static const stickerSetDetailSaveAllGif = 'stickerSetDetailSaveAllGif';
  static const stickerSetDetailSaveAllPng = 'stickerSetDetailSaveAllPng';
  static const stickerSetDetailStickerCount = 'stickerSetDetailStickerCount';
  static const stickerSetDetailTitle = 'stickerSetDetailTitle';
  static const stickerStoreRecent = 'stickerStoreRecent';
  static const stickerStudioActionEditEmoji = 'stickerStudioActionEditEmoji';
  static const stickerStudioActionEditKeywords =
      'stickerStudioActionEditKeywords';
  static const stickerStudioActionEditMask = 'stickerStudioActionEditMask';
  static const stickerStudioActionMoveEarlier =
      'stickerStudioActionMoveEarlier';
  static const stickerStudioActionMoveLater = 'stickerStudioActionMoveLater';
  static const stickerStudioActionRemove = 'stickerStudioActionRemove';
  static const stickerStudioActionReplace = 'stickerStudioActionReplace';
  static const stickerStudioActionUseThumbnail =
      'stickerStudioActionUseThumbnail';
  static const stickerStudioAddSource = 'stickerStudioAddSource';
  static const stickerStudioAnchorMask = 'stickerStudioAnchorMask';
  static const stickerStudioChoose = 'stickerStudioChoose';
  static const stickerStudioChooseSourceFirst =
      'stickerStudioChooseSourceFirst';
  static const stickerStudioCreate = 'stickerStudioCreate';
  static const stickerStudioCreateFailed = 'stickerStudioCreateFailed';
  static const stickerStudioCreateSubtitle = 'stickerStudioCreateSubtitle';
  static const stickerStudioCustomEmojiThumbnailRemove =
      'stickerStudioCustomEmojiThumbnailRemove';
  static const stickerStudioDelete = 'stickerStudioDelete';
  static const stickerStudioDeleteFailed = 'stickerStudioDeleteFailed';
  static const stickerStudioDone = 'stickerStudioDone';
  static const stickerStudioLinkCopied = 'stickerStudioLinkCopied';
  static const stickerStudioLinkInvalid = 'stickerStudioLinkInvalid';
  static const stickerStudioLinkPrefixEmoji = 'stickerStudioLinkPrefixEmoji';
  static const stickerStudioLinkPrefixStickers =
      'stickerStudioLinkPrefixStickers';
  static const stickerStudioMaskBadge = 'stickerStudioMaskBadge';
  static const stickerStudioDeleteMessage = 'stickerStudioDeleteMessage';
  static const stickerStudioDeleteTitle = 'stickerStudioDeleteTitle';
  static const stickerStudioEmpty = 'stickerStudioEmpty';
  static const stickerStudioEmptySet = 'stickerStudioEmptySet';
  static const stickerStudioFieldKeywords = 'stickerStudioFieldKeywords';
  static const stickerStudioFieldMatchingEmoji =
      'stickerStudioFieldMatchingEmoji';
  static const stickerStudioFieldShortName = 'stickerStudioFieldShortName';
  static const stickerStudioFieldTitle = 'stickerStudioFieldTitle';
  static const stickerStudioFormatFile = 'stickerStudioFormatFile';
  static const stickerStudioFormatTgs = 'stickerStudioFormatTgs';
  static const stickerStudioFormatVideo = 'stickerStudioFormatVideo';
  static const stickerStudioFormatWebp = 'stickerStudioFormatWebp';
  static const stickerStudioHorizontalShift = 'stickerStudioHorizontalShift';
  static const stickerStudioItemCount = 'stickerStudioItemCount';
  static const stickerStudioKeywordsHint = 'stickerStudioKeywordsHint';
  static const stickerStudioLoadFailed = 'stickerStudioLoadFailed';
  static const stickerStudioLoadOwnedFailed = 'stickerStudioLoadOwnedFailed';
  static const stickerStudioMaskPlacement = 'stickerStudioMaskPlacement';
  static const stickerStudioMaskPlacementValue =
      'stickerStudioMaskPlacementValue';
  static const stickerStudioMatchingEmojiHint =
      'stickerStudioMatchingEmojiHint';
  static const stickerStudioNameAvailable = 'stickerStudioNameAvailable';
  static const stickerStudioNameChecking = 'stickerStudioNameChecking';
  static const stickerStudioNameUnavailable = 'stickerStudioNameUnavailable';
  static const stickerStudioNewSet = 'stickerStudioNewSet';
  static const stickerStudioNoFile = 'stickerStudioNoFile';
  static const stickerStudioOpenLink = 'stickerStudioOpenLink';
  static const stickerStudioRemove = 'stickerStudioRemove';
  static const stickerStudioRefresh = 'stickerStudioRefresh';
  static const stickerStudioRemoveMessage = 'stickerStudioRemoveMessage';
  static const stickerStudioRemoveSelectedFailed =
      'stickerStudioRemoveSelectedFailed';
  static const stickerStudioRemoveSelectedMessage =
      'stickerStudioRemoveSelectedMessage';
  static const stickerStudioRemoveSelectedTitle =
      'stickerStudioRemoveSelectedTitle';
  static const stickerStudioRemoveSticker = 'stickerStudioRemoveSticker';
  static const stickerStudioRemoveThumbnail = 'stickerStudioRemoveThumbnail';
  static const stickerStudioRename = 'stickerStudioRename';
  static const stickerStudioReorderHint = 'stickerStudioReorderHint';
  static const stickerStudioRepaint = 'stickerStudioRepaint';
  static const stickerStudioSave = 'stickerStudioSave';
  static const stickerStudioScale = 'stickerStudioScale';
  static const stickerStudioSelectedCount = 'stickerStudioSelectedCount';
  static const stickerStudioSelectHint = 'stickerStudioSelectHint';
  static const stickerStudioSetLimit = 'stickerStudioSetLimit';
  static const stickerStudioSetThumbnail = 'stickerStudioSetThumbnail';
  static const stickerStudioSetTitle = 'stickerStudioSetTitle';
  static const stickerStudioSetTitleHint = 'stickerStudioSetTitleHint';
  static const stickerStudioSetType = 'stickerStudioSetType';
  static const stickerStudioShortNameSuggest = 'stickerStudioShortNameSuggest';
  static const stickerStudioSourceGenericNote =
      'stickerStudioSourceGenericNote';
  static const stickerStudioSourceNeedsChanges =
      'stickerStudioSourceNeedsChanges';
  static const stickerStudioSourceSpecNote = 'stickerStudioSourceSpecNote';
  static const stickerStudioSourceTitle = 'stickerStudioSourceTitle';
  static const stickerStudioSourceWebmNote = 'stickerStudioSourceWebmNote';
  static const stickerStudioSuggestFailed = 'stickerStudioSuggestFailed';
  static const stickerStudioTitle = 'stickerStudioTitle';
  static const stickerStudioTitleInvalid = 'stickerStudioTitleInvalid';
  static const stickerStudioTypeCustomEmoji = 'stickerStudioTypeCustomEmoji';
  static const stickerStudioTypeCustomEmojiDetail =
      'stickerStudioTypeCustomEmojiDetail';
  static const stickerStudioTypeMask = 'stickerStudioTypeMask';
  static const stickerStudioTypeMaskDetail = 'stickerStudioTypeMaskDetail';
  static const stickerStudioTypeRegular = 'stickerStudioTypeRegular';
  static const stickerStudioTypeRegularDetail =
      'stickerStudioTypeRegularDetail';
  static const stickerStudioUntitled = 'stickerStudioUntitled';
  static const stickerStudioUpdateFailed = 'stickerStudioUpdateFailed';
  static const stickerStudioValidationAddSticker =
      'stickerStudioValidationAddSticker';
  static const stickerStudioValidationAnimatedCanvas =
      'stickerStudioValidationAnimatedCanvas';
  static const stickerStudioValidationAnimatedDuration =
      'stickerStudioValidationAnimatedDuration';
  static const stickerStudioValidationAnimatedSize =
      'stickerStudioValidationAnimatedSize';
  static const stickerStudioValidationExtension =
      'stickerStudioValidationExtension';
  static const stickerStudioValidationFileMissing =
      'stickerStudioValidationFileMissing';
  static const stickerStudioValidationImage = 'stickerStudioValidationImage';
  static const stickerStudioValidationKeywordsCharacters =
      'stickerStudioValidationKeywordsCharacters';
  static const stickerStudioValidationKeywordsCount =
      'stickerStudioValidationKeywordsCount';
  static const stickerStudioValidationMaskFormat =
      'stickerStudioValidationMaskFormat';
  static const stickerStudioValidationMaskOnly =
      'stickerStudioValidationMaskOnly';
  static const stickerStudioValidationMaskScale =
      'stickerStudioValidationMaskScale';
  static const stickerStudioValidationMatchingEmoji =
      'stickerStudioValidationMatchingEmoji';
  static const stickerStudioValidationMatchingEmojiCount =
      'stickerStudioValidationMatchingEmojiCount';
  static const stickerStudioValidationStaticDimensions =
      'stickerStudioValidationStaticDimensions';
  static const stickerStudioValidationStaticSize =
      'stickerStudioValidationStaticSize';
  static const stickerStudioValidationTgs = 'stickerStudioValidationTgs';
  static const stickerStudioValidationVideo = 'stickerStudioValidationVideo';
  static const stickerStudioValidationVideoSize =
      'stickerStudioValidationVideoSize';
  static const stickerStudioVerticalShift = 'stickerStudioVerticalShift';
  static const stickerViewerInCollection = 'stickerViewerInCollection';
  static const stickerViewerView = 'stickerViewerView';
  static const storyLoadFailed = 'storyLoadFailed';
  static const storyAdd = 'storyAdd';
  static const storyAddedCount = 'storyAddedCount';
  static const storyCamera = 'storyCamera';
  static const storyCameraAccessTitle = 'storyCameraAccessTitle';
  static const storyCameraAccessDescription = 'storyCameraAccessDescription';
  static const storyCameraUnavailable = 'storyCameraUnavailable';
  static const storyCaptionHint = 'storyCaptionHint';
  static const storyChoose = 'storyChoose';
  static const storyChooseDestination = 'storyChooseDestination';
  static const storyChooseMedia = 'storyChooseMedia';
  static const storyChoosePhotos = 'storyChoosePhotos';
  static const storyChooseMediaHint = 'storyChooseMediaHint';
  static const storyClickableAreas = 'storyClickableAreas';
  static const storyClickableAreasHint = 'storyClickableAreasHint';
  static const storyGallery = 'storyGallery';
  static const storyHours = 'storyHours';
  static const storyKeepOnProfile = 'storyKeepOnProfile';
  static const storyNewTitle = 'storyNewTitle';
  static const storyNext = 'storyNext';
  static const storyOpenSettings = 'storyOpenSettings';
  static const storyPostAs = 'storyPostAs';
  static const storyPrivacy = 'storyPrivacy';
  static const storyPrivacyEveryone = 'storyPrivacyEveryone';
  static const storyPrivacyContacts = 'storyPrivacyContacts';
  static const storyPrivacyCloseFriends = 'storyPrivacyCloseFriends';
  static const storyPrivacySelected = 'storyPrivacySelected';
  static const storyProtectSharing = 'storyProtectSharing';
  static const storyAllowScreenshots = 'storyAllowScreenshots';
  static const storyPublish = 'storyPublish';
  static const storyPublishing = 'storyPublishing';
  static const storySelectedCount = 'storySelectedCount';
  static const storyVisibleFor = 'storyVisibleFor';
  static const storyWhoCanView = 'storyWhoCanView';
  static const storyUnsupported = 'storyUnsupported';
  static const tabChannels = 'tabChannels';
  static const tabContacts = 'tabContacts';
  static const tabFriendMoments = 'tabFriendMoments';
  static const tabMessages = 'tabMessages';
  static const tabMoments = 'tabMoments';
  static const tabSelectChannelContent = 'tabSelectChannelContent';
  static const tabSelectContact = 'tabSelectContact';
  static const tdMessageAutoDeleteTimerChanged =
      'tdMessageAutoDeleteTimerChanged';
  static const tdMessageAutoDeleteTimerDisabled =
      'tdMessageAutoDeleteTimerDisabled';
  static const tdMessageBoostedGroup = 'tdMessageBoostedGroup';
  static const tdMessageChecklist = 'tdMessageChecklist';
  static const tdMessageWidget = 'tdMessageWidget';
  static const messageWidgetTitle = 'messageWidgetTitle';
  static const messageWidgetTapToLoad = 'messageWidgetTapToLoad';
  static const messageWidgetLoading = 'messageWidgetLoading';
  static const messageWidgetUnsupported = 'messageWidgetUnsupported';
  static const messageWidgetStopped = 'messageWidgetStopped';
  static const messageWidgetOpenLinkTitle = 'messageWidgetOpenLinkTitle';
  static const messageWidgetOpenLinkConfirm = 'messageWidgetOpenLinkConfirm';
  static const messageWidgetCopied = 'messageWidgetCopied';
  static const tdMessageContactCard = 'tdMessageContactCard';
  static const tdMessageDaysDuration = 'tdMessageDaysDuration';
  static const tdMessageDice = 'tdMessageDice';
  static const tdMessageExpiredPhoto = 'tdMessageExpiredPhoto';
  static const tdMessageExpiredVideo = 'tdMessageExpiredVideo';
  static const tdMessageFileWithName = 'tdMessageFileWithName';
  static const tdMessageForwardedStory = 'tdMessageForwardedStory';
  static const tdMessageGame = 'tdMessageGame';
  static const tdMessageGift = 'tdMessageGift';
  static const tdMessageGif = 'tdMessageGif';
  static const tdMessageGiveaway = 'tdMessageGiveaway';
  static const giftCardTitleSent = 'giftCardTitleSent';
  static const giftCardTitleReceived = 'giftCardTitleReceived';
  static const giftCardTitlePremiumSent = 'giftCardTitlePremiumSent';
  static const giftCardTitlePremiumReceived = 'giftCardTitlePremiumReceived';
  static const giftCardTitleStarsSent = 'giftCardTitleStarsSent';
  static const giftCardTitleStarsReceived = 'giftCardTitleStarsReceived';
  static const giftCardTitleGramSent = 'giftCardTitleGramSent';
  static const giftCardTitleGramReceived = 'giftCardTitleGramReceived';
  static const giftCardTitlePremiumCode = 'giftCardTitlePremiumCode';
  static const giftCardTitleGiveawayStars = 'giftCardTitleGiveawayStars';
  static const giftCardTitleUpgraded = 'giftCardTitleUpgraded';
  static const giftCardTitleBought = 'giftCardTitleBought';
  static const giftCardTitleCrafted = 'giftCardTitleCrafted';
  static const giftCardTitleRefunded = 'giftCardTitleRefunded';
  static const giftCardTitleOffer = 'giftCardTitleOffer';
  static const giftCardTitleOfferDeclined = 'giftCardTitleOfferDeclined';
  static const giftCardTitleOfferExpired = 'giftCardTitleOfferExpired';
  static const giftCardHint = 'giftCardHint';
  static const giftOfferPending = 'giftOfferPending';
  static const giftOfferAccepted = 'giftOfferAccepted';
  static const giftUpgradedNameNumber = 'giftUpgradedNameNumber';

  /// "{value1} GRAM": a Gram amount; build it with `GramAmount.format`.
  static const gramAmount = 'gramAmount';

  static const giftSheetFrom = 'giftSheetFrom';
  static const giftSheetTo = 'giftSheetTo';
  static const giftSheetNote = 'giftSheetNote';
  static const giftSheetValue = 'giftSheetValue';
  static const giftSheetAnonymous = 'giftSheetAnonymous';
  static const giftStatusRefunded = 'giftStatusRefunded';
  static const giftStatusConverted = 'giftStatusConverted';
  static const giftStatusUpgraded = 'giftStatusUpgraded';
  static const giftStatusFromGiveaway = 'giftStatusFromGiveaway';
  static const giftStatusUnclaimed = 'giftStatusUnclaimed';

  /// "[Transfer] {value1}": a Gram transfer's preview; `{value1}` is
  /// `GramAmount.format` of the absolute amount.
  static const tdMessageTransferValue1 = 'tdMessageTransferValue1';
  static const transferFooterGram = 'transferFooterGram';
  static const transferStatusReceived = 'transferStatusReceived';
  static const transferStatusSent = 'transferStatusSent';
  static const transferStatusSending = 'transferStatusSending';
  static const transferStatusFailed = 'transferStatusFailed';
  static const transferStatusFailedRetry = 'transferStatusFailedRetry';
  static const transferEncryptedComment = 'transferEncryptedComment';
  static const transferCardHint = 'transferCardHint';
  static const transferDetailFromValue1 = 'transferDetailFromValue1';
  static const transferDetailToValue1 = 'transferDetailToValue1';
  static const transferSheetFrom = 'transferSheetFrom';
  static const transferSheetTo = 'transferSheetTo';
  static const transferSheetDate = 'transferSheetDate';
  static const transferNetworkFee = 'transferNetworkFee';
  static const transferNetworkFeeFree = 'transferNetworkFeeFree';
  static const transferSheetTransactionId = 'transferSheetTransactionId';
  static const transferSheetViewInExplorer = 'transferSheetViewInExplorer';

  /// Counted (`AppStrings.plural`): `{count}` Stars.
  static const giftStarsCount = 'giftStarsCount';

  /// Counted: a Telegram Premium duration with the product name (sheet).
  static const giftPremiumMonths = 'giftPremiumMonths';
  static const giftPremiumDays = 'giftPremiumDays';

  /// Counted: the bare duration (card second line; the title names Premium).
  static const giftDurationMonths = 'giftDurationMonths';
  static const giftDurationDays = 'giftDurationDays';
  static const tdMessageBoostedChannel = 'tdMessageBoostedChannel';
  static const tdMessageChannelCreated = 'tdMessageChannelCreated';
  static const tdMessageChannelNameChanged = 'tdMessageChannelNameChanged';
  static const tdMessageChannelPhotoDeleted = 'tdMessageChannelPhotoDeleted';
  static const tdMessageChannelPhotoUpdated = 'tdMessageChannelPhotoUpdated';
  static const tdMessageChannelVideoChatEnded =
      'tdMessageChannelVideoChatEnded';
  static const tdMessageChannelVideoChatStarted =
      'tdMessageChannelVideoChatStarted';
  static const tdMessageGroupCreated = 'tdMessageGroupCreated';
  static const tdMessageGroupNameChanged = 'tdMessageGroupNameChanged';
  static const tdMessageGroupPhotoDeleted = 'tdMessageGroupPhotoDeleted';
  static const tdMessageGroupPhotoUpdated = 'tdMessageGroupPhotoUpdated';
  static const tdMessageGroupUpgraded = 'tdMessageGroupUpgraded';
  static const tdMessageGroupVideoChatEnded = 'tdMessageGroupVideoChatEnded';
  static const tdMessageGroupVideoChatStarted =
      'tdMessageGroupVideoChatStarted';
  static const tdMessageHoursDuration = 'tdMessageHoursDuration';
  static const tdMessageJoinedChannel = 'tdMessageJoinedChannel';
  static const tdMessageJoinedChannelByLink = 'tdMessageJoinedChannelByLink';
  static const tdMessageJoinedGroupByLink = 'tdMessageJoinedGroupByLink';
  static const tdMessageLastSeenMonthDay = 'tdMessageLastSeenMonthDay';
  static const tdMessageLastSeenTodayTime = 'tdMessageLastSeenTodayTime';
  static const tdMessageLastSeenUnknown = 'tdMessageLastSeenUnknown';
  static const tdMessageLastSeenYearMonthDay = 'tdMessageLastSeenYearMonthDay';
  static const tdMessageLastSeenYesterdayTime =
      'tdMessageLastSeenYesterdayTime';
  static const tdMessageMemberLeftChannel = 'tdMessageMemberLeftChannel';
  static const tdMessageMemberLeftGroup = 'tdMessageMemberLeftGroup';
  static const tdMessageMessagePinned = 'tdMessageMessagePinned';
  static const tdMessageMinutesDuration = 'tdMessageMinutesDuration';
  static const tdMessageMusic = 'tdMessageMusic';
  static const tdMessageNewMemberJoinedChannel =
      'tdMessageNewMemberJoinedChannel';
  static const tdMessageNewMemberJoinedGroup = 'tdMessageNewMemberJoinedGroup';
  static const tdMessageNoAudio = 'tdMessageNoAudio';
  static const tdMessageNoFiles = 'tdMessageNoFiles';
  static const tdMessageNoLinks = 'tdMessageNoLinks';
  static const tdMessageNoMembers = 'tdMessageNoMembers';
  static const tdMessageNoPhotoVideo = 'tdMessageNoPhotoVideo';
  static const tdMessageNoStickers = 'tdMessageNoStickers';
  static const tdMessageNoVoice = 'tdMessageNoVoice';
  static const tdMessagePaidContent = 'tdMessagePaidContent';
  static const tdMessagePaidMessagePriceChanged =
      'tdMessagePaidMessagePriceChanged';
  static const tdMessagePaidMessagesDisabled = 'tdMessagePaidMessagesDisabled';
  static const tdMessagePaidMessageSettingsChanged =
      'tdMessagePaidMessageSettingsChanged';
  static const tdMessagePhotoVideo = 'tdMessagePhotoVideo';
  static const tdMessagePoll = 'tdMessagePoll';
  static const tdMessageProduct = 'tdMessageProduct';
  static const tdMessageProtectedContentDisabled =
      'tdMessageProtectedContentDisabled';
  static const tdMessageProtectedContentEnabled =
      'tdMessageProtectedContentEnabled';
  static const tdMessageSecondsDuration = 'tdMessageSecondsDuration';
  static const tdMessageSticker = 'tdMessageSticker';
  static const tdMessageStickerPreview = 'tdMessageStickerPreview';
  static const tdMessageStickerWithEmoji = 'tdMessageStickerWithEmoji';
  static const tdMessageSubmission = 'tdMessageSubmission';
  static const tdMessageSystemMessage = 'tdMessageSystemMessage';
  static const tdMessageUnsupportedCurrentVersion =
      'tdMessageUnsupportedCurrentVersion';
  static const tdMessageUserJoinedTelegram = 'tdMessageUserJoinedTelegram';
  static const tdMessageVideoCall = 'tdMessageVideoCall';
  static const tdMessageVideoMessage = 'tdMessageVideoMessage';
  static const tdMessageVoiceCall = 'tdMessageVoiceCall';
  static const themeApplePingFangFamily = 'themeApplePingFangFamily';
  static const themeClassicName = 'themeClassicName';
  static const themeDarkName = 'themeDarkName';
  static const themeDayName = 'themeDayName';
  static const themeEnablePromptAction = 'themeEnablePromptAction';
  static const themeEnablePromptMessage = 'themeEnablePromptMessage';
  static const themeEnablePromptTitle = 'themeEnablePromptTitle';
  static const themeGroupAssistantSecondPageFirst =
      'themeGroupAssistantSecondPageFirst';
  static const themeGroupAssistantSortByTime = 'themeGroupAssistantSortByTime';
  static const themeGroupAssistantTopCollapsed =
      'themeGroupAssistantTopCollapsed';
  static const themeModeDark = 'themeModeDark';
  static const themeModeLight = 'themeModeLight';
  static const themeNightName = 'themeNightName';
  static const themePingFangHongKong = 'themePingFangHongKong';
  static const themePingFangSimplifiedChinese =
      'themePingFangSimplifiedChinese';
  static const themePingFangTraditionalChinese =
      'themePingFangTraditionalChinese';
  static const themeSystemMonospace = 'themeSystemMonospace';
  static const themeUnreadChatCount = 'themeUnreadChatCount';
  static const themeUnreadCountCapAt99 = 'themeUnreadCountCapAt99';
  static const themeUnreadCountShowActual = 'themeUnreadCountShowActual';
  static const themeUnreadMessageCount = 'themeUnreadMessageCount';
  static const topicChatAllFilter = 'topicChatAllFilter';
  static const topicChatAllTopics = 'topicChatAllTopics';
  static const topicChatAwaitingYourPost = 'topicChatAwaitingYourPost';
  static const topicChatBeKindPrompt = 'topicChatBeKindPrompt';
  static const topicChatBotNewThreadBody = 'topicChatBotNewThreadBody';
  static const topicChatBotNewThreadTitle = 'topicChatBotNewThreadTitle';
  static const topicChatBrowseCount = 'topicChatBrowseCount';
  static const topicChatChannelMembers = 'topicChatChannelMembers';
  static const topicChatChannelMessages = 'topicChatChannelMessages';
  static const topicChatChannelNumber = 'topicChatChannelNumber';
  static const topicChatChannelSettings = 'topicChatChannelSettings';
  static const topicChatCloseTopic = 'topicChatCloseTopic';
  static const topicChatCommentCount = 'topicChatCommentCount';
  static const topicChatComposerPlaceholder = 'topicChatComposerPlaceholder';
  static const topicChatExpand = 'topicChatExpand';
  static const topicChatGroupChatTitle = 'topicChatGroupChatTitle';
  static const topicChatInvite = 'topicChatInvite';
  static const topicChatLeaveChannel = 'topicChatLeaveChannel';
  static const topicChatLikeCommentSummary = 'topicChatLikeCommentSummary';
  static const topicChatLoading = 'topicChatLoading';
  static const topicChatMarkAllRead = 'topicChatMarkAllRead';
  static const topicChatMarkAllReadFailed = 'topicChatMarkAllReadFailed';
  static const topicChatMemberCount = 'topicChatMemberCount';
  static const topicChatMuteFailed = 'topicChatMuteFailed';
  static const topicChatMuteMessagesToggle = 'topicChatMuteMessagesToggle';
  static const topicChatMyProfile = 'topicChatMyProfile';
  static const topicChatNoMoreContent = 'topicChatNoMoreContent';
  static const topicChatPinnedPrefix = 'topicChatPinnedPrefix';
  static const topicChatPinToggle = 'topicChatPinToggle';
  static const topicChatPublish = 'topicChatPublish';
  static const topicChatReopenTopic = 'topicChatReopenTopic';
  static const topicChatReplyCount = 'topicChatReplyCount';
  static const topicChatSearch = 'topicChatSearch';
  static const topicChatSetPinnedFailed = 'topicChatSetPinnedFailed';
  static const topicChatShare = 'topicChatShare';
  static const topicChatTopicCount = 'topicChatTopicCount';
  static const topicChatTopicTitle = 'topicChatTopicTitle';
  static const topicChatUsers = 'topicChatUsers';
  static const topicPostContentActionFailed = 'topicPostContentActionFailed';
  static const topicPostContentCopied = 'topicPostContentCopied';
  static const topicPostContentCopiedQuery = 'topicPostContentCopiedQuery';
  static const topicPostContentFile = 'topicPostContentFile';
  static const transferBoostChunkSize = 'transferBoostChunkSize';
  static const transferBoostDescription = 'transferBoostDescription';
  static const transferBoostDisabled = 'transferBoostDisabled';
  static const transferBoostDownload = 'transferBoostDownload';
  static const transferBoostDownloadSection = 'transferBoostDownloadSection';
  static const transferBoostEnabled = 'transferBoostEnabled';
  static const transferBoostMaximum = 'transferBoostMaximum';
  static const transferBoostMedium = 'transferBoostMedium';
  static const transferBoostParallelism = 'transferBoostParallelism';
  static const transferBoostRestartRequired = 'transferBoostRestartRequired';
  static const transferBoostTitle = 'transferBoostTitle';
  static const transferBoostUpload = 'transferBoostUpload';
  static const transferBoostUploadSection = 'transferBoostUploadSection';
  static const translationInternalNoExternalApi =
      'translationInternalNoExternalApi';
  static const translationDisplayBoth = 'translationDisplayBoth';
  static const translationDisplayQuote = 'translationDisplayQuote';
  static const translationDisplayTranslatedOnly =
      'translationDisplayTranslatedOnly';
  static const translationAiProviderUnavailable =
      'translationAiProviderUnavailable';
  static const translationLanguageTraditionalChinese =
      'translationLanguageTraditionalChinese';
  static const translationLibreTranslateNoResult =
      'translationLibreTranslateNoResult';
  static const translationLibreTranslateUrlRequired =
      'translationLibreTranslateUrlRequired';
  static const translationLingvaNoResult = 'translationLingvaNoResult';
  static const translationGoogleCloudApiKeyRequired =
      'translationGoogleCloudApiKeyRequired';
  static const translationGoogleCloudName = 'translationGoogleCloudName';
  static const translationGoogleCloudPrivacy = 'translationGoogleCloudPrivacy';
  static const translationMlKitLocal = 'translationMlKitLocal';
  static const translationMyMemoryNoResult = 'translationMyMemoryNoResult';
  static const translationNativeCancelledOrTimedOut =
      'translationNativeCancelledOrTimedOut';
  static const translationNativeNoExternalApi =
      'translationNativeNoExternalApi';
  static const translationNativeNoResult = 'translationNativeNoResult';
  static const translationServiceInvalidResponse =
      'translationServiceInvalidResponse';
  static const translationServiceReturnedStatus =
      'translationServiceReturnedStatus';
  static const translationServiceUrlInvalid = 'translationServiceUrlInvalid';
  static const translationSettingsService = 'translationSettingsService';
  static const translationSettingsAiDescription =
      'translationSettingsAiDescription';
  static const translationSettingsAiEnabled = 'translationSettingsAiEnabled';
  static const translationSettingsAiProvider = 'translationSettingsAiProvider';
  static const translationSettingsAiPrompt = 'translationSettingsAiPrompt';
  static const translationSettingsAiPromptCustom =
      'translationSettingsAiPromptCustom';
  static const translationSettingsAiPromptDefault =
      'translationSettingsAiPromptDefault';
  static const translationSettingsAiPromptDescription =
      'translationSettingsAiPromptDescription';
  static const translationSettingsAiPromptReset =
      'translationSettingsAiPromptReset';
  static const translationSettingsAiSection = 'translationSettingsAiSection';
  static const translationSettingsShowTranslateButton =
      'translationSettingsShowTranslateButton';
  static const translationSettingsDoNotTranslate =
      'translationSettingsDoNotTranslate';
  static const translationSettingsDisplayStyle =
      'translationSettingsDisplayStyle';
  static const translationSettingsLanguageCount =
      'translationSettingsLanguageCount';
  static const translationSettingsNone = 'translationSettingsNone';
  static const translationSettingsFallbackDescription =
      'translationSettingsFallbackDescription';
  static const translationSettingsOptionsSection =
      'translationSettingsOptionsSection';
  static const translationSettingsOptionUnavailable =
      'translationSettingsOptionUnavailable';
  static const translationSettingsTargetLanguage =
      'translationSettingsTargetLanguage';
  static const translationSettingsStandardSection =
      'translationSettingsStandardSection';
  static const translationSettingsTitle = 'translationSettingsTitle';
  static const translationSettingsTranslateChats =
      'translationSettingsTranslateChats';
  static const translationSystem = 'translationSystem';
  static const translationTelegram = 'translationTelegram';
  static const updateAction = 'updateAction';
  static const updateDownloadingTitle = 'updateDownloadingTitle';
  static const updateDownloadRetrying = 'updateDownloadRetrying';
  static const updateInstallAction = 'updateInstallAction';
  static const updateLater = 'updateLater';
  static const updateManagedInstall = 'updateManagedInstall';
  static const updateNewVersionFound = 'updateNewVersionFound';
  static const updateOpenReleasePage = 'updateOpenReleasePage';
  static const updateProgressOfTotal = 'updateProgressOfTotal';
  static const updateReady = 'updateReady';
  static const updateStageDownloading = 'updateStageDownloading';
  static const updateStageExtracting = 'updateStageExtracting';
  static const updateStageStaging = 'updateStageStaging';
  static const updateStageVerifying = 'updateStageVerifying';
  static const videoNotePaused = 'videoNotePaused';
  static const videoPlaybackFinishedAsk = 'videoPlaybackFinishedAsk';
  static const videoPlaybackFinishedAutoplayNext =
      'videoPlaybackFinishedAutoplayNext';
  static const videoPlaybackFinishedReplay = 'videoPlaybackFinishedReplay';
  static const videoPlaybackFinishedReturnToChat =
      'videoPlaybackFinishedReturnToChat';
  static const videoPlaybackHorizontalSwipe = 'videoPlaybackHorizontalSwipe';
  static const videoPlaybackLeftVerticalSwipe =
      'videoPlaybackLeftVerticalSwipe';
  static const videoPlaybackRightVerticalSwipe =
      'videoPlaybackRightVerticalSwipe';
  static const videoPlaybackAndroidCompatibility =
      'videoPlaybackAndroidCompatibility';
  static const videoPlaybackAndroidCompatibilityHint =
      'videoPlaybackAndroidCompatibilityHint';
  static const videoPlaybackSettingsTitle = 'videoPlaybackSettingsTitle';
  static const videoPlaybackSwipeAdjustBrightness =
      'videoPlaybackSwipeAdjustBrightness';
  static const videoPlaybackSwipeAdjustProgress =
      'videoPlaybackSwipeAdjustProgress';
  static const videoPlaybackSwipeAdjustVolume =
      'videoPlaybackSwipeAdjustVolume';
  static const videoPlaybackSwipeChangeVideo = 'videoPlaybackSwipeChangeVideo';
  static const videoPlaybackSwipeDisabled = 'videoPlaybackSwipeDisabled';
  static const videoPlaybackSwipeSkipTenSeconds =
      'videoPlaybackSwipeSkipTenSeconds';
  static const videoPlaybackWhenFinished = 'videoPlaybackWhenFinished';
  static const videoPlayerCachedLocally = 'videoPlayerCachedLocally';
  static const videoPlayerCannotPlay = 'videoPlayerCannotPlay';
  static const videoPlayerFinished = 'videoPlayerFinished';
  static const videoPlayerForwardUnsupported = 'videoPlayerForwardUnsupported';
  static const videoPlayerFullscreen = 'videoPlayerFullscreen';
  static const videoPlayerLoadFailed = 'videoPlayerLoadFailed';
  static const videoPlayerLoading = 'videoPlayerLoading';
  static const videoPlayerNextVideo = 'videoPlayerNextVideo';
  static const videoPlayerNoNextVideo = 'videoPlayerNoNextVideo';
  static const videoPlayerNoPreviousVideo = 'videoPlayerNoPreviousVideo';
  static const videoPlayerOrientationChangeFailed =
      'videoPlayerOrientationChangeFailed';
  static const videoPlayerPictureInPicture = 'videoPlayerPictureInPicture';
  static const videoPlayerPictureInPictureFailed =
      'videoPlayerPictureInPictureFailed';
  static const videoPlayerPlayHorizontally = 'videoPlayerPlayHorizontally';
  static const videoPlayerPlaybackSpeed = 'videoPlayerPlaybackSpeed';
  static const videoPlayerPlayNext = 'videoPlayerPlayNext';
  static const videoPlayerPreviousVideo = 'videoPlayerPreviousVideo';
  static const videoPlayerReplay = 'videoPlayerReplay';
  static const videoPlayerReturnToChat = 'videoPlayerReturnToChat';
  static const videoPlayerSplitScreen = 'videoPlayerSplitScreen';
  static const videoPlayerStreamingWhileDownloading =
      'videoPlayerStreamingWhileDownloading';
  static const videoPlayerSwipeFurther = 'videoPlayerSwipeFurther';
  static const videoPlayerToggleDisplayMode = 'videoPlayerToggleDisplayMode';
  static const videoPlayerUpNext = 'videoPlayerUpNext';
  static const videoPlayerUseSystemOrientation =
      'videoPlayerUseSystemOrientation';
  static const videoPlayerWaitingForFile = 'videoPlayerWaitingForFile';
  static const blockingBlocklist = 'blockingBlocklist';
  static const blockingCountry = 'blockingCountry';
  static const blockingCountryDescription = 'blockingCountryDescription';
  static const blockingCountryOff = 'blockingCountryOff';
  static const blockingCountrySearch = 'blockingCountrySearch';
  static const blockingCountrySelected = 'blockingCountrySelected';
  static const blockingExemptCommonPrivateGroup =
      'blockingExemptCommonPrivateGroup';
  static const blockingExemptNonDefaultAvatar =
      'blockingExemptNonDefaultAvatar';
  static const blockingExemptPlainText = 'blockingExemptPlainText';
  static const blockingExemptThreeCommonGroups =
      'blockingExemptThreeCommonGroups';
  static const blockingExemptions = 'blockingExemptions';
  static const blockingTitle = 'blockingTitle';
  static const messagePollVotes = 'messagePollVotes';
  static const messageLinkCopied = 'messageLinkCopied';
  static const messageLinkCopyEmail = 'messageLinkCopyEmail';
  static const messageLinkCopyHashtag = 'messageLinkCopyHashtag';
  static const messageLinkCopyUsername = 'messageLinkCopyUsername';
  static const messageLinkShareQr = 'messageLinkShareQr';
  static const messagePollClosed = 'messagePollClosed';
  static const messagePollStop = 'messagePollStop';
  static const messagePollStopConfirm = 'messagePollStopConfirm';
  static const messageChecklistProgress = 'messageChecklistProgress';
  static const messageChecklistAdd = 'messageChecklistAdd';
  static const messageChecklistNewTask = 'messageChecklistNewTask';
  static const messageChecklistTaskHint = 'messageChecklistTaskHint';
  static const messageStoryShared = 'messageStoryShared';
  static const messageStoryMention = 'messageStoryMention';
  static const messageStoryOpen = 'messageStoryOpen';
  static const sharedContactViewProfile = 'sharedContactViewProfile';
  static const sharedContactMessage = 'sharedContactMessage';
  static const sharedContactCall = 'sharedContactCall';
  static const sharedContactCopyNumber = 'sharedContactCopyNumber';
  static const sharedContactAdd = 'sharedContactAdd';
  static const sharedContactAdded = 'sharedContactAdded';
  static const sharedContactAddFailed = 'sharedContactAddFailed';
  static const composerVenue = 'composerVenue';
  static const composerVenueName = 'composerVenueName';
  static const composerVenueAddress = 'composerVenueAddress';
  static const composerContact = 'composerContact';
  static const contactShareTitle = 'contactShareTitle';
  static const contactShareSearch = 'contactShareSearch';
  static const contactShareEmpty = 'contactShareEmpty';
  static const composerMediaSearch = 'composerMediaSearch';
  static const composerMediaSearchEmpty = 'composerMediaSearchEmpty';
  static const composerMediaPicker = 'composerMediaPicker';
  static const storyReplyHint = 'storyReplyHint';
  static const storyReplySent = 'storyReplySent';
  static const storyShare = 'storyShare';
  static const storyShared = 'storyShared';
  static const storyReport = 'storyReport';
  static const storyReported = 'storyReported';
  static const storyReportDetails = 'storyReportDetails';
  static const storyActionFailed = 'storyActionFailed';
  static const channelDirectMessages = 'channelDirectMessages';
  static const channelDirectMessagesEmpty = 'channelDirectMessagesEmpty';
  static const channelDirectMessagesReload = 'channelDirectMessagesReload';
  static const channelDirectMessagesUnknownSender =
      'channelDirectMessagesUnknownSender';
  static const channelDirectMessagesDraft = 'channelDirectMessagesDraft';
  static const channelDirectMessagesNoMessages =
      'channelDirectMessagesNoMessages';
  static const channelDirectMessagesLoadMore = 'channelDirectMessagesLoadMore';
  static const channelDirectMessagesStartConversation =
      'channelDirectMessagesStartConversation';
  static const channelDirectMessagesReplyHint =
      'channelDirectMessagesReplyHint';
  static const channelDirectMessagesReplying = 'channelDirectMessagesReplying';
  static const channelDirectMessagesOlder = 'channelDirectMessagesOlder';
  static const channelDirectMessagesRevenueLoading =
      'channelDirectMessagesRevenueLoading';
  static const channelDirectMessagesRevenue = 'channelDirectMessagesRevenue';
  static const channelDirectMessagesRequirePayment =
      'channelDirectMessagesRequirePayment';
  static const channelDirectMessagesAllowFree =
      'channelDirectMessagesAllowFree';
  static const channelDirectMessagesMarkRead = 'channelDirectMessagesMarkRead';
  static const channelDirectMessagesMarkUnread =
      'channelDirectMessagesMarkUnread';
  static const channelDirectMessagesReadReactions =
      'channelDirectMessagesReadReactions';
  static const channelDirectMessagesUnpinAll = 'channelDirectMessagesUnpinAll';
  static const channelDirectMessagesClear = 'channelDirectMessagesClear';
  static const channelDirectMessagesClearRange =
      'channelDirectMessagesClearRange';
  static const channelDirectMessagesRangeStart =
      'channelDirectMessagesRangeStart';
  static const channelDirectMessagesRangeEnd = 'channelDirectMessagesRangeEnd';
  static const channelDirectMessagesClearRangeConfirm =
      'channelDirectMessagesClearRangeConfirm';
  static const channelDirectMessagesRefundTitle =
      'channelDirectMessagesRefundTitle';
  static const channelDirectMessagesRefundMessage =
      'channelDirectMessagesRefundMessage';
  static const channelDirectMessagesAllowAndRefund =
      'channelDirectMessagesAllowAndRefund';
  static const channelDirectMessagesAllowOnly =
      'channelDirectMessagesAllowOnly';
  static const channelDirectMessagesClearConfirm =
      'channelDirectMessagesClearConfirm';
  static const suggestedPostPending = 'suggestedPostPending';
  static const suggestedPostApproved = 'suggestedPostApproved';
  static const suggestedPostApprovalFailed = 'suggestedPostApprovalFailed';
  static const suggestedPostDeclined = 'suggestedPostDeclined';
  static const suggestedPostPaid = 'suggestedPostPaid';
  static const suggestedPostRefunded = 'suggestedPostRefunded';
  static const suggestedPostRefundDeleted = 'suggestedPostRefundDeleted';
  static const suggestedPostRefundPayment = 'suggestedPostRefundPayment';
  static const suggestedPostOffer = 'suggestedPostOffer';
  static const suggestedPostOfferUnavailable = 'suggestedPostOfferUnavailable';
  static const suggestedPostApprove = 'suggestedPostApprove';
  static const suggestedPostDecline = 'suggestedPostDecline';
  static const suggestedPostEditOffer = 'suggestedPostEditOffer';
  static const suggestedPostSuggestChanges = 'suggestedPostSuggestChanges';
  static const suggestedPostEditText = 'suggestedPostEditText';
  static const suggestedPostDeclineTitle = 'suggestedPostDeclineTitle';
  static const suggestedPostDeclineComment = 'suggestedPostDeclineComment';
  static const suggestedPostComposerTitle = 'suggestedPostComposerTitle';
  static const suggestedPostTextHint = 'suggestedPostTextHint';
  static const suggestedPostAddMedia = 'suggestedPostAddMedia';
  static const suggestedPostPrice = 'suggestedPostPrice';
  static const suggestedPostFree = 'suggestedPostFree';
  static const suggestedPostStars = 'suggestedPostStars';
  static const suggestedPostTon = 'suggestedPostTon';
  static const suggestedPostStarAmount = 'suggestedPostStarAmount';
  static const suggestedPostTonAmount = 'suggestedPostTonAmount';
  static const suggestedPostAnyTime = 'suggestedPostAnyTime';
  static const suggestedPostSubmitOffer = 'suggestedPostSubmitOffer';
  static const suggestedPostSubmit = 'suggestedPostSubmit';
  static const suggestedPostTextRequired = 'suggestedPostTextRequired';
  static const suggestedPostInvalidAmount = 'suggestedPostInvalidAmount';
  static const suggestedPostAmountRange = 'suggestedPostAmountRange';
  static const suggestedPostScheduleRange = 'suggestedPostScheduleRange';
  static const accountSecurityAccountInactivity =
      'accountSecurityAccountInactivity';
  static const accountSecurityCancelEmailChange =
      'accountSecurityCancelEmailChange';
  static const accountSecurityChangePhoneNumber =
      'accountSecurityChangePhoneNumber';
  static const accountSecurityConfirmNewPassword =
      'accountSecurityConfirmNewPassword';
  static const accountSecurityCurrentPassword =
      'accountSecurityCurrentPassword';
  static const accountSecurityDeleteAccountIfAwayFor =
      'accountSecurityDeleteAccountIfAwayFor';
  static const accountSecurityDeleteAccount = 'accountSecurityDeleteAccount';
  static const accountSecurityDeleteAccountVariant2 =
      'accountSecurityDeleteAccountVariant2';
  static const accountSecurityNewPassword = 'accountSecurityNewPassword';
  static const accountSecurityNewPhoneNumber = 'accountSecurityNewPhoneNumber';
  static const accountSecurityNewRecoveryEmail =
      'accountSecurityNewRecoveryEmail';
  static const accountSecurityPasswordHint = 'accountSecurityPasswordHint';
  static const accountSecurityPasswordRecovery =
      'accountSecurityPasswordRecovery';
  static const accountSecurityPermanentlyDeleteTelegramAccount =
      'accountSecurityPermanentlyDeleteTelegramAccount';
  static const accountSecurityReasonOptional = 'accountSecurityReasonOptional';
  static const accountSecurityRecoverOrResetPassword =
      'accountSecurityRecoverOrResetPassword';
  static const accountSecurityRecoverPassword =
      'accountSecurityRecoverPassword';
  static const accountSecurityRecoveryCode = 'accountSecurityRecoveryCode';
  static const accountSecurityRecoveryEmail = 'accountSecurityRecoveryEmail';
  static const accountSecurityRecoveryEmailRecommended =
      'accountSecurityRecoveryEmailRecommended';
  static const accountSecurityRemovePassword = 'accountSecurityRemovePassword';
  static const accountSecurityRemoveTwoStepPassword =
      'accountSecurityRemoveTwoStepPassword';
  static const accountSecuritySendRecoveryCode =
      'accountSecuritySendRecoveryCode';
  static const accountSecuritySendVerificationCode =
      'accountSecuritySendVerificationCode';
  static const accountSecurityTwoStepPassword =
      'accountSecurityTwoStepPassword';
  static const accountSecurityTwoStepPasswordIfEnabled =
      'accountSecurityTwoStepPasswordIfEnabled';
  static const accountSecurityTwoStepVerification =
      'accountSecurityTwoStepVerification';
  static const accountSecurityVerifyRecoveryEmail =
      'accountSecurityVerifyRecoveryEmail';
  static const autoDownloadSettingsAutomaticDownload =
      'autoDownloadSettingsAutomaticDownload';
  static const autoDownloadSettingsAutomaticMediaDownload =
      'autoDownloadSettingsAutomaticMediaDownload';
  static const autoDownloadSettingsFileSizeLimits =
      'autoDownloadSettingsFileSizeLimits';
  static const autoDownloadSettingsPreloadingAndCalls =
      'autoDownloadSettingsPreloadingAndCalls';
  static const businessSettingsAddInterval = 'businessSettingsAddInterval';
  static const businessSettingsBusinessCapabilitiesCouldNotBeLoadedForThis =
      'businessSettingsBusinessCapabilitiesCouldNotBeLoadedForThis';
  static const businessSettingsChooseOptionalGreetingSticker =
      'businessSettingsChooseOptionalGreetingSticker';
  static const businessSettingsConnectedBotDescription =
      'businessSettingsConnectedBotDescription';
  static const businessSettingsGreetingSticker =
      'businessSettingsGreetingSticker';
  static const businessSettingsGreetingStickerSelected =
      'businessSettingsGreetingStickerSelected';
  static const businessSettingsLinkOpenCount = 'businessSettingsLinkOpenCount';
  static const businessSettingsQuickRepliesDescription =
      'businessSettingsQuickRepliesDescription';
  static const businessSettingsTelegramBusinessToolsRequireTelegramPremiumYourProfile =
      'businessSettingsTelegramBusinessToolsRequireTelegramPremiumYourProfile';
  static const businessToolsAddExcludedChat = 'businessToolsAddExcludedChat';
  static const businessToolsAddMessage = 'businessToolsAddMessage';
  static const businessToolsAddSelectedChat = 'businessToolsAddSelectedChat';
  static const businessToolsAfterInactiveDays =
      'businessToolsAfterInactiveDays';
  static const businessToolsAlways = 'businessToolsAlways';
  static const businessToolsAutomatedMessages =
      'businessToolsAutomatedMessages';
  static const businessToolsAutomatedMessagesUseOneOfYourQuickReply =
      'businessToolsAutomatedMessagesUseOneOfYourQuickReply';
  static const businessToolsAwayMessage = 'businessToolsAwayMessage';
  static const businessToolsBotRights = 'businessToolsBotRights';
  static const businessToolsBotUsername = 'businessToolsBotUsername';
  static const businessToolsChatAccess = 'businessToolsChatAccess';
  static const businessToolsCheck = 'businessToolsCheck';
  static const businessToolsChooseAnotherStickerSet =
      'businessToolsChooseAnotherStickerSet';
  static const businessToolsChoosePrivateChat =
      'businessToolsChoosePrivateChat';
  static const businessToolsConnectedBot = 'businessToolsConnectedBot';
  static const businessToolsCreateQuickReply = 'businessToolsCreateQuickReply';
  static const businessToolsCreateQuickReplyLocation =
      'businessToolsCreateQuickReplyLocation';
  static const businessToolsCreateReusableRepliesDescription =
      'businessToolsCreateReusableRepliesDescription';
  static const businessToolsCustomSchedule = 'businessToolsCustomSchedule';
  static const businessToolsDeleteMessage = 'businessToolsDeleteMessage';
  static const businessToolsDeleteMessageDescription =
      'businessToolsDeleteMessageDescription';
  static const businessToolsDeleteQuickReply = 'businessToolsDeleteQuickReply';
  static const businessToolsDeleteQuickReplyVariant2 =
      'businessToolsDeleteQuickReplyVariant2';
  static const businessToolsDeleteQuickReplyDescription =
      'businessToolsDeleteQuickReplyDescription';
  static const businessToolsDisconnect = 'businessToolsDisconnect';
  static const businessToolsDisconnectBot = 'businessToolsDisconnectBot';
  static const businessToolsDisconnectBotVariant2 =
      'businessToolsDisconnectBotVariant2';
  static const businessToolsDisconnectBotDescription =
      'businessToolsDisconnectBotDescription';
  static const businessToolsEditQuickReply = 'businessToolsEditQuickReply';
  static const businessToolsEnds = 'businessToolsEnds';
  static const businessToolsExistingChats = 'businessToolsExistingChats';
  static const businessToolsExcludedChatCount =
      'businessToolsExcludedChatCount';
  static const businessToolsGreetingMessage = 'businessToolsGreetingMessage';
  static const businessToolsGreetingSticker = 'businessToolsGreetingSticker';
  static const businessToolsInvertSelectedChats =
      'businessToolsInvertSelectedChats';
  static const businessToolsMessage = 'businessToolsMessage';
  static const businessToolsMessageCount = 'businessToolsMessageCount';
  static const businessToolsMessages = 'businessToolsMessages';
  static const businessToolsNewChats = 'businessToolsNewChats';
  static const businessToolsNewQuickReply = 'businessToolsNewQuickReply';
  static const businessToolsNoQuickReplies = 'businessToolsNoQuickReplies';
  static const businessToolsNoQuickRepliesAvailable =
      'businessToolsNoQuickRepliesAvailable';
  static const businessToolsNoStickersInThisSet =
      'businessToolsNoStickersInThisSet';
  static const businessToolsNonContacts = 'businessToolsNonContacts';
  static const businessToolsOutsideOpeningHours =
      'businessToolsOutsideOpeningHours';
  static const businessToolsPauseBotInThisChat =
      'businessToolsPauseBotInThisChat';
  static const businessToolsQuickReplies = 'businessToolsQuickReplies';
  static const businessToolsQuickRepliesUnavailable =
      'businessToolsQuickRepliesUnavailable';
  static const businessToolsQuickRepliesUnavailableDescription =
      'businessToolsQuickRepliesUnavailableDescription';
  static const businessToolsQuickRepliesPremiumRequired =
      'businessToolsQuickRepliesPremiumRequired';
  static const businessToolsQuickReply = 'businessToolsQuickReply';
  static const businessToolsRecipients = 'businessToolsRecipients';
  static const businessToolsRemoveFromThisChat =
      'businessToolsRemoveFromThisChat';
  static const businessToolsReusableResponse = 'businessToolsReusableResponse';
  static const businessToolsReplyToChat = 'businessToolsReplyToChat';
  static const businessToolsRightChangeGiftSettings =
      'businessToolsRightChangeGiftSettings';
  static const businessToolsRightDeleteAllMessages =
      'businessToolsRightDeleteAllMessages';
  static const businessToolsRightDeleteSentMessages =
      'businessToolsRightDeleteSentMessages';
  static const businessToolsRightEditAccountBio =
      'businessToolsRightEditAccountBio';
  static const businessToolsRightEditAccountName =
      'businessToolsRightEditAccountName';
  static const businessToolsRightEditProfilePhoto =
      'businessToolsRightEditProfilePhoto';
  static const businessToolsRightEditUsername =
      'businessToolsRightEditUsername';
  static const businessToolsRightManageStories =
      'businessToolsRightManageStories';
  static const businessToolsRightReadMessages =
      'businessToolsRightReadMessages';
  static const businessToolsRightReplyToMessages =
      'businessToolsRightReplyToMessages';
  static const businessToolsRightSellGifts = 'businessToolsRightSellGifts';
  static const businessToolsRightTransferOrUpgradeGifts =
      'businessToolsRightTransferOrUpgradeGifts';
  static const businessToolsRightTransferStars =
      'businessToolsRightTransferStars';
  static const businessToolsRightViewGiftsAndStars =
      'businessToolsRightViewGiftsAndStars';
  static const businessToolsSchedule = 'businessToolsSchedule';
  static const businessToolsSelectedBot = 'businessToolsSelectedBot';
  static const businessToolsSelectedChatCount =
      'businessToolsSelectedChatCount';
  static const businessToolsSendAfterNoActivityFor =
      'businessToolsSendAfterNoActivityFor';
  static const businessToolsSendAwayMessage = 'businessToolsSendAwayMessage';
  static const businessToolsSendGreetingMessage =
      'businessToolsSendGreetingMessage';
  static const businessToolsSendOnlyWhileOffline =
      'businessToolsSendOnlyWhileOffline';
  static const businessToolsShortcut = 'businessToolsShortcut';
  static const businessToolsStarts = 'businessToolsStarts';
  static const callsRefreshCalls = 'callsRefreshCalls';
  static const channelDirectMessagesRefreshDirectMessages =
      'channelDirectMessagesRefreshDirectMessages';
  static const chatAddPollOption = 'chatAddPollOption';
  static const chatAdministratorEditTransferOwnership =
      'chatAdministratorEditTransferOwnership';
  static const chatFolderManagementAllChats = 'chatFolderManagementAllChats';
  static const chatFolderManagementDeleteFolder =
      'chatFolderManagementDeleteFolder';
  static const chatFolderManagementDeleteThisInviteLink =
      'chatFolderManagementDeleteThisInviteLink';
  static const chatFolderManagementFolderInviteLinks =
      'chatFolderManagementFolderInviteLinks';
  static const chatFolderManagementKeepChats = 'chatFolderManagementKeepChats';
  static const chatFolderManagementNoInviteLinksYet =
      'chatFolderManagementNoInviteLinksYet';
  static const chatFolderManagementOptionalLinkName =
      'chatFolderManagementOptionalLinkName';
  static const chatFolderManagementThisFolderHasNoChatsThatCanBe =
      'chatFolderManagementThisFolderHasNoChatsThatCanBe';
  static const chatInputBarAnswerGuestQuery = 'chatInputBarAnswerGuestQuery';
  static const chatInputBarAutomationStatus = 'chatInputBarAutomationStatus';
  static const chatInputBarBotName = 'chatInputBarBotName';
  static const chatInputBarBotTools = 'chatInputBarBotTools';
  static const chatInputBarCreateBotTopic = 'chatInputBarCreateBotTopic';
  static const chatInputBarCreateManagedBot = 'chatInputBarCreateManagedBot';
  static const chatInputBarErrorMessageOptional =
      'chatInputBarErrorMessageOptional';
  static const chatInputBarGuestQueries = 'chatInputBarGuestQueries';
  static const chatInputBarLoadMoreGIFResults =
      'chatInputBarLoadMoreGIFResults';
  static const chatInputBarNoAdditionalToolsAreAvailableForThisBot =
      'chatInputBarNoAdditionalToolsAreAvailableForThisBot';
  static const chatInputBarNoInlineResults = 'chatInputBarNoInlineResults';
  static const chatInputBarOpenBotMenu = 'chatInputBarOpenBotMenu';
  static const chatInputBarPendingUpdateCount =
      'chatInputBarPendingUpdateCount';
  static const chatInputBarReply = 'chatInputBarReply';
  static const chatInputBarSearchingInlineResults =
      'chatInputBarSearchingInlineResults';
  static const chatInputBarTopicName = 'chatInputBarTopicName';
  static const chatInputBarUseInlineMode = 'chatInputBarUseInlineMode';
  static const chatMembersMemberTag = 'chatMembersMemberTag';
  static const checklistComposerAllowOthersToAddTasks =
      'checklistComposerAllowOthersToAddTasks';
  static const checklistComposerAllowOthersToMarkTasks =
      'checklistComposerAllowOthersToMarkTasks';
  static const diagnosticBreadcrumbsUnknown = 'diagnosticBreadcrumbsUnknown';
  static const downloadsClearActiveDownloads = 'downloadsClearActiveDownloads';
  static const downloadsClearCompletedDownloads =
      'downloadsClearCompletedDownloads';
  static const downloadsFilterActive = 'downloadsFilterActive';
  static const downloadsTasks = 'downloadsTasks';
  static const downloadsCacheHint = 'downloadsCacheHint';
  static const downloadsKeepOnDevice = 'downloadsKeepOnDevice';
  static const downloadsKeptOnDevice = 'downloadsKeptOnDevice';
  static const downloadsKeepExplanation = 'downloadsKeepExplanation';
  static const downloadsKeepFailed = 'downloadsKeepFailed';
  static const downloadsRetained = 'downloadsRetained';
  static const downloadsRetainedHint = 'downloadsRetainedHint';
  static const downloadsRemoveRetained = 'downloadsRemoveRetained';
  static const downloadsRemoveRetainedConfirm =
      'downloadsRemoveRetainedConfirm';
  static const downloadsRetainedUnavailable = 'downloadsRetainedUnavailable';
  static const downloadsNoRetained = 'downloadsNoRetained';
  static const sharedMediaFilterCached = 'sharedMediaFilterCached';
  static const downloadsFilterAll = 'downloadsFilterAll';
  static const downloadsFilterCompleted = 'downloadsFilterCompleted';
  static const downloadsKeepTheCachedFileOrDeleteItFrom =
      'downloadsKeepTheCachedFileOrDeleteItFrom';
  static const downloadsMediaAnimation = 'downloadsMediaAnimation';
  static const downloadsMediaPhoto = 'downloadsMediaPhoto';
  static const downloadsMediaTelegramMedia = 'downloadsMediaTelegramMedia';
  static const downloadsMediaVideo = 'downloadsMediaVideo';
  static const downloadsMediaVideoMessage = 'downloadsMediaVideoMessage';
  static const downloadsMediaVoiceMessage = 'downloadsMediaVoiceMessage';
  static const downloadsNoDownloadsFound = 'downloadsNoDownloadsFound';
  static const downloadsPauseAllDownloads = 'downloadsPauseAllDownloads';
  static const downloadsPause = 'downloadsPause';
  static const downloadsResume = 'downloadsResume';
  static const downloadSpeedLimited = 'downloadSpeedLimited';
  static const downloadsPausedProgress = 'downloadsPausedProgress';
  static const downloadsRefreshDownloads = 'downloadsRefreshDownloads';
  static const downloadsRemoveAndDeleteFile = 'downloadsRemoveAndDeleteFile';
  static const downloadsRemoveAndKeepCachedFile =
      'downloadsRemoveAndKeepCachedFile';
  static const downloadsRemoveFromDownloads = 'downloadsRemoveFromDownloads';
  static const downloadsResumeAllDownloads = 'downloadsResumeAllDownloads';
  static const downloadsSearchDownloads = 'downloadsSearchDownloads';
  static const groupAdministrationAddCustomReaction =
      'groupAdministrationAddCustomReaction';
  static const groupAdministrationAllowAllReactions =
      'groupAdministrationAllowAllReactions';
  static const groupAdministrationAllowedEmoji =
      'groupAdministrationAllowedEmoji';
  static const groupAdministrationApproveAll = 'groupAdministrationApproveAll';
  static const groupAdministrationBoostStatus =
      'groupAdministrationBoostStatus';
  static const groupAdministrationBoosts = 'groupAdministrationBoosts';
  static const groupAdministrationBoostsAndGiveaways =
      'groupAdministrationBoostsAndGiveaways';
  static const groupAdministrationCopyBoostLink =
      'groupAdministrationCopyBoostLink';
  static const groupAdministrationCustomEmojiIcon =
      'groupAdministrationCustomEmojiIcon';
  static const groupAdministrationCustomReactions =
      'groupAdministrationCustomReactions';
  static const groupAdministrationDeclineAll = 'groupAdministrationDeclineAll';
  static const groupAdministrationExpiration = 'groupAdministrationExpiration';
  static const groupAdministrationForumTopics =
      'groupAdministrationForumTopics';
  static const groupAdministrationGiveawayEntryPoints =
      'groupAdministrationGiveawayEntryPoints';
  static const groupAdministrationIconColor = 'groupAdministrationIconColor';
  static const groupAdministrationInviteLinkAnalytics =
      'groupAdministrationInviteLinkAnalytics';
  static const groupAdministrationInviteLinks =
      'groupAdministrationInviteLinks';
  static const groupAdministrationJoinRequests =
      'groupAdministrationJoinRequests';
  static const groupAdministrationLevel = 'groupAdministrationLevel';
  static const groupAdministrationLinkSettings =
      'groupAdministrationLinkSettings';
  static const groupAdministrationLinkedGroup =
      'groupAdministrationLinkedGroup';
  static const groupAdministrationMemberLimit0IsUnlimited =
      'groupAdministrationMemberLimit0IsUnlimited';
  static const groupAdministrationName = 'groupAdministrationName';
  static const groupAdministrationNeverExpires =
      'groupAdministrationNeverExpires';
  static const groupAdministrationNextLevel = 'groupAdministrationNextLevel';
  static const groupAdministrationOverview = 'groupAdministrationOverview';
  static const groupAdministrationPerMessageLimit =
      'groupAdministrationPerMessageLimit';
  static const groupAdministrationPinnedTopicsDragToReorder =
      'groupAdministrationPinnedTopicsDragToReorder';
  static const groupAdministrationPremiumGiveaways =
      'groupAdministrationPremiumGiveaways';
  static const groupAdministrationPrepaidGiveaways =
      'groupAdministrationPrepaidGiveaways';
  static const groupAdministrationPurchasesAreCompletedByThePlatformPaymentFlow =
      'groupAdministrationPurchasesAreCompletedByThePlatformPaymentFlow';
  static const groupAdministrationRequestAdministratorApproval =
      'groupAdministrationRequestAdministratorApproval';
  static const groupAdministrationRevoke = 'groupAdministrationRevoke';
  static const groupAdministrationRevokeThisInviteLink =
      'groupAdministrationRevokeThisInviteLink';
  static const groupAdministrationRevoked = 'groupAdministrationRevoked';
  static const groupAdministrationStarGiveaways =
      'groupAdministrationStarGiveaways';
  static const groupAdministrationStatistics = 'groupAdministrationStatistics';
  static const groupAdministrationStatisticsAreUnavailableForThisChat =
      'groupAdministrationStatisticsAreUnavailableForThisChat';
  static const groupAdministrationTopicIcon = 'groupAdministrationTopicIcon';
  static const linkHandlerBuyTelegramStars = 'linkHandlerBuyTelegramStars';
  static const linkHandlerChooseAPremiumRecipient =
      'linkHandlerChooseAPremiumRecipient';
  static const linkHandlerConfirmPhoneOwnership =
      'linkHandlerConfirmPhoneOwnership';
  static const linkHandlerConfirmPremiumGift = 'linkHandlerConfirmPremiumGift';
  static const linkHandlerConfirmStarsPurchase =
      'linkHandlerConfirmStarsPurchase';
  static const linkHandlerCreateManagedBot = 'linkHandlerCreateManagedBot';
  static const linkHandlerGiftAuction = 'linkHandlerGiftAuction';
  static const linkHandlerGiftTelegramPremium =
      'linkHandlerGiftTelegramPremium';
  static const linkHandlerJoinCall = 'linkHandlerJoinCall';
  static const linkHandlerOpenChat = 'linkHandlerOpenChat';
  static const linkHandlerPremiumGift = 'linkHandlerPremiumGift';
  static const linkHandlerPremiumGiftUnavailable =
      'linkHandlerPremiumGiftUnavailable';
  static const linkHandlerRestoreAppStorePurchases =
      'linkHandlerRestoreAppStorePurchases';
  static const linkHandlerRestoreUnavailable = 'linkHandlerRestoreUnavailable';
  static const linkHandlerStarsPurchaseUnavailable =
      'linkHandlerStarsPurchaseUnavailable';
  static const linkHandlerTelegramPassportRequest =
      'linkHandlerTelegramPassportRequest';
  static const linkHandlerTelegramPremium = 'linkHandlerTelegramPremium';
  static const linkHandlerTelegramPremiumGift =
      'linkHandlerTelegramPremiumGift';
  static const loginConfirmYourEmailAddress = 'loginConfirmYourEmailAddress';
  static const loginEmailAddress = 'loginEmailAddress';
  static const loginEmailVerificationCode = 'loginEmailVerificationCode';
  static const loginEnterTheEmailCode = 'loginEnterTheEmailCode';
  static const loginResendEmailCode = 'loginResendEmailCode';
  static const loginRestoreAppStorePurchase = 'loginRestoreAppStorePurchase';
  static const loginTelegramPremiumIsRequired =
      'loginTelegramPremiumIsRequired';
  static const loginTelegramRequiresAnEmailAddressToFinishSigning =
      'loginTelegramRequiresAnEmailAddressToFinishSigning';
  static const mediaFavorites = 'mediaFavorites';
  static const mediaMetadataBitrate = 'mediaMetadataBitrate';
  static const mediaMetadataCodec = 'mediaMetadataCodec';
  static const mediaMetadataDuration = 'mediaMetadataDuration';
  static const mediaMetadataFrameRate = 'mediaMetadataFrameRate';
  static const mediaMetadataMime = 'mediaMetadataMime';
  static const mediaMetadataName = 'mediaMetadataName';
  static const mediaMetadataResolution = 'mediaMetadataResolution';
  static const mediaMetadataSize = 'mediaMetadataSize';
  static const mediaMetadataTitle = 'mediaMetadataTitle';
  static const mediaMetadataType = 'mediaMetadataType';
  static const mediaMetadataViewInfo = 'mediaMetadataViewInfo';
  static const mediaSendPreviewStartTimestampSeconds =
      'mediaSendPreviewStartTimestampSeconds';
  static const mediaSendPreviewTrimVideo = 'mediaSendPreviewTrimVideo';
  static const mediaSendPreviewVideoPresentation =
      'mediaSendPreviewVideoPresentation';
  static const mediaSendPreviewVideoTrimRange =
      'mediaSendPreviewVideoTrimRange';
  static const mediaTileSend = 'mediaTileSend';
  static const mediaTileSendWithoutSound = 'mediaTileSendWithoutSound';
  static const mediaTileSchedule = 'mediaTileSchedule';
  static const mediaTileAddToFavorites = 'mediaTileAddToFavorites';
  static const mediaTileRemoveFromFavorites = 'mediaTileRemoveFromFavorites';
  static const mediaTileViewStickerSet = 'mediaTileViewStickerSet';
  static const mediaTileSaveToGallery = 'mediaTileSaveToGallery';
  static const mediaTileSaveToFile = 'mediaTileSaveToFile';
  static const mediaTileCopySticker = 'mediaTileCopySticker';
  static const mediaTileDeleteFromRecent = 'mediaTileDeleteFromRecent';
  static const messageBubbleAISummary = 'messageBubbleAISummary';
  static const messageBubbleSummarize = 'messageBubbleSummarize';
  static const messageBubbleSummarizingPrivatelyWithTelegram =
      'messageBubbleSummarizingPrivatelyWithTelegram';
  static const messageSendOptionsCaptionAboveMedia =
      'messageSendOptionsCaptionAboveMedia';
  static const messageSendOptionsChooseDate = 'messageSendOptionsChooseDate';
  static const messageSendOptionsDaily = 'messageSendOptionsDaily';
  static const messageSendOptionsDeliveryTime =
      'messageSendOptionsDeliveryTime';
  static const messageSendOptionsHideWithSpoiler =
      'messageSendOptionsHideWithSpoiler';
  static const mediaSpoilerReveal = 'mediaSpoilerReveal';
  static const messageSendOptionsInOneHour = 'messageSendOptionsInOneHour';
  static const messageSendOptionsMedia = 'messageSendOptionsMedia';
  static const messageSendOptionsMessageEffect =
      'messageSendOptionsMessageEffect';
  static const messageSendOptionsMonthly = 'messageSendOptionsMonthly';
  static const messageSendOptionsNow = 'messageSendOptionsNow';
  static const messageSendOptionsOff = 'messageSendOptionsOff';
  static const messageSendOptionsOnce = 'messageSendOptionsOnce';
  static const messageSendOptionsRepeat = 'messageSendOptionsRepeat';
  static const messageSendOptionsScheduledMessages =
      'messageSendOptionsScheduledMessages';
  static const messageSendOptionsSchedule = 'messageSendOptionsSchedule';
  static const messageSendOptionsSeconds = 'messageSendOptionsSeconds';
  static const messageSendOptionsSelectDateAndTime =
      'messageSendOptionsSelectDateAndTime';
  static const messageSendOptionsSelfDestruct =
      'messageSendOptionsSelfDestruct';
  static const messageSendOptionsSendSilently =
      'messageSendOptionsSendSilently';
  static const messageSendOptionsTime = 'messageSendOptionsTime';
  static const messageSendOptionsTitle = 'messageSendOptionsTitle';
  static const messageSendOptionsTomorrow = 'messageSendOptionsTomorrow';
  static const messageSendOptionsViewOnce = 'messageSendOptionsViewOnce';
  static const messageSendOptionsWeekly = 'messageSendOptionsWeekly';
  static const messageSendOptionsWhenOnline = 'messageSendOptionsWhenOnline';
  static const messageSpecialContentViewResults =
      'messageSpecialContentViewResults';
  static const momentsShortVideos = 'momentsShortVideos';
  static const networkUsageByMediaType = 'networkUsageByMediaType';
  static const networkUsageCallDuration = 'networkUsageCallDuration';
  static const networkUsageNetworkUsage = 'networkUsageNetworkUsage';
  static const networkUsageNoNetworkUsageRecorded =
      'networkUsageNoNetworkUsageRecorded';
  static const networkUsageReceived = 'networkUsageReceived';
  static const networkUsageReset = 'networkUsageReset';
  static const networkUsageResetNetworkStatistics =
      'networkUsageResetNetworkStatistics';
  static const pollComposerClosePollAutomatically =
      'pollComposerClosePollAutomatically';
  static const pollResultsFilterVoters = 'pollResultsFilterVoters';
  static const pollResultsPollResults = 'pollResultsPollResults';
  static const profileContactManagementAddContact =
      'profileContactManagementAddContact';
  static const profileContactManagementBirthdateSuggestionSent =
      'profileContactManagementBirthdateSuggestionSent';
  static const profileContactManagementContactAddedValue1 =
      'profileContactManagementContactAddedValue1';
  static const profileContactManagementContactDetails =
      'profileContactManagementContactDetails';
  static const profileContactManagementContactDetailsSubtitle =
      'profileContactManagementContactDetailsSubtitle';
  static const profileContactManagementContactListSection =
      'profileContactManagementContactListSection';
  static const profileContactManagementContactNote =
      'profileContactManagementContactNote';
  static const profileContactManagementContactRemovedValue1 =
      'profileContactManagementContactRemovedValue1';
  static const profileContactManagementContactSection =
      'profileContactManagementContactSection';
  static const profileContactManagementContactUpdated =
      'profileContactManagementContactUpdated';
  static const profileContactManagementDay = 'profileContactManagementDay';
  static const profileContactManagementDeleteFromContacts =
      'profileContactManagementDeleteFromContacts';
  static const profileContactManagementEditContact =
      'profileContactManagementEditContact';
  static const profileContactManagementMonth = 'profileContactManagementMonth';
  static const profileContactManagementNoteRemoved =
      'profileContactManagementNoteRemoved';
  static const profileContactManagementNoteSaved =
      'profileContactManagementNoteSaved';
  static const profileContactManagementNoteVisibleOnly =
      'profileContactManagementNoteVisibleOnly';
  static const profileContactManagementOnlyYouCanSeeIt =
      'profileContactManagementOnlyYouCanSeeIt';
  static const profileContactManagementPersonalPhotoDescription =
      'profileContactManagementPersonalPhotoDescription';
  static const profileContactManagementPersonalPhotoRemoved =
      'profileContactManagementPersonalPhotoRemoved';
  static const profileContactManagementPersonalPhotoUpdated =
      'profileContactManagementPersonalPhotoUpdated';
  static const profileContactManagementPhoneShared =
      'profileContactManagementPhoneShared';
  static const profileContactManagementPhotoCurrent =
      'profileContactManagementPhotoCurrent';
  static const profileContactManagementPhotoPersonal =
      'profileContactManagementPhotoPersonal';
  static const profileContactManagementPhotoPublic =
      'profileContactManagementPhotoPublic';
  static const profileContactManagementPhotoSuggestionSent =
      'profileContactManagementPhotoSuggestionSent';
  static const profileContactManagementPrivacyExceptionSubtitleValue1 =
      'profileContactManagementPrivacyExceptionSubtitleValue1';
  static const profileContactManagementPrivateNote =
      'profileContactManagementPrivateNote';
  static const profileContactManagementProfileSuggestionsSection =
      'profileContactManagementProfileSuggestionsSection';
  static const profileContactManagementRemoveContact =
      'profileContactManagementRemoveContact';
  static const profileContactManagementRemoveContactMessage =
      'profileContactManagementRemoveContactMessage';
  static const profileContactManagementRemoveContactRow =
      'profileContactManagementRemoveContactRow';
  static const profileContactManagementRemovePersonalPhoto =
      'profileContactManagementRemovePersonalPhoto';
  static const profileContactManagementReturnOriginalPhotoValue1 =
      'profileContactManagementReturnOriginalPhotoValue1';
  static const profileContactManagementSetPersonalPhotoValue1 =
      'profileContactManagementSetPersonalPhotoValue1';
  static const profileContactManagementSharePhone =
      'profileContactManagementSharePhone';
  static const profileContactManagementSharePhoneMessage =
      'profileContactManagementSharePhoneMessage';
  static const profileContactManagementSharePhonePrivacyExceptionValue1 =
      'profileContactManagementSharePhonePrivacyExceptionValue1';
  static const profileContactManagementShareYourPhoneNumber =
      'profileContactManagementShareYourPhoneNumber';
  static const profileContactManagementSuggestBirthdate =
      'profileContactManagementSuggestBirthdate';
  static const profileContactManagementSuggestBirthdateDescriptionValue1 =
      'profileContactManagementSuggestBirthdateDescriptionValue1';
  static const profileContactManagementSuggestProfilePhotoDescriptionValue1 =
      'profileContactManagementSuggestProfilePhotoDescriptionValue1';
  static const profileContactManagementSuggestProfilePhotoValue1 =
      'profileContactManagementSuggestProfilePhotoValue1';
  static const profileContactManagementTitle = 'profileContactManagementTitle';
  static const profileContactManagementYear = 'profileContactManagementYear';
  static const profilePhotoManagementNoProfilePhotosYet =
      'profilePhotoManagementNoProfilePhotosYet';
  static const profilePhotoManagementPhotoHistory =
      'profilePhotoManagementPhotoHistory';
  static const profilePhotoManagementProfilePhotos =
      'profilePhotoManagementProfilePhotos';
  static const profilePhotoManagementRefreshProfilePhotos =
      'profilePhotoManagementRefreshProfilePhotos';
  static const publicDiscoveryDiscover = 'publicDiscoveryDiscover';
  static const publicDiscoveryLoadMore = 'publicDiscoveryLoadMore';
  static const publicDiscoveryPaidPublicSearch =
      'publicDiscoveryPaidPublicSearch';
  static const savedMessagesRefreshSavedMessages =
      'savedMessagesRefreshSavedMessages';
  static const savedMessagesSearchSavedMessages =
      'savedMessagesSearchSavedMessages';
  static const savedMessagesTagLabel = 'savedMessagesTagLabel';
  static const savedMessagesTapToRetry = 'savedMessagesTapToRetry';
  static const scheduledMessagesDeleteScheduledMessage =
      'scheduledMessagesDeleteScheduledMessage';
  static const scheduledMessagesEditScheduledMessage =
      'scheduledMessagesEditScheduledMessage';
  static const scheduledMessagesLongPressTheSendButtonToScheduleA =
      'scheduledMessagesLongPressTheSendButtonToScheduleA';
  static const scheduledMessagesNoScheduledMessages =
      'scheduledMessagesNoScheduledMessages';
  static const scheduledMessagesRefreshScheduledMessages =
      'scheduledMessagesRefreshScheduledMessages';
  static const shortVideoAdjustDuration = 'shortVideoAdjustDuration';
  static const shortVideoChooseAShortVideoChat =
      'shortVideoChooseAShortVideoChat';
  static const shortVideoMaximumShortVideoDuration =
      'shortVideoMaximumShortVideoDuration';
  static const shortVideoMaximumAcceptedDuration =
      'shortVideoMaximumAcceptedDuration';
  static const shortVideoMinutesSeconds = 'shortVideoMinutesSeconds';
  static const shortVideoNoChatsMatchingDuration =
      'shortVideoNoChatsMatchingDuration';
  static const shortVideoNoShortVideosMatchTheDuration =
      'shortVideoNoShortVideosMatchTheDuration';
  static const storageUsageClearCacheForThisChat =
      'storageUsageClearCacheForThisChat';
  static const storageUsageClearCachedMedia = 'storageUsageClearCachedMedia';
  static const storageUsageKeepMedia = 'storageUsageKeepMedia';
  static const storageUsageKeepMedia1Month = 'storageUsageKeepMedia1Month';
  static const storageUsageKeepMedia1Week = 'storageUsageKeepMedia1Week';
  static const storageUsageKeepMedia3Days = 'storageUsageKeepMedia3Days';
  static const storageUsageKeepMediaForever = 'storageUsageKeepMediaForever';
  static const storageUsageCacheLimit16Gb = 'storageUsageCacheLimit16Gb';
  static const storageUsageCacheLimit1Gb = 'storageUsageCacheLimit1Gb';
  static const storageUsageCacheLimit5Gb = 'storageUsageCacheLimit5Gb';
  static const storageUsageCacheLimitNoLimit = 'storageUsageCacheLimitNoLimit';
  static const storageUsageMaximumCacheSize = 'storageUsageMaximumCacheSize';
  static const storageUsageNoCachedChatMedia = 'storageUsageNoCachedChatMedia';
  static const storageUsageStorageByChat = 'storageUsageStorageByChat';
  static const storageUsageStorageUsage = 'storageUsageStorageUsage';
  static const storageDashboardManagedStorage =
      'storageDashboardManagedStorage';
  static const storageDashboardManagedDescription =
      'storageDashboardManagedDescription';
  static const storageDashboardChatsFiles = 'storageDashboardChatsFiles';
  static const storageDashboardChatsFilesDescription =
      'storageDashboardChatsFilesDescription';
  static const storageDashboardCache = 'storageDashboardCache';
  static const storageDashboardCacheDescription =
      'storageDashboardCacheDescription';
  static const storageDashboardOtherData = 'storageDashboardOtherData';
  static const storageDashboardOtherDescription =
      'storageDashboardOtherDescription';
  static const storageDashboardDatabase = 'storageDashboardDatabase';
  static const storageDashboardLanguagePacks = 'storageDashboardLanguagePacks';
  static const storageDashboardLogs = 'storageDashboardLogs';
  static const storageDashboardTotal = 'storageDashboardTotal';
  static const storageManagerTitle = 'storageManagerTitle';
  static const storageManagerAllTypes = 'storageManagerAllTypes';
  static const storageManagerOther = 'storageManagerOther';
  static const storageManagerSortSize = 'storageManagerSortSize';
  static const storageManagerSortName = 'storageManagerSortName';
  static const storageManagerClearSelected = 'storageManagerClearSelected';
  static const storageManagerSelectedCount = 'storageManagerSelectedCount';
  static const storageManagerClearSelectedConfirm =
      'storageManagerClearSelectedConfirm';
  static const storageManagerNothingSelected = 'storageManagerNothingSelected';
  static const storageClearSafeDescription = 'storageClearSafeDescription';
  static const storageLoadFailed = 'storageLoadFailed';
  static const storageClearFailed = 'storageClearFailed';
  static const storageTypePhotos = 'storageTypePhotos';
  static const storageTypeVideos = 'storageTypeVideos';
  static const storageTypeAudio = 'storageTypeAudio';
  static const storageTypeDocuments = 'storageTypeDocuments';
  static const storageTypeStickers = 'storageTypeStickers';
  static const storageTypeOther = 'storageTypeOther';
  static const storyAreaEditorArrangeStoryAreas =
      'storyAreaEditorArrangeStoryAreas';
  static const storyAreaEditorDragToMovePinchToResizeTwistTo =
      'storyAreaEditorDragToMovePinchToResizeTwistTo';
  static const storyAuthoringChooseAGroupOrChannel =
      'storyAuthoringChooseAGroupOrChannel';
  static const storyAuthoringChooseViewer = 'storyAuthoringChooseViewer';
  static const storyAuthoringCoverFrame = 'storyAuthoringCoverFrame';
  static const storyAuthoringNoRecentMessages =
      'storyAuthoringNoRecentMessages';
  static const storyAuthoringStoryLink = 'storyAuthoringStoryLink';
  static const storyCameraAutomaticFlash = 'storyCameraAutomaticFlash';
  static const storyCameraOpenGallery = 'storyCameraOpenGallery';
  static const storyManagementAllowViewerMessages =
      'storyManagementAllowViewerMessages';
  static const storyManagementDeleteThisStory =
      'storyManagementDeleteThisStory';
  static const storyManagementDeleteThisStoryAlbum =
      'storyManagementDeleteThisStoryAlbum';
  static const storyManagementLiveStoriesUseRTMPInThisBuildStart =
      'storyManagementLiveStoriesUseRTMPInThisBuildStart';
  static const storyManagementLiveStory = 'storyManagementLiveStory';
  static const storyManagementNoManageableStories =
      'storyManagementNoManageableStories';
  static const storyManagementProtectFromScreenshots =
      'storyManagementProtectFromScreenshots';
  static const storyManagementReplaceStreamKey =
      'storyManagementReplaceStreamKey';
  static const storyManagementSaveOrder = 'storyManagementSaveOrder';
  static const storyManagementStarsPerMessage =
      'storyManagementStarsPerMessage';
  static const storyManagementStarsPerViewerMessage =
      'storyManagementStarsPerViewerMessage';
  static const storyManagementStreamKey = 'storyManagementStreamKey';
  static const storyUiComponentsWorking = 'storyUiComponentsWorking';
  static const storyViewerMute = 'storyViewerMute';
  static const storyViewerNoViewerIdentitiesAreAvailable =
      'storyViewerNoViewerIdentitiesAreAvailable';
  static const storyViewerReport = 'storyViewerReport';
  static const storyViewerShare = 'storyViewerShare';
  static const storyViewerStealth = 'storyViewerStealth';
  static const storyViewerViewed = 'storyViewerViewed';
  static const storyViewerViewers = 'storyViewerViewers';
  static const storyViewerViewersAndInteractions =
      'storyViewerViewersAndInteractions';
  static const telegramAiEditorAIWritingStyles =
      'telegramAiEditorAIWritingStyles';
  static const telegramAiEditorAddEmoji = 'telegramAiEditorAddEmoji';
  static const telegramAiEditorCannotBeUndone =
      'telegramAiEditorCannotBeUndone';
  static const telegramAiEditorChooseLanguage =
      'telegramAiEditorChooseLanguage';
  static const telegramAiEditorCreateStyle = 'telegramAiEditorCreateStyle';
  static const telegramAiEditorCustomStyle = 'telegramAiEditorCustomStyle';
  static const telegramAiEditorDeleteStyle = 'telegramAiEditorDeleteStyle';
  static const telegramAiEditorEditStyle = 'telegramAiEditorEditStyle';
  static const telegramAiEditorFix = 'telegramAiEditorFix';
  static const telegramAiEditorGeneratePrivatelyWithTelegram =
      'telegramAiEditorGeneratePrivatelyWithTelegram';
  static const telegramAiEditorManageCustomStyles =
      'telegramAiEditorManageCustomStyles';
  static const telegramAiEditorKeepStyle = 'telegramAiEditorKeepStyle';
  static const telegramAiEditorNoAIWritingStylesAreCurrentlyAvailable =
      'telegramAiEditorNoAIWritingStylesAreCurrentlyAvailable';
  static const telegramAiEditorPasteAStyleNameFromALink =
      'telegramAiEditorPasteAStyleNameFromALink';
  static const telegramAiEditorProofreadAndFixMistakes =
      'telegramAiEditorProofreadAndFixMistakes';
  static const telegramAiEditorOriginal = 'telegramAiEditorOriginal';
  static const telegramAiEditorResult = 'telegramAiEditorResult';
  static const telegramAiEditorRewrite = 'telegramAiEditorRewrite';
  static const telegramAiEditorRewriteTitle = 'telegramAiEditorRewriteTitle';
  static const telegramAiEditorSelectStyle = 'telegramAiEditorSelectStyle';
  static const telegramAiEditorShowMeAsCreator =
      'telegramAiEditorShowMeAsCreator';
  static const telegramAiEditorStylePrompt = 'telegramAiEditorStylePrompt';
  static const telegramAiEditorStyle = 'telegramAiEditorStyle';
  static const telegramAiEditorTelegramAIEditor =
      'telegramAiEditorTelegramAIEditor';
  static const telegramAiEditorTelegramProcessesAIEditorRequestsThroughCocoon =
      'telegramAiEditorTelegramProcessesAIEditorRequestsThroughCocoon';
  static const telegramAiEditorWritingStyle = 'telegramAiEditorWritingStyle';
  static const telegramAiEditorTelegramStyle = 'telegramAiEditorTelegramStyle';
  static const telegramAiEditorToLanguage = 'telegramAiEditorToLanguage';
  static const telegramAiEditorTranslate = 'telegramAiEditorTranslate';
  static const telegramAiDailyLimitMessage = 'telegramAiDailyLimitMessage';
  static const telegramAiDailyLimitReached = 'telegramAiDailyLimitReached';
  static const telegramAiIncreaseLimit = 'telegramAiIncreaseLimit';
  static const telegramAiIncreaseLimitValue = 'telegramAiIncreaseLimitValue';
  static const telegramInvoiceCheckoutAddressLine2 =
      'telegramInvoiceCheckoutAddressLine2';
  static const telegramInvoiceCheckoutBillingCountryCode =
      'telegramInvoiceCheckoutBillingCountryCode';
  static const telegramInvoiceCheckoutBillingPostalCode =
      'telegramInvoiceCheckoutBillingPostalCode';
  static const telegramInvoiceCheckoutCardDetails =
      'telegramInvoiceCheckoutCardDetails';
  static const telegramInvoiceCheckoutCardNumber =
      'telegramInvoiceCheckoutCardNumber';
  static const telegramInvoiceCheckoutCardholderName =
      'telegramInvoiceCheckoutCardholderName';
  static const telegramInvoiceCheckoutCheckout =
      'telegramInvoiceCheckoutCheckout';
  static const telegramInvoiceCheckoutCity = 'telegramInvoiceCheckoutCity';
  static const telegramInvoiceCheckoutConfirmPayment =
      'telegramInvoiceCheckoutConfirmPayment';
  static const telegramInvoiceCheckoutCountryCode =
      'telegramInvoiceCheckoutCountryCode';
  static const telegramInvoiceCheckoutCreditOrDebitCard =
      'telegramInvoiceCheckoutCreditOrDebitCard';
  static const telegramInvoiceCheckoutEmail = 'telegramInvoiceCheckoutEmail';
  static const telegramInvoiceCheckoutEnterYourTelegramPasswordToUseTheSaved =
      'telegramInvoiceCheckoutEnterYourTelegramPasswordToUseTheSaved';
  static const telegramInvoiceCheckoutIAcceptRecurringPaymentTerms =
      'telegramInvoiceCheckoutIAcceptRecurringPaymentTerms';
  static const telegramInvoiceCheckoutIAcceptThePaymentTerms =
      'telegramInvoiceCheckoutIAcceptThePaymentTerms';
  static const telegramInvoiceCheckoutPay = 'telegramInvoiceCheckoutPay';
  static const telegramInvoiceCheckoutPaymentDetails =
      'telegramInvoiceCheckoutPaymentDetails';
  static const telegramInvoiceCheckoutPaymentDetailsAreSentDirectlyToTheSelected =
      'telegramInvoiceCheckoutPaymentDetailsAreSentDirectlyToTheSelected';
  static const telegramInvoiceCheckoutPaymentProvider =
      'telegramInvoiceCheckoutPaymentProvider';
  static const telegramInvoiceCheckoutPostalCode =
      'telegramInvoiceCheckoutPostalCode';
  static const telegramInvoiceCheckoutSaveOrderInformation =
      'telegramInvoiceCheckoutSaveOrderInformation';
  static const telegramInvoiceCheckoutSaveThisPaymentMethod =
      'telegramInvoiceCheckoutSaveThisPaymentMethod';
  static const telegramInvoiceCheckoutSecurityCode =
      'telegramInvoiceCheckoutSecurityCode';
  static const telegramInvoiceCheckoutStateOrRegion =
      'telegramInvoiceCheckoutStateOrRegion';
  static const telegramInvoiceCheckoutStreetAddress =
      'telegramInvoiceCheckoutStreetAddress';
  static const telegramInvoiceCheckoutVerifyPayment =
      'telegramInvoiceCheckoutVerifyPayment';
  static const telegramMiniAppChangesThatYouMadeMayNotBeSaved =
      'telegramMiniAppChangesThatYouMadeMayNotBeSaved';
  static const telegramMiniAppMiniAppSettings =
      'telegramMiniAppMiniAppSettings';
  static const telegramStorePurchaseTelegramDidNotReturnAnAppStoreProduct =
      'telegramStorePurchaseTelegramDidNotReturnAnAppStoreProduct';
  static const videoDebuggerBufferHealth = 'videoDebuggerBufferHealth';
  static const videoDebuggerCache = 'videoDebuggerCache';
  static const videoDebuggerChunkDescription = 'videoDebuggerChunkDescription';
  static const videoDebuggerConnectionSpeed = 'videoDebuggerConnectionSpeed';
  static const videoDebuggerCurrentOptimalResolution =
      'videoDebuggerCurrentOptimalResolution';
  static const videoDebuggerIdle = 'videoDebuggerIdle';
  static const videoDebuggerLastEvent = 'videoDebuggerLastEvent';
  static const videoDebuggerLive = 'videoDebuggerLive';
  static const videoDebuggerNetworkActivity = 'videoDebuggerNetworkActivity';
  static const videoDebuggerPartial = 'videoDebuggerPartial';
  static const videoDebuggerPerSecond = 'videoDebuggerPerSecond';
  static const videoDebuggerPlaybackRate = 'videoDebuggerPlaybackRate';
  static const videoDebuggerSeconds = 'videoDebuggerSeconds';
  static const videoDebuggerStreamCache = 'videoDebuggerStreamCache';
  static const videoDebuggerUndownloaded = 'videoDebuggerUndownloaded';
  static const videoDebuggerVideoIdFile = 'videoDebuggerVideoIdFile';
  static const videoDebuggerViewportFrames = 'videoDebuggerViewportFrames';
  static const videoDebuggerVolumeNormalized = 'videoDebuggerVolumeNormalized';
  static const videoDebuggerWaitingForSize = 'videoDebuggerWaitingForSize';
  static const videoDebuggerWaitingForStreamEvents =
      'videoDebuggerWaitingForStreamEvents';
  static const videoPlayerAutoplay = 'videoPlayerAutoplay';
  static const videoPlayerExitFullscreen = 'videoPlayerExitFullscreen';
  static const videoPlayerOnDemand = 'videoPlayerOnDemand';
  static const videoPlayerPlaying = 'videoPlayerPlaying';
  static const videoPlayerSeekBackwardTenSeconds =
      'videoPlayerSeekBackwardTenSeconds';
  static const videoPlayerSeekForwardTenSeconds =
      'videoPlayerSeekForwardTenSeconds';
  static const videoPlayerHoldPlaybackSpeed = 'videoPlayerHoldPlaybackSpeed';
  static const videoPlayerStreamInspector = 'videoPlayerStreamInspector';
  static const videoPlayerVideoNumber = 'videoPlayerVideoNumber';
  static const videoPlayerVideoZoom = 'videoPlayerVideoZoom';
  static const videoNotePreviewTrim = 'videoNotePreviewTrim';
  static const videoNotePreviewVideoMessage = 'videoNotePreviewVideoMessage';
  static const videoNoteRecorderCancelRecording =
      'videoNoteRecorderCancelRecording';
  static const videoNoteRecorderCloseCamera = 'videoNoteRecorderCloseCamera';
  static const videoNoteRecorderSwitchCamera = 'videoNoteRecorderSwitchCamera';
  static const voiceNotePreviewVoiceMessage = 'voiceNotePreviewVoiceMessage';
  static const accountSecurityANewCodeWasSent =
      'accountSecurityANewCodeWasSent';
  static const accountSecurityEnterANewPassword =
      'accountSecurityEnterANewPassword';
  static const accountSecurityPasswordRecovered =
      'accountSecurityPasswordRecovered';
  static const accountSecurityPhoneNumberChanged =
      'accountSecurityPhoneNumberChanged';
  static const accountSecurityRecoveryEmailVerified =
      'accountSecurityRecoveryEmailVerified';
  static const accountSecurityTheNewPasswordsDoNotMatch =
      'accountSecurityTheNewPasswordsDoNotMatch';
  static const businessSettingsBusinessHourIntervalsCannotOverlap =
      'businessSettingsBusinessHourIntervalsCannotOverlap';
  static const businessSettingsTelegramPremiumIsRequiredForBusinessTools =
      'businessSettingsTelegramPremiumIsRequiredForBusinessTools';
  static const businessSettingsThisBusinessFeatureIsUnavailableInThisBuild =
      'businessSettingsThisBusinessFeatureIsUnavailableInThisBuild';
  static const businessToolsBotNotFoundValue1 =
      'businessToolsBotNotFoundValue1';
  static const businessToolsChooseAPrivateChat =
      'businessToolsChooseAPrivateChat';
  static const businessToolsCouldNotAddMessageValue1 =
      'businessToolsCouldNotAddMessageValue1';
  static const businessToolsCouldNotConnectBotValue1 =
      'businessToolsCouldNotConnectBotValue1';
  static const businessToolsCouldNotDeleteMessageValue1 =
      'businessToolsCouldNotDeleteMessageValue1';
  static const businessToolsCouldNotDeleteQuickReplyValue1 =
      'businessToolsCouldNotDeleteQuickReplyValue1';
  static const businessToolsCouldNotDisconnectBotValue1 =
      'businessToolsCouldNotDisconnectBotValue1';
  static const businessToolsCouldNotEditMessageValue1 =
      'businessToolsCouldNotEditMessageValue1';
  static const businessToolsCouldNotLoadAutomationValue1 =
      'businessToolsCouldNotLoadAutomationValue1';
  static const businessToolsCouldNotLoadConnectedBotValue1 =
      'businessToolsCouldNotLoadConnectedBotValue1';
  static const businessToolsCouldNotLoadMessagesValue1 =
      'businessToolsCouldNotLoadMessagesValue1';
  static const businessToolsCouldNotLoadQuickRepliesValue1 =
      'businessToolsCouldNotLoadQuickRepliesValue1';
  static const businessToolsCouldNotRemoveBotValue1 =
      'businessToolsCouldNotRemoveBotValue1';
  static const businessToolsCouldNotReorderQuickRepliesValue1 =
      'businessToolsCouldNotReorderQuickRepliesValue1';
  static const businessToolsCouldNotSaveAwayMessageValue1 =
      'businessToolsCouldNotSaveAwayMessageValue1';
  static const businessToolsCouldNotSaveGreetingValue1 =
      'businessToolsCouldNotSaveGreetingValue1';
  static const businessToolsCouldNotSaveQuickReplyValue1 =
      'businessToolsCouldNotSaveQuickReplyValue1';
  static const businessToolsCouldNotSendQuickReplyValue1 =
      'businessToolsCouldNotSendQuickReplyValue1';
  static const businessToolsCouldNotUpdateBotValue1 =
      'businessToolsCouldNotUpdateBotValue1';
  static const businessToolsCreateAndSelectAQuickReplyFirst =
      'businessToolsCreateAndSelectAQuickReplyFirst';
  static const businessToolsEnterAShortcutNameAndMessage =
      'businessToolsEnterAShortcutNameAndMessage';
  static const businessToolsEnterAShortcutNameFirst =
      'businessToolsEnterAShortcutNameFirst';
  static const businessToolsTheEndTimeMustBeAfterTheStart =
      'businessToolsTheEndTimeMustBeAfterTheStart';
  static const businessToolsThisMediaReplyKeepsItsOriginalMediaType =
      'businessToolsThisMediaReplyKeepsItsOriginalMediaType';
  static const chatAdministratorEditCouldnTTransferOwnershipCheckThePassword =
      'chatAdministratorEditCouldnTTransferOwnershipCheckThePassword';
  static const chatFolderManagementCouldnTChangeFolderTagsValue1 =
      'chatFolderManagementCouldnTChangeFolderTagsValue1';
  static const chatFolderManagementCouldnTCreateFolderValue1 =
      'chatFolderManagementCouldnTCreateFolderValue1';
  static const chatFolderManagementCouldnTDeleteFolderValue1 =
      'chatFolderManagementCouldnTDeleteFolderValue1';
  static const chatFolderManagementCouldnTDeleteInviteLinkValue1 =
      'chatFolderManagementCouldnTDeleteInviteLinkValue1';
  static const chatFolderManagementCouldnTLoadChatFoldersValue1 =
      'chatFolderManagementCouldnTLoadChatFoldersValue1';
  static const chatFolderManagementCouldnTLoadShareableChatsValue1 =
      'chatFolderManagementCouldnTLoadShareableChatsValue1';
  static const chatFolderManagementCouldnTMarkAllReadValue1 =
      'chatFolderManagementCouldnTMarkAllReadValue1';
  static const chatFolderManagementCouldnTReorderFoldersValue1 =
      'chatFolderManagementCouldnTReorderFoldersValue1';
  static const chatFolderManagementCouldnTUpdateFolderValue1 =
      'chatFolderManagementCouldnTUpdateFolderValue1';
  static const chatFolderManagementEnableFolderTagsBeforeChoosingAFolderColor =
      'chatFolderManagementEnableFolderTagsBeforeChoosingAFolderColor';
  static const chatFolderManagementFolderNamesMustContain112Characters =
      'chatFolderManagementFolderNamesMustContain112Characters';
  static const chatFolderManagementInviteLinkNamesCanContainUpTo32 =
      'chatFolderManagementInviteLinkNamesCanContainUpTo32';
  static const chatFolderManagementSelectAtLeastOneGroupOrChannel =
      'chatFolderManagementSelectAtLeastOneGroupOrChannel';
  static const chatInputBarAutomationStatusUpdated =
      'chatInputBarAutomationStatusUpdated';
  static const chatInputBarBotTopicCreated = 'chatInputBarBotTopicCreated';
  static const chatInputBarEnterANonNegativeUpdateCount =
      'chatInputBarEnterANonNegativeUpdateCount';
  static const chatInputBarGuestQueryAnswered =
      'chatInputBarGuestQueryAnswered';
  static const chatInputBarManagedBotCreated = 'chatInputBarManagedBotCreated';
  static const groupAdministrationBoostLinkCopied =
      'groupAdministrationBoostLinkCopied';
  static const groupAdministrationCouldnTCreateTopicValue1 =
      'groupAdministrationCouldnTCreateTopicValue1';
  static const groupAdministrationCouldnTDeleteTopicValue1 =
      'groupAdministrationCouldnTDeleteTopicValue1';
  static const groupAdministrationCouldnTEditTopicValue1 =
      'groupAdministrationCouldnTEditTopicValue1';
  static const groupAdministrationCouldnTLinkDiscussionGroupValue1 =
      'groupAdministrationCouldnTLinkDiscussionGroupValue1';
  static const groupAdministrationCouldnTLoadBoostsValue1 =
      'groupAdministrationCouldnTLoadBoostsValue1';
  static const groupAdministrationCouldnTLoadDiscussionGroupsValue1 =
      'groupAdministrationCouldnTLoadDiscussionGroupsValue1';
  static const groupAdministrationCouldnTLoadForumTopicsValue1 =
      'groupAdministrationCouldnTLoadForumTopicsValue1';
  static const groupAdministrationCouldnTLoadInviteAnalyticsValue1 =
      'groupAdministrationCouldnTLoadInviteAnalyticsValue1';
  static const groupAdministrationCouldnTLoadInviteLinksValue1 =
      'groupAdministrationCouldnTLoadInviteLinksValue1';
  static const groupAdministrationCouldnTLoadJoinRequestsValue1 =
      'groupAdministrationCouldnTLoadJoinRequestsValue1';
  static const groupAdministrationCouldnTPinTopicValue1 =
      'groupAdministrationCouldnTPinTopicValue1';
  static const groupAdministrationCouldnTProcessJoinRequestValue1 =
      'groupAdministrationCouldnTProcessJoinRequestValue1';
  static const groupAdministrationCouldnTProcessJoinRequestsValue1 =
      'groupAdministrationCouldnTProcessJoinRequestsValue1';
  static const groupAdministrationCouldnTReorderPinnedTopicsValue1 =
      'groupAdministrationCouldnTReorderPinnedTopicsValue1';
  static const groupAdministrationCouldnTRevokeInviteLinkValue1 =
      'groupAdministrationCouldnTRevokeInviteLinkValue1';
  static const groupAdministrationCouldnTSaveInviteLinkValue1 =
      'groupAdministrationCouldnTSaveInviteLinkValue1';
  static const groupAdministrationCouldnTSaveReactionsValue1 =
      'groupAdministrationCouldnTSaveReactionsValue1';
  static const groupAdministrationInviteLinkCopied =
      'groupAdministrationInviteLinkCopied';
  static const groupAdministrationMemberLimitMustBeBetween0And99999 =
      'groupAdministrationMemberLimitMustBeBetween0And99999';
  static const groupAdministrationStatisticsArenTAvailableValue1 =
      'groupAdministrationStatisticsArenTAvailableValue1';
  static const linkHandlerPremiumGiftsCanBeSentOnlyToPeople =
      'linkHandlerPremiumGiftsCanBeSentOnlyToPeople';
  static const mediaSendPreviewUnableToOpenThisVideo =
      'mediaSendPreviewUnableToOpenThisVideo';
  static const profilePhotoManagementCouldNotDeletePhotoValue1 =
      'profilePhotoManagementCouldNotDeletePhotoValue1';
  static const profilePhotoManagementCouldNotLoadProfilePhotosValue1 =
      'profilePhotoManagementCouldNotLoadProfilePhotosValue1';
  static const profilePhotoManagementCouldNotUpdatePhotoValue1 =
      'profilePhotoManagementCouldNotUpdatePhotoValue1';
  static const savedMessagesCouldnTChangePinnedTopicValue1 =
      'savedMessagesCouldnTChangePinnedTopicValue1';
  static const savedMessagesCouldnTRenameTagValue1 =
      'savedMessagesCouldnTRenameTagValue1';
  static const storyAuthoringGiftsCouldNotBeLoadedValue1 =
      'storyAuthoringGiftsCouldNotBeLoadedValue1';
  static const storyAuthoringNoUpgradedGiftsAreAvailable =
      'storyAuthoringNoUpgradedGiftsAreAvailable';
  static const storyAuthoringThisMessageCannotBeSharedInAStory =
      'storyAuthoringThisMessageCannotBeSharedInAStory';
  static const storyAuthoringValue1ItemsCouldNotBeOpened =
      'storyAuthoringValue1ItemsCouldNotBeOpened';
  static const storyManagementAlbumUpdateFailedValue1 =
      'storyManagementAlbumUpdateFailedValue1';
  static const storyManagementLiveStoryCouldNotStartValue1 =
      'storyManagementLiveStoryCouldNotStartValue1';
  static const storyManagementRTMPURLAndStreamKeyCopied =
      'storyManagementRTMPURLAndStreamKeyCopied';
  static const storyManagementStoryUpdateFailedValue1 =
      'storyManagementStoryUpdateFailedValue1';
  static const storyViewerStealthModeActivated =
      'storyViewerStealthModeActivated';
  static const storyViewerStealthModeIsAlreadyActive =
      'storyViewerStealthModeIsAlreadyActive';
  static const storyViewerStealthModeRequiresTelegramPremium =
      'storyViewerStealthModeRequiresTelegramPremium';
  static const storyViewerUnableToUpdateStoryNotifications =
      'storyViewerUnableToUpdateStoryNotifications';
  static const telegramAiEditorTelegramAIEditorIsUnavailableForThisAccount =
      'telegramAiEditorTelegramAIEditorIsUnavailableForThisAccount';
  static const telegramMiniAppDownloadedToValue1 =
      'telegramMiniAppDownloadedToValue1';
  static const chatFolderManagementValue1ChatsTapToCopy =
      'chatFolderManagementValue1ChatsTapToCopy';
  static const chatInfoValue1Stories = 'chatInfoValue1Stories';
  static const groupAdministrationPeopleCanAddUpToValue1DifferentReactions =
      'groupAdministrationPeopleCanAddUpToValue1DifferentReactions';
  static const groupAdministrationValue1JoinedMembers =
      'groupAdministrationValue1JoinedMembers';
  static const groupAdministrationValue1Pending =
      'groupAdministrationValue1Pending';
  static const groupAdministrationValue1PurchaseOptions =
      'groupAdministrationValue1PurchaseOptions';
  static const groupAdministrationValue1ReadyToLaunch =
      'groupAdministrationValue1ReadyToLaunch';
  static const loginPurchaseSupportValue1 = 'loginPurchaseSupportValue1';
  static const mediaSendPreviewValue1ToValue2 =
      'mediaSendPreviewValue1ToValue2';
  static const networkUsageSinceValue1 = 'networkUsageSinceValue1';
  static const publicDiscoverySearchForValue1Stars =
      'publicDiscoverySearchForValue1Stars';
  static const publicDiscoveryThisSearchCostsValue1TelegramStars =
      'publicDiscoveryThisSearchCostsValue1TelegramStars';
  static const storageUsageClearCacheForValue1 =
      'storageUsageClearCacheForValue1';
  static const storageUsageValue1CachedFiles = 'storageUsageValue1CachedFiles';
  static const storyAuthoringChooseARecentMessageFromValue1 =
      'storyAuthoringChooseARecentMessageFromValue1';
  static const storyViewerValue1ViewsValue2ReactionsValue3Forwards =
      'storyViewerValue1ViewsValue2ReactionsValue3Forwards';
  static const telegramInvoiceCheckoutTipValue1 =
      'telegramInvoiceCheckoutTipValue1';
  static const telegramMiniAppAllowValue1ToUseBiometrics =
      'telegramMiniAppAllowValue1ToUseBiometrics';
  static const telegramMiniAppValue1WantsPermissionToManageYourEmojiStatus =
      'telegramMiniAppValue1WantsPermissionToManageYourEmojiStatus';
  static const telegramMiniAppValue1WantsPermissionToSendYouMessages =
      'telegramMiniAppValue1WantsPermissionToSendYouMessages';
  static const telegramMiniAppValue1WantsToDownloadValue2 =
      'telegramMiniAppValue1WantsToDownloadValue2';
  static const telegramMiniAppValue1WantsYourPhoneNumber =
      'telegramMiniAppValue1WantsYourPhoneNumber';
  static const telegramStorePurchaseBelowTheRequestedValue1Stars =
      'telegramStorePurchaseBelowTheRequestedValue1Stars';
  static const chatFolderManagementAlsoLeaveChats =
      'chatFolderManagementAlsoLeaveChats';
  static const chatFolderManagementAlsoLeaveOneChat =
      'chatFolderManagementAlsoLeaveOneChat';
  static const groupAdministrationDeleteTopicAndMessages =
      'groupAdministrationDeleteTopicAndMessages';
  static const groupAdministrationJoinedAndPending =
      'groupAdministrationJoinedAndPending';
  static const groupAdministrationJoinedCount =
      'groupAdministrationJoinedCount';
  static const groupAdministrationNoActiveInviteLinks =
      'groupAdministrationNoActiveInviteLinks';
  static const groupAdministrationNoMembersJoinedThroughLink =
      'groupAdministrationNoMembersJoinedThroughLink';
  static const groupAdministrationNoOtherTopics =
      'groupAdministrationNoOtherTopics';
  static const groupAdministrationNoPendingJoinRequests =
      'groupAdministrationNoPendingJoinRequests';
  static const linkHandlerTelegramStarsCount = 'linkHandlerTelegramStarsCount';
  static const pollComposerModeAndOptionLimit =
      'pollComposerModeAndOptionLimit';
  static const pollComposerMultipleAnswers = 'pollComposerMultipleAnswers';
  static const pollComposerQuiz = 'pollComposerQuiz';
  static const pollComposerSingleChoice = 'pollComposerSingleChoice';
  static const pollResultsVotesWithDetailedStatistics =
      'pollResultsVotesWithDetailedStatistics';
  static const savedMessagesOpenOriginalIn = 'savedMessagesOpenOriginalIn';
  static const savedMessagesSourceChat = 'savedMessagesSourceChat';
  static const telegramMiniAppThirdPartyAttachmentPrompt =
      'telegramMiniAppThirdPartyAttachmentPrompt';
  static const telegramMiniAppThisMiniApp = 'telegramMiniAppThisMiniApp';
  static const presenceConnecting = 'presenceConnecting';
  static const presenceDisconnected = 'presenceDisconnected';
  static const presenceOnline = 'presenceOnline';
  static const presenceLastSeenRecently = 'presenceLastSeenRecently';
  static const presenceLastSeenWithinWeek = 'presenceLastSeenWithinWeek';
  static const presenceLastSeenWithinMonth = 'presenceLastSeenWithinMonth';
  static const aboutCheckForUpdates = 'aboutCheckForUpdates';
  static const aboutUpdateChannel = 'aboutUpdateChannel';
  static const aboutUpdateOff = 'aboutUpdateOff';
  static const aboutUpdateStable = 'aboutUpdateStable';
  static const aboutUpdateNightly = 'aboutUpdateNightly';

  static const aboutCheckingForUpdates = 'aboutCheckingForUpdates';
  static const aboutUpToDate = 'aboutUpToDate';
  static const aboutUpdateAvailable = 'aboutUpdateAvailable';
  static const aboutUpdateCheckFailed = 'aboutUpdateCheckFailed';
  static const aboutDownloadUpdate = 'aboutDownloadUpdate';
  static const settingsChooseSection = 'settingsChooseSection';
  static const chatFolderManagementFolders = 'chatFolderManagementFolders';
  static const chatFolderManagementSectionUnreadBadge =
      'chatFolderManagementSectionUnreadBadge';
  static const chatFolderManagementHideMutedUnreadBadge =
      'chatFolderManagementHideMutedUnreadBadge';
  static const chatFolderManagementHideMutedUnreadBadgeHint =
      'chatFolderManagementHideMutedUnreadBadgeHint';
  static const chatFolderManagementFolderTags =
      'chatFolderManagementFolderTags';
  static const chatFolderManagementShowFolderTagsInChatList =
      'chatFolderManagementShowFolderTagsInChatList';
  static const chatFolderManagementRecommended =
      'chatFolderManagementRecommended';
  static const chatFolderManagementChatValue1 =
      'chatFolderManagementChatValue1';
  static const chatFolderManagementAddIncludedChat =
      'chatFolderManagementAddIncludedChat';
  static const chatFolderManagementAddExcludedChat =
      'chatFolderManagementAddExcludedChat';
  static const chatFolderManagementNewFolder = 'chatFolderManagementNewFolder';
  static const chatFolderManagementEditFolder =
      'chatFolderManagementEditFolder';
  static const chatFolderManagementSectionName =
      'chatFolderManagementSectionName';
  static const chatFolderManagementSectionIcon =
      'chatFolderManagementSectionIcon';
  static const chatFolderManagementSectionTagColor =
      'chatFolderManagementSectionTagColor';
  static const chatFolderManagementSectionInclude =
      'chatFolderManagementSectionInclude';
  static const chatFolderManagementSectionExclude =
      'chatFolderManagementSectionExclude';
  static const chatFolderManagementSectionSharing =
      'chatFolderManagementSectionSharing';
  static const chatFolderManagementIncludeContacts =
      'chatFolderManagementIncludeContacts';
  static const chatFolderManagementIncludeNonContacts =
      'chatFolderManagementIncludeNonContacts';
  static const chatFolderManagementIncludeGroups =
      'chatFolderManagementIncludeGroups';
  static const chatFolderManagementIncludeChannels =
      'chatFolderManagementIncludeChannels';
  static const chatFolderManagementIncludeBots =
      'chatFolderManagementIncludeBots';
  static const chatFolderManagementExcludeMutedChats =
      'chatFolderManagementExcludeMutedChats';
  static const chatFolderManagementExcludeReadChats =
      'chatFolderManagementExcludeReadChats';
  static const chatFolderManagementExcludeArchivedChats =
      'chatFolderManagementExcludeArchivedChats';
  static const chatFolderManagementAddChat = 'chatFolderManagementAddChat';
  static const chatFolderManagementMarkAllRead =
      'chatFolderManagementMarkAllRead';
  static const chatFolderManagementReorderFolders =
      'chatFolderManagementReorderFolders';
  static const chatFolderManagementReorderHint =
      'chatFolderManagementReorderHint';
  static const chatFolderManagementInviteLinksRow =
      'chatFolderManagementInviteLinksRow';
  static const chatFolderManagementNewInviteLink =
      'chatFolderManagementNewInviteLink';
  static const chatFolderManagementEditInviteLink =
      'chatFolderManagementEditInviteLink';
  static const chatFolderManagementSectionIncludedGroupsAndChannels =
      'chatFolderManagementSectionIncludedGroupsAndChannels';
  static const accountSecurityTwoStepPasswordRemoved =
      'accountSecurityTwoStepPasswordRemoved';
  static const accountSecurityTwoStepPasswordSaved =
      'accountSecurityTwoStepPasswordSaved';
  static const accountSecurityRemoveTwoStepPasswordMessage =
      'accountSecurityRemoveTwoStepPasswordMessage';
  static const accountSecurityNewPasswordField =
      'accountSecurityNewPasswordField';
  static const accountSecurityCreatePassword = 'accountSecurityCreatePassword';
  static const accountSecurityChangePassword = 'accountSecurityChangePassword';
  static const accountSecurityChangeRecoveryEmail =
      'accountSecurityChangeRecoveryEmail';
  static const accountSecurityAddRecoveryEmail =
      'accountSecurityAddRecoveryEmail';
  static const accountSecurityEnterCodeSentToRecoveryEmail =
      'accountSecurityEnterCodeSentToRecoveryEmail';
  static const accountSecurityEnterCodeSentToValue1 =
      'accountSecurityEnterCodeSentToValue1';
  static const accountSecurityRecoveryCodeSentToValue1 =
      'accountSecurityRecoveryCodeSentToValue1';
  static const accountSecurityTelegramWillSendCodeToRecoveryEmail =
      'accountSecurityTelegramWillSendCodeToRecoveryEmail';
  static const accountSecurityAccountAndContactsWillMove =
      'accountSecurityAccountAndContactsWillMove';
  static const accountSecurityConfirmNewNumber =
      'accountSecurityConfirmNewNumber';
  static const accountSecuritySendCode = 'accountSecuritySendCode';
  static const accountSecurityInactivityOneMonth =
      'accountSecurityInactivityOneMonth';
  static const accountSecurityInactivityThreeMonths =
      'accountSecurityInactivityThreeMonths';
  static const accountSecurityInactivitySixMonths =
      'accountSecurityInactivitySixMonths';
  static const accountSecurityInactivityOneYear =
      'accountSecurityInactivityOneYear';
  static const accountSecurityInactivityEighteenMonths =
      'accountSecurityInactivityEighteenMonths';
  static const accountSecurityInactivityTwoYears =
      'accountSecurityInactivityTwoYears';
  static const accountSecurityInactivityDaysValue1 =
      'accountSecurityInactivityDaysValue1';
  static const accountSecurityAccountInactivityDescription =
      'accountSecurityAccountInactivityDescription';
  static const accountSecurityDeleteAccountConfirmMessage =
      'accountSecurityDeleteAccountConfirmMessage';
  static const accountSecurityDeleteAccountDescription =
      'accountSecurityDeleteAccountDescription';
  static const networkUsageResetMessage = 'networkUsageResetMessage';
  static const networkUsageSent = 'networkUsageSent';
  static const networkUsageCalls = 'networkUsageCalls';
  static const networkUsageNetworkWiFi = 'networkUsageNetworkWiFi';
  static const networkUsageNetworkMobileData = 'networkUsageNetworkMobileData';
  static const networkUsageNetworkRoaming = 'networkUsageNetworkRoaming';
  static const networkUsageNetworkOffline = 'networkUsageNetworkOffline';
  static const networkUsageNetworkOther = 'networkUsageNetworkOther';
  static const networkUsageFileTypePhotos = 'networkUsageFileTypePhotos';
  static const networkUsageFileTypeVideos = 'networkUsageFileTypeVideos';
  static const networkUsageFileTypeVoiceMessages =
      'networkUsageFileTypeVoiceMessages';
  static const networkUsageFileTypeVideoMessages =
      'networkUsageFileTypeVideoMessages';
  static const networkUsageFileTypeMusic = 'networkUsageFileTypeMusic';
  static const networkUsageFileTypeFiles = 'networkUsageFileTypeFiles';
  static const networkUsageFileTypeGifs = 'networkUsageFileTypeGifs';
  static const networkUsageFileTypeStories = 'networkUsageFileTypeStories';
  static const networkUsageFileTypeOther = 'networkUsageFileTypeOther';
  static const autoDownloadSettingsSizeNever = 'autoDownloadSettingsSizeNever';
  static const autoDownloadSettingsPhotos = 'autoDownloadSettingsPhotos';
  static const autoDownloadSettingsVideos = 'autoDownloadSettingsVideos';
  static const autoDownloadSettingsFilesAndMusic =
      'autoDownloadSettingsFilesAndMusic';
  static const autoDownloadSettingsPreloadLargeVideos =
      'autoDownloadSettingsPreloadLargeVideos';
  static const autoDownloadSettingsPreloadNextAudio =
      'autoDownloadSettingsPreloadNextAudio';
  static const autoDownloadSettingsPreloadStories =
      'autoDownloadSettingsPreloadStories';
  static const autoDownloadSettingsUseLessDataForCalls =
      'autoDownloadSettingsUseLessDataForCalls';
  static const autoDownloadSettingsNetworkMobile =
      'autoDownloadSettingsNetworkMobile';
  static const autoDownloadSettingsNetworkWiFi =
      'autoDownloadSettingsNetworkWiFi';
  static const autoDownloadSettingsNetworkRoaming =
      'autoDownloadSettingsNetworkRoaming';
  static const autoDownloadSettingsWhenConnectedToWiFi =
      'autoDownloadSettingsWhenConnectedToWiFi';
  static const autoDownloadSettingsWhileRoaming =
      'autoDownloadSettingsWhileRoaming';
  static const avatarPreviewMention = 'avatarPreviewMention';
  static const avatarPreviewOpenChannel = 'avatarPreviewOpenChannel';
  static const avatarPreviewOpenGroup = 'avatarPreviewOpenGroup';
  static const avatarPreviewOpenProfile = 'avatarPreviewOpenProfile';
  static const avatarPreviewSearchMessages = 'avatarPreviewSearchMessages';
  static const autoDownloadSettingsWhenUsingMobileData =
      'autoDownloadSettingsWhenUsingMobileData';
  static const notificationChannelMessagesName =
      'notificationChannelMessagesName';
  static const notificationChannelMessagesDescription =
      'notificationChannelMessagesDescription';
  static const notificationSelfSenderName = 'notificationSelfSenderName';
  static const appearancePreviewAlbumSenderName =
      'appearancePreviewAlbumSenderName';
  static const appearancePreviewAlbumSenderTitle =
      'appearancePreviewAlbumSenderTitle';
  static const appearancePreviewAlbumCaption = 'appearancePreviewAlbumCaption';
  static const appearancePreviewGroupTitle = 'appearancePreviewGroupTitle';
  static const messageBubblePreviewRepositoryLong =
      'messageBubblePreviewRepositoryLong';
  static const messageBubblePreviewCenterStretch =
      'messageBubblePreviewCenterStretch';
  static const groupManagementAdministrationSection =
      'groupManagementAdministrationSection';
  static const groupManagementInviteLinks = 'groupManagementInviteLinks';
  static const groupManagementJoinRequests = 'groupManagementJoinRequests';
  static const groupManagementAdvancedControls =
      'groupManagementAdvancedControls';
  static const groupManagementForumTopics = 'groupManagementForumTopics';
  static const groupManagementStatistics = 'groupManagementStatistics';
  static const groupManagementBoostsAndGiveaways =
      'groupManagementBoostsAndGiveaways';
  static const pollComposerDescriptionOptional =
      'pollComposerDescriptionOptional';
  static const pollComposerAddPollMedia = 'pollComposerAddPollMedia';
  static const pollComposerPollMediaAttached = 'pollComposerPollMediaAttached';
  static const pollComposerQuizMode = 'pollComposerQuizMode';
  static const pollComposerMultipleAnswersToggle =
      'pollComposerMultipleAnswersToggle';
  static const pollComposerAnonymousVoting = 'pollComposerAnonymousVoting';
  static const pollComposerAllowRevoting = 'pollComposerAllowRevoting';
  static const pollComposerAllowAddingOptions =
      'pollComposerAllowAddingOptions';
  static const pollComposerShuffleOptions = 'pollComposerShuffleOptions';
  static const pollComposerHideResultsUntilClosed =
      'pollComposerHideResultsUntilClosed';
  static const pollComposerExplanationAfterIncorrectAnswer =
      'pollComposerExplanationAfterIncorrectAnswer';
  static const pollComposerTimerNone = 'pollComposerTimerNone';
  static const pollComposerTimerFiveMinutes = 'pollComposerTimerFiveMinutes';
  static const pollComposerTimerOneHour = 'pollComposerTimerOneHour';
  static const pollComposerTimerOneDay = 'pollComposerTimerOneDay';
  static const pollComposerTimerOneWeek = 'pollComposerTimerOneWeek';
  static const checklistComposerAllowOthersToAddTasksDetail =
      'checklistComposerAllowOthersToAddTasksDetail';
  static const checklistComposerAllowOthersToMarkTasksDetail =
      'checklistComposerAllowOthersToMarkTasksDetail';
  static const chatInfoStories = 'chatInfoStories';
  static const groupAppearanceAutomaticTranslation =
      'groupAppearanceAutomaticTranslation';
  static const chatAddPollOptionHint = 'chatAddPollOptionHint';
  static const chatBusinessBotPaused = 'chatBusinessBotPaused';
  static const chatBusinessBotCanReply = 'chatBusinessBotCanReply';
  static const chatBusinessBotReadOnly = 'chatBusinessBotReadOnly';
  static const chatConnectedBusinessBot = 'chatConnectedBusinessBot';
  static const chatInputBarCreateBotTopicDetail =
      'chatInputBarCreateBotTopicDetail';
  static const chatInputBarCreateManagedBotDetailValue1 =
      'chatInputBarCreateManagedBotDetailValue1';
  static const chatInputBarAutomationStatusDetail =
      'chatInputBarAutomationStatusDetail';
  static const chatInputBarCreateAction = 'chatInputBarCreateAction';
  static const chatInputBarNextAction = 'chatInputBarNextAction';
  static const chatInputBarSendAction = 'chatInputBarSendAction';
  static const chatInputBarReportAction = 'chatInputBarReportAction';
  static const chatInputBarActionFailed = 'chatInputBarActionFailed';
  static const chatInputBarGuestQueryValue1 = 'chatInputBarGuestQueryValue1';
  static const chatInputBarGuestQueriesWaiting =
      'chatInputBarGuestQueriesWaiting';
  static const telegramInvoiceCheckoutInvoiceLinkEmpty =
      'telegramInvoiceCheckoutInvoiceLinkEmpty';
  static const telegramInvoiceCheckoutLinkNotInvoice =
      'telegramInvoiceCheckoutLinkNotInvoice';
  static const telegramInvoiceCheckoutOrderInformation =
      'telegramInvoiceCheckoutOrderInformation';
  static const telegramInvoiceCheckoutShippingSection =
      'telegramInvoiceCheckoutShippingSection';
  static const telegramInvoiceCheckoutTipSection =
      'telegramInvoiceCheckoutTipSection';
  static const telegramInvoiceCheckoutPaymentMethodSection =
      'telegramInvoiceCheckoutPaymentMethodSection';
  static const telegramInvoiceCheckoutSetPasswordBeforeSaving =
      'telegramInvoiceCheckoutSetPasswordBeforeSaving';
  static const telegramInvoiceCheckoutProcessing =
      'telegramInvoiceCheckoutProcessing';
  static const telegramInvoiceCheckoutPayValue1 =
      'telegramInvoiceCheckoutPayValue1';
  static const telegramInvoiceCheckoutSavedByTelegram =
      'telegramInvoiceCheckoutSavedByTelegram';
  static const telegramInvoiceCheckoutTokenizedByStripe =
      'telegramInvoiceCheckoutTokenizedByStripe';
  static const telegramInvoiceCheckoutProviderSdkMissing =
      'telegramInvoiceCheckoutProviderSdkMissing';
  static const telegramInvoiceCheckoutReadTerms =
      'telegramInvoiceCheckoutReadTerms';
  static const telegramInvoiceCheckoutAcceptTerms =
      'telegramInvoiceCheckoutAcceptTerms';
  static const telegramInvoiceCheckoutAcceptRecurringTerms =
      'telegramInvoiceCheckoutAcceptRecurringTerms';
  static const telegramInvoiceCheckoutNoShippingOption =
      'telegramInvoiceCheckoutNoShippingOption';
  static const telegramInvoiceCheckoutPayValue1Question =
      'telegramInvoiceCheckoutPayValue1Question';
  static const telegramInvoiceCheckoutUnsafeVerificationUrl =
      'telegramInvoiceCheckoutUnsafeVerificationUrl';
  static const telegramInvoiceCheckoutPaymentNotCompleted =
      'telegramInvoiceCheckoutPaymentNotCompleted';
  static const telegramInvoiceCheckoutNoSupportedPaymentMethod =
      'telegramInvoiceCheckoutNoSupportedPaymentMethod';
  static const telegramInvoiceCheckoutTokenizing =
      'telegramInvoiceCheckoutTokenizing';
  static const telegramInvoiceCheckoutContinueAction =
      'telegramInvoiceCheckoutContinueAction';
  static const scheduledMessagesMessageHint = 'scheduledMessagesMessageHint';
  static const scheduledMessagesSaveAction = 'scheduledMessagesSaveAction';
  static const scheduledMessagesDeleteMessage =
      'scheduledMessagesDeleteMessage';
  static const scheduledMessagesTitle = 'scheduledMessagesTitle';
  static const scheduledMessagesTitleForChatValue1 =
      'scheduledMessagesTitleForChatValue1';
  static const scheduledMessagesEditAction = 'scheduledMessagesEditAction';
  static const scheduledMessagesRescheduleAction =
      'scheduledMessagesRescheduleAction';
  static const scheduledMessagesSendNowAction =
      'scheduledMessagesSendNowAction';
  static const scheduledMessagesDeleteAction = 'scheduledMessagesDeleteAction';
  static const scheduledMessagesSendWhenOnline =
      'scheduledMessagesSendWhenOnline';
  static const scheduledMessagesScheduled = 'scheduledMessagesScheduled';
  static const scheduledMessagesContentPhoto = 'scheduledMessagesContentPhoto';
  static const scheduledMessagesContentVideo = 'scheduledMessagesContentVideo';
  static const scheduledMessagesContentVoiceNote =
      'scheduledMessagesContentVoiceNote';
  static const scheduledMessagesContentVideoNote =
      'scheduledMessagesContentVideoNote';
  static const scheduledMessagesContentDocument =
      'scheduledMessagesContentDocument';
  static const scheduledMessagesContentDefault =
      'scheduledMessagesContentDefault';
  static const chatAdministratorEditTransferAction =
      'chatAdministratorEditTransferAction';
  static const chatAdministratorEditTransferPasswordPromptValue1 =
      'chatAdministratorEditTransferPasswordPromptValue1';
  static const chatAdministratorEditSetUpTwoStepFirst =
      'chatAdministratorEditSetUpTwoStepFirst';
  static const chatAdministratorEditTransferBlocked =
      'chatAdministratorEditTransferBlocked';
  static const groupAdministrationChatValue1 = 'groupAdministrationChatValue1';
  static const groupAdministrationUserValue1 = 'groupAdministrationUserValue1';
  static const groupAdministrationNewInviteLink =
      'groupAdministrationNewInviteLink';
  static const groupAdministrationEditInviteLink =
      'groupAdministrationEditInviteLink';
  static const groupAdministrationExpirationNever =
      'groupAdministrationExpirationNever';
  static const groupAdministrationViaSharedFolder =
      'groupAdministrationViaSharedFolder';
  static const groupAdministrationNewTopic = 'groupAdministrationNewTopic';
  static const groupAdministrationEditTopic = 'groupAdministrationEditTopic';
  static const groupAdministrationStatMembers =
      'groupAdministrationStatMembers';
  static const groupAdministrationStatAverageMessageViews =
      'groupAdministrationStatAverageMessageViews';
  static const groupAdministrationStatAverageShares =
      'groupAdministrationStatAverageShares';
  static const groupAdministrationStatAverageReactions =
      'groupAdministrationStatAverageReactions';
  static const groupAdministrationStatNotificationsEnabled =
      'groupAdministrationStatNotificationsEnabled';
  static const groupAdministrationStatMessages =
      'groupAdministrationStatMessages';
  static const groupAdministrationStatViewers =
      'groupAdministrationStatViewers';
  static const groupAdministrationStatSenders =
      'groupAdministrationStatSenders';
  static const videoTrimFailed = 'videoTrimFailed';
  static const telegramInvoiceCheckoutPaymentCouldNotBeCompleted =
      'telegramInvoiceCheckoutPaymentCouldNotBeCompleted';
  static const telegramInvoiceCheckoutPlatformPaymentFailed =
      'telegramInvoiceCheckoutPlatformPaymentFailed';
  static const scheduledMessagesRepeatsDailyValue1 =
      'scheduledMessagesRepeatsDailyValue1';
  static const scheduledMessagesRepeatsWeeklyValue1 =
      'scheduledMessagesRepeatsWeeklyValue1';
  static const scheduledMessagesRepeatsMonthlyValue1 =
      'scheduledMessagesRepeatsMonthlyValue1';
  static const scheduledMessagesContentAnimation =
      'scheduledMessagesContentAnimation';
  static const chatAdministratorEditPasswordTooFresh =
      'chatAdministratorEditPasswordTooFresh';
  static const chatAdministratorEditSessionTooFresh =
      'chatAdministratorEditSessionTooFresh';
  static const chatAdministratorEditTryAgainInValue1Seconds =
      'chatAdministratorEditTryAgainInValue1Seconds';
  static const linkHandlerAddBotAsAdministratorValue1Value2 =
      'linkHandlerAddBotAsAdministratorValue1Value2';
  static const linkHandlerBoostChat = 'linkHandlerBoostChat';
  static const linkHandlerPublicBoostLink = 'linkHandlerPublicBoostLink';
  static const linkHandlerPrivateBoostLink = 'linkHandlerPrivateBoostLink';
  static const linkHandlerDetailChat = 'linkHandlerDetailChat';
  static const linkHandlerEnterMatchingCode = 'linkHandlerEnterMatchingCode';
  static const linkHandlerPassportSubtitle = 'linkHandlerPassportSubtitle';
  static const linkHandlerDetailRequestedGroups =
      'linkHandlerDetailRequestedGroups';
  static const linkHandlerDetailPrivacyPolicy =
      'linkHandlerDetailPrivacyPolicy';
  static const linkHandlerPremiumGiftPickerSubtitleValue1 =
      'linkHandlerPremiumGiftPickerSubtitleValue1';
  static const linkHandlerOperationPremiumGiftPurchase =
      'linkHandlerOperationPremiumGiftPurchase';
  static const linkHandlerOperationRestorePurchases =
      'linkHandlerOperationRestorePurchases';
  static const linkHandlerOperationStarsPurchase =
      'linkHandlerOperationStarsPurchase';
  static const linkHandlerConfirmPremiumGiftMessageValue1Value2 =
      'linkHandlerConfirmPremiumGiftMessageValue1Value2';
  static const linkHandlerRestoreMessage = 'linkHandlerRestoreMessage';
  static const linkHandlerStarsPickerSubtitleWithPurposeValue1Value2 =
      'linkHandlerStarsPickerSubtitleWithPurposeValue1Value2';
  static const linkHandlerStarsPickerSubtitleValue1 =
      'linkHandlerStarsPickerSubtitleValue1';
  static const linkHandlerStarsPickerSubtitleAny =
      'linkHandlerStarsPickerSubtitleAny';
  static const linkHandlerConfirmStarsMessageValue1 =
      'linkHandlerConfirmStarsMessageValue1';
  static const linkHandlerStoreDependencySubtitleValue1 =
      'linkHandlerStoreDependencySubtitleValue1';
  static const linkHandlerDetailChargeState = 'linkHandlerDetailChargeState';
  static const linkHandlerNoStoreChargeStarted =
      'linkHandlerNoStoreChargeStarted';
  static const linkHandlerDetailAuthorization =
      'linkHandlerDetailAuthorization';
  static const linkHandlerDetailTelegramResponse =
      'linkHandlerDetailTelegramResponse';
  static const linkHandlerCallSubtitle = 'linkHandlerCallSubtitle';
  static const linkHandlerDetailParticipants = 'linkHandlerDetailParticipants';
  static const linkHandlerDetailCollection = 'linkHandlerDetailCollection';
  static const linkHandlerDetailGifts = 'linkHandlerDetailGifts';
  static const linkHandlerDetailGiftValue1 = 'linkHandlerDetailGiftValue1';
  static const linkHandlerDetailModel = 'linkHandlerDetailModel';
  static const linkHandlerDetailSymbol = 'linkHandlerDetailSymbol';
  static const linkHandlerDetailBackdrop = 'linkHandlerDetailBackdrop';
  static const linkHandlerDetailEstimatedValue =
      'linkHandlerDetailEstimatedValue';
  static const linkHandlerDetailGift = 'linkHandlerDetailGift';
  static const linkHandlerDetailStatus = 'linkHandlerDetailStatus';
  static const linkHandlerDetailMinimumBid = 'linkHandlerDetailMinimumBid';
  static const linkHandlerPremiumFeaturesSubtitle =
      'linkHandlerPremiumFeaturesSubtitle';
  static const linkHandlerDetailFeatures = 'linkHandlerDetailFeatures';
  static const linkHandlerDetailHigherLimits = 'linkHandlerDetailHigherLimits';
  static const linkHandlerDetailPurchaseOption =
      'linkHandlerDetailPurchaseOption';
  static const linkHandlerWritingStyle = 'linkHandlerWritingStyle';
  static const linkHandlerCreateManagedBotMessageValue1Value2Value3 =
      'linkHandlerCreateManagedBotMessageValue1Value2Value3';
  static const aiReplyTargetUnavailable = 'aiReplyTargetUnavailable';
  static const aiReplyProtectedMessage = 'aiReplyProtectedMessage';
  static const aiReplyTargetHasNoSharableText =
      'aiReplyTargetHasNoSharableText';
  static const aiReplyBlockedMessage = 'aiReplyBlockedMessage';
  static const aiReplyNotSendReady = 'aiReplyNotSendReady';
  static const aiReplyTimedOutValue1Value2 = 'aiReplyTimedOutValue1Value2';
  static const aiReplyRequestFailedValue1 = 'aiReplyRequestFailedValue1';
  static const aiReplyInvalidJsonValue1 = 'aiReplyInvalidJsonValue1';
  static const aiReplyInvalidResponse = 'aiReplyInvalidResponse';
  static const aiReplyTooMuchContext = 'aiReplyTooMuchContext';
  static const aiReplyRefusedValue1 = 'aiReplyRefusedValue1';
  static const aiReplyOutputBudgetExhausted = 'aiReplyOutputBudgetExhausted';
  static const aiReplyNoText = 'aiReplyNoText';
  static const aiReplyTooLongToSend = 'aiReplyTooLongToSend';
  static const aiReplyStreamEndedEarly = 'aiReplyStreamEndedEarly';
  static const aiReplyEmptyReply = 'aiReplyEmptyReply';
  static const aiReplyContextUnavailable = 'aiReplyContextUnavailable';
  static const aiReplyBlockedListTooLarge = 'aiReplyBlockedListTooLarge';
  static const aiReplyBlockedCheckFailed = 'aiReplyBlockedCheckFailed';
  static const storyManagementEditCaption = 'storyManagementEditCaption';
  static const storyManagementReplaceMedia = 'storyManagementReplaceMedia';
  static const storyManagementChangePrivacy = 'storyManagementChangePrivacy';
  static const storyManagementRemoveFromProfile =
      'storyManagementRemoveFromProfile';
  static const storyManagementKeepOnProfile = 'storyManagementKeepOnProfile';
  static const storyManagementUnpinFromProfile =
      'storyManagementUnpinFromProfile';
  static const storyManagementPinToProfile = 'storyManagementPinToProfile';
  static const storyManagementViewInteractions =
      'storyManagementViewInteractions';
  static const storyManagementDeleteStory = 'storyManagementDeleteStory';
  static const storyManagementCaptionHint = 'storyManagementCaptionHint';
  static const storyManagementReplaceNeedsShortVideo =
      'storyManagementReplaceNeedsShortVideo';
  static const storyManagementPrivacyEveryone =
      'storyManagementPrivacyEveryone';
  static const storyManagementPrivacyMyContacts =
      'storyManagementPrivacyMyContacts';
  static const storyManagementPrivacyCloseFriends =
      'storyManagementPrivacyCloseFriends';
  static const storyManagementStoryValue1 = 'storyManagementStoryValue1';
  static const storyManagementAlbumNameHint = 'storyManagementAlbumNameHint';
  static const storyManagementAddStories = 'storyManagementAddStories';
  static const storyManagementRemoveStories = 'storyManagementRemoveStories';
  static const storyManagementReorderStories = 'storyManagementReorderStories';
  static const storyManagementMoveDown = 'storyManagementMoveDown';
  static const storyManagementDeleteAlbum = 'storyManagementDeleteAlbum';
  static const storyManagementRenameAlbum = 'storyManagementRenameAlbum';
  static const storyManagementStoryOrder = 'storyManagementStoryOrder';
  static const storyManagementStarting = 'storyManagementStarting';
  static const storyManagementStartLiveStory = 'storyManagementStartLiveStory';
  static const storyManagementEndLiveStory = 'storyManagementEndLiveStory';
  static const storyAuthoringMyStory = 'storyAuthoringMyStory';
  static const storyAuthoringChatValue1 = 'storyAuthoringChatValue1';
  static const storyAuthoringSecondsFromStart =
      'storyAuthoringSecondsFromStart';
  static const storyAuthoringContentPhoto = 'storyAuthoringContentPhoto';
  static const storyAuthoringContentVideo = 'storyAuthoringContentVideo';
  static const storyAuthoringContentDocument = 'storyAuthoringContentDocument';
  static const storyAuthoringContentPoll = 'storyAuthoringContentPoll';
  static const storyAuthoringContentMessage = 'storyAuthoringContentMessage';
  static const storyAuthoringPreparingMedia = 'storyAuthoringPreparingMedia';
  static const storyAuthoringPreparingValue1OfValue2 =
      'storyAuthoringPreparingValue1OfValue2';
  static const storyAuthoringEncodingValue1OfValue2 =
      'storyAuthoringEncodingValue1OfValue2';
  static const storyAuthoringPublishingValue1OfValue2 =
      'storyAuthoringPublishingValue1OfValue2';
  static const storyAuthoringPublishFailedValue1 =
      'storyAuthoringPublishFailedValue1';
  static const storyAuthoringPremiumRequired = 'storyAuthoringPremiumRequired';
  static const storyAuthoringBoostsNeeded = 'storyAuthoringBoostsNeeded';
  static const storyAuthoringActiveLimitReached =
      'storyAuthoringActiveLimitReached';
  static const storyAuthoringWeeklyLimitReached =
      'storyAuthoringWeeklyLimitReached';
  static const storyAuthoringMonthlyLimitReached =
      'storyAuthoringMonthlyLimitReached';
  static const storyAuthoringLiveAlreadyActive =
      'storyAuthoringLiveAlreadyActive';
  static const storyAuthoringPostingUnavailable =
      'storyAuthoringPostingUnavailable';
  static const publicDiscoveryPostSearchLimitReached =
      'publicDiscoveryPostSearchLimitReached';
  static const publicDiscoverySearchChannelsAndBots =
      'publicDiscoverySearchChannelsAndBots';
  static const publicDiscoverySearchPublicPostsOrHashtag =
      'publicDiscoverySearchPublicPostsOrHashtag';
  static const publicDiscoverySearchAllChats = 'publicDiscoverySearchAllChats';
  static const publicDiscoverySearchFailed = 'publicDiscoverySearchFailed';
  static const publicDiscoveryNoChannelsFound =
      'publicDiscoveryNoChannelsFound';
  static const publicDiscoveryNoRecommendations =
      'publicDiscoveryNoRecommendations';
  static const publicDiscoveryPublicChannels = 'publicDiscoveryPublicChannels';
  static const publicDiscoveryRecommendedChannels =
      'publicDiscoveryRecommendedChannels';
  static const publicDiscoveryBotsSection = 'publicDiscoveryBotsSection';
  static const publicDiscoveryPostSearchHint = 'publicDiscoveryPostSearchHint';
  static const publicDiscoveryNoPublicPostsFound =
      'publicDiscoveryNoPublicPostsFound';
  static const publicDiscoveryNoMatchingMedia =
      'publicDiscoveryNoMatchingMedia';
  static const publicDiscoveryTabChannels = 'publicDiscoveryTabChannels';
  static const publicDiscoveryTabPosts = 'publicDiscoveryTabPosts';
  static const publicDiscoveryTabMedia = 'publicDiscoveryTabMedia';
  static const publicDiscoveryFilterAll = 'publicDiscoveryFilterAll';
  static const publicDiscoveryFilterPhoto = 'publicDiscoveryFilterPhoto';
  static const publicDiscoveryFilterVideo = 'publicDiscoveryFilterVideo';
  static const publicDiscoveryFilterAnimation =
      'publicDiscoveryFilterAnimation';
  static const publicDiscoveryFilterDocument = 'publicDiscoveryFilterDocument';
  static const publicDiscoveryFilterAudio = 'publicDiscoveryFilterAudio';
  static const publicDiscoveryFilterLink = 'publicDiscoveryFilterLink';
  static const publicDiscoveryFilterVoice = 'publicDiscoveryFilterVoice';
  static const publicDiscoveryFilterVideoNote =
      'publicDiscoveryFilterVideoNote';
  static const publicDiscoveryFilterPoll = 'publicDiscoveryFilterPoll';
  static const storyManagementRename = 'storyManagementRename';
  static const storyManagementMoveUp = 'storyManagementMoveUp';
  static const appDialogRequiredField = 'appDialogRequiredField';
  static const linkHandlerStarsCountValue1 = 'linkHandlerStarsCountValue1';
  static const telegramMiniAppDialogLabel = 'telegramMiniAppDialogLabel';
  static const pollResultsUnableToLoadVoters = 'pollResultsUnableToLoadVoters';
  static const storyAuthoringAreaLink = 'storyAuthoringAreaLink';
  static const storyAuthoringAreaSuggestedReaction =
      'storyAuthoringAreaSuggestedReaction';
  static const storyAuthoringAreaMessage = 'storyAuthoringAreaMessage';
  static const storyAuthoringAreaLocation = 'storyAuthoringAreaLocation';
  static const storyAuthoringAreaWeather = 'storyAuthoringAreaWeather';
  static const storyAuthoringAreaUpgradedGift =
      'storyAuthoringAreaUpgradedGift';
  static const profilePhotoBadgeCurrent = 'profilePhotoBadgeCurrent';
  static const profilePhotoBadgePublic = 'profilePhotoBadgePublic';
  static const channelBottomBar = 'channelBottomBar';
  static const channelBottomBarHidden = 'channelBottomBarHidden';
  static const channelBottomBarMute = 'channelBottomBarMute';
  static const channelBottomBarNote = 'channelBottomBarNote';
  static const channelDeleteTopic = 'channelDeleteTopic';
  static const channelMarkAllReadFailed = 'channelMarkAllReadFailed';
  static const channelPanelDirect = 'channelPanelDirect';
  static const channelPanelDiscussion = 'channelPanelDiscussion';
  static const channelPostForwards = 'channelPostForwards';
  static const channelPostStats = 'channelPostStats';
  static const channelPostViews = 'channelPostViews';
  static const chatInfoKeepRecording = 'chatInfoKeepRecording';
  static const chatInfoStopRecordingConfirmMessage =
      'chatInfoStopRecordingConfirmMessage';
  static const chatInfoStopRecordingConfirmTitle =
      'chatInfoStopRecordingConfirmTitle';
  static const ghostModeShowSidebarEntry = 'ghostModeShowSidebarEntry';
  static const ghostModeShowSidebarEntryDescription =
      'ghostModeShowSidebarEntryDescription';
  static const historyBadgeStyleBoth = 'historyBadgeStyleBoth';
  static const historyBadgeStyleIcon = 'historyBadgeStyleIcon';
  static const historyBadgeStyleText = 'historyBadgeStyleText';
  static const historyBadgeStyleTitle = 'historyBadgeStyleTitle';
  static const settingsResetDatabase = 'settingsResetDatabase';
  static const settingsResetDatabaseMessage = 'settingsResetDatabaseMessage';
  static const settingsResetDatabaseExitHint = 'settingsResetDatabaseExitHint';
  static const settingsResetDatabaseDone = 'settingsResetDatabaseDone';
  static const settingsResetDatabaseFailed = 'settingsResetDatabaseFailed';
  static const historyClearDatabase = 'historyClearDatabase';
  static const historyClearDatabaseMessage = 'historyClearDatabaseMessage';
  static const historyDatabaseClearedToast = 'historyDatabaseClearedToast';
  static const historyEnableAll = 'historyEnableAll';
  static const historyExportAction = 'historyExportAction';
  static const historyExportSubtitle = 'historyExportSubtitle';
  static const historyExportedToast = 'historyExportedToast';
  static const historyImportAction = 'historyImportAction';
  static const historyImportConfirmMessage = 'historyImportConfirmMessage';
  static const historyImportConfirmTitle = 'historyImportConfirmTitle';
  static const historyImportFailedToast = 'historyImportFailedToast';
  static const historyImportSubtitle = 'historyImportSubtitle';
  static const historyImportedToast = 'historyImportedToast';
  static const historyRecordBots = 'historyRecordBots';
  static const historyRecordChannels = 'historyRecordChannels';
  static const historyRecordDeleted = 'historyRecordDeleted';
  static const historyRecordEdits = 'historyRecordEdits';
  static const historyRecordGroups = 'historyRecordGroups';
  static const historyRecordNote = 'historyRecordNote';
  static const historyRecordPrivate = 'historyRecordPrivate';
  static const historyRecordSection = 'historyRecordSection';
  static const historyRemoveFromMirrorAction = 'historyRemoveFromMirrorAction';
  static const historyRemovedFromMirrorToast = 'historyRemovedFromMirrorToast';
  static const historyRenderGhosts = 'historyRenderGhosts';
  static const historyRenderGhostsNote = 'historyRenderGhostsNote';
  static const historyRevisionsTitle = 'historyRevisionsTitle';
  static const historySenderLabel = 'historySenderLabel';
  static const historySnapshotChannels = 'historySnapshotChannels';
  static const historySnapshotGroups = 'historySnapshotGroups';
  static const historySnapshotNote = 'historySnapshotNote';
  static const historySnapshotPrivate = 'historySnapshotPrivate';
  static const historySnapshotSection = 'historySnapshotSection';
  static const historyTransferNote = 'historyTransferNote';
  static const historyTransferSection = 'historyTransferSection';
  static const historyTransferTitle = 'historyTransferTitle';
  static const keptForwardCopyPartToast = 'keptForwardCopyPartToast';
  static const keptForwardProtected = 'keptForwardProtected';
  static const keptForwardProtectedHint = 'keptForwardProtectedHint';
  static const keptForwardSection = 'keptForwardSection';
  static const keptGhostSection = 'keptGhostSection';
  static const keptHistorySection = 'keptHistorySection';
  static const keptPremiumSection = 'keptPremiumSection';
  static const keptSettingsTitle = 'keptSettingsTitle';
  static const localPremiumNote = 'localPremiumNote';
  static const localPremiumTitle = 'localPremiumTitle';
  static const messageActionViewEdits = 'messageActionViewEdits';
  static const channelBottomBarActions = 'channelBottomBarActions';
  static const filteredChatsTitle = 'filteredChatsTitle';
  static const profilePhotoUpdated = 'profilePhotoUpdated';
  static const profilePhotoSetProfile = 'profilePhotoSetProfile';
  static const profilePhotoSetProfileDescription =
      'profilePhotoSetProfileDescription';
  static const profilePhotoSetPublic = 'profilePhotoSetPublic';
  static const profilePhotoSetPublicDescription =
      'profilePhotoSetPublicDescription';
  static const profilePhotoUseCurrent = 'profilePhotoUseCurrent';
  static const profilePhotoUsePublic = 'profilePhotoUsePublic';
  static const profilePhotoDeleteFromHistory = 'profilePhotoDeleteFromHistory';
  static const storyAreaLink = 'storyAreaLink';
  static const storyAreaGift = 'storyAreaGift';
  static const storyAreaLocation = 'storyAreaLocation';
  static const storyAreaOpen = 'storyAreaOpen';
  static const storyAreaReact = 'storyAreaReact';
  static const storyAreaReaction = 'storyAreaReaction';
  static const storyAreaStoryArea = 'storyAreaStoryArea';
  static const storyAreaVenue = 'storyAreaVenue';
  static const storyAreaViewMessage = 'storyAreaViewMessage';
  static const storyNotifyEnable = 'storyNotifyEnable';
  static const storyNotifyMute = 'storyNotifyMute';
  static const storyPublished = 'storyPublished';
  static const storyStealthActivate = 'storyStealthActivate';
  static const storyStealthActive = 'storyStealthActive';
  static const storyStealthViewsHidden = 'storyStealthViewsHidden';

  /// Counted (`AppStrings.plural`): `{count}` views.
  static const storyViewCount = 'storyViewCount';
  static const storyAreaMessage = 'storyAreaMessage';
  static const loginSendEmailCode = 'loginSendEmailCode';
  static const loginVerifyEmail = 'loginVerifyEmail';
  static const loginResetEmail = 'loginResetEmail';
  static const loginEmailResetWait = 'loginEmailResetWait';
  static const loginCodeSentToEmail = 'loginCodeSentToEmail';
  static const loginCodeSentToPattern = 'loginCodeSentToPattern';
  static const loginPremiumPurchaseDays = 'loginPremiumPurchaseDays';
  static const loginPremiumPurchaseRequired = 'loginPremiumPurchaseRequired';
  static const loginContinueWithAppStore = 'loginContinueWithAppStore';
  static const loginPurchaseUnavailable = 'loginPurchaseUnavailable';
  static const messageTranscribing = 'messageTranscribing';
  static const messageTranscribeVoice = 'messageTranscribeVoice';
  static const messageTranscribeVideo = 'messageTranscribeVideo';
  static const pollNoVisibleVoters = 'pollNoVisibleVoters';
  static const pollNoMatches = 'pollNoMatches';
  static const pollAnonymous = 'pollAnonymous';
  static const pollVoterListUnavailable = 'pollVoterListUnavailable';
  static const videoNotePauseRecording = 'videoNotePauseRecording';
  static const videoNoteStop = 'videoNoteStop';
  static const videoNoteHint = 'videoNoteHint';
  static const mediaChooseVideoCover = 'mediaChooseVideoCover';
  static const mediaChangeVideoCover = 'mediaChangeVideoCover';
  static const chatHideBotKeyboard = 'chatHideBotKeyboard';
  static const chatShowBotKeyboard = 'chatShowBotKeyboard';
  static const videoExpandPlayer = 'videoExpandPlayer';
  static const desktopUnpinWindow = 'desktopUnpinWindow';
  static const publicDiscoveryPublicChannel = 'publicDiscoveryPublicChannel';
  static const invoiceTelegramInvoice = 'invoiceTelegramInvoice';
  static const invoiceSavedPaymentMethod = 'invoiceSavedPaymentMethod';
  static const invoiceAdditionalPaymentMethod =
      'invoiceAdditionalPaymentMethod';
  static const invoiceInvalidCardDetails = 'invoiceInvalidCardDetails';
  static const bubbleRepoInvalidSwatches = 'bubbleRepoInvalidSwatches';
  static const bubbleRepoInvalidImage = 'bubbleRepoInvalidImage';
  static const memberListOwnershipUnavailable =
      'memberListOwnershipUnavailable';
  static const videoNotePreparing = 'videoNotePreparing';

  static const supporterIconAccess = 'supporterIconAccess';
  static const vipBadgeLabel = 'vipBadgeLabel';
  static const aiReplyButton = 'aiReplyButton';
  static const aiReplyButtonHint = 'aiReplyButtonHint';
  static const androidShareFailed = 'androidShareFailed';
  static const hapticsSection = 'hapticsSection';
  static const hapticsTitle = 'hapticsTitle';
  static const hapticsHint = 'hapticsHint';
  static const pushServiceTitle = 'pushServiceTitle';
  static const pushServiceMode = 'pushServiceMode';
  static const pushServiceInApp = 'pushServiceInApp';
  static const pushServiceFcm = 'pushServiceFcm';
  static const pushServiceUnified = 'pushServiceUnified';
  static const pushServiceMicroG = 'pushServiceMicroG';
  static const pushServiceInAppDescription = 'pushServiceInAppDescription';
  static const pushServiceFcmDescription = 'pushServiceFcmDescription';
  static const pushServiceUnifiedDescription = 'pushServiceUnifiedDescription';
  static const pushServiceMicroGDescription = 'pushServiceMicroGDescription';
  static const pushServiceResident = 'pushServiceResident';
  static const pushServiceGateway = 'pushServiceGateway';
  static const pushServiceDistributor = 'pushServiceDistributor';
  static const pushServiceDistributorUnset = 'pushServiceDistributorUnset';
  static const pushServiceStatus = 'pushServiceStatus';
  static const pushServiceStatusRegistering = 'pushServiceStatusRegistering';
  static const pushServiceStatusActive = 'pushServiceStatusActive';
  static const pushServiceStatusFallback = 'pushServiceStatusFallback';
  static const pushServiceStatusNoDistributor =
      'pushServiceStatusNoDistributor';
  static const pushServiceRetry = 'pushServiceRetry';
  static const pushServiceStatusUnavailable = 'pushServiceStatusUnavailable';
  static const pushServiceRestartNote = 'pushServiceRestartNote';
  static const deleteTopic = 'deleteTopic';
  static const readAllFailed = 'readAllFailed';
  static const scheduledDeleteTitle = 'scheduledDeleteTitle';
  static const scheduledDeleteEnable = 'scheduledDeleteEnable';
  static const scheduledDeleteDescription = 'scheduledDeleteDescription';
  static const scheduledDeleteDuration = 'scheduledDeleteDuration';
  static const scheduledDeleteNote = 'scheduledDeleteNote';
  static const scheduledDeleteOneHour = 'scheduledDeleteOneHour';
  static const scheduledDeleteOneDay = 'scheduledDeleteOneDay';
  static const scheduledDeleteThreeDays = 'scheduledDeleteThreeDays';
  static const scheduledDeleteOneWeek = 'scheduledDeleteOneWeek';
  static const scheduledDeleteOneMonth = 'scheduledDeleteOneMonth';
  static const stickerSizeTitle = 'stickerSizeTitle';
  static const stickerSizeNote = 'stickerSizeNote';
  static const stickerSizeSmall = 'stickerSizeSmall';
  static const stickerSizeLarge = 'stickerSizeLarge';
  static const stickerSizeReset = 'stickerSizeReset';
  static const topicTabsDone = 'topicTabsDone';
  static const topicTabsReorder = 'topicTabsReorder';
  static const topicTabsMoveToBottom = 'topicTabsMoveToBottom';
  static const topicTabsMoveToSide = 'topicTabsMoveToSide';
  static const topicTabsMoveToTop = 'topicTabsMoveToTop';
  static const momentsFeedLoadFailed = 'momentsFeedLoadFailed';
  static const momentsForYou = 'momentsForYou';
  static const webLoginAllowMessages = 'webLoginAllowMessages';
  static const webLoginAs = 'webLoginAs';
  static const webLoginDone = 'webLoginDone';
  static const webLoginExplain = 'webLoginExplain';
  static const webLoginNoCode = 'webLoginNoCode';
  static const webLoginPickCode = 'webLoginPickCode';
  static const webLoginSharePhone = 'webLoginSharePhone';
  static const webLoginUnverifiedApp = 'webLoginUnverifiedApp';
  static const cloudSyncAbout = 'cloudSyncAbout';
  static const cloudSyncAuto = 'cloudSyncAuto';
  static const cloudSyncAutoHint = 'cloudSyncAutoHint';
  static const cloudSyncCloudDate = 'cloudSyncCloudDate';
  static const cloudSyncDelete = 'cloudSyncDelete';
  static const cloudSyncDeleteConfirmMessage = 'cloudSyncDeleteConfirmMessage';
  static const cloudSyncDeleteConfirmTitle = 'cloudSyncDeleteConfirmTitle';
  static const cloudSyncDeleteFailed = 'cloudSyncDeleteFailed';
  static const cloudSyncDeleteSuccess = 'cloudSyncDeleteSuccess';
  static const cloudSyncErrorCopied = 'cloudSyncErrorCopied';
  static const cloudSyncErrorCorrupt = 'cloudSyncErrorCorrupt';
  static const cloudSyncErrorNetwork = 'cloudSyncErrorNetwork';
  static const cloudSyncErrorNoAccount = 'cloudSyncErrorNoAccount';
  static const cloudSyncErrorNoBackup = 'cloudSyncErrorNoBackup';
  static const cloudSyncErrorServerRejected = 'cloudSyncErrorServerRejected';
  static const cloudSyncErrorTooLarge = 'cloudSyncErrorTooLarge';
  static const cloudSyncErrorUserNotFound = 'cloudSyncErrorUserNotFound';
  static const cloudSyncFailed = 'cloudSyncFailed';
  static const cloudSyncIncludeAiApiKey = 'cloudSyncIncludeAiApiKey';
  static const cloudSyncIncludeAiApiKeyHint = 'cloudSyncIncludeAiApiKeyHint';
  static const cloudSyncIncludeFilterRules = 'cloudSyncIncludeFilterRules';
  static const cloudSyncIncludeFilterRulesHint =
      'cloudSyncIncludeFilterRulesHint';
  static const cloudSyncLocalDate = 'cloudSyncLocalDate';
  static const cloudSyncNever = 'cloudSyncNever';
  static const cloudSyncNow = 'cloudSyncNow';
  static const cloudSyncNowHint = 'cloudSyncNowHint';
  static const cloudSyncRestore = 'cloudSyncRestore';
  static const cloudSyncRestoreConfirmMessage =
      'cloudSyncRestoreConfirmMessage';
  static const cloudSyncRestoreConfirmTitle = 'cloudSyncRestoreConfirmTitle';
  static const cloudSyncRestoreFailed = 'cloudSyncRestoreFailed';
  static const cloudSyncRestoreHint = 'cloudSyncRestoreHint';
  static const cloudSyncRestoreSuccess = 'cloudSyncRestoreSuccess';
  static const cloudSyncSectionAuto = 'cloudSyncSectionAuto';
  static const cloudSyncSectionBackup = 'cloudSyncSectionBackup';
  static const cloudSyncSectionContent = 'cloudSyncSectionContent';
  static const cloudSyncSectionDates = 'cloudSyncSectionDates';
  static const cloudSyncSensitiveWarning = 'cloudSyncSensitiveWarning';
  static const cloudSyncSuccess = 'cloudSyncSuccess';
  static const cloudSyncTitle = 'cloudSyncTitle';
}

abstract final class AppStrings {
  // t() runs for every localized string render; re-parsing the Intl tag each
  // call is measurable in list scrolling, so the resolved locale key is cached
  // until the tag changes.
  static String? _cachedTag;
  static String _cachedLocaleKey = 'en';

  /// Loads the catalogues for [locale] and the English fallback.
  ///
  /// Call this before `runApp`. Until it completes there is nothing to render
  /// a string from, and [t] returns the key itself.
  static Future<void> ensureLoaded(Locale locale) =>
      LocaleCatalogues.ensureLoaded(
        AppLocalizations.localeKeyFor(AppLocalizations.resolve(locale)),
      );

  static bool get isReady => LocaleCatalogues.isReady;

  /// Sets the locale used by callers that cannot pass a [BuildContext].
  ///
  /// Most widgets resolve through `context.l10n`, but a few shared services
  /// and desktop chrome render strings without a localization context. Keep
  /// that path in sync before the next rebuild so a locale change cannot
  /// briefly mix the previous language with the new catalogue.
  static void setLocale(Locale locale) {
    final resolved = AppLocalizations.resolve(locale);
    Intl.defaultLocale = AppLocalizations.intlLocaleFor(resolved);
    _cachedTag = Intl.getCurrentLocale();
    _cachedLocaleKey = AppLocalizations.localeKeyFor(resolved);
  }

  /// The app language [t] resolves against, as one of
  /// [AppLocalizations.supportedLocales] — for handing to another window.
  static Locale get currentLocale => AppLocalizations.resolve(
    AppLocalizations.localeFromTag(Intl.getCurrentLocale()) ??
        AppLocalizations.fallbackLocale,
  );

  static String t(String key, [Map<String, Object?> placeholders = const {}]) {
    return tForLocale(_currentLocaleKey, key, placeholders);
  }

  /// Resolves a counted key, choosing the plural form for [count].
  ///
  /// `{count}` is supplied automatically, so a template only has to write it:
  ///
  ///     plural(AppStringKeys.chatMemberCount, members)
  static String plural(
    String key,
    num count, [
    Map<String, Object?> placeholders = const {},
  ]) {
    return pluralForLocale(_currentLocaleKey, key, count, placeholders);
  }

  /// The app locale key (`en`, `zhHans`, …) that [t] and [plural] resolve
  /// against, for helpers that must format numbers for the same locale.
  static String get currentLocaleKey => _currentLocaleKey;

  static String get _currentLocaleKey {
    final tag = Intl.getCurrentLocale();
    if (tag != _cachedTag) {
      final locale =
          AppLocalizations.localeFromTag(tag) ??
          AppLocalizations.fallbackLocale;
      _cachedLocaleKey = AppLocalizations.localeKeyFor(
        AppLocalizations.resolve(locale),
      );
      _cachedTag = tag;
    }
    return _cachedLocaleKey;
  }

  @visibleForTesting
  static void resetLocaleCache() {
    _cachedTag = null;
    _cachedLocaleKey = 'en';
  }

  static String tForLocale(
    String localeKey,
    String key, [
    Map<String, Object?> placeholders = const {},
  ]) {
    return _resolve(localeKey, key, _countIn(placeholders), placeholders);
  }

  /// The number a counted text is about when the caller names none: the first
  /// placeholder holding a whole number. "1.2K" is no such number and takes the
  /// general form.
  static num? _countIn(Map<String, Object?> placeholders) {
    for (final value in placeholders.values) {
      if (value is num) return value;
      final number = value is String ? int.tryParse(value) : null;
      if (number != null) return number;
    }
    return null;
  }

  static String pluralForLocale(
    String localeKey,
    String key,
    num count, [
    Map<String, Object?> placeholders = const {},
  ]) {
    return _resolve(localeKey, key, count, {'count': count, ...placeholders});
  }

  static String _resolve(
    String localeKey,
    String key,
    num? count,
    Map<String, Object?> placeholders,
  ) {
    // Country names live in their own map so the common message lookup does
    // not pay for them; the two key spaces are disjoint by construction.
    // A regional locale (zh-Hant-HK) consults its parent (zh-Hant-TW) before
    // English.
    final catalogue = LocaleCatalogues.forAppKey(localeKey);
    final parentKey = LocaleCatalogues.parentAppKeyOf(localeKey);
    final parent = parentKey == null
        ? null
        : LocaleCatalogues.forAppKey(parentKey);
    final fallback = LocaleCatalogues.fallback;
    final template =
        catalogue?.template(key, count: count) ??
        _countryName(catalogue, key) ??
        parent?.template(key, count: count) ??
        _countryName(parent, key) ??
        fallback?.template(key, count: count) ??
        _countryName(fallback, key) ??
        key;
    if (placeholders.isEmpty) return template;
    return _interpolatePlaceholders(template, placeholders);
  }

  static String? _countryName(LocaleCatalogue? catalogue, String key) {
    if (catalogue == null || !key.startsWith('country')) return null;
    return catalogue.countries[key];
  }

  static String _interpolatePlaceholders(
    String value,
    Map<String, Object?> placeholders,
  ) {
    if (placeholders.isEmpty) return value;
    var result = value;
    placeholders.forEach((placeholder, replacement) {
      // An error is put in words, never printed as the code or type it is.
      result = replacement is Exception || replacement is Error
          ? fillInError(result, '{$placeholder}', replacement!)
          : result.replaceAll('{$placeholder}', '$replacement');
    });
    return result;
  }
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.isSupportedLocale(locale);

  @override
  Future<AppLocalizations> load(Locale locale) {
    final resolved = AppLocalizations.resolve(locale);
    AppStrings.setLocale(resolved);
    // Resolve synchronously when the catalogue is already in memory, which is
    // the normal case because main() preloads before runApp. An async future
    // here would leave Localizations — and therefore the whole app — blank for
    // a frame on every locale change.
    final appKey = AppLocalizations.localeKeyFor(resolved);
    if (LocaleCatalogues.isLoaded(appKey)) {
      return SynchronousFuture(AppLocalizations(resolved));
    }
    return LocaleCatalogues.ensureLoaded(
      appKey,
    ).then((_) => AppLocalizations(resolved));
  }

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}
