//
//  cjk_font_locale_test.dart
//
//  Han, kana and Hangul take the first installed face of the app language's
//  group, then the other groups in the designer's order. Traditional Chinese
//  is two languages here — Taiwan and Hong Kong — and every window resolves
//  the system language the same way, so the order, the typography locale and
//  the picker migration are pinned down below.
//

import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:mithka/app/desktop/desktop_image_preview_window.dart';
import 'package:mithka/l10n/app_locale_controller.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/l10n/gram_amount.dart';
import 'package:mithka/settings/ai_translation/translation_controller.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/platform_font_defaults.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

const _sc = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
const _tw = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hant',
  countryCode: 'TW',
);
const _hk = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hant',
  countryCode: 'HK',
);

// The designer's per-group lists, restated here so the test pins the spec
// rather than echoing the implementation.
const _windows = (
  sc: [
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'DengXian',
    'Noto Sans SC',
    'Source Han Sans SC',
    'Noto Sans CJK SC',
    'SimSun',
  ],
  tc: [
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'Noto Sans TC',
    'Source Han Sans TC',
    'Noto Sans CJK TC',
    'PMingLiU',
  ],
  hk: [
    'Noto Sans HK',
    'Source Han Sans HC',
    'Noto Sans CJK HK',
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'MingLiU_HKSCS',
  ],
  ja: [
    'Yu Gothic UI',
    'Yu Gothic',
    'Meiryo UI',
    'Meiryo',
    'Noto Sans JP',
    'Noto Sans CJK JP',
    'MS PGothic',
  ],
  ko: ['Malgun Gothic', 'Noto Sans KR', 'Noto Sans CJK KR'],
);

const _apple = (
  sc: ['PingFang SC'],
  tc: ['PingFang TC'],
  hk: ['PingFang HK', 'PingFang TC'],
  ja: ['Hiragino Sans'],
  ko: ['Apple SD Gothic Neo'],
);

const _linux = (
  sc: [
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
    'WenQuanYi Micro Hei',
  ],
  tc: ['Noto Sans CJK TC', 'Noto Sans TC', 'Source Han Sans TC'],
  hk: ['Noto Sans CJK HK', 'Noto Sans HK', 'Source Han Sans HC'],
  ja: ['Noto Sans CJK JP', 'Noto Sans JP', 'Source Han Sans'],
  ko: ['Noto Sans CJK KR', 'Noto Sans KR', 'Source Han Sans K'],
);

const _android = (
  sc: ['Noto Sans CJK SC'],
  tc: ['Noto Sans CJK TC'],
  hk: ['Noto Sans CJK HK'],
  ja: ['Noto Sans CJK JP'],
  ko: ['Noto Sans CJK KR'],
);

typedef _Groups = ({
  List<String> sc,
  List<String> tc,
  List<String> hk,
  List<String> ja,
  List<String> ko,
});

List<String> _dedupe(Iterable<String> families) {
  final seen = <String>{};
  return [
    for (final family in families)
      if (seen.add(family)) family,
  ];
}

/// zh-Hans SC→TC→HK→JP→KR; zh-Hant-TW TC→HK→SC→JP→KR;
/// zh-Hant-HK HK→TC→SC→JP→KR; ja JP→SC→TC→HK→KR; ko KR→SC→TC→HK→JP.
List<String> _ordered(
  _Groups g,
  CjkScriptPreference pref,
) => _dedupe(switch (pref) {
  CjkScriptPreference.simplifiedChinese => [
    ...g.sc,
    ...g.tc,
    ...g.hk,
    ...g.ja,
    ...g.ko,
  ],
  CjkScriptPreference.traditionalChinese => [
    ...g.tc,
    ...g.hk,
    ...g.sc,
    ...g.ja,
    ...g.ko,
  ],
  CjkScriptPreference.hongKongChinese => [
    ...g.hk,
    ...g.tc,
    ...g.sc,
    ...g.ja,
    ...g.ko,
  ],
  CjkScriptPreference.japanese => [...g.ja, ...g.sc, ...g.tc, ...g.hk, ...g.ko],
  CjkScriptPreference.korean => [...g.ko, ...g.sc, ...g.tc, ...g.hk, ...g.ja],
});

