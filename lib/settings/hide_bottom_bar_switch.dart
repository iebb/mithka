import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/theme_controller.dart';

class HideBottomBarSwitch extends StatelessWidget {
  const HideBottomBarSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return SettingsSwitchRow(
      key: const ValueKey('settings-hide-bottom-bar'),
      title: AppStringKeys.featureHideBottomBar,
      subtitle: AppStringKeys.featureHideBottomBarHint,
      value: theme.hideBottomBar,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.eyeSlash),
      onChanged: (value) => theme.hideBottomBar = value,
    );
  }
}
