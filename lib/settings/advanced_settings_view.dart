import 'dart:async';
import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../config/build_flags.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'network_proxy/bot_api_endpoint_view.dart';
import 'network_proxy/rich_message_relay_config.dart';
import 'network_proxy/rich_message_relay_view.dart';
import 'network_proxy/transfer_boost_config.dart';
import 'network_proxy/transfer_boost_view.dart';
import 'privacy_security/kept_messages_settings_view.dart';

class AdvancedSettingsView extends StatefulWidget {
  const AdvancedSettingsView({super.key});

  @override
  State<AdvancedSettingsView> createState() => _AdvancedSettingsViewState();
}

class _AdvancedSettingsViewState extends State<AdvancedSettingsView> {
  bool _relayConfigured = false;
  bool _transferBoostEnabled = false;
  String _botApiEndpoint = 'https://api.telegram.org';

  @override
  void initState() {
    super.initState();
    _refreshRelayStatus();
    _refreshTransferBoostStatus();
    _refreshBotApiEndpoint();
  }

  Future<void> _refreshRelayStatus() async {
    final configured = await RichMessageRelayConfig.isConfigured();
    if (mounted) setState(() => _relayConfigured = configured);
  }

  Future<void> _openRelaySettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const RichMessageRelayView()),
    );
    await _refreshRelayStatus();
  }

  Future<void> _refreshTransferBoostStatus() async {
    final config = await TransferBoostConfig.load();
    if (mounted) setState(() => _transferBoostEnabled = config.enabled);
  }

  Future<void> _openTransferBoostSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const TransferBoostView()));
    await _refreshTransferBoostStatus();
  }

  Future<void> _refreshBotApiEndpoint() async {
    try {
      final endpoint = await TdClient.shared.configuredBotApiEndpoint();
      if (mounted) setState(() => _botApiEndpoint = endpoint.toString());
    } on Object {
      // Keep the public default if a detached account transport is closing.
    }
  }

  Future<void> _openBotApiEndpointSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const BotApiEndpointView()));
    await _refreshBotApiEndpoint();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: AppStringKeys.advancedTitle,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsSection(
            titleKey: AppStringKeys.advancedInput,
            rows: [
              SettingsRow(
                title: AppStringKeys.richTextRelayBotTitle,
                value:
                    (_relayConfigured
                            ? AppStringKeys.richTextRelayBotConfigured
                            : AppStringKeys.richTextRelayBotNotConfigured)
                        .l10n(context),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.key),
                onTap: _openRelaySettings,
              ),
            ],
          ),
          SettingsSection(
            titleKey: AppStringKeys.advancedNetwork,
            rows: [
              SettingsRow(
                title: AppStringKeys.loginBotApiEndpoint,
                value: _botApiEndpoint,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.server),
                onTap: _openBotApiEndpointSettings,
              ),
              SettingsRow(
                title: AppStringKeys.transferBoostTitle,
                value:
                    (_transferBoostEnabled
                            ? AppStringKeys.transferBoostEnabled
                            : AppStringKeys.transferBoostDisabled)
                        .l10n(context),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.arrowsUpDown,
                ),
                onTap: _openTransferBoostSettings,
              ),
            ],
          ),
          // The kept-message surface (mirror, ghost mode, local premium)
          // lives as a second-level page: the compile-time gate keeps the
          // row — and every screen behind it — out of non-opted builds.
          if (allowTelegramTosViolations) ...[
            const SizedBox(height: AppSpacing.section),
            SettingsCard.rows(
              rows: [
                SettingsRow(
                  key: const ValueKey('kept-features'),
                  title: AppStringKeys.keptSettingsTitle.l10n(context),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.wandMagicSparkles,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const KeptMessagesSettingsView(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