const _appLocales = <CjkScriptPreference, Locale>{
  CjkScriptPreference.simplifiedChinese: _sc,
  CjkScriptPreference.traditionalChinese: _tw,
  CjkScriptPreference.hongKongChinese: _hk,
  CjkScriptPreference.japanese: Locale('ja'),
  CjkScriptPreference.korean: Locale('ko'),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => L10nFixtures.load().install());

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('CJK fallback chain', () {
    final platforms = <TargetPlatform, (_Groups, List<String>)>{
      // SimSun-ExtB closes the Windows chain, after every group, for CJK
      // Extension B.
      TargetPlatform.windows: (_windows, ['Segoe UI', 'Arial', 'SimSun-ExtB']),
      TargetPlatform.macOS: (_apple, ['Helvetica Neue', 'Arial']),
      TargetPlatform.iOS: (_apple, ['Helvetica Neue', 'Arial']),
      TargetPlatform.linux: (
        _linux,
        ['Noto Sans', 'Ubuntu', 'DejaVu Sans', 'sans-serif'],
      ),
      TargetPlatform.android: (_android, ['Noto Sans', 'sans-serif']),
    };
    for (final MapEntry(key: platform, value: (groups, latin))
        in platforms.entries) {
      for (final MapEntry(key: pref, value: locale) in _appLocales.entries) {
        test('${platform.name} ${locale.toLanguageTag()} '
            'follows the ${pref.name} group order', () {
          expect(
            PlatformFontDefaults.fallbackFontChain(
              platform: platform,
              appLocale: locale,
              systemLocale: const Locale('en', 'US'),
            ),
            [..._ordered(groups, pref), ...latin],
          );
        });
      }
    }

    test(
      'Hong Kong puts the HK faces ahead of JhengHei and lists each once',
      () {
        final chain = PlatformFontDefaults.fallbackFontChain(
          platform: TargetPlatform.windows,
          appLocale: _hk,
        );
        expect(chain.take(6), _windows.hk);
        expect(chain.toSet(), hasLength(chain.length));
        expect(
          chain.indexOf('Microsoft JhengHei UI'),
          lessThan(chain.indexOf('Noto Sans TC')),
        );
        expect(
          chain.indexOf('PMingLiU'),
          lessThan(chain.indexOf('Microsoft YaHei UI')),
        );

        final taiwan = PlatformFontDefaults.fallbackFontChain(
          platform: TargetPlatform.windows,
          appLocale: _tw,
        );
        expect(taiwan.take(6), _windows.tc);
        // The HK group follows TC without repeating JhengHei.
        expect(taiwan.skip(6).take(4), [
          'Noto Sans HK',
          'Source Han Sans HC',
          'Noto Sans CJK HK',
          'MingLiU_HKSCS',
        ]);
      },
    );

    test('the full Windows chain keeps Latin on Segoe UI and emoji last', () {
      final chain = PlatformFontDefaults.effectiveFontChain(
        platform: TargetPlatform.windows,
        appLocale: _hk,
      );
      expect(chain.first, 'Segoe UI');
      expect(chain[1], 'Noto Sans HK');
      expect(chain.where((family) => family == 'Segoe UI'), hasLength(1));
      expect(chain.where((family) => family == 'SimSun-ExtB'), hasLength(1));
      expect(chain.sublist(chain.length - 5), [
        'Arial',
        'SimSun-ExtB',
        'Segoe UI Emoji',
        'Segoe UI Symbol',
        'Noto Color Emoji',
      ]);
    });

    test('popular system font ranking follows the same order, HK included', () {
      final hk = PlatformFontDefaults.popularSystemFontPriority(
        platform: TargetPlatform.windows,
        appLocale: _hk,
      );
      expect(hk['Noto Sans HK']!, lessThan(hk['Microsoft JhengHei UI']!));
      expect(hk['Microsoft JhengHei UI']!, lessThan(hk['Noto Sans TC']!));
      expect(hk['MingLiU_HKSCS']!, lessThan(hk['Microsoft YaHei UI']!));
      expect(hk['Microsoft YaHei UI']!, lessThan(hk['Yu Gothic UI']!));

      final tw = PlatformFontDefaults.popularSystemFontPriority(
        platform: TargetPlatform.windows,
        appLocale: _tw,
      );
      expect(tw['Microsoft JhengHei UI']!, lessThan(tw['Noto Sans HK']!));
      expect(tw['Noto Sans HK']!, lessThan(tw['Microsoft YaHei UI']!));

      final ko = PlatformFontDefaults.popularSystemFontPriority(
        platform: TargetPlatform.macOS,
        appLocale: const Locale('ko'),
      );
      expect(ko['Apple SD Gothic Neo']!, lessThan(ko['PingFang SC']!));
      expect(ko['PingFang HK']!, lessThan(ko['Hiragino Sans']!));
    });
  });

  group('CJK preference', () {
    CjkScriptPreference pref(Locale? app, Locale? system) =>
        PlatformFontDefaults.cjkPreferenceFor(
          appLocale: app,
          systemLocale: system,
        );

    test('a Chinese, Japanese or Korean app language decides', () {
      expect(
        pref(_tw, const Locale('zh', 'HK')),
        CjkScriptPreference.traditionalChinese,
      );
      expect(
        pref(_hk, const Locale('zh', 'TW')),
        CjkScriptPreference.hongKongChinese,
      );
      expect(
        pref(const Locale('ja'), const Locale('zh', 'CN')),
        CjkScriptPreference.japanese,
      );
    });

    test('bare zh: TW is Taiwan, HK and MO are Hong Kong, else SC', () {
      expect(
        pref(null, const Locale('zh', 'TW')),
        CjkScriptPreference.traditionalChinese,
      );
      expect(
        pref(null, const Locale('zh', 'HK')),
        CjkScriptPreference.hongKongChinese,
      );
      expect(
        pref(null, const Locale('zh', 'MO')),
        CjkScriptPreference.hongKongChinese,
      );
      expect(
        pref(null, const Locale('zh', 'SG')),
        CjkScriptPreference.simplifiedChinese,
      );
      expect(
        pref(null, const Locale('zh')),
        CjkScriptPreference.simplifiedChinese,
      );
      expect(
        pref(
          null,
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ),
        CjkScriptPreference.traditionalChinese,
      );
    });

    test('a non-CJK app language defers to the system, then SC', () {
      expect(
        pref(const Locale('en'), const Locale('ja', 'JP')),
        CjkScriptPreference.japanese,
      );
      expect(
        pref(const Locale('fr'), const Locale('zh', 'HK')),
        CjkScriptPreference.hongKongChinese,
      );
      expect(
        pref(const Locale('de'), const Locale('en', 'US')),
        CjkScriptPreference.simplifiedChinese,
      );
      expect(pref(null, null), CjkScriptPreference.simplifiedChinese);
    });

    test('the typography locale keeps the region', () {
      expect(
        PlatformFontDefaults.effectiveTypographyLocale(
          appLocale: _hk,
          systemLocale: const Locale('en', 'US'),
        ),
        _hk,
      );
      expect(
        PlatformFontDefaults.effectiveTypographyLocale(
          systemLocale: const Locale('zh', 'HK'),
        )?.toLanguageTag(),
        'zh-Hant-HK',
      );
      expect(
        PlatformFontDefaults.effectiveTypographyLocale(
          systemLocale: const Locale('zh', 'MO'),
        )?.toLanguageTag(),
        'zh-Hant-MO',
      );
    });
  });

  group('app language resolution', () {
    test('system locales map onto the picker languages', () {
      final cases = <Locale, Locale>{
        const Locale('zh', 'TW'): _tw,
        const Locale('zh', 'HK'): _hk,
        const Locale('zh', 'MO'): _hk,
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'): _tw,
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'MO',
        ): _hk,
        const Locale('zh'): _sc,
        const Locale('zh', 'CN'): _sc,
        const Locale('zh', 'SG'): _sc,
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
          countryCode: 'HK',
        ): _sc,
        const Locale('ja', 'JP'): const Locale('ja'),
        const Locale('en', 'US'): const Locale('en'),
      };
      for (final MapEntry(key: system, value: expected) in cases.entries) {
        expect(
          AppLocalizations.resolve(system),
          expected,
          reason: system.toLanguageTag(),
        );
        expect(
          AppLocalizations.resolveForApp(
            system,
            AppLocalizations.supportedLocales,
          ),
          expected,
          reason: system.toLanguageTag(),
        );
      }
      expect(
        AppLocalizations.resolveForApp(null, const []),
        AppLocalizations.fallbackLocale,
      );
    });

    test('catalogue keys follow the resolved language', () {
      expect(AppLocalizations.localeKeyFor(_hk), 'zhHantHK');
      expect(
        AppLocalizations.localeKeyFor(const Locale('zh', 'MO')),
        'zhHantHK',
      );
      expect(AppLocalizations.localeKeyFor(_tw), 'zhHant');
      expect(AppLocalizations.localeKeyFor(const Locale('zh', 'TW')), 'zhHant');
      expect(AppLocalizations.localeKeyFor(const Locale('zh', 'CN')), 'zhHans');
      expect(
        GramAmount.formatNumber(12345678000000, localeKey: 'zhHantHK'),
        '12,345.678',
      );
    });

    test('the picker offers Taiwan and Hong Kong Traditional Chinese', () {
      final tags = AppLocaleController.options.map((o) => o.tag).toList();
      expect(tags.take(3), ['zh-Hans', 'zh-Hant-TW', 'zh-Hant-HK']);
      expect(AppLocalizations.supportedLocales, containsAll([_tw, _hk]));
      expect(
        AppStrings.tForLocale('en', AppStringKeys.appLocaleTraditionalChinese),
        '繁體中文（台灣）',
      );
      expect(
        AppStrings.tForLocale(
          'ja',
          AppStringKeys.appLocaleTraditionalChineseHongKong,
        ),
        '繁體中文（香港）',
      );
    });

    testWidgets('following the system resolves zh-TW, zh-HK and zh-MO', (
      tester,
    ) async {
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          localeResolutionCallback: AppLocalizations.resolveForApp,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      for (final (system, expected) in [
        (const Locale('zh', 'TW'), _tw),
        (const Locale('zh', 'HK'), _hk),
        (const Locale('zh', 'MO'), _hk),
        (const Locale('zh', 'CN'), _sc),
      ]) {
        tester.platformDispatcher.localesTestValue = [system];
        await tester.pumpAndSettle();
        expect(
          Localizations.localeOf(context),
          expected,
          reason: system.toLanguageTag(),
        );
      }
    });
  });

  group('legacy zh-Hant migration', () {
    test('is decided by the system region alone', () {
      const legacy = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      final cases = <Locale?, Locale>{
        const Locale('zh', 'HK'): _hk,
        const Locale('zh', 'MO'): _hk,
        const Locale('en', 'HK'): _hk,
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'MO',
        ): _hk,
        const Locale('zh', 'TW'): _tw,
        const Locale('zh', 'CN'): _tw,
        const Locale('en', 'US'): _tw,
        const Locale('ja'): _tw,
        null: _tw,
      };
      for (final MapEntry(key: system, value: expected) in cases.entries) {
        expect(
          AppLocalizations.resolveStored(legacy, systemLocale: system),
          expected,
          reason: '${system?.toLanguageTag()}',
        );
      }
    });

    test('leaves explicit choices alone', () {
      expect(
        AppLocalizations.resolveStored(
          _tw,
          systemLocale: const Locale('zh', 'HK'),
        ),
        _tw,
      );
      expect(
        AppLocalizations.resolveStored(
          _hk,
          systemLocale: const Locale('zh', 'TW'),
        ),
        _hk,
      );
      expect(
        AppLocalizations.resolveStored(
          _sc,
          systemLocale: const Locale('zh', 'HK'),
        ),
        _sc,
      );
    });

    test('rewrites the stored tag once so every window agrees', () async {
      SharedPreferences.setMockInitialValues({'app.locale': 'zh-Hant'});
      final prefs = await SharedPreferences.getInstance();

      final first = AppLocaleController(
        prefs,
        systemLocale: const Locale('zh', 'HK'),
      );
      addTearDown(first.dispose);
      expect(first.locale, _hk);
      expect(prefs.getString('app.locale'), 'zh-Hant-HK');

      // A later launch under another region keeps the migrated choice.
      final later = AppLocaleController(
        prefs,
        systemLocale: const Locale('en', 'US'),
      );
      addTearDown(later.dispose);
      expect(later.locale, _hk);
      expect(prefs.getString('app.locale'), 'zh-Hant-HK');
    });

    test('becomes Taiwan outside Hong Kong and Macau', () async {
      SharedPreferences.setMockInitialValues({'app.locale': 'zh-Hant'});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppLocaleController(
        prefs,
        systemLocale: const Locale('zh', 'TW'),
      );
      addTearDown(controller.dispose);
      expect(controller.locale, _tw);
      expect(prefs.getString('app.locale'), 'zh-Hant-TW');
    });

    test('follow system and current tags are not rewritten', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = AppLocaleController(
        prefs,
        systemLocale: const Locale('zh', 'HK'),
      );
      addTearDown(controller.dispose);
      expect(controller.locale, isNull);
      expect(prefs.containsKey('app.locale'), isFalse);

      controller.locale = _hk;
      expect(prefs.getString('app.locale'), 'zh-Hant-HK');
      controller.locale = const Locale('zh', 'TW');
      expect(controller.locale, _tw);
      expect(prefs.getString('app.locale'), 'zh-Hant-TW');
    });
  });

  group('child windows', () {
    test('read a legacy zh-Hant without writing it back', () async {
      SharedPreferences.setMockInitialValues({'app.locale': 'zh-Hant'});
      final prefs = await SharedPreferences.getInstance();

      expect(
        AppLocaleController.storedLocale(
          prefs,
          systemLocale: const Locale('zh', 'HK'),
        ),
        _hk,
      );
      final child = AppLocaleController(
        prefs,
        systemLocale: const Locale('zh', 'HK'),
        persistMigration: false,
      );
      addTearDown(child.dispose);
      expect(child.locale, _hk);
      expect(prefs.getString('app.locale'), 'zh-Hant');
    });
  });

  group('dates and numbers', () {
    setUpAll(initializeDateFormatting);
    tearDown(() {
      Intl.defaultLocale = null;
      AppStrings.resetLocaleCache();
    });

    test('Chinese maps onto intl\'s own regional data', () {
      expect(AppLocalizations.intlLocaleFor(_tw), 'zh_TW');
      expect(AppLocalizations.intlLocaleFor(_hk), 'zh_HK');
      expect(AppLocalizations.intlLocaleFor(const Locale('zh', 'MO')), 'zh_HK');
      expect(AppLocalizations.intlLocaleFor(_sc), 'zh');
      expect(AppLocalizations.intlLocaleFor(const Locale('ja')), 'ja');
    });

    test('Traditional Chinese weekdays use Traditional symbols', () {
      final monday = DateTime(2024);
      String weekday(Locale locale) =>
          DateFormat.E(AppLocalizations.intlLocaleFor(locale)).format(monday);

      expect(weekday(_tw), DateFormat.E('zh_TW').format(monday));
      expect(weekday(_tw), contains('週'));
      expect(weekday(_hk), DateFormat.E('zh_HK').format(monday));
      expect(weekday(_hk), contains('週'));
      // Simplified is unchanged: zh-Hans always fell back to intl's zh.
      expect(weekday(_sc), DateFormat.E('zh-Hans').format(monday));
      expect(weekday(_sc), DateFormat.E('zh').format(monday));
    });

    test('the default intl locale follows the app language region', () {
      AppStrings.setLocale(_hk);
      expect(Intl.getCurrentLocale(), 'zh_HK');
      expect(AppStrings.currentLocaleKey, 'zhHantHK');
      expect(AppStrings.currentLocale, _hk);
      expect(
        DateFormat.yMMMMEEEEd().format(DateTime(2024)),
        DateFormat.yMMMMEEEEd('zh_HK').format(DateTime(2024)),
      );

      AppStrings.setLocale(const Locale('zh', 'TW'));
      expect(Intl.getCurrentLocale(), 'zh_TW');
      expect(AppStrings.currentLocale, _tw);

      AppStrings.setLocale(_sc);
      expect(Intl.getCurrentLocale(), 'zh');
      expect(AppStrings.currentLocaleKey, 'zhHans');
      expect(AppStrings.currentLocale, _sc);
    });
  });

  group('translation target', () {
    test('Traditional Chinese keeps its region-neutral label', () {
      final hant = TranslationController.targetLanguages.singleWhere(
        (language) => language.code == 'zh-Hant',
      );
      expect(hant.label, AppStringKeys.translationLanguageTraditionalChinese);
      for (final key in [
        'zhHans',
        'zhHant',
        'zhHantHK',
        'ja',
        'ko',
        'en',
        'fr',
        'es',
        'de',
      ]) {
        expect(AppStrings.tForLocale(key, hant.label), '繁體中文', reason: key);
      }
    });
  });

  group('shipped Hong Kong catalogue', () {
    test('the manifest names Taiwan as Hong Kong\'s fallback', () {
      final manifest =
          jsonDecode(File('assets/l10n/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      final locales = (manifest['locales'] as List)
          .cast<Map<String, dynamic>>();
      final hk = locales.singleWhere((l) => l['tag'] == 'zh-Hant-HK');
      expect(hk['appKey'], 'zhHantHK');
      expect(hk['fallbackAppKey'], 'zhHant');
      final tw = locales.singleWhere((l) => l['tag'] == 'zh-Hant-TW');
      expect(tw['appKey'], 'zhHant');
      expect(tw.containsKey('fallbackAppKey'), isFalse);
    });
  });

  group('ThemeController typography', () {
    Future<ThemeController> controller({
      Locale? appLocale,
      Map<String, Object> prefs = const {},
    }) async {
      SharedPreferences.setMockInitialValues(prefs);
      final store = await SharedPreferences.getInstance();
      final theme = ThemeController(
        store,
        initialAppLocale: appLocale,
        initialSystemLocale: const Locale('en', 'US'),
      );
      addTearDown(theme.dispose);
      return theme;
    }

    test(
      'Hong Kong text keeps Segoe UI for Latin and HK faces first',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final theme = await controller(appLocale: _hk);
        final chain = theme.effectiveFontFamilyChain();
        expect(chain.first, 'Segoe UI');
        expect(chain.skip(1).take(6), _windows.hk);

        final style = theme.applyAppTextStyle(const TextStyle(fontSize: 15));
        expect(style.fontFamily, 'Segoe UI');
        expect(style.fontFamilyFallback!.first, 'Noto Sans HK');
        expect(style.locale, _hk);
      },
    );

    test('a custom primary font still gets the CJK chain', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final theme = await controller(
        appLocale: const Locale('ja'),
        prefs: const {
          'fontFallbackChain': ['Mithka Test Sans'],
        },
      );
      final style = theme.applyAppTextStyle(const TextStyle(fontSize: 15));
      expect(style.fontFamily, 'Mithka Test Sans');
      final fallback = style.fontFamilyFallback!;
      expect(fallback.take(7), _windows.ja);
      expect(
        fallback.indexOf('Yu Gothic UI'),
        lessThan(fallback.indexOf('Microsoft YaHei UI')),
      );
      expect(style.locale, const Locale('ja'));
    });

    test('Cupertino defaults carry the chain and locale', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final theme = await controller(appLocale: _tw);
      const primary = Color(0xFF3366FF);
      final override = theme.cupertinoOverrideTheme(primaryColor: primary);
      final text = override.textTheme!;
      for (final style in [
        text.textStyle,
        text.actionTextStyle,
        text.actionSmallTextStyle,
        text.tabLabelTextStyle,
        text.navTitleTextStyle,
        text.navLargeTitleTextStyle,
        text.navActionTextStyle,
        text.pickerTextStyle,
        text.dateTimePickerTextStyle,
      ]) {
        expect(style.fontFamily, 'Segoe UI');
        expect(style.fontFamilyFallback!.take(6), _windows.tc);
        expect(style.locale, _tw);
        expect(style.inherit, isFalse);
      }
      expect(text.actionTextStyle.color, primary);
      expect(text.textStyle.fontSize, 17);
      expect(text.navTitleTextStyle.fontWeight, FontWeight.w600);
      // Identical while nothing changes; rebuilt when the language does.
      expect(
        theme.cupertinoOverrideTheme(primaryColor: primary),
        same(override),
      );
      theme.syncTypographyLocale(
        appLocale: _hk,
        systemLocale: const Locale('en', 'US'),
        notify: false,
      );
      final updated = theme.cupertinoOverrideTheme(primaryColor: primary);
      expect(updated, isNot(same(override)));
      expect(updated.textTheme!.textStyle.locale, _hk);
      expect(
        updated.textTheme!.textStyle.fontFamilyFallback!.first,
        'Noto Sans HK',
      );
    });

    testWidgets(
      'Material and Cupertino text inputs use the chain and the region',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final theme = await controller(appLocale: _hk);
        final controllers = [TextEditingController(), TextEditingController()];
        addTearDown(() {
          for (final c in controllers) {
            c.dispose();
          }
        });
        await tester.pumpWidget(
          MaterialApp(
            locale: _hk,
            localeResolutionCallback: AppLocalizations.resolveForApp,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            theme: theme.applyAppTypography(
              ThemeData(extensions: [AppColors.light]),
            ),
            home: Scaffold(
              body: Column(
                children: [
                  TextField(controller: controllers[0]),
                  CupertinoTextField(controller: controllers[1]),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        final inputs = tester
            .widgetList<EditableText>(find.byType(EditableText))
            .toList();
        expect(inputs, hasLength(2));
        for (final input in inputs) {
          expect(input.style.fontFamily, 'Segoe UI');
          expect(input.style.fontFamilyFallback!.take(6), _windows.hk);
          expect(input.style.locale, _hk);
        }
        // EditableText hands this to the engine as the paragraph and IME
        // locale; it must keep the region.
        expect(
          Localizations.localeOf(
            tester.element(find.byType(EditableText).first),
          ),
          _hk,
        );
      },
    );
  });

  testWidgets(
    'image preview window carries the app language region into its theme',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await tester.pumpWidget(
        const DesktopImagePreviewWindowApp(
          arguments: DesktopImagePreviewWindowArguments(
            items: [DesktopImagePreviewItemArguments()],
            title: 'Preview',
            localeTag: 'zh-Hant-HK',
            dark: true,
          ),
        ),
      );
      await tester.pump();

      final context = tester.element(find.byType(InteractiveViewer));
      expect(Localizations.localeOf(context), _hk);
      final root = DefaultTextStyle.of(context).style;
      expect(root.locale, _hk);
      expect(root.fontFamilyFallback!.take(6), _windows.hk);
      final body = Theme.of(context).textTheme.bodyLarge!;
      expect(body.fontFamily, 'Segoe UI');
      expect(body.fontFamilyFallback!.take(6), _windows.hk);
      expect(body.locale, _hk);
      final cupertino = CupertinoTheme.of(context).textTheme.textStyle;
      expect(cupertino.fontFamilyFallback!.take(6), _windows.hk);
      expect(cupertino.locale, _hk);
    },
  );
}
