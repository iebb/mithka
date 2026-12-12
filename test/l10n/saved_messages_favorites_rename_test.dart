// The Saved Messages concept is renamed to 收藏夹 in Chinese: the chat title,
// the save toast, the refresh/search actions and the appearance toggle.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Saved Messages reads as 收藏夹 in Simplified Chinese', () async {
    const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
    await AppStrings.ensureLoaded(locale);
    AppStrings.setLocale(locale);
    expect(AppStrings.t(AppStringKeys.savedMessages), '收藏夹');
    expect(
      AppStrings.t(AppStringKeys.generalShowSavedMessagesIdentity),
      '将我的资料显示为收藏夹',
    );
    expect(AppStrings.t(AppStringKeys.chatSavedToSavedMessages), '已保存到「收藏夹」');
    expect(
      AppStrings.t(AppStringKeys.savedMessagesRefreshSavedMessages),
      '刷新收藏夹',
    );
    expect(
      AppStrings.t(AppStringKeys.savedMessagesSearchSavedMessages),
      '搜索收藏夹',
    );
  });

  test('Saved Messages reads as 收藏夾 in Traditional Chinese', () async {
    const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    await AppStrings.ensureLoaded(locale);
    AppStrings.setLocale(locale);
    expect(AppStrings.t(AppStringKeys.savedMessages), '收藏夾');
    expect(
      AppStrings.t(AppStringKeys.generalShowSavedMessagesIdentity),
      '將我的資料顯示為收藏夾',
    );
  });
}
