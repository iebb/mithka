//
//  story_view_count_plural_test.dart
//
//  Pins the story view count as a counted key: a story with one view must
//  read "1 view", not "1 views", and locales without a singular category
//  keep their single form. Also pins the ja stealth label to "views hidden"
//  rather than "viewers hidden".
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/l10n/locale_catalogue.dart';

import '../support/l10n_fixtures.dart';

void main() {
  final fixtures = L10nFixtures.load();

  setUp(fixtures.install);
  tearDown(LocaleCatalogues.reset);

  test(
    'storyViewCount is a plurals entry in every locale, not a plain string',
    () {
      for (final catalogue in fixtures.all) {
        expect(
          catalogue.plurals,
          contains(AppStringKeys.storyViewCount),
          reason: '${catalogue.appKey} must carry storyViewCount as plurals',
        );
        expect(
          catalogue.strings,
          isNot(contains(AppStringKeys.storyViewCount)),
          reason:
              '${catalogue.appKey} must not shadow the plural forms with a '
              'plain string',
        );
      }
    },
  );

  test('en picks the singular and plural view-count forms', () {
    expect(
      AppStrings.pluralForLocale('en', AppStringKeys.storyViewCount, 1),
      '1 view',
    );
    expect(
      AppStrings.pluralForLocale('en', AppStringKeys.storyViewCount, 2),
      '2 views',
    );
  });

  test('ja keeps its single form for one and two views', () {
    expect(
      AppStrings.pluralForLocale('ja', AppStringKeys.storyViewCount, 1),
      '1 回閲覧',
    );
    expect(
      AppStrings.pluralForLocale('ja', AppStringKeys.storyViewCount, 2),
      '2 回閲覧',
    );
  });

  test('ja stealth label hides views, not viewers', () {
    final label = AppStrings.tForLocale(
      'ja',
      AppStringKeys.storyStealthViewsHidden,
    );
    expect(label, 'ステルスモード · 閲覧数は非表示');
    expect(label, isNot(contains('閲覧者')));
  });
}
