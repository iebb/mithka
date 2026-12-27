import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../l10n/app_locale_controller.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

class AppLanguageSettingsView extends StatelessWidget {
  const AppLanguageSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppLocaleController>();
    const options = AppLocaleController.options;
    return SettingsPageScaffold(
      title: AppStringKeys.languageMithkaLanguage.l10n(context),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsCard.rows(
            dividerInset: AppMetric.settingsTextDividerInset,
            rows: [
              SettingsChoiceRow(
                title: AppStringKeys.appLocaleFollowSystem.l10n(context),
                selected: controller.followsSystem,
                onTap: () => controller.locale = null,
              ),
              for (final option in options)
                SettingsChoiceRow(
                  title: AppStrings.t(option.label),
                  selected:
                      !controller.followsSystem &&
                      AppLocaleController.labelFor(controller.locale!) ==
                          AppStrings.t(option.label),
                  onTap: () => controller.locale = option.locale,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
