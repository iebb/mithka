//
//  settings_cloud_sync.dart
//
//  Backs Mithka's user-facing settings up to Telegram's own
//  Mini-App CloudStorage and
//  restores them on another device. The payload is a versioned, chunked,
//  commit-marker-last document: every chunk lands before the metadata keys,
//  and readers treat the chunk-count key as the only commit signal, so an
//  interrupted upload can never restore a truncated payload.
//
//  Security: the synced scope is an explicit WHITELIST of user-facing
//  preferences. Account backup / session / login secrets and device-local
//  file references are structurally absent — nothing outside the whitelist
//  is ever read. Two sensitive categories (the AI API key and the user-added
//  message-filter rules) sync only when their user-controlled opt-in toggle
//  is on; both default OFF. The gzip+base64 layer is ENCODING, not
//  encryption: Telegram's servers see the bytes, which is why the whitelist
//  carries no secret material by default and the opt-in warning says so.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/favorite_sticker_store.dart';
import '../../chat/group_scheduled_deletion.dart';
import '../../chat/links_search/link_preview_fixer.dart';
import '../../chat/messages/message_double_tap_action.dart';
import '../../chat/messages/quick_reaction_choice.dart';
import '../../chats/local_pin_store.dart';
import '../../chats/playlist_folder_visibility.dart';
import '../../notifications/notification_preferences.dart';
import '../../notifications/push_service_settings.dart';
import '../../platform/app_haptics.dart';
import '../../settings/ai_translation/ai_settings_controller.dart';
import '../../settings/ai_translation/translation_controller.dart';
import '../../settings/privacy_security/country_message_filter.dart';
import '../../settings/privacy_security/hidden_sender_store.dart';
import '../../settings/privacy_security/keyword_blocker.dart';
import '../../tdlib/td_client.dart';
import '../../theme/message_bubble_background.dart';
import '../../theme/theme_controller.dart';
import 'cloud_storage_client.dart';

/// The value shapes a whitelisted preference may carry. Restore validates
/// every entry against its declared type before applying it, so a bool can
/// never come back as a string.
enum SettingsSyncValueType { boolean, integer, real, text, textList }

/// Sensitive material that syncs only when its user-controlled opt-in
/// toggle is on. Entries outside a group are always synced; an entry inside
/// a group is collected only when the matching toggle preference is on, so
/// the payload never carries it behind the user's back. Restore applies
/// whatever a committed backup carries (a backup made with the toggle off
/// simply lacks the keys), so turning a toggle off here removes the material
/// from the next upload without rewriting old cloud data.
enum SettingsSyncSensitiveGroup { aiApiKey, filterRules }

/// One whitelisted preference: its stable storage key, its value type, the
/// reader that collects the current value, and the writer that applies a
/// validated restore value. ThemeController entries bind the theme's own
/// getter/setter pair (through the attached controller at operation time) so
/// its parsing, persistence and listener notification stay in one place;
/// every other entry reads and writes the shared preference store directly —
/// the same store its controller persists through — and then notifies the
/// owning singleton so its UI updates live.
class SettingsSyncEntry {
  const SettingsSyncEntry({
    required this.key,
    required this.type,
    required this.collect,
    required this.apply,
    this.validValues,
    this.sensitiveGroup,
  });

  final String key;
  final SettingsSyncValueType type;

  /// Reads the current value, or null when nothing is chosen (or, for a
  /// sensitive group entry, its toggle is off): a missing key never rides.
  final FutureOr<Object?> Function(SharedPreferences prefs) collect;

  /// Applies a validated value. Must persist it and notify the owning
  /// controller's listeners so the UI updates live.
  final FutureOr<void> Function(SharedPreferences prefs, Object value) apply;

  /// For enum-name text values: the only spellings restore accepts.
  final Set<String>? validValues;

  /// The opt-in group this entry belongs to, or null for the base set.
  final SettingsSyncSensitiveGroup? sensitiveGroup;
}

/// How a theme-bound entry is built: it receives the controller resolver
/// (the attachment at operation time, or null before one attaches) and
/// returns a real entry whose collect/apply route through it. Binding at
/// operation time is what lets the desktop settings reload swap
/// ThemeController instances without rebuilding the list.
typedef SettingsSyncThemeBinding =
    SettingsSyncEntry Function(ThemeController? Function() resolve);

/// The controller attachment the theme-bound entries resolve through.
/// Rebound by [SettingsCloudSync.attachTheme]/[detachTheme]; a null
/// resolution fails the operation with `cloudSyncErrorNoAccount` before any
/// theme entry collects or applies.
ThemeController? Function() _themeResolver = () => null;

/// The whole synced scope in payload order: the ThemeController block plus
/// every other controller's user-facing preferences. Nothing outside this
/// list is ever read, so planted secrets in the same preference store can
/// never ride along.
///
/// Device-local state is deliberately left out: installed cloud themes and
/// custom bubble images reference account-scoped caches / local files, font
/// selections reference fonts downloaded on this device, and the
/// per-account-theming switch is a local scoping policy. Account backup,
/// session and login material is structurally excluded. Per-account and
/// TDLib-sourced state (folder order, pins, remarks, per-chat wallpaper,
/// archive settings, sensitive-content and blocked-user TDLib options)
/// cannot round-trip through a per-account store and stays out.
List<SettingsSyncEntry> kSettingsSyncEntriesFor(
  ThemeController? Function() resolve,
) => [
  for (final binding in _kSettingsSyncThemeBindings) binding(resolve),
  ...kSettingsSyncExtraEntries,
];

/// The non-theme block: every other controller's user-facing preferences,
/// declared once so [kSettingsSyncEntriesFor] composes the full whitelist.
/// Order follows the settings pages.
final List<SettingsSyncEntry> kSettingsSyncExtraEntries = [
  ..._aiTranslationEntries,
  ..._messageFilteringEntries,
  ..._notificationsEntries,
  ..._downloadsStorageEntries,
  ..._miscEntries,
  ..._sensitiveOptInEntries,
];

