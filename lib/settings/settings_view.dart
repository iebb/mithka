//
//  settings_view.dart
//
//  Settings are ordered by the task the user wants to complete. Telegram
//  account controls and Mithka preferences keep direct, distinct destinations
//  without making their implementation owner the top-level navigation.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mithka/settings/appearance/appearance_view.dart';
import 'package:provider/provider.dart';

import '../app/adaptive_split_layout.dart';
import '../app/app_version.dart';
import '../app/ipad_window_chrome.dart';
import '../app/top_corner_cluster.dart';
import '../auth/account_backup_service.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../auth/log_out_confirmation.dart';
import '../chat/stickers/chat_sticker_packs_view.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/settings_window_chrome.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/ohos_support.dart';
import '../pro/mithka_pro_service.dart';
import '../pro/mithka_pro_view.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'about_view.dart';
import 'advanced_settings_view.dart';
import 'ai_translation/ai_settings_view.dart';
import 'ai_translation/translation_settings_view.dart';
import 'chat_folder_management_view.dart';
import 'desktop_hotkey_settings_view.dart';
import 'developer_mode_controller.dart';
import 'developer_settings_view.dart';
import 'downloads_storage/storage_usage_view.dart';
import 'feature_settings_view.dart';
import 'general_settings_view.dart';
import 'language_settings_view.dart';
import 'network_proxy/proxy_view.dart';
import 'notification_settings_view.dart';
import 'ohos_support_view.dart';
import 'privacy_security/blocking_settings_view.dart';
import 'privacy_security/privacy_detail_views.dart';
import 'privacy_security/privacy_security_view.dart';
import 'profile_account/account_backup_gateway.dart';
import 'profile_account/account_backup_view.dart';
import 'settings_search_index.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    this.focusSearch = false,
    this.showBackButton = true,
    this.allowSessionLifecycleActions = true,
    this.initialCategoryId,
  });

  /// Used by Telegram's `settingsSectionSearch` internal link.
  final bool focusSearch;

  /// Hides only the root Settings back affordance when Settings owns a native
  /// desktop window. Detail pages keep their local back navigation.
  final bool showBackButton;

  /// Account-slot backup/restore and logout own TDLib database lifecycle.
  /// Independent desktop engine windows must disable them and use the primary
  /// engine's query/update proxy for all remaining live settings.
  final bool allowSessionLifecycleActions;

  /// Optional initial category for native desktop shortcuts such as the
  /// system app menu's Appearance action. Unknown IDs fall back to General.
  final String? initialCategoryId;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final Future<AppVersion> _versionFuture = AppVersion.load();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  late String _selectedCategoryId;
  bool _backupAvailable = !isOhosTarget;

  Future<void> _checkDeviceBackup() async {
    final available = await AccountBackupService.shared.isLocalStorageSupported;
    if (mounted && available) setState(() => _backupAvailable = true);
  }

  /// The destination shown in the detail pane, once one has been chosen.
  ///
  /// Null means the category was selected but none of its children yet, which
  /// only happens for a category the user just expanded.
  String? _selectedDestinationId;

  /// Categories expanded in the sidebar. The selected one is always open.
  final Set<String> _expandedCategoryIds = <String>{};

  @override
  void initState() {
    super.initState();
    if (isOhosTarget && widget.allowSessionLifecycleActions) {
      unawaited(_checkDeviceBackup());
    }
    final initialCategoryId = widget.initialCategoryId;
    // Support Us sits first in the sidebar but is not a settings page, so the
    // first real category opens by default.
    _selectedCategoryId =
        _settingsCategoryDefinitions.any(
          (category) => category.id == initialCategoryId,
        )
        ? initialCategoryId!
        : 'notifications';
    _expandedCategoryIds.add(_selectedCategoryId);
    _searchController.addListener(_searchChanged);
    if (widget.focusSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_searchChanged)
      ..dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _searchChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final destinations = _destinations(context)
      ..sort((a, b) {
        final groupOrder = a.group.compareTo(b.group);
        return groupOrder != 0 ? groupOrder : a.order.compareTo(b.order);
      });
    final query = _searchController.text.trim().toLowerCase();
    final hits = query.isEmpty
        ? const <_SearchHit>[]
        : _searchHits(context, destinations, query);
    // The detail pane and selection logic still navigate by page; derive the
    // unique destinations from the hits, keeping their relevance order.
    final matches = <_SettingsDestination>[];
    for (final hit in hits) {
      if (!matches.contains(hit.destination)) matches.add(hit.destination);
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        if (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.iOS)
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
              _searchFocusNode.requestFocus
        else
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _searchFocusNode.requestFocus,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final useSplit = size.isFinite && usesAdaptiveSplitLayout(size);
          if (useSplit) {
            return _splitSettings(
              context,
              destinations: destinations,
              query: query,
              matches: matches,
              hits: hits,
            );
          }
          return _compactSettings(
            context,
            destinations: destinations,
            query: query,
            matches: matches,
            hits: hits,
          );
        },
      ),
    );
  }

  /// The window has no title bar to drag, so its own headers carry the drag
  /// and the double-click that maximizes.
  Widget _windowDragRegion(Widget child) =>
      settingsWindowDragRegion(context, child);

  Widget _compactSettings(
    BuildContext context, {
    required List<_SettingsDestination> destinations,
    required String query,
    required List<_SettingsDestination> matches,
    required List<_SearchHit> hits,
  }) {
    return SettingsPageScaffold(
      key: const ValueKey('settings-compact-layout'),
      title: AppStrings.t(AppStringKeys.profileSettings),
      showBackButton: widget.showBackButton,
      onBack: () => Navigator.of(context).pop(),
      child: Column(
        children: [
          _searchField(context),
          Expanded(
            child: query.isEmpty
                ? _settingsList(context, destinations)
                : _searchResults(context, hits),
          ),
        ],
      ),
    );
  }

  Widget _splitSettings(
    BuildContext context, {
    required List<_SettingsDestination> destinations,
    required String query,
    required List<_SettingsDestination> matches,
    required List<_SearchHit> hits,
  }) {
    final c = context.colors;
    final categories = _settingsCategories(destinations);
    final selected = categories.firstWhere(
      (category) => category.id == _selectedCategoryId,
      orElse: () => categories.first,
    );
    final sidebarWidth = MediaQuery.sizeOf(context).width >= 1180
        ? 312.0
        : 280.0;
    // The category column is the primary navigation, so its surface carries a
    // visible accent wash instead of the faint one that let the detail pane's
    // white cards outweigh it.
    final sidebarColor = Color.alphaBlend(
      c.linkBlue.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? 0.10 : 0.08,
      ),
      c.panelBackground,
    );

    return Scaffold(
      key: const ValueKey('settings-split-layout'),
      backgroundColor: c.groupedBackground,
      // Each column clears the top edge on its own: on an opened iPhone Duo
      // the status items sit in one corner, so both columns start at the
      // same band as the main screen instead of under the full status height.
      body: SafeArea(
        top: false,
        bottom: false,
        child: Row(
          children: [
            SizedBox(
              key: const ValueKey('settings-category-sidebar'),
              width: sidebarWidth,
              child: _splitColumn(
                topColor: sidebarColor,
                child: ColoredBox(
                  color: sidebarColor,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Built below the column's pane, so it reads where
                      // the column starts and where the cluster is.
                      Builder(builder: _splitSidebarHeader),
                      _searchField(context, compact: true),
                      Expanded(
                        child: ListView(
                          key: const PageStorageKey<String>(
                            'settings-category-list',
                          ),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.sm,
                            AppSpacing.md,
                            AppSpacing.xl,
                          ),
                          children: query.isEmpty
                              ? _sidebarTree(context, categories, selected)
                              : _sidebarMatches(context, hits),
                        ),
                      ),
                      // Signing out belongs to the account, not to any one
                      // section, so it sits under the tree rather than inside a
                      // category's screen.
                      if (widget.allowSessionLifecycleActions)
                        _sidebarLogOut(context),
                    ],
                  ),
                ),
              ),
            ),
            Container(width: AppMetric.divider, color: c.divider),
            Expanded(
              child: _splitColumn(
                topColor: c.navBar,
                child: ColoredBox(
                  color: c.groupedBackground,
                  child: _splitDetailNavigator(
                    context,
                    selected: selected,
                    query: query,
                    matches: matches,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One settings column: keeps the window's top inset, or the shared band
  /// beside a corner status cluster, and tells its header where that is.
  /// In that band the column's own top colour runs to the screen edge, as on
  /// the main screen, instead of leaving a separate strip, and the band is
  /// left to the column's header, which starts at the screen edge and can
  /// move up onto the cluster's line.
  Widget _splitColumn({required Color topColor, required Widget child}) =>
      TopClusterPane(
        child: Builder(
          builder: (context) {
            final band = TopClusterInsets.bandActiveOf(context);
            return ColoredBox(
              color: band ? topColor : Colors.transparent,
              child: SafeArea(
                left: false,
                top: !band,
                right: false,
                bottom: false,
                child: child,
              ),
            );
          },
        ),
      );

  Widget _splitSidebarHeader(BuildContext context) {
    final c = context.colors;
    final desktopDense = !kIsWeb && isDesktopTargetPlatform();
    // Beside a corner status cluster the column starts on the main screen's
    // band, so the title shares the detail header's row and centre line.
    final band = !desktopDense && TopClusterInsets.bandActiveOf(context);
    // In the band the column leaves its top inset to this header; elsewhere
    // the enclosing SafeArea clears the system inset. iPadOS floating
    // windows additionally need clearance for the traffic-light controls.
    final bandTop = band ? MediaQuery.paddingOf(context).top : 0.0;
    final horizontal = desktopDense ? 14.0 : AppSpacing.lg;
    final row = Row(
      children: [
        if (widget.showBackButton && Navigator.of(context).canPop()) ...[
          AppInteractiveSurface(
            key: const ValueKey('settings-root-back'),
            semanticLabel: AppStringKeys.navigationBack.l10n(context),
            onTap: () => Navigator.of(context).pop(),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: AppIcon(
                HeroAppIcons.chevronLeft,
                size: AppIconSize.nav,
                color: c.textPrimary,
              ),
            ),
          ),
          SizedBox(width: desktopDense ? 4 : AppSpacing.xs),
        ],
        Expanded(
          child: _windowDragRegion(
            Text(
              AppStringKeys.profileSettings.l10n(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: desktopDense
                  ? TextStyle(
                      color: c.textPrimary,
                      fontSize: AppTextSize.settingsSidebarTitle,
                      fontWeight: AppTextWeight.semibold,
                    )
                  : AppTextStyle.title(c.textPrimary),
            ),
          ),
        ),
      ],
    );
    return TopClusterRowBeside(
      builder: (context, slot) {
        if (slot == null || !band) {
          return Container(
            constraints: BoxConstraints(
              minHeight: band
                  ? AppMetric.navHeaderHeight + bandTop
                  : desktopDense
                  ? 48
                  : 58,
            ),
            padding:
                EdgeInsets.fromLTRB(
                  horizontal,
                  (band
                          ? bandTop
                          : desktopDense
                          ? 8
                          : AppSpacing.md) +
                      iPadWindowChromeInsetOf(context),
                  horizontal,
                  band
                      ? 0
                      : desktopDense
                      ? 4
                      : AppSpacing.xs,
                ) +
                TopClusterInsets.of(context),
            alignment: Alignment.centerLeft,
            child: row,
          );
        }
        // Level with the detail header on the corner cluster's line.
        return TopClusterRow(
          slot: slot,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: AppMetric.navHeaderHeight,
            ),
            padding:
                EdgeInsets.symmetric(horizontal: horizontal) +
                TopClusterInsets.of(context),
            alignment: Alignment.centerLeft,
            child: row,
          ),
        );
      },
    );
  }

  /// The sidebar as a nested list: categories, each expanding in place to show
  /// its own screens.
  ///
  /// A category holding a single screen is a leaf — expanding to reveal one
  /// child that repeats its parent's name would be noise.
  List<Widget> _sidebarTree(
    BuildContext context,
    List<_SettingsCategory> categories,
    _SettingsCategory selected,
  ) {
    final rows = <Widget>[];
    for (final category in categories) {
      final isLeaf = category.destinations.length == 1;
      final isSelectedCategory = category.id == selected.id;
      final expanded = !isLeaf && _expandedCategoryIds.contains(category.id);
      // A category that is not a leaf never becomes the selected row — its
      // screens carry that state. It still reads as the active section while
      // one of them is on show, so its glyph and accent follow that screen.
      final holdsSelectedScreen =
          !isLeaf &&
          isSelectedCategory &&
          _selectedDestinationId != null &&
          category.destinations.any(
            (destination) => destination.id == _selectedDestinationId,
          );

      rows.add(
        _sidebarRow(
          context,
          key: ValueKey('settings-category-${category.id}'),
          label: category.titleKey.l10n(context),
          icon: category.icon,
          selectedIcon: category.selectedIcon,
          active: holdsSelectedScreen,
          // A leaf highlights only while its screen is the one on show,
          // including when it opened by default before anything was picked.
          selected:
              isLeaf &&
              isSelectedCategory &&
              (_selectedDestinationId == null ||
                  _selectedDestinationId == category.destinations.single.id),
          expanded: isLeaf ? null : expanded,
          onTap: () => isLeaf
              ? _selectDestination(category, category.destinations.single)
              : _toggleCategory(category),
        ),
      );

      if (!expanded) continue;
      for (final destination in category.destinations) {
        rows.add(
          _sidebarRow(
            context,
            key: ValueKey('settings-child-${destination.id}'),
            // A screen named after its own category reads as a stutter.
            label:
                (destination.titleKey == category.titleKey
                        ? AppStringKeys.generalTitle
                        : destination.titleKey)
                    .l10n(context),
            icon: destination.icon,
            selected: _selectedDestinationId == destination.id,
            indented: true,
            onTap: () => _selectDestination(category, destination),
          ),
        );
      }
    }
    return rows;
  }

  /// Search replaces the tree with its matches; the grouping is not what the
  /// user is navigating by at that point.
  List<Widget> _sidebarMatches(BuildContext context, List<_SearchHit> hits) {
    if (hits.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xl,
          ),
          child: Text(
            AppStringKeys.settingsNoResults.l10n(context),
            style: AppTextStyle.footnote(context.colors.textTertiary),
          ),
        ),
      ];
    }
    return [
      for (final hit in hits)
        if (hit.entry == null)
          _sidebarRow(
            context,
            key: ValueKey('settings-match-${hit.destination.id}'),
            label: hit.destination.titleKey.l10n(context),
            icon: hit.destination.icon,
            selected: _selectedDestinationId == hit.destination.id,
            onTap: () => _selectDestination(
              _categoryFor(hit.destination) ??
                  _settingsCategories([hit.destination]).first,
              hit.destination,
            ),
          )
        else
          _sidebarRow(
            context,
            key: ValueKey(
              'settings-match-entry-${hit.entry!.destinationId}-${hit.entry!.titleKey}',
            ),
            label: hit.entry!.titleKey.l10n(context),
            icon: hit.destination.icon,
            selected: false,
            onTap: () => _openSearchEntry(context, hit),
          ),
    ];
  }

  /// One sidebar row, at either level.
  ///
  /// Both levels share one type scale — the same icon size, label size, weight
  /// and ink — so an expanded group reads as one column of equally weighted
  /// entries instead of a loud parent over washed-out children. Nesting is
  /// carried by the indent and the shorter child row, and a category is the
  /// only row that draws a disclosure chevron.
  ///
  /// [expanded] non-null draws a disclosure chevron, which is what separates a
  /// category from a screen.
  /// [selectedIcon] is the filled glyph the row swaps to while it is the
  /// selected one or the category holding the screen on show. Without one the
  /// row keeps its outline glyph and only takes the accent colour.
  Widget _sidebarRow(
    BuildContext context, {
    required Key key,
    required String label,
    required AppIconData icon,
    required bool selected,
    required VoidCallback onTap,
    AppIconData? selectedIcon,

    /// The category that owns the screen on show. It is not the selected row
    /// itself, so it keeps its place in the tree and takes only the accent.
    bool active = false,
    bool? expanded,
    bool indented = false,
  }) {
    final c = context.colors;
    final desktopDense = !kIsWeb && isDesktopTargetPlatform();
    final primary = !indented;
    final foreground = AppTheme.brand;
    final radius = BorderRadius.circular(desktopDense ? 7 : 9);

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: AppInteractiveSurface(
        key: key,
        semanticLabel: label,
        selected: selected,
        onTap: onTap,
        borderRadius: radius,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.responsive),
          curve: AppMotion.standard,
          constraints: BoxConstraints(
            minHeight: desktopDense
                ? (primary
                      ? AppMetric.settingsCategoryRowHeight
                      : AppMetric.settingsChildRowHeight)
                : (primary
                      ? AppMetric.settingsCategoryRowHeightTouch
                      : AppMetric.settingsChildRowHeightTouch),
          ),
          padding: EdgeInsets.fromLTRB(
            (desktopDense ? 10 : AppSpacing.lg) + (indented ? 18 : 0),
            desktopDense ? 6 : AppSpacing.md,
            desktopDense ? 8 : AppSpacing.lg,
            desktopDense ? 6 : AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.brand.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: Row(
            children: [
              AppIcon(
                (selected || active) && selectedIcon != null
                    ? selectedIcon
                    : icon,
                size: desktopDense ? AppIconSize.lg : AppIconSize.xl,
                color: foreground,
              ),
              SizedBox(
                width: desktopDense ? AppSpacing.settingsRowGap : AppSpacing.lg,
              ),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: desktopDense
                        ? AppTextSize.body
                        : AppTextSize.bodyLarge,
                    fontWeight: selected
                        ? AppTextWeight.medium
                        : AppTextWeight.regular,
                  ),
                ),
              ),
              if (expanded != null) ...[
                const SizedBox(width: AppSpacing.sm),
                AnimatedRotation(
                  duration: AppMotion.duration(context, AppMotion.quick),
                  curve: AppMotion.standard,
                  turns: expanded ? 0.25 : 0,
                  child: AppIcon(
                    HeroAppIcons.chevronRight,
                    size: desktopDense ? AppIconSize.sm : 14,
                    color: c.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmLogOut({bool closeSettings = false}) async {
    final accounts = context.read<AccountStore>();
    final auth = context.read<AuthManager>();
    final confirmed = await confirmLogOut(context, accounts.activeSummary);
    if (!confirmed || !mounted) return;
    if (closeSettings) {
      final navigator = Navigator.of(context);
      if (navigator.canPop()) navigator.pop();
    }
    await accounts.logOutActive(auth);
  }

  Widget _sidebarLogOut(BuildContext context) {
    final c = context.colors;
    final desktopDense = !kIsWeb && isDesktopTargetPlatform();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: AppMetric.divider, color: c.divider),
          const SizedBox(height: AppSpacing.md),
          AppInteractiveSurface(
            key: const ValueKey('settings-log-out'),
            semanticLabel: AppStrings.t(AppStringKeys.settingsLogOut),
            onTap: () => unawaited(_confirmLogOut()),
            borderRadius: BorderRadius.circular(desktopDense ? 7 : 9),
            child: Container(
              constraints: BoxConstraints(minHeight: desktopDense ? 34 : 42),
              padding: EdgeInsets.symmetric(
                horizontal: desktopDense ? 10 : AppSpacing.lg,
                vertical: desktopDense ? 6 : AppSpacing.md,
              ),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.rightFromBracket,
                    size: desktopDense ? 16 : 19,
                    color: AppTheme.tagRed,
                  ),
                  SizedBox(width: desktopDense ? 9 : AppSpacing.lg),
                  Expanded(
                    child: Text(
                      AppStrings.t(AppStringKeys.settingsLogOut),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.tagRed,
                        fontSize: desktopDense ? 13.5 : AppTextSize.body,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  _SettingsCategory? _categoryFor(_SettingsDestination destination) {
    for (final definition in _settingsCategoryDefinitions) {
      if (!definition.destinationIds.contains(destination.id)) continue;
      return _SettingsCategory(
        id: definition.id,
        titleKey: definition.titleKey,
        icon: definition.icon,
        selectedIcon: definition.selectedIcon,
        destinations: [destination],
      );
    }
    return null;
  }

  void _toggleCategory(_SettingsCategory category) {
    // Expanding opens the group's first screen; collapsing only folds the rows
    // and leaves whatever is on show alone. Neither ends on an empty pane.
    if (_expandedCategoryIds.contains(category.id)) {
      setState(() => _expandedCategoryIds.remove(category.id));
      return;
    }
    // One open group at a time: with several open the tree ran past the bottom
    // of the window and hid the last categories.
    _expandedCategoryIds.clear();
    _selectDestination(category, category.destinations.first);
  }

  void _selectDestination(
    _SettingsCategory category,
    _SettingsDestination destination,
  ) {
    setState(() {
      _selectedCategoryId = category.id;
      _selectedDestinationId = destination.id;
      _expandedCategoryIds.add(category.id);
    });
  }

  Widget _splitDetailNavigator(
    BuildContext context, {
    required _SettingsCategory selected,
    required String query,
    required List<_SettingsDestination> matches,
  }) {
    // The sidebar now names every screen, so the detail pane shows the chosen
    // one rather than a list that repeats what is already on the left.
    final chosen = _resolveSelected(selected, query: query, matches: matches);
    // The placeholder stays outside the Navigator: its identity used to carry
    // the raw search query, so every keystroke deactivated and re-inflated a
    // whole nested Navigator + route subtree.
    if (chosen == null) {
      return KeyedSubtree(
        key: const ValueKey('settings-detail-empty'),
        child: _splitPlaceholder(
          context,
          titleKey: query.isEmpty
              ? selected.titleKey
              : AppStringKeys.settingsSearchHint,
          messageKey: query.isEmpty
              ? AppStringKeys.settingsChooseSection
              : AppStringKeys.settingsNoResults,
        ),
      );
    }
    return KeyedSubtree(
      key: ValueKey('settings-detail-${chosen.id}'),
      child: Semantics(
        // Its route would otherwise hide the category list from screen readers.
        container: true,
        child: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => SettingsSplitPaneScope(
              child: (chosen.splitDestination ?? chosen.destination)(),
            ),
          ),
        ),
      ),
    );
  }

  /// The destination the detail pane should show, if any.
  _SettingsDestination? _resolveSelected(
    _SettingsCategory selected, {
    required String query,
    required List<_SettingsDestination> matches,
  }) {
    final pool = query.isEmpty ? selected.destinations : matches;
    if (pool.isEmpty) return null;
    for (final destination in pool) {
      if (destination.id == _selectedDestinationId) return destination;
    }
    // A single-screen category needs no explicit pick to show its screen.
    if (query.isEmpty && pool.length == 1) return pool.single;
    return null;
  }

  Widget _splitPlaceholder(
    BuildContext context, {
    required String titleKey,
    required String messageKey,
  }) {
    final c = context.colors;
    return SettingsPageScaffold(
      key: const ValueKey('settings-split-placeholder'),
      title: titleKey,
      showBackButton: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.section),
          child: Text(
            messageKey.l10n(context),
            textAlign: TextAlign.center,
            style: SettingsMetrics.title(c.textSecondary),
          ),
        ),
      ),
    );
  }

  List<_SettingsDestination> _destinations(BuildContext context) {
    final pro = context.watch<MithkaProService>();
    final developer = context.watch<DeveloperModeController>();
    return [
      if (isOhosTarget || pro.storeAvailable || pro.canManageSubscriptions)
        _SettingsDestination(
          id: 'mithka-pro',
          owner: _SettingsOwner.mithka,
          group: 1,
          order: 0,
          titleKey: AppStringKeys.mithkaProTitle,
          icon: HeroAppIcons.star,
          destination: () =>
              isOhosTarget ? const OhosSupportView() : const MithkaProView(),
          searchTerms: isOhosTarget
              ? const ['support', 'AppGallery', 'review', 'GitHub']
              : const ['pro', 'support', 'subscription'],
        ),
      _SettingsDestination(
        id: 'notifications',
        group: 1,
        order: 0,
        titleKey: AppStringKeys.notificationNotifications,
        icon: HeroAppIcons.bell,
        destination: () => const NotificationSettingsView(),
        splitDestination: () =>
            const NotificationSettingsView(showBackButton: false),
        searchTerms: const [
          'alerts',
          'private messages',
          'groups',
          'channels',
          'stories',
          'reactions',
          'in-app notifications',
          'this device',
          'on-device',
          'vibrate',
          'preview',
          'lock screen',
          'accounts',
          'telegram account',
        ],
      ),
      _SettingsDestination(
        id: 'telegram-privacy',
        owner: _SettingsOwner.telegram,
        group: 2,
        order: 0,
        titleKey: AppStringKeys.privacySecurityTitle,
        icon: HeroAppIcons.shieldHalved,
        destination: () => const PrivacySecurityView(),
        searchTerms: const [
          'privacy',
          'security',
          '2fa',
          'password',
          'sessions',
          'devices',
          'passkeys',
          'delete account',
          'scheduled deletion',
          'auto-delete',
          'app lock',
          'pin',
          'gesture',
          'biometrics',
          'unlock',
        ],
      ),
      _SettingsDestination(
        id: 'telegram-blocked-users',
        owner: _SettingsOwner.telegram,
        group: 2,
        order: 10,
        titleKey: AppStringKeys.privacyBlockedUsers,
        icon: HeroAppIcons.ban,
        destination: () => const BlockedUsersView(),
        searchTerms: const ['blocked users', 'blocklist', 'unblock'],
      ),
      _SettingsDestination(
        id: 'mithka-content-filters',
        owner: _SettingsOwner.mithka,
        group: 2,
        order: 20,
        titleKey: AppStringKeys.settingsContentFilters,
        icon: HeroAppIcons.filter,
        destination: () => const BlockingSettingsView(),
        searchTerms: const [
          'filter',
          'keywords',
          'countries',
          'hide blocked messages',
        ],
      ),
      // 外观 is the single "how it looks" hub: theme, interface, font,
      // bubbles, chat-view and chat-list appearance all live behind it.
      _SettingsDestination(
        id: 'mithka-appearance',
        owner: _SettingsOwner.mithka,
        group: 3,
        order: 0,
        titleKey: AppStringKeys.appearanceTitle,
        icon: HeroAppIcons.palette,
        destination: () => const AppearanceView(),
        searchTerms: const [
          'theme',
          'colors',
          'wallpaper',
          'background',
          'font',
          'icon',
          'emoji',
          'bubbles',
          'message bubbles',
          'interface',
        ],
      ),
      _SettingsDestination(
        id: 'mithka-chat-behavior',
        owner: _SettingsOwner.mithka,
        group: 4,
        order: 0,
        titleKey: AppStringKeys.settingsChatBehavior,
        icon: HeroAppIcons.message,
        destination: () => const ChatBehaviorSettingsView(),
        searchTerms: const [
          'chat controls',
          'send with enter',
          'open latest',
          'saved messages',
          'own name',
          'avatar',
          'repeat sender',
          'quick replies',
          'video playback',
          'browser',
          'links',
          'internal browser',
          'default browser',
        ],
      ),
      _SettingsDestination(
        id: 'telegram-chat-folders',
        owner: _SettingsOwner.telegram,
        group: 4,
        order: 10,
        titleKey: AppStringKeys.appearanceChatFolders,
        icon: HeroAppIcons.folder,
        destination: () => const ChatFolderManagementView(),
        searchTerms: const ['folders', 'tabs', 'chat lists', 'organize'],
      ),
      _SettingsDestination(
        id: 'telegram-sticker-finder',
        owner: _SettingsOwner.telegram,
        group: 4,
        order: 20,
        titleKey: AppStringKeys.chatStickerPacksFinderTitle,
        icon: HeroAppIcons.faceSmile,
        destination: () => const ChatStickerPacksView(),
        searchTerms: const [
          'stickers',
          'emoji',
          'custom emoji',
          'sticker packs',
          'add stickers',
        ],
      ),
      _SettingsDestination(
        id: 'mithka-data-storage',
        owner: _SettingsOwner.mithka,
        group: 5,
        order: 0,
        titleKey: AppStringKeys.settingsDataAndStorage,
        icon: HeroAppIcons.compactDisc,
        destination: () => const StorageUsageView(),
        splitDestination: () => const StorageUsageView(showBackButton: false),
        searchTerms: const [
          'data',
          'storage',
          'cache',
          'downloads',
          'network',
          'auto download',
        ],
      ),
      if (widget.allowSessionLifecycleActions
          ? _backupAvailable
          : AccountBackupService.supportsAccountBackup)
        _SettingsDestination(
          id: 'mithka-account-backup',
          owner: _SettingsOwner.mithka,
          group: 5,
          order: 10,
          titleKey: AppStringKeys.accountBackupTitle,
          icon: isOhosTarget
              ? HeroAppIcons.mobileScreenButton
              : HeroAppIcons.cloudArrowDown,
          destination: () => AccountBackupView(
            gateway: widget.allowSessionLifecycleActions
                ? const LocalAccountBackupGateway()
                : const RemoteAccountBackupGateway(),
          ),
          searchTerms: [
            'backup',
            'restore',
            'session',
            if (!isOhosTarget) 'export',
            'import',
          ],
        ),
      _SettingsDestination(
        id: 'telegram-language',
        owner: _SettingsOwner.telegram,
        group: 6,
        order: 0,
        titleKey: AppStringKeys.languageMithkaLanguage,
        icon: HeroAppIcons.globe,
        destination: () => const AppLanguageSettingsView(),
        searchTerms: const [
          'language pack',
          'telegram text',
          'app language',
          'interface language',
          'locale',
        ],
      ),
      _SettingsDestination(
        id: 'mithka-translation',
        owner: _SettingsOwner.mithka,
        group: 6,
        order: 10,
        titleKey: AppStringKeys.translationSettingsTitle,
        icon: HeroAppIcons.language,
        destination: () => const TranslationSettingsView(),
        searchTerms: const ['translate', 'languages', 'automatic translation'],
      ),
      _SettingsDestination(
        id: 'mithka-features',
        owner: _SettingsOwner.mithka,
        group: 7,
        order: 0,
        titleKey: AppStringKeys.featureTitle,
        icon: HeroAppIcons.puzzle,
        destination: () => const FeatureSettingsView(),
        searchTerms: const [
          'tabs',
          'channels',
          'moments',
          'community',
          'safety',
        ],
      ),
      _SettingsDestination(
        id: 'mithka-ai',
        owner: _SettingsOwner.mithka,
        group: 7,
        order: 10,
        titleKey: AppStringKeys.aiSettingsTitle,
        icon: HeroAppIcons.cpuChip,
        destination: () => const AiSettingsView(),
        searchTerms: const [
          'ai',
          'providers',
          'models',
          'prompts',
          'summary',
          'replies',
        ],
      ),
      _SettingsDestination(
        id: 'mithka-proxy',
        owner: _SettingsOwner.mithka,
        group: 7,
        order: 20,
        titleKey: AppStringKeys.proxyTitle,
        icon: HeroAppIcons.networkWired,
        destination: () => const ProxyView(),
        searchTerms: const ['proxy', 'socks5', 'http', 'mtproto', 'connection'],
      ),
      _SettingsDestination(
        id: 'mithka-advanced',
        owner: _SettingsOwner.mithka,
        group: 7,
        order: 30,
        titleKey: AppStringKeys.advancedTitle,
        icon: HeroAppIcons.objectGroup,
        destination: () => const AdvancedSettingsView(),
        searchTerms: const [
          'advanced',
          'relay',
          'transfer boost',
          'bot api',
          'telegram api endpoint',
        ],
      ),
      if (!kIsWeb && isDesktopTargetPlatform())
        _SettingsDestination(
          id: 'mithka-hotkeys',
          owner: _SettingsOwner.mithka,
          group: 7,
          order: 40,
          titleKey: AppStringKeys.desktopHotkeysTitle,
          icon: HeroAppIcons.keyboard,
          destination: () => const DesktopHotkeySettingsView(),
          splitDestination: () =>
              const DesktopHotkeySettingsView(showBackButton: false),
          searchTerms: const [
            'keyboard',
            'shortcut',
            'hotkey',
            'screenshot',
            'new chat',
            'search',
            'send with enter',
          ],
        ),
      if (developer.unlocked)
        _SettingsDestination(
          id: 'mithka-developer',
          owner: _SettingsOwner.mithka,
          group: 7,
          order: 50,
          titleKey: AppStringKeys.developerModeTitle,
          icon: HeroAppIcons.code,
          destination: () => const DeveloperSettingsView(),
          searchTerms: const [
            'developer',
            'api credentials',
            'tdlib identity',
            'performance',
          ],
        ),
      _SettingsDestination(
        id: 'mithka-about',
        owner: _SettingsOwner.mithka,
        group: 8,
        order: 0,
        titleKey: AppStringKeys.settingsAboutMithka,
        icon: HeroAppIcons.circleInfo,
        destination: () => const AboutView(),
        splitDestination: () => const AboutView(showBackButton: false),
        showsVersion: true,
        searchTerms: const ['about', 'version', 'feedback', 'github'],
      ),
    ];
  }

  Widget _searchField(BuildContext context, {bool compact = false}) {
    final desktopDense = compact && !kIsWeb && isDesktopTargetPlatform();
    return Padding(
      padding: compact
          ? EdgeInsets.fromLTRB(
              desktopDense ? 12 : AppSpacing.lg,
              desktopDense ? 6 : AppSpacing.sm,
              desktopDense ? 12 : AppSpacing.lg,
              desktopDense ? 8 : AppSpacing.md,
            )
          : const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
      child: SettingsSearchField(
        controller: _searchController,
        focusNode: _searchFocusNode,
        hintText: AppStringKeys.settingsSearchHint,
        compact: desktopDense,
      ),
    );
  }

  Widget _settingsList(
    BuildContext context,
    List<_SettingsDestination> destinations,
  ) {
    return ListView(
      key: const PageStorageKey<String>('settings-list'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.section,
      ),
      children: [
        ..._groupCards(context, destinations),
        if (widget.allowSessionLifecycleActions) ...[
          const SizedBox(height: AppSpacing.xl),
          _logoutCard(context),
        ],
      ],
    );
  }

  List<Widget> _groupCards(
    BuildContext context,
    List<_SettingsDestination> destinations,
  ) {
    final groups = <int, List<_SettingsDestination>>{};
    for (final destination in destinations) {
      groups.putIfAbsent(destination.group, () => []).add(destination);
    }
    final widgets = <Widget>[];
    final groupIds = groups.keys.toList()..sort();
    for (final groupId in groupIds) {
      if (widgets.isNotEmpty) {
        widgets.add(const SizedBox(height: AppSpacing.xl));
      }
      widgets.add(_destinationCard(context, groups[groupId]!));
    }
    return widgets;
  }

  Widget _searchResults(BuildContext context, List<_SearchHit> hits) {
    if (hits.isEmpty) {
      return Center(
        key: const ValueKey('settings-search-empty'),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.section),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                HeroAppIcons.magnifyingGlass,
                size: 28,
                color: context.colors.textTertiary,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                AppStringKeys.settingsNoResults.l10n(context),
                textAlign: TextAlign.center,
                style: SettingsMetrics.title(context.colors.textSecondary),
              ),
            ],
          ),
        ),
      );
    }
    final children = <Widget>[];
    for (var i = 0; i < hits.length; i++) {
      if (i > 0) {
        children.add(
          const InsetDivider(leadingInset: AppMetric.settingsIconDividerInset),
        );
      }
      children.add(_searchHitRow(context, hits[i]));
    }
    return ListView(
      key: const PageStorageKey<String>('settings-search-results'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.section,
      ),
      children: [SettingsCard(children: children)],
    );
  }

  /// One search result: a page opens as before; a specific setting opens its
  /// page and scrolls the matched row into view, with the page name as the
  /// trailing breadcrumb so the user knows where it lives.
  Widget _searchHitRow(BuildContext context, _SearchHit hit) {
    final entry = hit.entry;
    if (entry == null) {
      return _destinationRow(context, hit.destination, showOwner: true);
    }
    return SettingsRow(
      key: ValueKey(
        'settings-search-entry-${entry.destinationId}-${entry.titleKey}',
      ),
      title: entry.titleKey,
      value: hit.destination.titleKey,
      leading: SettingsLeadingIcon(icon: hit.destination.icon),
      onTap: () => _openSearchEntry(context, hit),
    );
  }

  void _openSearchEntry(BuildContext context, _SearchHit hit) {
    final entry = hit.entry!;
    final page = entry.open?.call() ?? hit.destination.destination();
    Navigator.of(context).push(
      AppPageRoute<void>(
        pageBuilder: (_, _, _) => SettingsRevealTarget(
          title: entry.titleKey.l10n(context),
          child: page,
        ),
      ),
    );
  }

  /// Builds the ranked search results: matching pages AND the individual
  /// settings indexed in [kSettingsSearchEntries]. A setting outranks the page
  /// that hosts it, so the most specific answer leads.
  List<_SearchHit> _searchHits(
    BuildContext context,
    List<_SettingsDestination> destinations,
    String query,
  ) {
    final byId = {for (final d in destinations) d.id: d};
    final platform = Theme.of(context).platform;
    final hits = <_SearchHit>[];
    for (final destination in destinations) {
      final title = destination.titleKey.l10n(context).toLowerCase();
      final haystack = <String>[
        title,
        if (destination.owner != null)
          destination.owner!.titleKey.l10n(context),
        destination.id.replaceAll('-', ' '),
        ...destination.searchTerms,
      ].join(' ').toLowerCase();
      final score = _searchScore(haystack, title, query);
      if (score > 0) {
        hits.add(_SearchHit(destination: destination, score: score));
      }
    }
    for (final entry in kSettingsSearchEntries) {
      final destination = byId[entry.destinationId];
      if (destination == null) continue;
      final available = entry.available;
      if (available != null && !available(platform)) continue;
      final title = entry.titleKey.l10n(context).toLowerCase();
      final haystack = <String>[
        title,
        ...entry.searchTerms,
      ].join(' ').toLowerCase();
      final score = _searchScore(haystack, title, query);
      // +2 keeps a matched setting above its host page in the list.
      if (score > 0) {
        hits.add(
          _SearchHit(destination: destination, entry: entry, score: score + 2),
        );
      }
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits;
  }

  /// Relevance of a lowercased haystack for a lowercased query. Every query
  /// token must appear (multi-word AND); a title hit outranks a synonym hit.
  static int _searchScore(String haystack, String title, String query) {
    final tokens = query
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return 0;
    if (!tokens.every(haystack.contains)) return 0;
    if (title.contains(query)) return 3;
    if (tokens.every(title.contains)) return 2;
    return 1;
  }

  Widget _destinationCard(
    BuildContext context,
    List<_SettingsDestination> destinations, {
    bool showOwner = false,
    ValueChanged<_SettingsDestination>? onOpen,
  }) {
    final children = <Widget>[];
    for (var i = 0; i < destinations.length; i++) {
      if (i > 0) {
        children.add(
          const InsetDivider(leadingInset: AppMetric.settingsIconDividerInset),
        );
      }
      children.add(
        _destinationRow(
          context,
          destinations[i],
          showOwner: showOwner,
          onOpen: onOpen,
        ),
      );
    }
    return SettingsCard(children: children);
  }

  Widget _destinationRow(
    BuildContext context,
    _SettingsDestination destination, {
    required bool showOwner,
    ValueChanged<_SettingsDestination>? onOpen,
  }) {
    Widget row(String? version) => SettingsRow(
      key: ValueKey('settings-destination-${destination.id}'),
      title: destination.titleKey,
      value: showOwner ? destination.owner?.titleKey ?? '' : version ?? '',
      leading: SettingsLeadingIcon(icon: destination.icon),
      onTap: () {
        if (onOpen != null) {
          onOpen(destination);
        } else {
          _openDestination(destination);
        }
      },
    );

    if (!destination.showsVersion) return row(null);
    return FutureBuilder<AppVersion>(
      future: _versionFuture,
      builder: (context, snapshot) =>
          row(showOwner ? null : 'v${snapshot.data?.version ?? '...'}'),
    );
  }

  void _openDestination(
    _SettingsDestination destination, {
    BuildContext? context,
  }) {
    Navigator.of(context ?? this.context).push(
      AppPageRoute<void>(pageBuilder: (_, _, _) => destination.destination()),
    );
  }

  Widget _logoutCard(BuildContext context) {
    return AppInteractiveSurface(
      key: const ValueKey('settings-log-out'),
      semanticLabel: AppStrings.t(AppStringKeys.settingsLogOut),
      onTap: () => unawaited(_confirmLogOut(closeSettings: true)),
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: SettingsPanel(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xxl,
          vertical: AppSpacing.md,
        ),
        child: Text(
          AppStrings.t(AppStringKeys.settingsLogOut),
          textAlign: TextAlign.center,
          style: SettingsMetrics.title(AppTheme.tagRed),
        ),
      ),
    );
  }
}

