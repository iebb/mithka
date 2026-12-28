import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../components/app_icons.dart';
import '../../components/ui_components.dart';
import '../../config/build_flags.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_controller.dart';
import 'blocked_user_service.dart';
import 'country_message_filter.dart';
import 'country_message_filter_view.dart';
import 'filter_rule_pack_store.dart';
import 'filter_rule_packs_view.dart';
import 'hidden_sender_store.dart';
import 'hidden_senders_view.dart';
import 'keyword_blocker_view.dart';
import 'message_filter_settings.dart';

class BlockingSettingsView extends StatelessWidget {
  const BlockingSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final country = CountryMessageFilter.shared;
    return SettingsPageScaffold(
      title: AppStringKeys.settingsContentFilters.l10n(context),
      onBack: () => Navigator.of(context).pop(),
      child: ListenableBuilder(
        listenable: country,
        builder: (context, _) => SettingsListView(
          children: [
            _card(context, [
              SettingsSwitchRow(
                title: AppStringKeys.appearanceHideBlockedUserMessages,
                value: theme.hideBlockedUserMessages,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.eyeSlash),
                onChanged: (value) {
                  theme.hideBlockedUserMessages = value;
                  BlockedUserService.shared.enabled = value;
                  if (value) {
                    BlockedUserService.shared.loadBlockedUsers();
                  }
                },
              ),
              SettingsRow(
                title: AppStringKeys.keywordBlockerTitle,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.ban),
                onTap: () => Navigator.of(context).push(
                  AppPageRoute<void>(
                    pageBuilder: (_, _, _) => const KeywordBlockerView(),
                  ),
                ),
              ),
              if (allowTelegramTosViolations)
                ListenableBuilder(
                  listenable: FilterRulePackStore.shared,
                  builder: (context, _) {
                    final count = FilterRulePackStore.shared.enabledCount;
                    return SettingsRow(
                      title: AppStringKeys.filterRulePacksTitle,
                      value: count == 0
                          ? ''
                          : AppStrings.t(
                              AppStringKeys.filterRulePacksEnabledCount,
                              {'value1': count},
                            ),
                      leading: const SettingsLeadingIcon(
                        icon: HeroAppIcons.filter,
                      ),
                      onTap: () => Navigator.of(context).push(
                        AppPageRoute<void>(
                          pageBuilder: (_, _, _) => const FilterRulePacksView(),
                        ),
                      ),
                    );
                  },
                ),
              ListenableBuilder(
                listenable: HiddenSenderStore.shared,
                builder: (context, _) {
                  final count = HiddenSenderStore.shared.entries.length;
                  return SettingsRow(
                    key: const ValueKey('content-filters-hidden-members'),
                    title: AppStringKeys.hiddenSendersTitle,
                    value: count == 0 ? '' : '$count',
                    leading: const SettingsLeadingIcon(
                      icon: HeroAppIcons.users,
                    ),
                    onTap: () => Navigator.of(context).push(
                      AppPageRoute<void>(
                        pageBuilder: (_, _, _) => const HiddenSendersView(),
                      ),
                    ),
                  );
                },
              ),
            ]),
            if (allowTelegramTosViolations)
              ListenableBuilder(
                listenable: MessageFilterSettings.shared,
                builder: (context, _) {
                  final filters = MessageFilterSettings.shared;
                  return SettingsSection(
                    titleKey: AppStringKeys.messageFilterSection,
                    dividerInset: AppMetric.settingsTextDividerInset,
                    rows: [
                      SettingsSwitchRow(
                        title: AppStringKeys.messageFilterShowFiltered,
                        subtitle: AppStringKeys.messageFilterShowFilteredHint,
                        value: filters.showFilteredMessages,
                        onChanged: filters.setShowFilteredMessages,
                      ),
                      SettingsSwitchRow(
                        title: AppStringKeys.messageFilterExemptPrivate,
                        subtitle: AppStringKeys.messageFilterExemptPrivateHint,
                        value: filters.exemptPrivateChats,
                        onChanged: filters.setExemptPrivateChats,
                      ),
                      SettingsSwitchRow(
                        title: AppStringKeys.messageFilterExemptManaged,
                        subtitle: AppStringKeys.messageFilterExemptManagedHint,
                        value: filters.exemptManagedChats,
                        onChanged: filters.setExemptManagedChats,
                      ),
                    ],
                  );
                },
              ),
            if (!allowTelegramTosViolations)
              const SizedBox(height: AppSpacing.xl),
            if (allowTelegramTosViolations)
              SettingsSection(
                titleKey: AppStringKeys.blockingCountry,
                rows: [_countryRow(context, country)],
              )
            else
              SettingsCard.rows(rows: [_countryRow(context, country)]),
            const SettingsNote(text: AppStringKeys.blockingCountryDescription),
            if (country.selectedCountries.isNotEmpty)
              SettingsSection(
                titleKey: AppStringKeys.blockingExemptions,
                dividerInset: AppMetric.settingsTextDividerInset,
                rows: [
                  SettingsSwitchRow(
                    title: AppStringKeys.blockingExemptCommonPrivateGroup,
                    value: country.exemptCommonPrivateGroup,
                    onChanged: country.setExemptCommonPrivateGroup,
                  ),
                  SettingsSwitchRow(
                    title: AppStringKeys.blockingExemptThreeCommonGroups,
                    value: country.exemptThreeCommonGroups,
                    onChanged: country.setExemptThreeCommonGroups,
                  ),
                  SettingsSwitchRow(
                    title: AppStringKeys.blockingExemptPlainText,
                    value: country.exemptPlainText,
                    onChanged: country.setExemptPlainText,
                  ),
                  SettingsSwitchRow(
                    title: AppStringKeys.blockingExemptNonDefaultAvatar,
                    value: country.exemptNonDefaultAvatar,
                    onChanged: country.setExemptNonDefaultAvatar,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _countryRow(BuildContext context, CountryMessageFilter country) =>
      SettingsRow(
        title: AppStringKeys.blockingCountry,
        value: country.selectedCountries.isEmpty
            ? AppStringKeys.blockingCountryOff
            : AppStrings.t(AppStringKeys.blockingCountrySelected, {
                'value1': country.selectedCountries.length,
              }),
        leading: const SettingsLeadingIcon(icon: HeroAppIcons.globe),
        onTap: () => Navigator.of(context).push(
          AppPageRoute<void>(
            pageBuilder: (_, _, _) => const CountryMessageFilterView(),
          ),
        ),
      );

  Widget _card(BuildContext context, List<Widget> children) =>
      SettingsCard.rows(rows: children);
}
