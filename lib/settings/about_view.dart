//
//  about_view.dart
//
//  关于 — app identity (mark, name, version) plus tappable links
//  that resolve through the shared link handler.
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app/app_version.dart';
import '../app/telemetry_config.dart';
import '../chat/links_search/link_handler.dart';
import '../components/app_icons.dart';
import '../components/brand_mark.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../theme/app_theme.dart';
import '../update/background_update.dart';
import '../update/update_checker.dart';
import 'datacenter_status_view.dart';
import 'developer_mode_controller.dart';
import 'feedback_report_view.dart';

class AboutView extends StatefulWidget {
  const AboutView({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<AboutView> createState() => _AboutViewState();
}

class _AboutViewState extends State<AboutView> {
  static const _channelUrl = 'https://t.me/mithka';
  static const _githubUrl = 'https://github.com/iebb/mithka';
  late final Future<AppVersion> _versionFuture = AppVersion.load();
  int _versionTapCount = 0;
  DateTime? _lastVersionTapAt;
  bool _checking = false;
  UpdateCheckOutcome? _updateOutcome;

  /// Whether the update check also follows pre-release builds. Read from the
  /// same preference the checker consults, so the row always shows the value
  /// the next check will use.
  bool _includePrereleases = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadUpdatePreferences());
  }

