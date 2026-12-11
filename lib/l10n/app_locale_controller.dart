import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_localizations.dart';

class AppLocaleOption {
  const AppLocaleOption({required this.locale, required this.label});

  final Locale locale;
  final String label;

  String get tag => locale.toLanguageTag();
}

class AppLocaleController extends ChangeNotifier {
  /// [systemLocale] only decides the one-time migration of a stored
  /// region-less `zh-Hant` (see [AppLocalizations.resolveStored]); it defaults
  /// to the platform locale.
  ///
  /// Only the primary engine writes the migrated tag back. Desktop child
  /// windows pass `persistMigration: false`: they resolve the legacy tag the
  /// same way, but leave the store to the main window.
  AppLocaleController(
    this._prefs, {
    Locale? systemLocale,
    bool persistMigration = true,
  }) : _locale = storedLocale(_prefs, systemLocale: systemLocale) {
    if (persistMigration) _persistMigratedTag();
  }

  /// The saved language, resolved as the controller would resolve it, without
  /// writing anything; null means "follow the system".
  static Locale? storedLocale(
    SharedPreferences prefs, {
    Locale? systemLocale,
  }) => _localeFromTag(
    prefs.getString(_localeKey),
    systemLocale ?? ui.PlatformDispatcher.instance.locale,
  );

  static const _localeKey = 'app.locale';

  static const options = <AppLocaleOption>[
    AppLocaleOption(
      locale: AppLocalizations.simplifiedChinese,
      label: AppStringKeys.appLocaleSimplifiedChinese,
    ),
    AppLocaleOption(
      locale: AppLocalizations.traditionalChineseTaiwan,
      label: AppStringKeys.appLocaleTraditionalChinese,
    ),
    AppLocaleOption(
      locale: AppLocalizations.traditionalChineseHongKong,
      label: AppStringKeys.appLocaleTraditionalChineseHongKong,
    ),
    AppLocaleOption(
      locale: Locale('ja'),
      label: AppStringKeys.appLocaleJapanese,
    ),
    AppLocaleOption(locale: Locale('ko'), label: AppStringKeys.appLocaleKorean),
    AppLocaleOption(
      locale: Locale('en'),
      label: AppStringKeys.appLocaleEnglish,
    ),
    AppLocaleOption(locale: Locale('fr'), label: AppStringKeys.appLocaleFrench),
    AppLocaleOption(
      locale: Locale('es'),
      label: AppStringKeys.appLocaleSpanish,
    ),
    AppLocaleOption(locale: Locale('de'), label: AppStringKeys.appLocaleGerman),
  ];

  final SharedPreferences _prefs;
  Locale? _locale;

  Locale? get locale => _locale;
  bool get followsSystem => _locale == null;

  String selectedLabel(BuildContext context) {
    if (_locale == null) {
      return AppStringKeys.appLocaleFollowSystem.l10n(context);
    }
    return labelFor(_locale!);
  }

  set locale(Locale? value) {
    final normalized = value == null ? null : AppLocalizations.resolve(value);
    if (_sameLocale(_locale, normalized)) return;
    _locale = normalized;
    AppStrings.setLocale(normalized ?? ui.PlatformDispatcher.instance.locale);
    if (normalized == null) {
      _prefs.remove(_localeKey);
    } else {
      _prefs.setString(_localeKey, normalized.toLanguageTag());
    }
    notifyListeners();
  }

  static String labelFor(Locale locale) {
    final normalized = AppLocalizations.resolve(locale);
    final option = options.firstWhere(
      (option) => _sameLocale(option.locale, normalized),
      orElse: () => options.first,
    );
    return AppStrings.t(option.label);
  }

  static Locale? _localeFromTag(String? tag, Locale systemLocale) {
    final locale = AppLocalizations.localeFromTag(tag);
    if (locale == null) return null;
    if (!AppLocalizations.isSupportedLocale(locale)) return null;
    return AppLocalizations.resolveStored(locale, systemLocale: systemLocale);
  }

  /// Rewrites a legacy or non-canonical stored tag (`zh-Hant`) to the one it
  /// resolved to, so the migration happens once and every window — each
  /// desktop child engine reads the same store — agrees from then on.
  void _persistMigratedTag() {
    final locale = _locale;
    if (locale == null) return;
    final tag = locale.toLanguageTag();
    if (_prefs.getString(_localeKey) != tag) {
      unawaited(_prefs.setString(_localeKey, tag));
    }
  }

  static bool _sameLocale(Locale? a, Locale? b) =>
      a?.languageCode == b?.languageCode &&
      a?.scriptCode == b?.scriptCode &&
      a?.countryCode == b?.countryCode;
}
