import 'package:flutter/widgets.dart';

import '../chat/links_search/link_handler.dart';
import '../components/app_icons.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/ohos_media_bridge.dart';

/// Non-purchase ways to support the project on AppGallery.
class OhosSupportView extends StatelessWidget {
  const OhosSupportView({super.key});

  Future<void> _review(BuildContext context) async {
    try {
      if (await OhosMediaBridge.instance.openAppGallery()) return;
    } on Exception {
      // The store may be unavailable on this device.
    }
    if (context.mounted) {
      showToast(context, AppStringKeys.supporterAppGalleryUnavailable);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
    title: AppStrings.t(AppStringKeys.mithkaProTitle),
    child: SettingsListView(
      children: [
        SettingsCard.rows(
          rows: [
            SettingsRow(
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.star),
              title: AppStrings.t(AppStringKeys.supporterReviewAppGallery),
              onTap: () => _review(context),
            ),
            SettingsRow(
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.comments),
              title: AppStrings.t(AppStringKeys.aboutReportProblem),
              subtitle: 'GitHub',
              onTap: () =>
                  openLink(context, 'https://github.com/iebb/mithka/issues'),
            ),
            SettingsRow(
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.paperPlane),
              title: AppStrings.t(AppStringKeys.aboutTelegramChannel),
              onTap: () => openLink(context, 'https://t.me/mithka'),
            ),
          ],
        ),
      ],
    ),
  );
}