  Future<void> _loadUpdatePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _includePrereleases =
          prefs.getBool(UpdateChecker.includePrereleasesKey) ?? false;
    });
  }

  Future<void> _setIncludePrereleases(bool value) async {
    setState(() {
      _includePrereleases = value;
      _updateOutcome = null;
    });
    await UpdateChecker.channelChanged();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(UpdateChecker.includePrereleasesKey, value);
  }

  /// Trailing text on the update row: the last outcome, or nothing yet.
  String _updateStatusLabel() {
    if (_checking) return AppStrings.t(AppStringKeys.aboutCheckingForUpdates);
    return switch (_updateOutcome) {
      null => '',
      UpdateCheckOutcome.upToDate => AppStrings.t(AppStringKeys.aboutUpToDate),
      UpdateCheckOutcome.unavailable => AppStrings.t(
        AppStringKeys.aboutUpdateCheckFailed,
      ),
      UpdateCheckOutcome.updateAvailable => '',
    };
  }

  Widget _updateRow() {
    final job = UpdateChecker.download;
    final ready = job.phase == UpdatePhase.ready;
    final status = switch (job.phase) {
      UpdatePhase.idle => _updateStatusLabel(),
      UpdatePhase.downloading =>
        job.retry > 0
            ? AppStrings.t(AppStringKeys.updateDownloadRetrying, {
                'value1': '${job.retry}',
              })
            : job.percent == null
            ? AppStrings.t(AppStringKeys.updateStageDownloading)
            : '${job.percent}%',
      UpdatePhase.verifying => AppStrings.t(AppStringKeys.updateStageVerifying),
      UpdatePhase.extracting => AppStrings.t(
        AppStringKeys.updateStageExtracting,
      ),
      UpdatePhase.ready => job.version,
      UpdatePhase.installing => AppStrings.t(AppStringKeys.updateStageStaging),
      UpdatePhase.failed => AppStrings.t(AppStringKeys.aboutUpdateCheckFailed),
    };
    return SettingsRow(
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.download),
      title: ready
          ? UpdateChecker.installLabel
          : job.canCancel
          ? AppStrings.t(AppStringKeys.updateDownloadingTitle)
          : AppStrings.t(AppStringKeys.aboutCheckForUpdates),
      subtitle: job.canCancel ? status : null,
      value: job.canCancel ? AppStrings.t(AppStringKeys.confirmCancel) : status,
      showChevron: !job.canCancel,
      onTap: ready
          ? () => unawaited(job.install(context))
          : job.canCancel
          ? () => unawaited(job.cancel())
          : _checking || !job.canStart
          ? null
          : () => unawaited(_checkForUpdates()),
    );
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _checking = true;
      _updateOutcome = null;
    });
    final outcome = await UpdateChecker.checkNow(context);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _updateOutcome = outcome;
    });
  }

  Future<void> _handleVersionTap() async {
    final now = DateTime.now();
    final previous = _lastVersionTapAt;
    _lastVersionTapAt = now;
    if (previous == null ||
        now.difference(previous) > const Duration(seconds: 3)) {
      _versionTapCount = 0;
    }
    _versionTapCount += 1;
    if (_versionTapCount < 20) return;
    _versionTapCount = 0;
    final developer = context.read<DeveloperModeController>();
    if (developer.unlocked) return;
    await developer.unlock();
    if (!mounted) return;
    showToast(context, AppStringKeys.developerModeUnlocked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.aboutTitle),
      showBackButton: widget.showBackButton,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          Center(
            child: Column(
              children: [
                // No tile behind the mark: it is the identity, drawn large
                // on its own instead of framed in a rounded box. The painter
                // hugs the glyph, so the name sits a token's gap below the ink
                // rather than below an empty canvas margin.
                const BrandMark(size: 84),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Mithka',
                  style: TextStyle(
                    fontSize: AppTextSize.display,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => unawaited(_handleVersionTap()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.xs,
                    ),
                    child: FutureBuilder<AppVersion>(
                      future: _versionFuture,
                      builder: (context, snapshot) {
                        final version = snapshot.data?.display ?? '...';
                        return Text(
                          AppStrings.t(AppStringKeys.aboutVersion, {
                            'value1': version,
                          }),
                          key: const ValueKey('about-version'),
                          style: TextStyle(
                            fontSize: AppTextSize.footnote,
                            color: c.textSecondary,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          SettingsCard.rows(
            rows: [
              if (UpdateChecker.supportsManualCheck) ...[
                // The pre-release opt-in sits directly above the check row:
                // it decides what that row (and the launch check) may find.
                SettingsRow(
                  key: const ValueKey('about-update-prereleases'),
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.droplet,
                  ),
                  title: AppStrings.t(AppStringKeys.aboutUpdatePrereleases),
                  subtitle: AppStrings.t(
                    AppStringKeys.aboutUpdatePrereleasesDetail,
                  ),
                  showChevron: false,
                  trailing: AppCheckbox(
                    value: _includePrereleases,
                    onChanged: (value) =>
                        unawaited(_setIncludePrereleases(value)),
                  ),
                  onTap: () =>
                      unawaited(_setIncludePrereleases(!_includePrereleases)),
                ),
                ListenableBuilder(
                  listenable: UpdateChecker.download,
                  builder: (context, _) => _updateRow(),
                ),
              ],
              if (sentryEnabled) ...[
                SettingsRow(
                  leading: const SettingsLeadingIcon(
                    icon: HeroAppIcons.comments,
                  ),
                  title: AppStrings.t(AppStringKeys.aboutReportProblem),
                  subtitle: AppStrings.t(
                    AppStringKeys.aboutReportProblemDetail,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      settings: const RouteSettings(name: '/settings/feedback'),
                      builder: (_) => const FeedbackReportView(),
                    ),
                  ),
                ),
              ],
              SettingsRow(
                key: const ValueKey('about-datacenter-status'),
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.server),
                title: AppStrings.t(AppStringKeys.datacenterStatus),
                subtitle: AppStrings.t(AppStringKeys.datacenterStatusDetail),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    settings: const RouteSettings(
                      name: '/settings/datacenter-status',
                    ),
                    builder: (_) => const DatacenterStatusView(),
                  ),
                ),
              ),
              SettingsRow(
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.paperPlane,
                ),
                title: AppStrings.t(AppStringKeys.aboutTelegramChannel),
                onTap: () => openLink(context, _channelUrl),
              ),
              SettingsRow(
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.code),
                title: 'GitHub',
                onTap: () => openLink(context, _githubUrl),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