enum _SettingsOwner {
  telegram(AppStringKeys.settingsScopeTelegram),
  mithka(AppStringKeys.settingsScopeMithka);

  const _SettingsOwner(this.titleKey);

  final String titleKey;
}

List<_SettingsCategory> _settingsCategories(
  List<_SettingsDestination> destinations,
) {
  final byId = {
    for (final destination in destinations) destination.id: destination,
  };
  return _settingsCategoryDefinitions
      .map(
        (definition) => _SettingsCategory(
          id: definition.id,
          titleKey: definition.titleKey,
          icon: definition.icon,
          selectedIcon: definition.selectedIcon,
          destinations: [for (final id in definition.destinationIds) ?byId[id]],
        ),
      )
      .where((category) => category.destinations.isNotEmpty)
      .toList(growable: false);
}

//  A category carries an outline glyph while it is neither the selected row
//  nor the category holding the screen on show, and swaps to its filled twin
//  while it is one of those. Fill is reserved for those two states, so an idle
//  row and an active one never share a glyph.
const _settingsCategoryDefinitions = <_SettingsCategoryDefinition>[
  _SettingsCategoryDefinition(
    id: 'support',
    titleKey: AppStringKeys.mithkaProTitle,
    icon: HeroAppIcons.heart,
    selectedIcon: HeroAppIcons.solidHeart,
    destinationIds: ['mithka-pro'],
  ),
  _SettingsCategoryDefinition(
    id: 'notifications',
    titleKey: AppStringKeys.notificationNotifications,
    icon: HeroAppIcons.bell,
    selectedIcon: HeroAppIcons.solidBell,
    destinationIds: ['notifications'],
  ),
  _SettingsCategoryDefinition(
    id: 'privacy',
    titleKey: AppStringKeys.privacySecurityTitle,
    icon: HeroAppIcons.shieldHalved,
    selectedIcon: HeroAppIcons.solidShieldHalved,
    destinationIds: [
      'telegram-privacy',
      'telegram-blocked-users',
      'mithka-content-filters',
    ],
  ),
  _SettingsCategoryDefinition(
    id: 'appearance',
    titleKey: AppStringKeys.appearanceTitle,
    icon: HeroAppIcons.palette,
    selectedIcon: HeroAppIcons.palette,
    destinationIds: ['mithka-appearance'],
  ),
  _SettingsCategoryDefinition(
    id: 'chats',
    titleKey: AppStringKeys.appearanceSectionChat,
    icon: HeroAppIcons.message,
    selectedIcon: HeroAppIcons.solidMessage,
    destinationIds: [
      'mithka-chat-behavior',
      'telegram-chat-folders',
      'telegram-sticker-finder',
    ],
  ),
  _SettingsCategoryDefinition(
    id: 'data-storage',
    titleKey: AppStringKeys.settingsDataAndStorage,
    icon: HeroAppIcons.compactDisc,
    selectedIcon: HeroAppIcons.solidCompactDisc,
    destinationIds: ['mithka-data-storage', 'mithka-account-backup'],
  ),
  _SettingsCategoryDefinition(
    id: 'language',
    titleKey: AppStringKeys.languageTitle,
    icon: HeroAppIcons.language,
    selectedIcon: HeroAppIcons.solidLanguage,
    destinationIds: ['telegram-language', 'mithka-translation'],
  ),
  _SettingsCategoryDefinition(
    id: 'advanced',
    titleKey: AppStringKeys.advancedTitle,
    icon: HeroAppIcons.grip,
    selectedIcon: HeroAppIcons.solidGrip,
    destinationIds: [
      'mithka-features',
      'mithka-ai',
      'mithka-proxy',
      'mithka-advanced',
      'mithka-hotkeys',
      'mithka-developer',
    ],
  ),
  _SettingsCategoryDefinition(
    id: 'about',
    titleKey: AppStringKeys.settingsAboutMithka,
    icon: HeroAppIcons.circleInfo,
    selectedIcon: HeroAppIcons.solidCircleInfo,
    destinationIds: ['mithka-about'],
  ),
];