SettingsSyncEntry _boolPref(
  String key, {
  FutureOr<void> Function(SharedPreferences, bool)? onApply,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.boolean,
  collect: (prefs) => prefs.getBool(key),
  apply: (prefs, value) =>
      (onApply ?? (p, v) => p.setBool(key, v))(prefs, value as bool),
);

SettingsSyncEntry _intPref(
  String key, {
  FutureOr<void> Function(SharedPreferences, int)? onApply,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.integer,
  collect: (prefs) => prefs.getInt(key),
  apply: (prefs, value) =>
      (onApply ?? (p, v) => p.setInt(key, v))(prefs, value as int),
);

/// A text pref whose valid spellings restore accepts; a stray stored value
/// outside them is collected as-is but rejected on restore by
/// [SettingsSyncEntry.validValues].
SettingsSyncEntry _enumPref(
  String key,
  Set<String> valid, {
  FutureOr<void> Function(SharedPreferences, String)? onApply,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.text,
  validValues: valid,
  collect: (prefs) => prefs.getString(key),
  apply: (prefs, value) =>
      (onApply ?? (p, v) => p.setString(key, v))(prefs, value as String),
);

SettingsSyncEntry _textPref(
  String key, {
  FutureOr<void> Function(SharedPreferences, String)? onApply,
  SettingsSyncSensitiveGroup? sensitiveGroup,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.text,
  sensitiveGroup: sensitiveGroup,
  collect: (prefs) => prefs.getString(key),
  apply: (prefs, value) =>
      (onApply ?? (p, v) => p.setString(key, v))(prefs, value as String),
);

SettingsSyncEntry _textListPref(
  String key, {
  FutureOr<void> Function(SharedPreferences, List<String>)? onApply,
  SettingsSyncSensitiveGroup? sensitiveGroup,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.textList,
  sensitiveGroup: sensitiveGroup,
  collect: (prefs) => prefs.getStringList(key),
  apply: (prefs, value) => (onApply ?? (p, v) => p.setStringList(key, v))(
    prefs,
    (value as List).cast<String>(),
  ),
);

SettingsSyncEntry _realPref(
  String key, {
  FutureOr<void> Function(SharedPreferences, double)? onApply,
}) => SettingsSyncEntry(
  key: key,
  type: SettingsSyncValueType.real,
  collect: (prefs) => prefs.getDouble(key),
  apply: (prefs, value) =>
      (onApply ?? (p, v) => p.setDouble(key, v))(prefs, value as double),
);

// ---- AI & translation (non-secret config; the API key is opt-in only) ----
const _aiProviderModeValues = {
  'apple_pcc',
  'apple_on_device',
  'open_ai_compatible',
};
const _translationProviderValues = {
  'tdlib',
  'ios_system',
  'android_mlkit',
  'google_translate',
  'my_memory',
  'lingva',
  'libre_translate',
};
const _translationDisplayStyleValues = {'translated_only', 'both', 'quote'};
const _notificationAccountModeValues = {'all', 'current', 'selected'};

final List<SettingsSyncEntry> _aiTranslationEntries = [
  _boolPref(
    AiSettingsController.enabledPreferenceKey,
    onApply: (p, v) => p.setBool(AiSettingsController.enabledPreferenceKey, v),
  ),
  _enumPref(
    AiSettingsController.providerPreferenceKey,
    _aiProviderModeValues,
    onApply: (p, v) =>
        p.setString(AiSettingsController.providerPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.endpointPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.endpointPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.modelPreferenceKey,
    onApply: (p, v) => p.setString(AiSettingsController.modelPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.serverProfilesPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.serverProfilesPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.serverProvidersPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.serverProvidersPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.modelProfilesPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.modelProfilesPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.activeServerProviderIdPreferenceKey,
    onApply: (p, v) => p.setString(
      AiSettingsController.activeServerProviderIdPreferenceKey,
      v,
    ),
  ),
  _textPref(
    AiSettingsController.activeServerProfileIdPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.activeServerProfileIdPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.activeModelProfileIdPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.activeModelProfileIdPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.translationModelCandidatePreferenceKey,
    onApply: (p, v) => p.setString(
      AiSettingsController.translationModelCandidatePreferenceKey,
      v,
    ),
  ),
  _textPref(
    AiSettingsController.summaryModelCandidatePreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.summaryModelCandidatePreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.replyModelCandidatePreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.replyModelCandidatePreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.replyPromptPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.replyPromptPreferenceKey, v),
  ),
  _textPref(
    AiSettingsController.summaryPromptPreferenceKey,
    onApply: (p, v) =>
        p.setString(AiSettingsController.summaryPromptPreferenceKey, v),
  ),
  _boolPref(
    AiSettingsController.showComposerAiButtonPreferenceKey,
    onApply: (p, v) =>
        p.setBool(AiSettingsController.showComposerAiButtonPreferenceKey, v),
  ),
  _boolPref(
    AiSettingsController.bypassProxyForLocalNetworksPreferenceKey,
    onApply: (p, v) => p.setBool(
      AiSettingsController.bypassProxyForLocalNetworksPreferenceKey,
      v,
    ),
  ),
  // Translation (the per-window controller reads the same store).
  _boolPref(
    'translation.enabled',
    onApply: (p, v) => p.setBool('translation.enabled', v),
  ),
  _boolPref(
    'translation.translateChats',
    onApply: (p, v) => p.setBool('translation.translateChats', v),
  ),
  _boolPref(
    'translation.ai.enabled',
    onApply: (p, v) => p.setBool('translation.ai.enabled', v),
  ),
  _textPref(
    TranslationController.aiTranslationPromptPreferenceKey,
    onApply: (p, v) =>
        p.setString(TranslationController.aiTranslationPromptPreferenceKey, v),
  ),
  _enumPref(
    'translation.provider',
    _translationProviderValues,
    onApply: (p, v) => p.setString('translation.provider', v),
  ),
  _textPref(
    'translation.targetLanguage',
    onApply: (p, v) => p.setString('translation.targetLanguage', v),
  ),
  _enumPref(
    'translation.displayStyle',
    _translationDisplayStyleValues,
    onApply: (p, v) => p.setString('translation.displayStyle', v),
  ),
  _textPref(
    'translation.lingvaEndpoint',
    onApply: (p, v) => p.setString('translation.lingvaEndpoint', v),
  ),
  _textPref(
    'translation.libreTranslateEndpoint',
    onApply: (p, v) => p.setString('translation.libreTranslateEndpoint', v),
  ),
  _textListPref(
    'translation.ignoredLanguages',
    onApply: (p, v) => p.setStringList('translation.ignoredLanguages', v),
  ),
  _textListPref(
    'translation.autoChats',
    onApply: (p, v) => p.setStringList('translation.autoChats', v),
  ),
  _textListPref(
    'translation.options.order.v1',
    onApply: (p, v) => p.setStringList('translation.options.order.v1', v),
  ),
  _textPref(
    'translation.options.priorities.v1',
    onApply: (p, v) => p.setString('translation.options.priorities.v1', v),
  ),
  _textListPref(
    'translation.options.enabled.v1',
    onApply: (p, v) => p.setStringList('translation.options.enabled.v1', v),
  ),
  _textPref(
    'translation.googleCloud.providers.v1',
    onApply: (p, v) => p.setString('translation.googleCloud.providers.v1', v),
  ),
];

// ---- Message filtering (policy syncs; the user-added rules are opt-in) ----
final List<SettingsSyncEntry> _messageFilteringEntries = [
  // `messageFilter.*`, `filterRulePacks.enabled` and message-history keys
  // belong to features compiled out of official builds; they never sync.
  _textListPref(
    'countryMessageFilter.selectedCountries',
    onApply: (p, v) =>
        p.setStringList('countryMessageFilter.selectedCountries', v),
  ),
  _boolPref(
    'countryMessageFilter.exemptCommonPrivateGroup',
    onApply: (p, v) =>
        p.setBool('countryMessageFilter.exemptCommonPrivateGroup', v),
  ),
  _boolPref(
    'countryMessageFilter.exemptThreeCommonGroups',
    onApply: (p, v) =>
        p.setBool('countryMessageFilter.exemptThreeCommonGroups', v),
  ),
  _boolPref(
    'countryMessageFilter.exemptPlainText',
    onApply: (p, v) => p.setBool('countryMessageFilter.exemptPlainText', v),
  ),
  _boolPref(
    'countryMessageFilter.exemptNonDefaultAvatar',
    onApply: (p, v) =>
        p.setBool('countryMessageFilter.exemptNonDefaultAvatar', v),
  ),
  _textPref(
    'hiddenSenders.v1',
    onApply: (p, v) => p.setString('hiddenSenders.v1', v),
  ),
];

// ---- Notifications ----
final List<SettingsSyncEntry> _notificationsEntries = [
  _enumPref(
    'mithka.notifications.accountMode.v2',
    _notificationAccountModeValues,
    onApply: (p, v) => p.setString('mithka.notifications.accountMode.v2', v),
  ),
  _textListPref(
    'mithka.notifications.selectedAccountIds.v2',
    onApply: (p, v) =>
        p.setStringList('mithka.notifications.selectedAccountIds.v2', v),
  ),
  _boolPref(
    'mithka.notifications.inAppSounds.v1',
    onApply: (p, v) => p.setBool('mithka.notifications.inAppSounds.v1', v),
  ),
  _boolPref(
    'mithka.notifications.inAppVibrate.v1',
    onApply: (p, v) => p.setBool('mithka.notifications.inAppVibrate.v1', v),
  ),
  _boolPref(
    'mithka.notifications.inAppPreview.v1',
    onApply: (p, v) => p.setBool('mithka.notifications.inAppPreview.v1', v),
  ),
  _boolPref(
    'mithka.notifications.namesOnLockScreen.v1',
    onApply: (p, v) =>
        p.setBool('mithka.notifications.namesOnLockScreen.v1', v),
  ),
  _boolPref(
    'mithka.notifications.inAppBanners.v1',
    onApply: (p, v) => p.setBool('mithka.notifications.inAppBanners.v1', v),
  ),
  _enumPref('mithka.push.kind.v1', {
    'inApp',
    'fcm',
    'unifiedPush',
    'microG',
  }, onApply: (p, v) => p.setString('mithka.push.kind.v1', v)),
  _textPref(
    'mithka.push.unifiedGateway.v1',
    onApply: (p, v) => p.setString('mithka.push.unifiedGateway.v1', v),
  ),
];

// ---- Downloads / storage ----
final List<SettingsSyncEntry> _downloadsStorageEntries = [
  _textPref(
    'autoDownload.profiles.v2',
    onApply: (p, v) => p.setString('autoDownload.profiles.v2', v),
  ),
  _textPref(
    'autoDownload.chatTypes',
    onApply: (p, v) => p.setString('autoDownload.chatTypes', v),
  ),
  _intPref(
    'storage.retentionSeconds',
    onApply: (p, v) => p.setInt('storage.retentionSeconds', v),
  ),
  _intPref(
    'storage.maxCacheBytes',
    onApply: (p, v) => p.setInt('storage.maxCacheBytes', v),
  ),
];

// ---- Everything else with a single user-facing preference ----
final List<SettingsSyncEntry> _miscEntries = [
  _boolPref(
    'mithka.haptics.enabled.v1',
    onApply: (p, v) => p.setBool('mithka.haptics.enabled.v1', v),
  ),
  _boolPref(
    'update.includePrereleases.v1',
    onApply: (p, v) => p.setBool('update.includePrereleases.v1', v),
  ),
  _boolPref(
    'mithka.chatFolderTags.v1',
    onApply: (p, v) => p.setBool('mithka.chatFolderTags.v1', v),
  ),
  _boolPref(
    'mithka.localPins.unlimited.v1',
    onApply: (p, v) => p.setBool('mithka.localPins.unlimited.v1', v),
  ),
  _boolPref(
    'mithka.faveStickers.unlimited.v1',
    onApply: (p, v) => p.setBool('mithka.faveStickers.unlimited.v1', v),
  ),
  _textPref(
    'selected_app_icon',
    onApply: (p, v) => p.setString('selected_app_icon', v),
  ),
  _boolPref(
    'developer_mode.unlocked',
    onApply: (p, v) => p.setBool('developer_mode.unlocked', v),
  ),
  _textPref(
    'mithka.desktopHotkeys.v1',
    onApply: (p, v) => p.setString('mithka.desktopHotkeys.v1', v),
  ),
  _boolPref(
    'safety_notice.disabled',
    onApply: (p, v) => p.setBool('safety_notice.disabled', v),
  ),
  _boolPref(
    'groupScheduledDeletion.enabled',
    onApply: (p, v) => p.setBool('groupScheduledDeletion.enabled', v),
  ),
  _intPref(
    'groupScheduledDeletion.durationSeconds',
    onApply: (p, v) => p.setInt('groupScheduledDeletion.durationSeconds', v),
  ),
  _boolPref(
    'fixLinkPreviews',
    onApply: (p, v) => p.setBool('fixLinkPreviews', v),
  ),
  _boolPref(
    'hidePlaylistFolder',
    onApply: (p, v) => p.setBool('hidePlaylistFolder', v),
  ),
  _enumPref('mithka.musicPlaybackMode.v1', {
    'sequence',
    'reverseSequence',
    'repeatOne',
    'shuffle',
  }, onApply: (p, v) => p.setString('mithka.musicPlaybackMode.v1', v)),
  _enumPref('videoPlayback.horizontalSwipeAction', {
    'disabled',
    'adjustProgress',
    'changeVideo',
    'skipTenSeconds',
  }, onApply: (p, v) => p.setString('videoPlayback.horizontalSwipeAction', v)),
  _enumPref(
    'videoPlayback.leftVerticalSwipeAction',
    {'disabled', 'brightness', 'volume'},
    onApply: (p, v) => p.setString('videoPlayback.leftVerticalSwipeAction', v),
  ),
  _enumPref(
    'videoPlayback.rightVerticalSwipeAction',
    {'disabled', 'brightness', 'volume'},
    onApply: (p, v) => p.setString('videoPlayback.rightVerticalSwipeAction', v),
  ),
  _enumPref('videoPlayback.completionAction', {
    'prompt',
    'autoplayNext',
    'replay',
    'returnToChat',
  }, onApply: (p, v) => p.setString('videoPlayback.completionAction', v)),
  _boolPref(
    'videoPlayback.androidVideoCompatibility',
    onApply: (p, v) => p.setBool('videoPlayback.androidVideoCompatibility', v),
  ),
  _realPref(
    'videoPlayback.defaultPlaybackSpeed',
    onApply: (p, v) => p.setDouble('videoPlayback.defaultPlaybackSpeed', v),
  ),
  _textPref('app.locale', onApply: (p, v) => p.setString('app.locale', v)),
  _boolPref(
    'developer_mode.performance_profiler_enabled',
    onApply: (p, v) =>
        p.setBool('developer_mode.performance_profiler_enabled', v),
  ),
];

// ---- The two opt-in sensitive groups ----
//
// The AI API key lives in platform secure storage, so its entry reads and
// writes that store directly. When the toggle is off the collect returns
// null and the key never rides; restore applies it only when the payload
// carries it, re-writing secure storage on this device.
final List<SettingsSyncEntry> _sensitiveOptInEntries = [
  SettingsSyncEntry(
    key: AiSettingsController.apiKeyStorageKey,
    type: SettingsSyncValueType.text,
    sensitiveGroup: SettingsSyncSensitiveGroup.aiApiKey,
    collect: (prefs) {
      if (prefs.getBool(SettingsCloudSync.includeAiApiKeyPreferenceKey) !=
          true) {
        return null;
      }
      return _readAiApiKey();
    },
    apply: (prefs, value) => _writeAiApiKey(value as String),
  ),
  SettingsSyncEntry(
    key: 'spamBlockKeywords',
    type: SettingsSyncValueType.textList,
    sensitiveGroup: SettingsSyncSensitiveGroup.filterRules,
    collect: (prefs) {
      if (prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey) !=
          true) {
        return null;
      }
      return prefs.getStringList('spamBlockKeywords');
    },
    apply: (prefs, value) async {
      final values = (value as List).cast<String>();
      await prefs.setStringList('spamBlockKeywords', values);
      KeywordBlocker.shared.initialize(prefs);
    },
  ),
  SettingsSyncEntry(
    key: 'spamBlockSenderIds',
    type: SettingsSyncValueType.textList,
    sensitiveGroup: SettingsSyncSensitiveGroup.filterRules,
    collect: (prefs) {
      if (prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey) !=
          true) {
        return null;
      }
      return prefs.getStringList('spamBlockSenderIds');
    },
    apply: (prefs, value) async {
      final stored =
          (value as List)
              .map((id) => int.tryParse(id as String))
              .whereType<int>()
              .where((id) => id > 0)
              .toSet()
              .map((id) => id.toString())
              .toList()
            ..sort();
      await prefs.setStringList('spamBlockSenderIds', stored);
      KeywordBlocker.shared.initialize(prefs);
    },
  ),
  SettingsSyncEntry(
    key: 'spamBlockKeywordListUrl',
    type: SettingsSyncValueType.text,
    sensitiveGroup: SettingsSyncSensitiveGroup.filterRules,
    collect: (prefs) {
      if (prefs.getBool(SettingsCloudSync.includeFilterRulesPreferenceKey) !=
          true) {
        return null;
      }
      return prefs.getString('spamBlockKeywordListUrl');
    },
    apply: (prefs, value) async {
      await prefs.setString('spamBlockKeywordListUrl', value as String);
      KeywordBlocker.shared.initialize(prefs);
    },
  ),
];

Future<String?> _readAiApiKey() {
  final override = SettingsCloudSync.aiApiKeyReadOverrideForTest;
  if (override != null) {
    return override(AiSettingsController.apiKeyStorageKey);
  }
  try {
    return _aiApiKeySecureStorage.read(
      key: AiSettingsController.apiKeyStorageKey,
    );
  } catch (_) {
    // A Keychain/Lockbox error reads as "no key stored": the sync rides
    // without it instead of failing the whole upload.
    return Future<String?>.value();
  }
}

Future<void> _writeAiApiKey(String value) async {
  final normalized = value.trim();
  final write = SettingsCloudSync.aiApiKeyWriteOverrideForTest;
  if (write != null) {
    await write(AiSettingsController.apiKeyStorageKey, normalized);
    return;
  }
  if (normalized.isEmpty) {
    await _aiApiKeySecureStorage.delete(
      key: AiSettingsController.apiKeyStorageKey,
    );
  } else {
    await _aiApiKeySecureStorage.write(
      key: AiSettingsController.apiKeyStorageKey,
      value: normalized,
    );
  }
}

const _aiApiKeySecureStorage = FlutterSecureStorage();

// ---- ThemeController block (the original ~70 prefs, now resolver-bound) ----

SettingsSyncThemeBinding _boolEntry(
  String key,
  bool Function(ThemeController) read,
  void Function(ThemeController, bool) write,
) =>
    (resolve) => SettingsSyncEntry(
      key: key,
      type: SettingsSyncValueType.boolean,
      collect: (prefs) {
        final theme = resolve();
        return theme == null ? null : read(theme);
      },
      apply: (prefs, value) {
        final theme = resolve();
        if (theme != null) write(theme, value as bool);
      },
    );

SettingsSyncThemeBinding _enumEntry<T extends Enum>(
  String key,
  List<T> values,
  T Function(ThemeController) read,
  void Function(ThemeController, T) write,
) =>
    (resolve) => SettingsSyncEntry(
      key: key,
      type: SettingsSyncValueType.text,
      validValues: {for (final value in values) value.name},
      collect: (prefs) {
        final theme = resolve();
        return theme == null ? null : read(theme).name;
      },
      apply: (prefs, value) {
        final theme = resolve();
        if (theme == null) return;
        final match = values.where((v) => v.name == value).firstOrNull;
        if (match != null) write(theme, match);
      },
    );

/// The ThemeController bindings of the synced scope: appearance, chat view,
/// chat list and behavior preferences, resolved through the attached
/// controller at operation time.
final List<SettingsSyncThemeBinding> _kSettingsSyncThemeBindings = [
  // Appearance.
  _enumEntry(
    'appearanceMode',
    AppearanceMode.values,
    (t) => t.mode,
    (t, v) => t.mode = v,
  ),
  (resolve) => SettingsSyncEntry(
    key: 'brandColor',
    type: SettingsSyncValueType.integer,
    collect: (prefs) {
      final theme = resolve();
      return theme?.brandColor.toARGB32();
    },
    apply: (prefs, value) {
      final theme = resolve();
      if (theme != null) theme.brandColor = Color(value as int);
    },
  ),
  _boolEntry(
    'appearanceThemingEnabled',
    (t) => t.themingEnabled,
    (t, v) => t.themingEnabled = v,
  ),
  _boolEntry(
    'messageBubblesEnabled.v1',
    (t) => t.messageBubblesEnabled,
    (t, v) => t.messageBubblesEnabled = v,
  ),
  _enumEntry(
    'messageBubbleBackground.v1',
    MessageBubbleBackground.values,
    (t) => t.messageBubbleBackground,
    (t, v) => t.messageBubbleBackground = v,
  ),
  _enumEntry(
    'messageBubbleApplicationScope.v1',
    MessageBubbleApplicationScope.values,
    (t) => t.messageBubbleApplicationScope,
    (t, v) => t.messageBubbleApplicationScope = v,
  ),
  (resolve) => SettingsSyncEntry(
    key: 'fontScale',
    type: SettingsSyncValueType.real,
    collect: (prefs) {
      final theme = resolve();
      return theme?.fontScale;
    },
    // The async setter persists immediately instead of riding the drag
    // debounce, so a restore is durable before it reports success.
    apply: (prefs, value) {
      final theme = resolve();
      if (theme != null) theme.setFontScale(value as double);
    },
  ),
  (resolve) => SettingsSyncEntry(
    key: 'interfaceScale',
    type: SettingsSyncValueType.real,
    // The getter reports the squared presentation value and the setter
    // accepts it back, so the round trip stays consistent.
    collect: (prefs) {
      final theme = resolve();
      return theme?.interfaceScale;
    },
    apply: (prefs, value) {
      final theme = resolve();
      if (theme != null) theme.interfaceScale = value as double;
    },
  ),
  _boolEntry(
    'circularGroupAvatars',
    (t) => t.circularGroupAvatars,
    (t, v) => t.circularGroupAvatars = v,
  ),
  _boolEntry(
    'animateAvatars',
    (t) => t.animateAvatars,
    (t, v) => t.animateAvatars = v,
  ),
  _boolEntry(
    'animateStatusEmoji',
    (t) => t.animateStatusEmoji,
    (t, v) => t.animateStatusEmoji = v,
  ),
  // Chat view.
  _enumEntry(
    'channelBottomBarMode.v1',
    ChannelBottomBarMode.values,
    (t) => t.channelBottomBarMode,
    (t, v) => t.channelBottomBarMode = v,
  ),
  _enumEntry(
    'doubleTapAction.incoming.v1',
    MessageDoubleTapAction.values,
    (t) => t.doubleTapIncoming,
    (t, v) => t.doubleTapIncoming = v,
  ),
  _enumEntry(
    'doubleTapAction.outgoing.v1',
    MessageDoubleTapAction.values,
    (t) => t.doubleTapOutgoing,
    (t, v) => t.doubleTapOutgoing = v,
  ),
  _boolEntry(
    'avatarOnlineStatus.v1',
    (t) => t.showAvatarOnlineStatus,
    (t, v) => t.showAvatarOnlineStatus = v,
  ),
  _boolEntry(
    'avatarPreviewMenu.v1',
    (t) => t.avatarPreviewMenuEnabled,
    (t, v) => t.avatarPreviewMenuEnabled = v,
  ),
  _boolEntry(
    'showMessageMetaIndicators',
    (t) => t.showMessageMetaIndicators,
    (t, v) => t.showMessageMetaIndicators = v,
  ),
  _boolEntry(
    'alwaysShowMessageTime',
    (t) => t.alwaysShowMessageTime,
    (t, v) => t.alwaysShowMessageTime = v,
  ),
  _enumEntry(
    'mobileMessageActionMenuStyle.v1',
    MobileMessageActionMenuStyle.values,
    (t) => t.mobileMessageActionMenuStyle,
    (t, v) => t.mobileMessageActionMenuStyle = v,
  ),
  _enumEntry(
    'senderNameReadabilityMode.v1',
    SenderNameReadabilityMode.values,
    (t) => t.senderNameReadabilityMode,
    (t, v) => t.senderNameReadabilityMode = v,
  ),
  _boolEntry(
    'replyQuoteSenderStyle',
    (t) => t.replyQuoteSenderStyle,
    (t, v) => t.replyQuoteSenderStyle = v,
  ),
  (resolve) => SettingsSyncEntry(
    key: 'stickerMediaSize',
    type: SettingsSyncValueType.real,
    collect: (prefs) {
      final theme = resolve();
      return theme?.stickerMediaSize;
    },
    apply: (prefs, value) {
      final theme = resolve();
      if (theme != null) theme.stickerMediaSize = value as double;
    },
  ),
  _boolEntry(
    'groupImageMessages',
    (t) => t.groupImageMessages,
    (t, v) => t.groupImageMessages = v,
  ),
  _boolEntry(
    'wideChannelPosts',
    (t) => t.wideChannelPosts,
    (t, v) => t.wideChannelPosts = v,
  ),
  _boolEntry('simpleMode', (t) => t.simpleMode, (t, v) => t.simpleMode = v),
  _boolEntry(
    'hideChatContextPane',
    (t) => t.hideChatContextPane,
    (t, v) => t.hideChatContextPane = v,
  ),
  // Chat list.
  _enumEntry(
    'chatFolderDisplayMode',
    ChatFolderDisplayMode.values,
    (t) => t.chatFolderDisplayMode,
    (t, v) => t.chatFolderDisplayMode = v,
  ),
  _enumEntry(
    'chatListSwipeMode.v1',
    ChatListSwipeMode.values,
    (t) => t.chatListSwipeMode,
    (t, v) => t.chatListSwipeMode = v,
  ),
  _boolEntry(
    'showChatListSearch',
    (t) => t.showChatListSearch,
    (t, v) => t.showChatListSearch = v,
  ),
  _boolEntry(
    'hideSidebarPhone',
    (t) => t.hideSidebarPhone,
    (t, v) => t.hideSidebarPhone = v,
  ),
  _boolEntry(
    'showMemberTags',
    (t) => t.showMemberTags,
    (t, v) => t.showMemberTags = v,
  ),
  _boolEntry(
    'showPlainMemberRoleTags',
    (t) => t.showPlainMemberRoleTags,
    (t, v) => t.showPlainMemberRoleTags = v,
  ),
  _enumEntry(
    'chatListNameColorAudience.v1',
    NameColorAudience.values,
    (t) => t.chatListNameColorAudience,
    (t, v) => t.chatListNameColorAudience = v,
  ),
  _enumEntry(
    'chatNameColorAudience.v1',
    NameColorAudience.values,
    (t) => t.chatNameColorAudience,
    (t, v) => t.chatNameColorAudience = v,
  ),
  _enumEntry(
    'chatListStatusEmojiMode.v1',
    StatusEmojiDisplayMode.values,
    (t) => t.chatListStatusEmojiMode,
    (t, v) => t.chatListStatusEmojiMode = v,
  ),
  _enumEntry(
    'chatStatusEmojiMode.v1',
    StatusEmojiDisplayMode.values,
    (t) => t.chatStatusEmojiMode,
    (t, v) => t.chatStatusEmojiMode = v,
  ),
  _enumEntry(
    'archivedChatsDisplayMode',
    ArchivedChatsDisplayMode.values,
    (t) => t.archivedChatsDisplayMode,
    (t, v) => t.archivedChatsDisplayMode = v,
  ),
  _enumEntry(
    'unreadBadgeMode',
    UnreadBadgeMode.values,
    (t) => t.unreadBadgeMode,
    (t, v) => t.unreadBadgeMode = v,
  ),
  _enumEntry(
    'unreadBadgeOverflowMode',
    UnreadBadgeOverflowMode.values,
    (t) => t.unreadBadgeOverflowMode,
    (t, v) => t.unreadBadgeOverflowMode = v,
  ),
  _boolEntry(
    'roundUnreadCounts',
    (t) => t.roundUnreadCounts,
    (t, v) => t.roundUnreadCounts = v,
  ),
  _boolEntry(
    'restoreLastFolderOnLaunch',
    (t) => t.restoreLastFolderOnLaunch,
    (t, v) => t.restoreLastFolderOnLaunch = v,
  ),
  _boolEntry(
    'showFolderUnreadBadges',
    (t) => t.showFolderUnreadBadges,
    (t, v) => t.showFolderUnreadBadges = v,
  ),
  _boolEntry(
    'hideAllChatsFolder',
    (t) => t.hideAllChatsFolder,
    (t, v) => t.hideAllChatsFolder = v,
  ),
  // Behavior.
  _boolEntry('enterToSend', (t) => t.enterToSend, (t, v) => t.enterToSend = v),
  _boolEntry(
    'openChatsAtLatest',
    (t) => t.openChatsAtLatest,
    (t, v) => t.openChatsAtLatest = v,
  ),
  _enumEntry(
    'linkOpenMode.v1',
    LinkOpenMode.values,
    (t) => t.linkOpenMode,
    (t, v) => t.linkOpenMode = v,
  ),
  _boolEntry(
    'showSavedMessagesIdentity',
    (t) => t.showSavedMessagesIdentity,
    (t, v) => t.showSavedMessagesIdentity = v,
  ),
  _boolEntry(
    'preserveSenderWhenRepeating',
    (t) => t.preserveSenderWhenRepeating,
    (t, v) => t.preserveSenderWhenRepeating = v,
  ),
  _boolEntry(
    'forwardRichMarkdown',
    (t) => t.forwardRichMarkdown,
    (t, v) => t.forwardRichMarkdown = v,
  ),
  _boolEntry(
    'mediaMetadataEnabled',
    (t) => t.mediaMetadataEnabled,
    (t, v) => t.mediaMetadataEnabled = v,
  ),
  _boolEntry(
    'panguOnReceive',
    (t) => t.panguOnReceive,
    (t, v) => t.panguOnReceive = v,
  ),
  _boolEntry('panguOnSend', (t) => t.panguOnSend, (t, v) => t.panguOnSend = v),
  _boolEntry('panguOnEdit', (t) => t.panguOnEdit, (t, v) => t.panguOnEdit = v),
  _boolEntry(
    'quickRepliesEnabled',
    (t) => t.quickRepliesEnabled,
    (t, v) => t.quickRepliesEnabled = v,
  ),
  (resolve) => SettingsSyncEntry(
    key: 'quickReactions',
    type: SettingsSyncValueType.textList,
    collect: (prefs) {
      final theme = resolve();
      return theme == null
          ? null
          : [for (final r in theme.quickReactions) r.storageValue];
    },
    apply: (prefs, value) {
      final theme = resolve();
      if (theme == null) return;
      final choices = (value as List)
          .whereType<String>()
          .map(QuickReactionChoice.fromStorage)
          .whereType<QuickReactionChoice>();
      theme.setQuickReactions(choices);
    },
  ),
  _boolEntry(
    'hideBlockedUserMessages',
    (t) => t.hideBlockedUserMessages,
    (t, v) => t.hideBlockedUserMessages = v,
  ),
  _boolEntry(
    'autoRevealRestrictedMedia',
    (t) => t.autoRevealRestrictedMedia,
    (t, v) => t.autoRevealRestrictedMedia = v,
  ),
  _boolEntry(
    'hideBottomBar',
    (t) => t.hideBottomBar,
    (t, v) => t.hideBottomBar = v,
  ),
  _boolEntry(
    'liquidGlassBottomBar',
    (t) => t.liquidGlassBottomBar,
    (t, v) => t.liquidGlassBottomBar = v,
  ),
  _boolEntry(
    'showChannelsTab',
    (t) => t.showChannelsTab,
    (t, v) => t.showChannelsTab = v,
  ),
  _boolEntry(
    'showContactsTab',
    (t) => t.showContactsTab,
    (t, v) => t.showContactsTab = v,
  ),
  _boolEntry(
    'showMomentsTab',
    (t) => t.showMomentsTab,
    (t, v) => t.showMomentsTab = v,
  ),
  _boolEntry(
    'showShortVideos',
    (t) => t.showShortVideos,
    (t, v) => t.showShortVideos = v,
  ),
  _boolEntry(
    'communitiesEnabled',
    (t) => t.communitiesEnabled,
    (t, v) => t.communitiesEnabled = v,
  ),
  _boolEntry(
    'saveCapturedPhotosToAlbum',
    (t) => t.saveCapturedPhotosToAlbum,
    (t, v) => t.saveCapturedPhotosToAlbum = v,
  ),
  _boolEntry(
    'useSystemPhotoPicker',
    (t) => t.useSystemPhotoPicker,
    (t, v) => t.useSystemPhotoPicker = v,
  ),
];

/// The payload encoding this version writes and the only one it restores.
const String kSettingsSyncEncoding = 'gzip_base64_v1';

/// Chunk-count / commit key. Readers trust it as the only commit signal.
const String kSettingsSyncCountKey = 'mithka_settings';
const String kSettingsSyncUpdatedAtKey = 'mithka_settings_updated_at';
const String kSettingsSyncEncodingKey = 'mithka_settings_encoding';
const String kSettingsSyncKeyPrefix = 'mithka_settings';

/// Values stay under the 4096-char CloudStorage cap with headroom.
const int kSettingsSyncChunkSize = 3000;

String settingsSyncChunkKey(int index) => '${kSettingsSyncKeyPrefix}_$index';

/// Splits the encoded payload into ≤[kSettingsSyncChunkSize]-char chunks.
List<String> chunkSettingsPayload(String encoded) => [
  for (var start = 0; start < encoded.length; start += kSettingsSyncChunkSize)
    encoded.substring(
      start,
      (start + kSettingsSyncChunkSize).clamp(0, encoded.length),
    ),
];

/// JSON → gzip → base64 (no line wraps). Top-level so it runs in a compute
/// isolate: a large settings dump never janks the UI thread. This is
/// encoding, not encryption — the whitelist keeps secrets out of the bytes.
String encodeSettingsPayload(Map<String, Object?> settings) {
  final json = utf8.encode(jsonEncode(settings));
  return base64.encode(gzip.encode(json));
}

/// base64 → gunzip → JSON. Returns null on any malformed input so a corrupt
/// or truncated payload is rejected instead of half-applied.
Map<String, Object?>? decodeSettingsPayload(String encoded) {
  try {
    final json = utf8.decode(gzip.decode(base64.decode(encoded)));
    final decoded = jsonDecode(json);
    return decoded is Map<String, Object?> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// Which operation a busy controller is running, so the page can spin the
/// matching row.
enum SettingsCloudSyncOperation { sync, restore, delete, fetch }

/// Settings backup controller. A process-wide singleton: auto-sync follows
/// the primary engine's ThemeController even while the page is closed, and
/// desktop child windows reuse it through their proxied TDLib transport.
class SettingsCloudSync extends ChangeNotifier {
  SettingsCloudSync({
    TdClient? client,
    CloudStorageClient? storage,
    this.autoSyncDebounce = const Duration(milliseconds: 1200),
  }) : _tdClient = client ?? TdClient.shared,
       _storage = storage ?? CloudStorageClient(client: client);

  static final SettingsCloudSync shared = SettingsCloudSync();

  static const String autoSyncPreferenceKey = 'mithka.cloudSync.autoSync.v1';
  static const String localSyncedAtPreferenceKey =
      'mithka.cloudSync.localSyncedAt.v1';

  /// The two sensitive opt-in toggles. Both default OFF: a missing key is
  /// false, so the AI API key and the user-added filter rules never ride
  /// unless the user explicitly turned the switch on.
  static const String includeAiApiKeyPreferenceKey =
      'mithka.cloudSync.includeAiApiKey.v1';
  static const String includeFilterRulesPreferenceKey =
      'mithka.cloudSync.includeFilterRules.v1';

  final TdClient _tdClient;
  final CloudStorageClient _storage;

  /// Test seam replacing the off-thread encode inside [syncToCloud].
  /// Production leaves it null and runs the top-level [encodeSettingsPayload]
  /// in a compute isolate; tests set it to inject a failing encoder without
  /// shipping a poisoned payload to the isolate. The same pattern as
  /// `VoicePlayer.audioSessionActivationOverride`.
  @visibleForTesting
  Future<String> Function(Map<String, Object?> settings)? encodeOverrideForTest;

  /// Test seam replacing the off-thread decode inside [restoreFromCloud]:
  /// a test can inject a failing decoder the same way as
  /// [encodeOverrideForTest].
  @visibleForTesting
  Future<Map<String, Object?>?> Function(String encoded)? decodeOverrideForTest;

  /// Test seam replacing the secure-storage read that backs the opt-in AI
  /// API key entry. Production leaves it null and reads through
  /// [FlutterSecureStorage]; tests set it to inject a platform (Keychain /
  /// Lockbox) error without touching real secure storage.
  @visibleForTesting
  static Future<String?> Function(String key)? aiApiKeyReadOverrideForTest;

  /// Test seam replacing the secure-storage write of a restored AI API key;
  /// see [aiApiKeyReadOverrideForTest].
  @visibleForTesting
  static Future<void> Function(String key, String value)?
  aiApiKeyWriteOverrideForTest;

  /// Burst window before an auto-sync upload. Injectable so tests do not
  /// wait the production 1200 ms.
  final Duration autoSyncDebounce;

  SharedPreferences? _prefs;
  ThemeController? _theme;
  bool _autoSync = false;
  bool _includeAiApiKey = false;
  bool _includeFilterRules = false;
  int? _localSyncedAt;
  int? _cloudSyncedAt;

  /// Null until a fetch answers: unknown is not "no backup".
  bool? _hasCloudBackup;
  SettingsCloudSyncOperation? _operation;
  Object? _lastError;
  Timer? _debounce;
  bool _applyingRestore = false;
  bool _disposed = false;

  bool get autoSync => _autoSync;
  bool get includeAiApiKey => _includeAiApiKey;
  bool get includeFilterRules => _includeFilterRules;
  bool get busy => _operation != null;
  SettingsCloudSyncOperation? get operation => _operation;
  Object? get lastError => _lastError;

  /// The last TDLib transport error (code + message) from the cloud storage
  /// client, for the page's copyable diagnostic. Null until a transport call
  /// fails.
  TdError? get lastTransportError => _storage.lastTransportError;

  bool? get hasCloudBackup => _hasCloudBackup;

  DateTime? get localSyncedDate => _localSyncedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_localSyncedAt!);
  DateTime? get cloudSyncedDate => _cloudSyncedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_cloudSyncedAt!);

  /// Reads the persisted toggles and local sync stamp. Idempotent.
  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _autoSync = prefs.getBool(autoSyncPreferenceKey) ?? false;
    _includeAiApiKey = prefs.getBool(includeAiApiKeyPreferenceKey) ?? false;
    _includeFilterRules =
        prefs.getBool(includeFilterRulesPreferenceKey) ?? false;
    final stored = prefs.getInt(localSyncedAtPreferenceKey);
    _localSyncedAt = stored != null && stored > 0 ? stored : null;
  }

  /// Follows the primary engine's appearance controller. Re-attaching on a
  /// desktop settings reload drops the retired instance's subscription.
  /// This is the OWNING attachment: auto-sync uploads follow this theme, and
  /// the theme-bound whitelist entries resolve through it.
  void attachTheme(ThemeController theme) {
    if (_theme == theme) {
      _themeResolver = () => _theme;
      return;
    }
    _theme?.removeListener(_onThemeChanged);
    _theme = theme;
    _themeResolver = () => _theme;
    theme.addListener(_onThemeChanged);
  }

  /// Fallback for a surface whose engine never called [attachTheme] (a
  /// desktop child window): manual sync/restore read this theme, but auto
  /// sync stays owned by the primary engine so two engines never upload the
  /// same change twice.
  void ensureThemeAttached(ThemeController theme) {
    _theme ??= theme;
    _themeResolver = () => _theme;
  }

  void detachTheme() {
    _theme?.removeListener(_onThemeChanged);
    _theme = null;
    _themeResolver = () => null;
  }

  void _onThemeChanged() {
    if (_disposed || !_autoSync || busy || _applyingRestore) return;
    _debounce?.cancel();
    _debounce = Timer(autoSyncDebounce, () {
      if (_disposed || !_autoSync || busy || _applyingRestore) return;
      // Last-writer-wins: a failed auto upload keeps the error for the page
      // to surface; the next change retries.
      unawaited(
        syncToCloud().catchError((Object error) {
          _lastError = error;
          notifyListeners();
        }),
      );
    });
  }

  Future<void> setAutoSync(bool value) async {
    if (_autoSync == value) return;
    _autoSync = value;
    await _prefs?.setBool(autoSyncPreferenceKey, value);
    if (!value) _debounce?.cancel();
    notifyListeners();
  }

  /// Turns the AI API key opt-in on or off. Turning it off only stops the
  /// key from riding FUTURE payloads; the next sync (manual or the debounced
  /// auto upload after this change) rewrites the cloud backup without it.
  Future<void> setIncludeAiApiKey(bool value) async {
    if (_includeAiApiKey == value) return;
    _includeAiApiKey = value;
    await _prefs?.setBool(includeAiApiKeyPreferenceKey, value);
    _scheduleResyncAfterToggleChange();
    notifyListeners();
  }

  /// Turns the user-added filter-rule opt-in on or off; see
  /// [setIncludeAiApiKey] for the off semantics.
  Future<void> setIncludeFilterRules(bool value) async {
    if (_includeFilterRules == value) return;
    _includeFilterRules = value;
    await _prefs?.setBool(includeFilterRulesPreferenceKey, value);
    _scheduleResyncAfterToggleChange();
    notifyListeners();
  }

  /// A toggle change rewrites the cloud backup soon after (when a backup
  /// exists and auto-sync is on), so turning a toggle off actually removes
  /// the sensitive keys from the cloud payload rather than waiting for the
  /// next unrelated setting change.
  void _scheduleResyncAfterToggleChange() {
    if (_disposed || !_autoSync || busy || _applyingRestore) return;
    if (_hasCloudBackup != true) return;
    _debounce?.cancel();
    _debounce = Timer(autoSyncDebounce, () {
      if (_disposed || !_autoSync || busy || _applyingRestore) return;
      unawaited(
        syncToCloud().catchError((Object error) {
          _lastError = error;
          notifyListeners();
        }),
      );
    });
  }

  /// Collects the whitelisted values through each entry's reader. Nothing
  /// outside the whitelist is read, so planted secrets in the same
  /// preference store can never ride along. Sensitive group entries return
  /// null while their toggle is off, and a null value is skipped entirely.
  Future<Map<String, Object?>> collectSettings() async {
    final theme = _theme;
    if (theme == null) {
      throw const CloudStorageException(
        'cloudSyncErrorNoAccount',
        detail: 'no ThemeController attached',
      );
    }
    final prefs = _prefs;
    if (prefs == null) {
      throw const CloudStorageException(
        'cloudSyncErrorNoAccount',
        detail: 'cloud sync controller not initialized',
      );
    }
    final settings = <String, Object?>{};
    for (final entry in kSettingsSyncEntriesFor(_themeResolver)) {
      final value = await entry.collect(prefs);
      if (value != null) settings[entry.key] = value;
    }
    return settings;
  }

  bool _begin(SettingsCloudSyncOperation operation) {
    if (_disposed || busy) return false;
    _operation = operation;
    _lastError = null;
    notifyListeners();
    return true;
  }

  void _end() {
    _operation = null;
    notifyListeners();
  }

  /// Runs one pipeline stage and wraps a NON-[CloudStorageException]
  /// failure into the localized Network family, preserving the original
  /// error for logs through the detail and a `[cloud_sync]` breadcrumb.
  /// [CloudStorageException]s (the transport's own mapping, the cap check,
  /// the restore validation errors) pass through untouched so the page keeps
  /// toasting the specific reason.
  Future<T> _stage<T>(String name, Future<T> Function() run) async {
    try {
      return await run();
    } on CloudStorageException {
      rethrow;
    } catch (error, stackTrace) {
      debugPrint('[cloud_sync] $name failed: $error');
      Error.throwWithStackTrace(
        CloudStorageException('cloudSyncErrorNetwork', detail: '$name: $error'),
        stackTrace,
      );
    }
  }

  /// Logs the operation's final failure with its operation name and the
  /// underlying error, so a device log names the exact failing step.
  void _reportError(String operation, Object error) {
    if (error is CloudStorageException) {
      debugPrint(
        '[cloud_sync] $operation failed: ${error.messageKey}'
        '${error.detail == null ? '' : ' (${error.detail})'}',
      );
    } else {
      debugPrint('[cloud_sync] $operation failed: $error');
    }
  }

  /// Uploads the current settings. All chunks land before the metadata keys;
  /// the chunk-count key is written last as the commit marker.
  Future<void> syncToCloud() async {
    if (!_begin(SettingsCloudSyncOperation.sync)) return;
    try {
      final slot = _tdClient.activeSlot;
      final settings = await _stage('collect', collectSettings);
      final encoded = await _stage('encode', () async {
        final encode = encodeOverrideForTest;
        return encode != null
            ? await encode(settings)
            : await compute(encodeSettingsPayload, settings);
      });
      final chunks = chunkSettingsPayload(encoded);
      debugPrint(
        '[cloud_sync] sync: collected ${settings.length} keys '
        '→ ${chunks.length} chunk(s), slot $slot',
      );
      // The 1024-key cap is per (bot, account): foreign keys plus this
      // backup's chunks and three metadata keys must fit.
      final existing = await _storage.getKeys(accountSlot: slot);
      final foreign = existing
          .where((key) => !key.startsWith(kSettingsSyncKeyPrefix))
          .length;
      if (foreign + chunks.length + 3 > CloudStorageClient.maxKeysPerAccount) {
        throw const CloudStorageException(
          'cloudSyncErrorTooLarge',
          detail: 'cloud storage key cap would be exceeded',
        );
      }
      for (var index = 0; index < chunks.length; index++) {
        await _storage.saveValue(
          settingsSyncChunkKey(index),
          chunks[index],
          accountSlot: slot,
        );
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      await _storage.saveValue(
        kSettingsSyncEncodingKey,
        kSettingsSyncEncoding,
        accountSlot: slot,
      );
      await _storage.saveValue(
        kSettingsSyncUpdatedAtKey,
        '$now',
        accountSlot: slot,
      );
      // Commit marker last: a reader that sees it can trust every chunk.
      await _storage.saveValue(
        kSettingsSyncCountKey,
        '${chunks.length}',
        accountSlot: slot,
      );
      _localSyncedAt = now;
      _cloudSyncedAt = now;
      _hasCloudBackup = true;
      await _stage('persist-stamp', () async {
        await _prefs?.setInt(localSyncedAtPreferenceKey, now);
      });
    } catch (error) {
      _lastError = error;
      _reportError('sync', error);
      rethrow;
    } finally {
      _end();
    }
  }

  /// Restores the cloud backup over the local settings. Throws a
  /// [CloudStorageException] with `cloudSyncErrorNoBackup` when no committed
  /// backup exists (an interrupted upload never restores garbage), and
  /// `cloudSyncErrorCorrupt` when the payload fails validation.
  Future<void> restoreFromCloud() async {
    if (!_begin(SettingsCloudSyncOperation.restore)) return;
    try {
      final slot = _tdClient.activeSlot;
      final meta = await _storage.getValues([
        kSettingsSyncCountKey,
        kSettingsSyncEncodingKey,
        kSettingsSyncUpdatedAtKey,
      ], accountSlot: slot);
      final count = int.tryParse(meta[kSettingsSyncCountKey] ?? '');
      if (count == null || count <= 0) {
        throw const CloudStorageException('cloudSyncErrorNoBackup');
      }
      if (meta[kSettingsSyncEncodingKey] != kSettingsSyncEncoding) {
        throw CloudStorageException(
          'cloudSyncErrorCorrupt',
          detail: 'unknown encoding ${meta[kSettingsSyncEncodingKey]}',
        );
      }
      final chunkKeys = [
        for (var index = 0; index < count; index++) settingsSyncChunkKey(index),
      ];
      final values = await _storage.getValues(chunkKeys, accountSlot: slot);
      debugPrint(
        '[cloud_sync] restore: count=$count, ${chunkKeys.length} chunk(s), '
        'slot $slot',
      );
      final buffer = StringBuffer();
      for (final key in chunkKeys) {
        final chunk = values[key];
        if (chunk == null) {
          throw CloudStorageException(
            'cloudSyncErrorCorrupt',
            detail: 'missing chunk $key',
          );
        }
        buffer.write(chunk);
      }
      final settings = await _stage('decode', () async {
        final decode = decodeOverrideForTest;
        return decode != null
            ? await decode(buffer.toString())
            : await compute(decodeSettingsPayload, buffer.toString());
      });
      if (settings == null) {
        throw const CloudStorageException(
          'cloudSyncErrorCorrupt',
          detail: 'payload failed gzip/base64/JSON validation',
        );
      }
      final theme = _theme;
      if (theme == null) {
        throw const CloudStorageException(
          'cloudSyncErrorNoAccount',
          detail: 'no ThemeController attached',
        );
      }
      // Applying through the setters notifies listeners; suppress the
      // auto-sync echo so a restore does not immediately re-upload itself.
      _applyingRestore = true;
      try {
        final prefs = _prefs;
        var applied = 0;
        await _stage('apply', () async {
          for (final entry in kSettingsSyncEntriesFor(_themeResolver)) {
            final value = settings[entry.key];
            if (!_matchesType(entry, value)) continue;
            if (prefs != null) await entry.apply(prefs, value!);
            applied++;
          }
        });
        debugPrint(
          '[cloud_sync] restore: applied $applied of ${settings.length} keys',
        );
      } finally {
        _applyingRestore = false;
      }
      // The theme-bound entries applied through the live controller; the
      // preference-backed entries wrote the store directly, so re-seed the
      // shared singletons from it — the same seeding the bootstrap and the
      // desktop settings reload do — to notify their listeners and update
      // their UI live.
      await _notifySharedControllers();
      final updatedAt = int.tryParse(meta[kSettingsSyncUpdatedAtKey] ?? '');
      _cloudSyncedAt = updatedAt != null && updatedAt > 0 ? updatedAt : null;
      _hasCloudBackup = true;
    } catch (error) {
      _lastError = error;
      _reportError('restore', error);
      rethrow;
    } finally {
      _end();
    }
  }

  /// Re-seeds the shared singletons whose preferences a restore just wrote,
  /// notifying their listeners so the UI updates live. Each re-seed is
  /// guarded: one unavailable store must never fail a whole restore, and
  /// stores whose initialize defers disk/network work are left to their next
  /// cold start instead.
  Future<void> _notifySharedControllers() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await _guard(() => KeywordBlocker.shared.initialize(prefs));
    await _guard(() => HiddenSenderStore.shared.initialize(prefs));
    await _guard(() => CountryMessageFilter.shared.initialize(prefs));
    await _guard(() => NotificationPreferences.shared.initialize(prefs));
    await _guard(() => AppHaptics.shared.initialize(prefs));
    await _guard(
      () => PlaylistFolderVisibility.shared.hidden =
          prefs.getBool(PlaylistFolderVisibility.key) ?? true,
    );
    await _guard(() => LinkPreviewFixer.shared.initialize(prefs));
    await _guard(() => FavoriteStickerStore.shared.initialize(prefs));
    await _guard(() => LocalPinStore.shared.initialize(prefs));
    await _guard(
      () => GroupScheduledDeletionController.shared.initialize(
        prefs,
        startScheduler: false,
      ),
    );
    await _guard(() => PushServiceSettings.shared.initialize(prefs));
  }

  Future<void> _guard(FutureOr<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // A re-seed failure leaves the store reading stale values until its
      // own next initialize; the restore itself already persisted them.
    }
  }

  /// Type gate for restore: unknown keys are never applied, and a value of
  /// the wrong shape (a bool stored as a string, a non-string list item) is
  /// skipped instead of corrupting the preference.
  bool _matchesType(SettingsSyncEntry entry, Object? value) {
    if (value == null) return false;
    switch (entry.type) {
      case SettingsSyncValueType.boolean:
        return value is bool;
      case SettingsSyncValueType.integer:
        return value is int;
      case SettingsSyncValueType.real:
        return value is double && value.isFinite;
      case SettingsSyncValueType.text:
        if (value is! String) return false;
        final valid = entry.validValues;
        return valid == null || valid.contains(value);
      case SettingsSyncValueType.textList:
        return value is List && value.every((item) => item is String);
    }
  }

  /// Removes every `mithka_settings*` key and nothing else.
  Future<void> deleteCloudBackup() async {
    if (!_begin(SettingsCloudSyncOperation.delete)) return;
    try {
      final slot = _tdClient.activeSlot;
      final keys = await _storage.getKeys(accountSlot: slot);
      final ours = keys
          .where((key) => key.startsWith(kSettingsSyncKeyPrefix))
          .toList();
      debugPrint('[cloud_sync] delete: ${ours.length} key(s) on slot $slot');
      await _storage.deleteValues(ours, accountSlot: slot);
      _cloudSyncedAt = null;
      _hasCloudBackup = false;
    } catch (error) {
      _lastError = error;
      _reportError('delete', error);
      rethrow;
    } finally {
      _end();
    }
  }

  /// Reads the cloud backup's commit marker and timestamp so the page can
  /// enable restore and show the cloud date. A failed fetch leaves the
  /// state unknown rather than claiming "no backup".
  Future<void> fetchCloudSyncedDate() async {
    if (!_begin(SettingsCloudSyncOperation.fetch)) return;
    try {
      final slot = _tdClient.activeSlot;
      final meta = await _storage.getValues([
        kSettingsSyncCountKey,
        kSettingsSyncUpdatedAtKey,
      ], accountSlot: slot);
      final count = int.tryParse(meta[kSettingsSyncCountKey] ?? '');
      if (count == null || count <= 0) {
        _hasCloudBackup = false;
        _cloudSyncedAt = null;
      } else {
        _hasCloudBackup = true;
        final updatedAt = int.tryParse(meta[kSettingsSyncUpdatedAtKey] ?? '');
        _cloudSyncedAt = updatedAt != null && updatedAt > 0 ? updatedAt : null;
        debugPrint('[cloud_sync] fetch: count=$count, slot $slot');
      }
    } catch (error) {
      _lastError = error;
      _reportError('fetch', error);
      rethrow;
    } finally {
      _end();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    detachTheme();
    super.dispose();
  }
}
