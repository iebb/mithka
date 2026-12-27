//
//  filter_rule_packs_view.dart
//
//  Settings page for the built-in ad filter: per-category rule packs served
//  from the metadata channel, grouped into two editions — targeted packs
//  shown first and broad packs after. One master button downloads every pack
//  at once and later updates them; until a pack's rule file is cached its
//  switch is disabled (fail-closed). Once cached, toggling is instant and
//  offline — no download, no spinner — and the switch row stays mounted
//  through every state change so AppSwitch's animation runs on the same
//  element. Manual keywords live in KeywordBlockerView and stay separate
//  from these packs.
//

import 'dart:async';
import 'package:flutter/material.dart';
import '../../components/app_icons.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../config/build_flags.dart';
import '../../l10n/app_localizations.dart';
import '../../media/media_metadata.dart';
import '../../theme/app_theme.dart';
import 'filter_rule_channel_source.dart';
import 'filter_rule_pack_store.dart';

class FilterRulePacksView extends StatefulWidget {
  const FilterRulePacksView({super.key, @visibleForTesting this.storeOverride});

  /// Test-only store injection; production reads the shared singleton.
  final FilterRulePackStore? storeOverride;

  @override
  State<FilterRulePacksView> createState() => _FilterRulePacksViewState();
}

class _FilterRulePacksViewState extends State<FilterRulePacksView> {
  late final FilterRulePackStore _store =
      widget.storeOverride ?? FilterRulePackStore.shared;

  @override
  void initState() {
    super.initState();
    if (!allowTelegramTosViolations) return;
    _store.addListener(_onChanged);
    if (!_store.catalogLoaded) {
      unawaited(_store.loadCatalog());
    }
  }

  @override
  void dispose() {
    if (allowTelegramTosViolations) {
      _store.removeListener(_onChanged);
    }
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// The master button: download fetches every pack and update re-fetches
  /// the catalog. Each tap tries the live channel catalog first and falls
  /// back to the cached catalog only when the channel is unreachable, so an
  /// offline start or download behaves the same way. The store reports
  /// progress and disables the button while in flight.
  Future<void> _downloadAll() async {
    if (_store.downloadingAll) return;
    final ok = await _store.downloadAllPacks(
      // Always try the live catalog first for a user-initiated download.
      forceRefresh: true,
    );
    if (!ok && mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.filterRulePackDownloadFailed),
      );
    }
  }

  Future<void> _toggle(FilterRulePack pack, bool value) async {
    // Instant in both directions: the store toggles from its in-memory rule
    // cache, never the network. A failed enable (pack not downloaded) leaves
    // the switch off; the row is disabled in that state anyway.
    final ok = await _store.setPackEnabled(pack.id, value);
    if (!ok && mounted) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.filterRulePackDownloadFailed),
      );
    }
  }

  String _meta(FilterRulePack pack) =>
      AppStrings.t(AppStringKeys.filterRulePackMeta, {
        'value1': pack.count,
        'value2': _riskLabel(pack.riskCode ?? pack.risk),
        'value3': formatMediaByteSize(pack.sizeBytes ?? 0),
      });

  /// The catalog ships a risk CODE; the label is localized here. An unknown
  /// code falls back to the raw string instead of rendering a bare key.
  String _riskLabel(String risk) => switch (risk) {
    'low' => AppStrings.t(AppStringKeys.filterRuleRiskLow),
    'medium' => AppStrings.t(AppStringKeys.filterRuleRiskMedium),
    'high' => AppStrings.t(AppStringKeys.filterRuleRiskHigh),
    _ => risk,
  };

  @override
  Widget build(BuildContext context) {
    if (!allowTelegramTosViolations) return const SizedBox.shrink();
    final targeted = _store.packs.where((p) => p.isTargeted).toList();
    final broad = _store.packs.where((p) => !p.isTargeted).toList();
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.filterRulePacksTitle),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          _downloadCard(),
          const SizedBox(height: AppSpacing.lg),
          if (!_store.catalogLoaded)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.xxl),
              child: Center(child: AppActivityIndicator(size: 24)),
            )
          else if (_store.packs.isEmpty)
            SettingsNote(
              text: _store.hasCatalogError
                  ? AppStringKeys.filterRulePacksLoadFailed
                  : AppStringKeys.filterRulePacksEmpty,
            )
          else ...[
            if (targeted.isNotEmpty)
              _editionSection(AppStringKeys.filterRulePacksTargeted, targeted),
            if (targeted.isNotEmpty && broad.isNotEmpty)
              const SizedBox(height: AppSpacing.lg),
            if (broad.isNotEmpty)
              _editionSection(AppStringKeys.filterRulePacksBroad, broad),
            const SettingsNote(text: AppStringKeys.filterRulePacksDescription),
          ],
        ],
      ),
    );
  }

  Widget _downloadCard() {
    final busy = _store.downloadingAll;
    final ready = _store.catalogLoaded && _store.packs.isNotEmpty;
    final update = _store.allPacksDownloaded;
    return SettingsCard.rows(
      rows: [
        SettingsRow(
          title: update
              ? AppStringKeys.filterRulePacksUpdate
              : AppStringKeys.filterRulePacksDownload,
          leading: SettingsLeadingIcon(
            icon: update ? HeroAppIcons.arrowsRotate : HeroAppIcons.download,
          ),
          showChevron: false,
          onTap: busy || !ready ? null : _downloadAll,
          trailing: busy
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: _store.downloadProgress,
                  ),
                )
              : null,
        ),
      ],
    );
  }

  Widget _editionSection(String titleKey, List<FilterRulePack> packs) {
    return SettingsSection(
      titleKey: titleKey,
      rows: [for (final pack in packs) _packRow(pack)],
    );
  }

  Widget _packRow(FilterRulePack pack) {
    // The switch row is ALWAYS mounted — disabled before download, enabled
    // after — so AppSwitch's 160ms easeOut animation runs on the same
    // element. A disabled switch is `enabled: false`, never a swapped widget.
    return SettingsSwitchRow(
      key: ValueKey('filter-pack-${pack.id}'),
      title: pack.name,
      subtitle: _meta(pack),
      value: _store.isEnabled(pack.id),
      enabled: _store.isSwitchEnabled(pack.id),
      onChanged: (value) => _toggle(pack, value),
    );
  }
}