class _SettingsCategoryDefinition {
  const _SettingsCategoryDefinition({
    required this.id,
    required this.titleKey,
    required this.icon,
    required this.selectedIcon,
    required this.destinationIds,
  });

  final String id;
  final String titleKey;

  /// The outline glyph the category carries while it is not the selected one.
  final AppIconData icon;

  /// The filled glyph the category swaps to while it is selected.
  final AppIconData selectedIcon;
  final List<String> destinationIds;
}

class _SettingsCategory {
  const _SettingsCategory({
    required this.id,
    required this.titleKey,
    required this.icon,
    required this.selectedIcon,
    required this.destinations,
  });

  final String id;
  final String titleKey;
  final AppIconData icon;
  final AppIconData selectedIcon;
  final List<_SettingsDestination> destinations;
}

/// One search result: either a whole page ([entry] null) or a specific setting
/// ([entry] set) that lives on [destination]. [score] orders the list.
class _SearchHit {
  const _SearchHit({
    required this.destination,
    this.entry,
    required this.score,
  });

  final _SettingsDestination destination;
  final SettingsSearchEntry? entry;
  final int score;
}

class _SettingsDestination {
  const _SettingsDestination({
    required this.id,
    required this.group,
    required this.order,
    required this.titleKey,
    required this.icon,
    required this.destination,
    this.splitDestination,
    this.owner,
    this.showsVersion = false,
    this.searchTerms = const [],
  });

  final String id;
  final _SettingsOwner? owner;
  final int group;
  final int order;
  final String titleKey;
  final AppIconData icon;
  final Widget Function() destination;
  final Widget Function()? splitDestination;
  final bool showsVersion;
  final List<String> searchTerms;
}
