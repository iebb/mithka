//
//  push_service_section.dart
//
//  The Android push transport picker on the notification settings screen:
//  in-app keep-alive, Google FCM, UnifiedPush and microG, plus the UnifiedPush
//  gateway and the resident-notification switch.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../notifications/auto_start_permission.dart';
import '../notifications/battery_optimization.dart';
import '../notifications/push_device_registrar.dart';
import '../notifications/push_service_settings.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'profile_account/edit_field_view.dart';

class PushServiceSection extends StatefulWidget {
  const PushServiceSection({super.key});

  @override
  State<PushServiceSection> createState() => _PushServiceSectionState();
}

class _PushServiceSectionState extends State<PushServiceSection>
    with WidgetsBindingObserver {
  final PushServiceSettings _settings = PushServiceSettings.shared;
  final PushServiceStatus _status = PushServiceStatus.shared;
  final BatteryOptimizationStatus _battery = BatteryOptimizationStatus.shared;
  final AutoStartPermission _autoStart = AutoStartPermission.shared;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_changed);
    _status.addListener(_changed);
    _battery.addListener(_changed);
    _autoStart.addListener(_changed);
    unawaited(_settings.ensureInitialized());
    unawaited(_battery.refresh());
    unawaited(_autoStart.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_changed);
    _status.removeListener(_changed);
    _battery.removeListener(_changed);
    _autoStart.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from a vendor's autostart or battery settings page resumes
    // the app; the cached state from before the visit may now be stale.
    if (state == AppLifecycleState.resumed) {
      unawaited(_battery.refresh());
      unawaited(_autoStart.refresh());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String _label(PushServiceKind kind) => AppStrings.t(kind.l10nKey);

  String _description(PushServiceKind kind) => AppStrings.t(switch (kind) {
    PushServiceKind.inApp => 'pushServiceInAppDescription',
    PushServiceKind.fcm => 'pushServiceFcmDescription',
    PushServiceKind.unifiedPush => 'pushServiceUnifiedDescription',
    PushServiceKind.microG => 'pushServiceMicroGDescription',
  });

  String get _statusText {
    if (_status.error == 'no_distributor' ||
        _status.error == 'unified_unavailable') {
      return AppStrings.t('pushServiceStatusNoDistributor');
    }
    if (_status.error == 'fcm_unavailable' ||
        _status.error == 'registration_failed' ||
        _status.error == 'notifications_disabled') {
      return AppStrings.t('pushServiceStatusUnavailable');
    }
    if (_settings.kind == PushServiceKind.inApp) {
      return AppStrings.t('pushServiceStatusActive');
    }
    if (_status.registered) {
      return AppStrings.t('pushServiceStatusActive');
    }
    if (_status.keepAlive) {
      return AppStrings.t('pushServiceStatusFallback');
    }
    return AppStrings.t('pushServiceStatusRegistering');
  }

  bool get _hasError => _status.error != null;

  Future<void> _retry() async {
    await PushDeviceRegistrar.shared.retry();
  }

  Future<void> _pickKind() async {
    final selected = await showAppModalSheet<PushServiceKind>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        child: SettingsCard(
          children: [
            for (final kind in availablePushServiceKinds())
              SettingsRow(
                key: ValueKey('mithka-push-kind-${kind.name}'),
                title: _label(kind),
                subtitle: _description(kind),
                subtitleMaxLines: null,
                leading: SettingsLeadingIcon(
                  icon: switch (kind) {
                    PushServiceKind.inApp => HeroAppIcons.towerBroadcast,
                    PushServiceKind.fcm => HeroAppIcons.cloud,
                    PushServiceKind.unifiedPush => HeroAppIcons.paperPlane,
                    PushServiceKind.microG => HeroAppIcons.server,
                  },
                ),
                trailing: kind == _settings.kind
                    ? AppIcon(
                        HeroAppIcons.check,
                        size: AppIconSize.md,
                        color: AppTheme.brand,
                      )
                    : null,
                showChevron: false,
                onTap: () => Navigator.of(sheetContext).pop(kind),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == _settings.kind) return;
    await _settings.setKind(selected);
  }

  Future<void> _editGateway() async {
    final value = await Navigator.of(context).push<String>(
      AppPageRoute<String>(
        pageBuilder: (_, _, _) => EditFieldView(
          title: AppStrings.t('pushServiceGateway'),
          initial: _settings.gatewayDisplay,
          keyboardType: TextInputType.url,
        ),
      ),
    );
    if (value == null) return;
    await _settings.setGateway(value);
  }

  @override
  Widget build(BuildContext context) {
    final kind = _settings.kind;
    return Column(
      key: const ValueKey('mithka-push-service-section'),
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsSection(
          titleKey: 'pushServiceTitle',
          rows: [
            SettingsRow(
              key: const ValueKey('mithka-push-service-mode'),
              title: AppStrings.t('pushServiceMode'),
              value: _label(kind),
              leading: const SettingsLeadingIcon(
                icon: HeroAppIcons.towerBroadcast,
              ),
              onTap: _pickKind,
            ),
            // Doze and the OEM battery savers stop the socket no matter how
            // the service is declared; the per-app exemption is the only lever
            // the app has, so it sits where the transport is chosen.
            if (_battery.exempt != null)
              SettingsRow(
                key: const ValueKey('mithka-push-battery-optimization'),
                title: AppStrings.t('pushServiceBattery'),
                value: AppStrings.t(
                  _battery.exempt!
                      ? 'pushServiceBatteryExempt'
                      : 'pushServiceBatteryRestricted',
                ),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.battery),
                onTap: () => unawaited(_battery.request()),
              ),
            if (kind == PushServiceKind.inApp)
              SettingsSwitchRow(
                key: const ValueKey('mithka-push-resident-notification'),
                title: AppStrings.t('pushServiceResident'),
                value: _settings.residentNotification,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.bell),
                onChanged: (value) =>
                    unawaited(_settings.setResidentNotification(value)),
              ),
            if (kind == PushServiceKind.unifiedPush) ...[
              SettingsRow(
                key: const ValueKey('mithka-push-gateway'),
                title: AppStrings.t('pushServiceGateway'),
                value: _settings.gatewayDisplay,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.link),
                onTap: _editGateway,
              ),
              SettingsRow(
                key: const ValueKey('mithka-push-distributor'),
                title: AppStrings.t('pushServiceDistributor'),
                value:
                    _status.distributor ??
                    AppStrings.t('pushServiceDistributorUnset'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.server),
                showChevron: false,
              ),
            ],
            SettingsRow(
              key: const ValueKey('mithka-push-service-status'),
              title: AppStrings.t('pushServiceStatus'),
              value: _statusText,
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.circleInfo),
              showChevron: false,
            ),
            if (_hasError)
              SettingsRow(
                key: const ValueKey('mithka-push-service-retry'),
                title: AppStrings.t('pushServiceRetry'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.arrowsRotate,
                ),
                showChevron: false,
                onTap: () => unawaited(_retry()),
              ),
          ],
        ),
        SettingsNote(text: AppStrings.t('pushServiceRestartNote')),
        // The vendor autostart switch: without it the system may refuse to
        // restart the process after the task is swiped away.
        if (_autoStart.shouldOffer) ...[
          const SizedBox(height: AppSpacing.md),
          SettingsSection(
            titleKey: 'pushAutoStartSection',
            rows: [
              SettingsRow(
                key: const ValueKey('push-auto-start'),
                title: AppStrings.t('pushAutoStartTitle'),
                // Only a readable state can claim "not allowed"; on a ROM
                // that cannot report it the row is just a pointer.
                value: _autoStart.granted == false
                    ? AppStrings.t('pushAutoStartValue')
                    : '',
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.flash),
                onTap: () => unawaited(_autoStart.request()),
              ),
            ],
          ),
          SettingsNote(text: AppStrings.t('pushAutoStartNote')),
        ],
      ],
    );
  }
}
