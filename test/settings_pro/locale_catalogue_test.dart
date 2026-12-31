//
//  locale_catalogue_test.dart
//
//  Covers the runtime half of localization: placeholder interpolation, CLDR
//  plural selection, and the fallback chain. Mithka owns every string it
//  renders, so a hole here shows up as a bare key on screen.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/l10n/locale_catalogue.dart';

import '../support/l10n_fixtures.dart';

final fixtures = L10nFixtures.load();

LocaleCatalogue catalogue({
  required String appKey,
  List<String> pluralCategories = const ['one', 'other'],
  Map<String, String> strings = const {},
  Map<String, Map<String, String>> plurals = const {},
  Map<String, String> countries = const {},
}) {
  return LocaleCatalogue(
    tag: appKey,
    appKey: appKey,
    pluralCategories: pluralCategories,
    strings: strings,
    plurals: plurals,
    countries: countries,
  );
}

void main() {
  tearDown(LocaleCatalogues.reset);

  group('plural resolution', () {
    setUp(() {
      LocaleCatalogues.install([
        catalogue(
          appKey: 'en',
          plurals: {
            'memberCount': {
              'one': '{count} member',
              'other': '{count} members',
            },
          },
        ),
        catalogue(
          appKey: 'ja',
          pluralCategories: const ['other'],
          plurals: {
            'memberCount': {'other': 'メンバー{count}人'},
          },
        ),
      ]);
    });

    test('picks the form for the count and supplies {count}', () {
      expect(AppStrings.pluralForLocale('en', 'memberCount', 1), '1 member');
      expect(AppStrings.pluralForLocale('en', 'memberCount', 5), '5 members');
    });

    test('t picks the form from the first whole number it is given', () {
      expect(
        AppStrings.tForLocale('en', 'memberCount', {'count': 1}),
        '1 member',
      );
      expect(
        AppStrings.tForLocale('en', 'memberCount', {'count': '1'}),
        '1 member',
      );
      expect(
        AppStrings.tForLocale('en', 'memberCount', {'count': 2}),
        '2 members',
      );
      expect(
        AppStrings.tForLocale('en', 'memberCount', {'count': '1.2K'}),
        '1.2K members',
      );
    });

    test('extra placeholders travel alongside {count}', () {
      LocaleCatalogues.install([
        catalogue(
          appKey: 'en',
          plurals: {
            'inChat': {
              'one': '{count} member in {value1}',
              'other': '{count} members in {value1}',
            },
          },
        ),
      ]);
      expect(
        AppStrings.pluralForLocale('en', 'inChat', 2, {'value1': 'Design'}),
        '2 members in Design',
      );
    });
  });

  group('fallback chain', () {
    setUp(() {
      LocaleCatalogues.install([
        catalogue(
          appKey: 'en',
          strings: {'shared': 'English shared', 'englishOnly': 'English only'},
          countries: {'countryJP': 'Japan'},
        ),
        catalogue(
          appKey: 'de',
          strings: {'shared': 'Deutsch geteilt'},
          countries: {'countryJP': 'Japan (de)'},
        ),
      ]);
    });

    test('falls back to English for a key the locale lacks', () {
      expect(AppStrings.tForLocale('de', 'englishOnly'), 'English only');
    });

    test('falls back to English for an unloaded locale', () {
      expect(AppStrings.tForLocale('ko', 'shared'), 'English shared');
    });
  });

  group('regional fallback', () {
    setUp(() {
      LocaleCatalogues.install([
        catalogue(
          appKey: 'en',
          strings: {
            'regional': 'English regional',
            'traditional': 'English traditional',
            'englishOnly': 'English only',
          },
          plurals: {
            'photos': {'one': '{count} photo', 'other': '{count} photos'},
          },
          countries: {'countryJP': 'Japan', 'countryFR': 'France'},
        ),
        catalogue(
          appKey: 'zhHant',
          pluralCategories: const ['other'],
          strings: {'regional': '台灣用語', 'traditional': '繁體'},
          plurals: {
            'photos': {'other': '{count} 張相片'},
          },
          countries: {'countryJP': '日本'},
        ),
        catalogue(
          appKey: 'zhHantHK',
          pluralCategories: const ['other'],
          strings: {'regional': '香港用語'},
        ),
      ]);
    });

    test('Hong Kong Chinese resolves Hong Kong, then Taiwan, then English', () {
      expect(AppStrings.tForLocale('zhHantHK', 'regional'), '香港用語');
      expect(AppStrings.tForLocale('zhHantHK', 'traditional'), '繁體');
      expect(AppStrings.tForLocale('zhHantHK', 'englishOnly'), 'English only');
      expect(AppStrings.pluralForLocale('zhHantHK', 'photos', 3), '3 張相片');
      expect(AppStrings.tForLocale('zhHantHK', 'countryJP'), '日本');
      expect(AppStrings.tForLocale('zhHantHK', 'countryFR'), 'France');
      expect(AppStrings.tForLocale('zhHantHK', 'missingKey'), 'missingKey');
    });

    test('Taiwan Chinese never borrows Hong Kong wording', () {
      expect(AppStrings.tForLocale('zhHant', 'regional'), '台灣用語');
      expect(AppStrings.tForLocale('zhHant', 'englishOnly'), 'English only');
    });

    test('the parent is known before the manifest is read', () {
      expect(LocaleCatalogues.parentAppKeyOf('zhHantHK'), 'zhHant');
      expect(LocaleCatalogues.parentAppKeyOf('zhHant'), isNull);
      expect(LocaleCatalogues.parentAppKeyOf('en'), isNull);
    });

    test('the shipped Hong Kong catalogue is complete', () {
      final hk = fixtures.messages('zhHantHK');
      final en = fixtures.messages('en');
      expect(en.keys.where((key) => !hk.containsKey(key)), isEmpty);
      expect(hk[AppStringKeys.appLocaleTraditionalChineseHongKong], '繁體中文（香港）');
      expect(
        fixtures.messages('zhHant')[AppStringKeys.appLocaleTraditionalChinese],
        '繁體中文（台灣）',
      );
    });
  });

  group('placeholder interpolation', () {
    setUp(() {
      LocaleCatalogues.install([
        catalogue(
          appKey: 'en',
          strings: {
            'one': 'Hello {value1}',
            'two': '{value1} and {value2}',
            'repeat': '{value1} then {value1}',
            'none': 'No placeholders',
          },
        ),
      ]);
    });

    test('substitutes every placeholder', () {
      expect(
        AppStrings.tForLocale('en', 'two', {'value1': 'A', 'value2': 'B'}),
        'A and B',
      );
    });
  });
}
