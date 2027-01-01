//
//  ui_components.dart
//
//  Reusable reference-styled building blocks. People use circular avatars;
//  groups use rounded squares. Bubbles have a small tail. Port of the Swift
//  `UIComponents` (NavHeader, badges, dividers, separators, bubble shape).
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app/ipad_window_chrome.dart';
import '../app/top_corner_cluster.dart';
import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../platform/system_ui.dart';
import '../settings/cloud_sync/cloud_sync_settings_view.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/content_size.dart';
import '../theme/date_text.dart';
import '../theme/theme_controller.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';
import 'desktop_affordances.dart';
import 'desktop_content_constraint.dart';
import 'labeled_tap.dart';
import 'settings_window_chrome.dart';

/// Marks only the first route hosted by the settings split-detail pane.
///
/// Its first route is selected by the sidebar rather than pushed by history,
/// so a back control is invalid there. Routes subsequently pushed inside the
/// same navigator do not inherit this route-local marker and retain normal
/// back navigation. Keeping the marker inside the route also avoids mistaking
/// the Settings window's outer navigation history for detail-pane history.
class SettingsSplitPaneScope extends InheritedWidget {
  const SettingsSplitPaneScope({super.key, required super.child});

  static bool isRootRoute(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<SettingsSplitPaneScope>() !=
        null;
  }

  @override
  bool updateShouldNotify(SettingsSplitPaneScope oldWidget) => false;
}

/// Whether the cloud-sync header icon belongs to the surrounding navigation.
///
/// The cloud-sync entry belongs to settings-menu navigation. Routes opened
/// from non-menu entry points (sidebar icons, shortcuts, deep links) wrap
/// their root in [SettingsCloudSyncScope.outsideMenu] so [SettingsPageScaffold]
/// omits the icon; an explicit [SettingsPageScaffold.showCloudSyncEntry] still
/// overrides the scope on that page.
class SettingsCloudSyncScope extends InheritedWidget {
  const SettingsCloudSyncScope({
    super.key,
    required this.allow,
    required super.child,
  });

  const SettingsCloudSyncScope.outsideMenu({super.key, required super.child})
    : allow = false;

  final bool allow;

  static bool isAllowed(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsCloudSyncScope>()
          ?.allow ??
      true;

  @override
  bool updateShouldNotify(SettingsCloudSyncScope oldWidget) =>
      oldWidget.allow != allow;
}

/// Passes the current cloud-sync entry rule into a pushed subpage route.
///
/// `Navigator.push` inserts routes in an Overlay above the current
/// InheritedWidget, so subpage routes that should keep their parent's
/// menu/non-menu cloud-entry rule wrap their page with this (passing a
/// `context` BELOW the parent scope — i.e. a State's `context` or the
/// `Builder` context, not a context ABOVE the scope).
Widget inheritSettingsCloudSync(BuildContext context, Widget child) =>
    SettingsCloudSyncScope(
      allow: SettingsCloudSyncScope.isAllowed(context),
      child: child,
    );

/// Shared shell for every settings destination.
///
/// The header, grouped background and readable content lane are deliberately
/// owned here so a page cannot drift by rebuilding those three pieces. The
/// content lane is full-width on touch platforms and capped at 720 px on
/// native desktop; the child supplies its scroll behavior.
class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.onBack,
    this.trailingIcon,
    this.onTrailing,
    this.trailing,
    this.constrainContent = true,
    this.showBackButton = true,
    this.showCloudSyncEntry,
    this.resizeToAvoidBottomInset = true,
    this.bottomNavigationBar,
  });

  final String title;
  final Widget child;
  final VoidCallback? onBack;
  final AppIconData? trailingIcon;
  final VoidCallback? onTrailing;
  final Widget? trailing;

  /// Full-canvas utilities such as a camera scanner can opt out explicitly.
  final bool constrainContent;

  /// Every settings-menu page carries the cloud-sync entry in its header's
  /// trailing corner. Explicit `true`/`false` wins; when null, inherits
  /// [SettingsCloudSyncScope.isAllowed] (default true). A page's own trailing
  /// control always wins, so the icon never stacks beside it.
  final bool? showCloudSyncEntry;

  /// The shell still verifies navigator history before it renders the control.
  /// A settings destination embedded in the desktop split pane therefore has
  /// a title but no dead back chevron, while the same widget on a pushed mobile
  /// route gets its back action automatically.
  final bool showBackButton;
  final bool resizeToAvoidBottomInset;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.maybeOf(context);
    final effectiveOnBack =
        showBackButton &&
            !SettingsSplitPaneScope.isRootRoute(context) &&
            (navigator?.canPop() ?? false)
        ? onBack ?? () => navigator!.pop()
        : null;
    // A page's own trailing control replaces the shared cloud icon; the
    // shared entry only fills an otherwise empty trailing corner.
    final allowCloudSync =
        showCloudSyncEntry ?? SettingsCloudSyncScope.isAllowed(context);
    final cloudEntry =
        allowCloudSync && trailing == null && trailingIcon == null;
    // A scroll view has to span the pane so its scrollbar rides the pane's
    // edge rather than floating beside the content lane; [SettingsListView]
    // lanes its own content instead. Everything else is constrained here.
    final content = constrainContent && child is! SettingsListView
        ? DesktopContentConstraint(child: child)
        : child;
    return Scaffold(
      backgroundColor: context.colors.groupedBackground,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bottomNavigationBar: bottomNavigationBar,
      body: Column(
        children: [
          NavHeader(
            title: title,
            onBack: effectiveOnBack,
            trailingIcon: cloudEntry ? HeroAppIcons.cloud : trailingIcon,
            onTrailing: cloudEntry
                ? () => _openCloudSyncSettings(context)
                : onTrailing,
            trailingSemanticLabel: cloudEntry
                ? AppStringKeys.cloudSyncTitle
                : null,
            trailing: trailing,
          ),
          Expanded(
            // The header above already keeps the settings window's caption
            // corner clear, so a header this page embeds in its body must not
            // reserve that corner a second time.
            child: SettingsWindowChrome(
              inset: 0,
              child: SettingsCloudSyncScope(
                allow: allowCloudSync,
                child: content,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pushes the cloud-sync settings page from any settings page's header icon.
///
/// The header lives inside the route that hosts the page (the desktop split
/// detail pane's own navigator included), so the nearest navigator receives
/// the push exactly as a row on the same page would.
void _openCloudSyncSettings(BuildContext context) {
  Navigator.of(context).push(
    AppPageRoute<void>(pageBuilder: (_, _, _) => const CloudSyncSettingsView()),
  );
}

/// A settings result may point to a control below the first viewport.
class SettingsRevealTarget extends InheritedWidget {
  const SettingsRevealTarget({
    super.key,
    required this.titleKey,
    required super.child,
  });
  final String titleKey;

  @override
  bool updateShouldNotify(SettingsRevealTarget oldWidget) =>
      oldWidget.titleKey != titleKey;
}

/// Only targeted lists build their short set of sections together. This
/// lets us reveal once after layout without polling or scrolling past rows
/// that may be absent. Ordinary lists retain their lazy children.
class _TargetedSections extends StatefulWidget {
  const _TargetedSections(this.titleKey, this.children);
  final String titleKey;
  final List<Widget> children;

  @override
  State<_TargetedSections> createState() => _TargetedSectionsState();
}

class _TargetedSectionsState extends State<_TargetedSections> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final title = widget.titleKey.l10n(context);
      Element? match;
      void findTitle(Element element) {
        if (match != null) return;
        final child = element.widget;
        if (child is Text && child.data == title) {
          match = element;
        } else {
          element.visitChildElements(findTitle);
        }
      }

      context.visitChildElements(findTitle);
      if (match != null) Scrollable.ensureVisible(match!, alignment: 0.3);
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: widget.children,
  );
}

/// Canonical scrolling body for settings pages on every platform.
///
/// Page inset is intentionally not adaptive: mobile and desktop destinations
/// share the same 12 / 14 / 12 / 24 outer rhythm. Desktop adaptation happens
/// at the content-lane level in [SettingsPageScaffold].
class SettingsListView extends StatelessWidget {
  const SettingsListView({
    super.key,
    required this.children,
    this.controller,
    this.physics,
    this.padding = AppInsets.screen,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
  });

  final List<Widget> children;
  final ScrollController? controller;
  final ScrollPhysics? physics;
  final EdgeInsetsGeometry padding;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // The lane lives in the padding, not around the list — see
    // [desktopContentLaneInset]. Nested inside a pane that is already laned,
    // the inset resolves to zero and this is a plain ListView.
    builder: (context, constraints) => ListView(
      controller: controller,
      physics: physics,
      padding: padding.add(
        EdgeInsets.symmetric(
          horizontal: desktopContentLaneInset(constraints.maxWidth),
        ),
      ),
      keyboardDismissBehavior: keyboardDismissBehavior,
      children: switch (context
          .dependOnInheritedWidgetOfExactType<SettingsRevealTarget>()) {
        final target? => [_TargetedSections(target.titleKey, children)],
        null => children,
      },
    ),
  );
}

/// Project-owned search control shared by settings indexes and selectors.
///
/// It intentionally owns the glyphs, fill, radius, height and clear affordance
/// so platform search widgets cannot introduce a second icon set or padding.
class SettingsSearchField extends StatelessWidget {
  const SettingsSearchField({
    super.key,
    required this.hintText,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction = TextInputAction.search,
    this.compact,
    this.onWhite = false,
    this.autofocus = false,
  });

  final String hintText;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction textInputAction;

  /// The pointer-sized field. Follows the platform unless said otherwise.
  final bool? compact;

  /// The field rests on a white page rather than the grey settings one.
  final bool onWhite;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final compact = this.compact ?? isDesktopTargetPlatform();
    final fontSize = compact ? 13.0 : AppTextSize.callout;
    final iconSize = compact ? 16.0 : AppMetric.searchIcon;
    final scaledLineHeight =
        MediaQuery.textScalerOf(context).scale(fontSize) * 1.25;
    final height = math.max(
      compact ? 34.0 : AppMetric.searchHeight,
      scaledLineHeight + AppSpacing.xxl,
    );
    // An element of its own: it used to join the page title, so a screen reader
    // met one text field as large as the window.
    final field = Semantics(
      container: true,
      child: Container(
        key: const ValueKey('settings-search-container'),
        height: height,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppSpacing.md : AppSpacing.lg,
        ),
        decoration: BoxDecoration(
          color: onWhite ? c.insetFill : c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          children: [
            AppIcon(
              HeroAppIcons.magnifyingGlass,
              size: iconSize,
              color: c.textTertiary,
            ),
            SizedBox(width: compact ? AppSpacing.sm : AppSpacing.md),
            Expanded(
              child: TextField(
                key: const ValueKey('settings-search-field'),
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                autocorrect: false,
                textInputAction: textInputAction,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                style: TextStyle(fontSize: fontSize, color: c.textPrimary),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: hintText.l10n(context),
                  hintStyle: TextStyle(
                    fontSize: fontSize,
                    color: c.textTertiary,
                  ),
                ),
              ),
            ),
            if (controller != null)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller!,
                builder: (context, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : AppInteractiveSurface(
                        semanticLabel: AppStringKeys.desktopSearchClear.l10n(
                          context,
                        ),
                        onTap: () {
                          controller!.clear();
                          onChanged?.call('');
                        },
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.xs),
                          child: AppIcon(
                            HeroAppIcons.xmark,
                            size: AppIconSize.md,
                            color: c.textTertiary,
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
    return field;
  }
}

/// Text action for the trailing side of [SettingsPageScaffold]'s header.
class SettingsHeaderAction extends StatelessWidget {
  const SettingsHeaderAction({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.working = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool enabled;
  final bool working;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      semanticLabel: label.l10n(context),
      enabled: enabled && !working,
      onTap: enabled && !working ? onTap : null,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.md,
        ),
        child: working
            ? const AppActivityIndicator(size: 18)
            : Text(
                label.l10n(context),
                style: AppTextStyle.body(
                  enabled ? AppTheme.brand : c.textTertiary,
                  weight: AppTextWeight.medium,
                ),
              ),
      ),
    );
  }
}

/// Icon action for the trailing side of a page header: one size, one colour,
/// one target, whatever the page.
class HeaderIconAction extends StatelessWidget {
  const HeaderIconAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;

  /// Null while the page is busy.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LabeledTap(
      label: label.l10n(context),
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox.square(
        dimension: 36,
        child: Center(
          child: AppIcon(
            icon,
            // The plus has more air around it than the other glyphs.
            size: icon == HeroAppIcons.plus ? 23 : 19,
            color: onTap == null ? c.textTertiary : c.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// Flat reference-style header bar: optional back chevron, leading title,
/// optional trailing icon.
class NavHeader extends StatelessWidget {
  const NavHeader({
    super.key,
    required this.title,
    this.onBack,
    this.leading,
    this.trailingIcon,
    this.onTrailing,
    this.trailing,
    this.captionSizedBackButton = false,
    this.trailingSemanticLabel,
  });

  final String title;
  final VoidCallback? onBack;
  final Widget? leading;
  final AppIconData? trailingIcon;
  final VoidCallback? onTrailing;
  final Widget? trailing;

  /// The trailing icon's accessibility label when it is not an action on the
  /// page's own subject (the shared cloud-sync entry names itself rather than
  /// reading the page title). Null falls back to the title.
  final String? trailingSemanticLabel;

  /// Gives the back button the box the window's own caption buttons take, so
  /// the two read as one row of equal targets. Only honoured inside a window
  /// that draws its own chrome; every other host keeps the compact chevron.
  final bool captionSizedBackButton;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final metrics = context.watch<ThemeController>();
    final pointerDense = isDesktopTargetPlatform();
    // A header that lines its back button up with the caption buttons takes
    // their row height too, so the whole row shares one centre line.
    final captionSizedBack =
        captionSizedBackButton && SettingsWindowChrome.maybeOf(context) != null;
    final headerHeight = captionSizedBack
        ? AppMetric.windowCaptionButtonHeight
        : metrics.navHeaderHeight;
    final effectiveOnBack = SettingsSplitPaneScope.isRootRoute(context)
        ? null
        : onBack;
    // The settings window has no title bar: its caption buttons float over
    // this header's trailing corner, which the header's chrome padding keeps
    // clear, and the title takes over the drag and the double-click the title
    // bar used to provide.
    final titleText = settingsWindowDragRegion(
      context,
      Text(
        title.l10n(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: pointerDense
            ? AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              )
            : AppTextStyle.title(c.textPrimary),
      ),
    );
    final backIcon = AppIcon(
      HeroAppIcons.chevronLeft,
      size: metrics.scaled(pointerDense ? AppIconSize.lg : AppIconSize.nav),
      color: c.textPrimary,
    );
    // A window that draws its own caption buttons has no title bar to click
    // back from, so a header that opts in gives its back button the box those
    // buttons take.
    final backButton = captionSizedBack
        ? SizedBox(
            width: AppMetric.windowCaptionButtonWidth,
            height: AppMetric.windowCaptionButtonHeight,
            child: Center(child: backIcon),
          )
        : Padding(
            padding: EdgeInsets.only(
              right: pointerDense ? AppSpacing.md : AppSpacing.lg,
            ),
            child: backIcon,
          );
    final row = Row(
      children: [
        if (effectiveOnBack != null)
          AppInteractiveSurface(
            key: const ValueKey('nav-header-back'),
            semanticLabel: AppStringKeys.navigationBack.l10n(context),
            onTap: effectiveOnBack,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: backButton,
          )
        else if (leading != null) ...[
          leading!,
          const SizedBox(width: AppSpacing.lg),
        ],
        Expanded(child: titleText),
        ?trailing,
        if (trailing == null && trailingIcon != null)
          AppInteractiveSurface(
            semanticLabel: (trailingSemanticLabel ?? title).l10n(context),
            onTap: onTrailing,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xs),
              child: AppIcon(
                trailingIcon!,
                size: metrics.scaled(
                  pointerDense ? AppIconSize.lg : AppIconSize.nav - 1,
                ),
                color: c.textPrimary,
              ),
            ),
          ),
      ],
    );
    final decoration = BoxDecoration(
      color: c.navBar,
      border: Border(
        bottom: BorderSide(color: c.divider, width: AppMetric.divider),
      ),
    );
    Widget header(TopClusterRowSlot? slot) {
      if (slot == null) {
        return Container(
          constraints: BoxConstraints(
            minHeight: headerHeight + topChromeInsetOf(context),
          ),
          padding: headerChromePaddingOf(context),
          decoration: decoration,
          child: Padding(padding: AppInsets.navHeader, child: row),
        );
      }
      // On the status items' line beside a corner cluster.
      return DecoratedBox(
        decoration: decoration,
        child: TopClusterRow(
          slot: slot,
          child: Padding(
            padding:
                TopClusterInsets.of(context) +
                EdgeInsets.only(right: settingsWindowChromeInset(context)),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: headerHeight),
              child: Padding(padding: AppInsets.navHeader, child: row),
            ),
          ),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiOverlayStyleForSurface(c.navBar),
      child: EscapeToDismiss(
        // With a mouse and keyboard Esc is the back arrow, except while
        // something is being typed.
        enabled: pointerDense && effectiveOnBack != null,
        whileTyping: false,
        onDismiss: effectiveOnBack ?? () {},
        // Only the root page of a two-column settings split shares the corner
        // cluster's line for now; every other page keeps its header as is.
        child: SettingsSplitPaneScope.isRootRoute(context)
            ? TopClusterRowBeside(builder: (context, slot) => header(slot))
            : header(null),
      ),
    );
  }
}

/// Unread-count pill. Muted/archived chats use the neutral gray variant.
class UnreadBadge extends StatefulWidget {
  const UnreadBadge({
    super.key,
    required this.count,
    this.muted = false,
    this.onClear,
    this.chatAvatar = false,
    this.hitSize = 44,
    this.label,
  });
  final int count;
  final bool muted;
  final VoidCallback? onClear;

  /// Pre-formatted count for callers outside the [ThemeController] scope
  /// (topic tabs in tests and lightweight hosts); null uses the theme's
  /// 99+ setting.
  final String? label;

  /// Only the touch chat-row avatar badge uses the 17pt visual minimum.
  final bool chatAvatar;

  /// Side of the invisible touch box around the pill. The 18pt visual was
  /// almost impossible to grab, and the drag only started inside it.
  final double hitSize;

  /// The painted pill while it is being dragged.
  ///
  /// The flying copy lives in the root [Overlay] so a drag that leaves its row
  /// stays visible: an in-row copy is clipped by the list viewport and painted
  /// under every row that follows it.
  static const flyingBadgeKey = ValueKey('unreadBadgeDragOverlay');

  @override
  State<UnreadBadge> createState() => _UnreadBadgeState();
}

class _UnreadBadgeState extends State<UnreadBadge> {
  static const _breakDistance = 46.0;
  Offset _dragOffset = Offset.zero;
  bool _dragging = false;
  bool _broken = false;

  /// The pill's painted face while a drag is in flight.
  ///
  /// The flying copy lives in the root [Overlay]: the badge sits inside a list
  /// row (chat list, topic rail), and an in-row copy is both clipped by the
  /// list viewport and painted UNDER every row that comes later in the list.
  /// A drag that leaves the row must stay visible, so it is lifted out of the
  /// list entirely until the pointer is released.
  OverlayEntry? _dragOverlay;
  Offset? _dragAnchor;
  ({Color color, String label, Size visual, double hitWidth, double hitHeight})?
  _visual;

  Color _color(BuildContext context) =>
      widget.muted ? context.colors.textTertiary : AppTheme.unreadBadge;

  void _startDrag() {
    if (!mounted) return;
    _openDragOverlay();
    setState(() => _dragging = true);
  }

  void _openDragOverlay() {
    if (_dragOverlay != null) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _dragAnchor = box.localToGlobal(Offset.zero);
    final entry = OverlayEntry(builder: _buildFlyingBadge);
    _dragOverlay = entry;
    overlay.insert(entry);
  }

  void _removeDragOverlay() {
    _dragOverlay?.remove();
    _dragOverlay = null;
    _dragAnchor = null;
  }

  Widget _buildFlyingBadge(BuildContext overlayContext) {
    final visual = _visual;
    final anchor = _dragAnchor;
    if (visual == null || anchor == null) return const SizedBox.shrink();
    final broken = _dragOffset.distance >= _breakDistance;
    return Positioned(
      left: anchor.dx,
      top: anchor.dy,
      child: IgnorePointer(
        child: SizedBox(
          width: visual.hitWidth,
          height: visual.hitHeight,
          child: broken
              ? const SizedBox.shrink()
              : CustomPaint(
                  key: UnreadBadge.flyingBadgeKey,
                  painter: _UnreadBadgeMorphPainter(
                    color: visual.color,
                    offset: _dragOffset,
                    origin: Offset(
                      visual.hitWidth - visual.visual.width / 2,
                      visual.visual.height / 2,
                    ),
                    broken: false,
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        right: 0,
                        top: 0,
                        child: Transform.translate(
                          offset: _dragOffset,
                          child: _UnreadBadgeBody(
                            label: visual.label,
                            color: visual.color,
                            minimum: widget.chatAvatar
                                ? 17
                                : AppMetric.unreadBadgeMin,
                            fullCount: widget.chatAvatar ? widget.count : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  void _updateDrag(Offset delta) {
    if (!mounted) return;
    setState(() => _dragOffset += delta);
    _dragOverlay?.markNeedsBuild();
  }

  void _reset() {
    if (!mounted) return;
    _removeDragOverlay();
    setState(() {
      _dragging = false;
      _broken = false;
      _dragOffset = Offset.zero;
    });
  }

  void _finishDrag() {
    final onClear = widget.onClear;
    if (onClear != null && _dragOffset.distance >= _breakDistance) {
      setState(() {
        _dragging = false;
        _broken = true;
      });
      _dragOverlay?.markNeedsBuild();
      onClear();
      Future<void>.delayed(const Duration(milliseconds: 180), _reset);
      return;
    }
    _reset();
  }

  @override
  void deactivate() {
    // A row can leave the tree mid-drag (a list rebuild, a topic switch); the
    // overlay entry would otherwise outlive the badge and stay on screen.
    _removeDragOverlay();
    super.deactivate();
  }

  @override
  void dispose() {
    _removeDragOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.count <= 0 || _broken) return const SizedBox.shrink();
    final color = _color(context);
    final label =
        widget.label ??
        context.watch<ThemeController>().formatUnreadCount(widget.count);
    final body = _UnreadBadgeBody(
      label: label,
      color: color,
      minimum: widget.chatAvatar ? 17 : AppMetric.unreadBadgeMin,
      fullCount: widget.chatAvatar ? widget.count : null,
    );
    final visualSize = _visualSize(context, label);
    final hitWidth = math.max(widget.hitSize, visualSize.width);
    final hitHeight = math.max(widget.hitSize, visualSize.height);
    final origin = Offset(
      hitWidth - visualSize.width / 2,
      visualSize.height / 2,
    );
    _visual = (
      color: color,
      label: label,
      visual: visualSize,
      hitWidth: hitWidth,
      hitHeight: hitHeight,
    );
    final flying = _dragging && _dragOverlay != null;
    final draggable = widget.onClear != null;
    // The badge accepts a drag in ANY direction, but it must claim the pointer
    // before the list's scroll or the row's swipe recogniser can: those accept
    // at kTouchSlop, and a pan recogniser only accepts at kPanSlop (larger),
    // so a diagonal gesture used to scroll the list under the badge. This
    // recogniser resolves itself a few pixels sooner and then owns the pointer,
    // which is why nothing else runs while the badge is being dragged. A tap
    // never crosses the threshold and still reaches the row below.
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: draggable
          ? <Type, GestureRecognizerFactory>{
              _FreeDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _FreeDragGestureRecognizer
                  >(_FreeDragGestureRecognizer.new, (recognizer) {
                    recognizer
                      ..onStart = _startDrag
                      ..onUpdate = _updateDrag
                      ..onEnd = _finishDrag
                      ..onCancel = _reset;
                  }),
            }
          : const <Type, GestureRecognizerFactory>{},
      child: SizedBox(
        width: hitWidth,
        height: hitHeight,
        // While the drag is in flight the [Overlay] copy owns the painted
        // pill; keeping the hit box here keeps the pointer alive without a
        // second, clipped copy showing through.
        child: flying
            ? null
            : CustomPaint(
                painter: _UnreadBadgeMorphPainter(
                  color: color,
                  offset: _dragOffset,
                  origin: origin,
                  broken: _dragOffset.distance >= _breakDistance,
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Transform.translate(
                        offset: _dragOffset,
                        child: AnimatedScale(
                          duration: const Duration(milliseconds: 100),
                          scale: _dragging ? 1.06 : 1,
                          child: body,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  // Use the same inherited font and per-font scaler as the visible body.
  // A label/direction-only cache goes stale after content size, OS accessibility
  // or font-family changes, displacing the drag tether from the badge centre.
  Size _visualSize(BuildContext context, String label) {
    final style = DefaultTextStyle.of(context).style.merge(
      AppTextStyle.caption(
        context.colors.badgeText,
        weight: AppTextWeight.medium,
      ),
    );
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final horizontalPadding = label.length > 1 ? (AppSpacing.xs + 1) * 2 : 0.0;
    final minimum = widget.chatAvatar ? 17.0 : AppMetric.unreadBadgeMin;
    final size = Size(
      math.max(minimum, painter.width + horizontalPadding),
      math.max(minimum, painter.height),
    );
    painter.dispose();
    return size;
  }
}

/// Claims a pointer after a small move in any direction, ahead of the scroll
/// and swipe recognisers that accept at kTouchSlop, then reports screen deltas.
class _FreeDragGestureRecognizer extends OneSequenceGestureRecognizer {
  static const double _claimDistance = 8;

  VoidCallback? onStart;
  ValueChanged<Offset>? onUpdate;
  VoidCallback? onEnd;
  VoidCallback? onCancel;

  final Map<int, Offset> _down = <int, Offset>{};
  Offset? _last;
  bool _accepted = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // OneSequenceGestureRecognizer already starts tracking the pointer.
    super.addAllowedPointer(event);
    _down[event.pointer] = event.position;
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final down = _down[event.pointer];
      if (down == null) return;
      if (!_accepted) {
        if ((event.position - down).distance < _claimDistance) return;
        _accepted = true;
        _last = down;
        resolve(GestureDisposition.accepted);
        onStart?.call();
      }
      final last = _last ?? event.position;
      onUpdate?.call(event.position - last);
      _last = event.position;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_accepted) {
        if (event is PointerUpEvent) {
          onEnd?.call();
        } else {
          onCancel?.call();
        }
      } else if (event is PointerUpEvent) {
        // A tap is NOT the badge's gesture. This recogniser sits deeper in the
        // tree than the row's own tap handler, so on the arena's sweep it
        // would win the pointer and silently do nothing — a tap on the pill
        // (whose 44pt touch box covers the avatar's corner) never opened the
        // chat. Rejecting here, before the sweep, hands the tap to the row.
        resolve(GestureDisposition.rejected);
      }
      _down.remove(event.pointer);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  String get debugDescription => 'unread badge drag';

  @override
  void didStopTrackingLastPointer(int pointer) {
    _down.clear();
    _last = null;
    _accepted = false;
  }

  @override
  void dispose() {
    onStart = null;
    onUpdate = null;
    onEnd = null;
    onCancel = null;
    super.dispose();
  }
}

class _UnreadBadgeBody extends StatelessWidget {
  const _UnreadBadgeBody({
    required this.label,
    required this.color,
    required this.minimum,
    this.fullCount,
  });

  final String label;
  final Color color;
  final double minimum;
  final int? fullCount;

  @override
  Widget build(BuildContext context) {
    // A fixed-height row (the topic rail) hands children a bounded cross
    // extent, and the centering Align inside Container would stretch the
    // pill into a vertical strip there. Unbounded input keeps it a dot.
    final body = UnconstrainedBox(
      child: Container(
        constraints: BoxConstraints(minWidth: minimum, minHeight: minimum),
        padding: EdgeInsets.symmetric(
          horizontal: label.length > 1 ? AppSpacing.xs + 1 : 0,
        ),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(
            fullCount != null ? AppRadius.pill : AppMetric.unreadBadgeMin / 2,
          ),
        ),
        child: Text(
          label,
          style: AppTextStyle.caption(
            // Telegram stores the counter's label colour alongside its fill
            // (chats_unreadCounterText), so a theme can darken it for a pale
            // badge instead of being stuck with white.
            context.colors.badgeText,
            weight: AppTextWeight.medium,
          ),
        ),
      ),
    );
    return fullCount == null
        ? body
        : Semantics(
            label: fullCount.toString(),
            excludeSemantics: true,
            child: body,
          );
  }
}

class _UnreadBadgeMorphPainter extends CustomPainter {
  const _UnreadBadgeMorphPainter({
    required this.color,
    required this.offset,
    required this.origin,
    required this.broken,
  });

  final Color color;
  final Offset offset;
  final Offset origin;
  final bool broken;

  @override
  void paint(Canvas canvas, Size size) {
    final distance = offset.distance;
    if (broken || distance < 3 || size.isEmpty) return;

    final target = origin + offset;
    final progress = (distance / _UnreadBadgeState._breakDistance).clamp(
      0.0,
      1.0,
    );
    final width = math.max(
      6.0,
      AppMetric.unreadBadgeMin * (0.72 - progress * 0.36),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;

    final normal = distance == 0
        ? Offset.zero
        : Offset(-offset.dy / distance, offset.dx / distance);
    final bend = normal * math.min(7.0, distance * 0.16);
    final path = Path()
      ..moveTo(origin.dx, origin.dy)
      ..quadraticBezierTo(
        origin.dx + offset.dx * 0.5 + bend.dx,
        origin.dy + offset.dy * 0.5 + bend.dy,
        target.dx,
        target.dy,
      );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _UnreadBadgeMorphPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.offset != offset ||
      oldDelegate.origin != origin ||
      oldDelegate.broken != broken;
}

/// Group role tag: owner = yellow, admin = teal, member = slate, channel = pink.
class RoleTag extends StatelessWidget {
  const RoleTag({
    super.key,
    required this.role,
    this.title,
    this.connectedToTrailing = false,
    this.fontSize,
  });
  final MemberRole role;
  final String? title;
  final bool connectedToTrailing;
  final double? fontSize;

  Color get _color => switch (role) {
    MemberRole.owner => const Color(0xFFFFB300),
    MemberRole.admin => const Color(0xFF16B0A0),
    MemberRole.member => const Color(0xFF69727E),
    MemberRole.channel => const Color(0xFFE85D9E),
  };

  String get _label {
    if (title != null && title!.isNotEmpty) return title!;
    return switch (role) {
      MemberRole.owner => AppStrings.t(AppStringKeys.commonUiGroupOwner),
      MemberRole.admin => AppStrings.t(AppStringKeys.groupManagementLogAdmin),
      MemberRole.member => AppStrings.t(AppStringKeys.roleBadgeMember),
      MemberRole.channel => AppStrings.t(
        AppStringKeys.appearanceChatViewChannel,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: connectedToTrailing
          ? const ValueKey('connectedSenderRoleTag')
          : null,
      padding: connectedToTrailing
          ? const EdgeInsets.symmetric(horizontal: 5, vertical: 2)
          : const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs + 1,
              vertical: 1.5,
            ),
      decoration: BoxDecoration(
        color: _color,
        borderRadius: connectedToTrailing
            ? const BorderRadiusDirectional.only(
                topStart: Radius.circular(8),
                bottomStart: Radius.circular(8),
              )
            : BorderRadius.circular(AppRadius.sm),
        boxShadow: connectedToTrailing
            ? const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Text(
        _label.l10n(context),
        style: AppTextStyle.tiny(
          // White was 1.8:1 on the owner's yellow.
          readableForeground(_color),
          weight: AppTextWeight.medium,
        ).copyWith(fontSize: fontSize),
      ),
    );
  }
}

/// Small solid dot (muted unread indicator / tab markers).
class RedDot extends StatelessWidget {
  const RedDot({super.key, this.size = 9, this.muted = false});
  final double size;
  final bool muted;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: muted ? context.colors.textTertiary : AppTheme.unreadBadge,
      shape: BoxShape.circle,
    ),
  );
}

/// Thin inset list divider.
class InsetDivider extends StatelessWidget {
  const InsetDivider({super.key, this.leadingInset = 76});
  final double leadingInset;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: leadingInset),
    child: Container(height: AppMetric.divider, color: context.colors.divider),
  );
}

/// Divider aligned with the title column of a canonical settings row.
///
/// Use [SettingsDivider.text] for a text-only selection list. Keeping these
/// two alignments named prevents pages from inventing nearly-identical magic
/// numbers such as 47, 48, 52, 54, 58, or 62.
/// The one set of measurements every settings page is drawn with.
///
/// Rows, headings, notes, dividers, choices, fields and buttons all read these,
/// so their left edges and text sizes agree on a pointer-driven desktop as well
/// as on touch. A page that needs a row of its own should start from here too.
abstract final class SettingsMetrics {
  static bool get _dense => isDesktopTargetPlatform();

  /// Left edge shared by row text, section headings and notes.
  static double get inset => _dense ? AppSpacing.lg : AppSpacing.xxl;

  static double get gap => _dense ? AppSpacing.md : AppSpacing.lg;

  /// Where a row's title starts when it has a leading icon.
  static double get iconTextInset => inset + AppIconSize.xl + gap;

  static double get rowHeight => SettingsRow.resolveHeight();

  static double get buttonHeight => _dense ? 38 : 48;

  static TextStyle title(Color color) =>
      _dense ? AppTextStyle.callout(color) : AppTextStyle.body(color);

  static TextStyle value(Color color) =>
      _dense ? AppTextStyle.caption(color) : AppTextStyle.footnote(color);

  /// Maps the two named divider insets to where the titles really start.
  static double divider(double named) => switch (named) {
    AppMetric.settingsIconDividerInset when _dense => iconTextInset,
    AppMetric.settingsTextDividerInset => inset,
    _ => named,
  };
}

class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key})
    : leadingInset = AppMetric.settingsIconDividerInset;

  const SettingsDivider.text({super.key})
    : leadingInset = AppMetric.settingsTextDividerInset;

  final double leadingInset;

  @override
  Widget build(BuildContext context) =>
      InsetDivider(leadingInset: SettingsMetrics.divider(leadingInset));
}

/// Standard grouped settings card. Use this for left-label/right-value rows
/// instead of duplicating per-screen private `_settingsCard` variants.
/// Label above a group of settings rows.
///
/// Every settings screen used to define its own: sixteen private copies under
/// five names, with three paddings, two sizes, two colours, and one that
/// uppercased its text. This is the one shape they all share.
class SettingsSectionHeader extends StatelessWidget {
  /// [titleKey] is an `AppStringKeys` constant.
  const SettingsSectionHeader(this.titleKey, {super.key, this.text, this.color})
    : assert(
        titleKey != null || text != null,
        'a section header needs a key or literal text',
      );

  /// For a label that is data rather than copy — a folder name, say.
  const SettingsSectionHeader.text(String this.text, {super.key, this.color})
    : titleKey = null;

  final String? titleKey;
  final String? text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SettingsMetrics.inset,
        AppSpacing.xxl,
        SettingsMetrics.inset,
        AppSpacing.sm,
      ),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          text ?? AppStrings.t(titleKey!),
          style: TextStyle(
            fontSize: AppTextSize.footnote,
            color: color ?? context.colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.children,
    this.margin,
    this.addDividers = false,
    this.dividerInset = AppMetric.settingsIconDividerInset,
  });

  /// A grouped row card that owns divider placement as well as its surface.
  const SettingsCard.rows({
    super.key,
    required List<Widget> rows,
    this.margin,
    this.dividerInset = AppMetric.settingsIconDividerInset,
  }) : children = rows,
       addDividers = true;

  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  final bool addDividers;
  final double dividerInset;

  /// A row without an icon starts at the card's own inset, and so must the
  /// line above it, whatever the card asked for.
  static bool _hasNoLeading(Widget row) => switch (row) {
    SettingsRow(:final leading) => leading == null,
    SettingsSwitchRow(:final leading) => leading == null,
    SettingsChoiceRow(:final leading) => leading == null,
    SettingsFieldRow(:final leading) => leading == null,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final effectiveChildren = addDividers && children.length > 1
        ? <Widget>[
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0)
                InsetDivider(
                  leadingInset: SettingsMetrics.divider(
                    _hasNoLeading(children[index])
                        ? AppMetric.settingsTextDividerInset
                        : dividerInset,
                  ),
                ),
              children[index],
            ],
          ]
        : children;
    final card = Container(
      // A card holding one short line is as wide as the ones around it.
      width: double.infinity,
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: CardHoverTint(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: effectiveChildren,
        ),
      ),
    );
    return margin == null ? card : Padding(padding: margin!, child: card);
  }
}

/// A complete settings section: optional label, canonical card, canonical
/// row dividers. This is the preferred unit inside [SettingsListView].
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.rows,
    this.titleKey,
    this.title,
    this.headerColor,
    this.dividerInset = AppMetric.settingsIconDividerInset,
  }) : assert(
         titleKey == null || title == null,
         'use either a localization key or literal section title',
       );

  final String? titleKey;
  final String? title;
  final Color? headerColor;
  final List<Widget> rows;
  final double dividerInset;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (titleKey != null)
        SettingsSectionHeader(titleKey, color: headerColor)
      else if (title != null)
        SettingsSectionHeader.text(title!, color: headerColor),
      SettingsCard.rows(rows: rows, dividerInset: dividerInset),
    ],
  );
}

/// Explanatory copy associated with the settings section immediately above.
class SettingsNote extends StatelessWidget {
  const SettingsNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      SettingsMetrics.inset,
      AppSpacing.sm,
      SettingsMetrics.inset,
      0,
    ),
    child: Text(
      text.l10n(context),
      style: AppTextStyle.footnote(
        context.colors.textSecondary,
      ).copyWith(height: 1.35),
    ),
  );
}

/// Card surface holding arbitrary content rather than a list of rows.
///
/// [SettingsCard] is a column of rows and clips to its own corners, which is
/// wrong for a chart, a paragraph, a slider or a wrap of chips. Those used to
/// hand-roll the same BoxDecoration, which is how the corner radius drifted
/// across seven values in the first place.
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.clipBehavior = Clip.none,
  });

  final Widget child;

  /// Null leaves the child to manage its own insets, which several panels do.
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// Set when the child paints into the corners — a list or an image.
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final panel = Container(
      padding: padding,
      clipBehavior: clipBehavior,
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: CardHoverTint(child: child),
    );
    return margin == null ? panel : Padding(padding: margin!, child: panel);
  }
}

/// Standard line icon for a settings row.
///
/// Detail screens use one accent-coloured glyph treatment. The coloured tile
/// remains available for the top-level settings index, where it distinguishes
/// destinations rather than controls within one screen.
class SettingsLeadingIcon extends StatelessWidget {
  const SettingsLeadingIcon({super.key, required this.icon, this.color});

  final AppIconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      AppIcon(icon, size: AppIconSize.xl, color: color ?? AppTheme.brand);
}

/// Colored settings glyph tile used by the main settings list and nested
/// settings menus. The 28 px tile has a 7 px radius and a centered 15 px white
/// glyph, including on yellow and other light backgrounds.
class SettingsIconTile extends StatelessWidget {
  const SettingsIconTile({
    super.key,
    required this.icon,
    required this.backgroundColor,
    this.size = 28,
    this.iconSize = 15,
    this.radius = 7,
  });

  final AppIconData icon;
  final Color backgroundColor;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final pointerDense = isDesktopTargetPlatform();
    final effectiveSize = pointerDense && size == 28 ? 24.0 : size;
    final effectiveIconSize = pointerDense && iconSize == 15 ? 13.0 : iconSize;
    final effectiveRadius = pointerDense && radius == 7 ? 6.0 : radius;
    return Container(
      width: effectiveSize,
      height: effectiveSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(effectiveRadius),
      ),
      child: AppIcon(
        icon,
        size: effectiveIconSize,
        color: const Color(0xFFFFFFFF),
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.value = '',
    this.leading,
    this.onTap,
    this.showChevron = true,
    this.height = AppMetric.settingsRowHeight,
    this.leadingInset = AppMetric.settingsLeadingInset,
    this.trailing,
    this.titleColor,
    this.subtitle,
    this.subtitleMaxLines = 2,
    this.enabled = true,
  });

  final String title;
  final String value;
  final Widget? leading;
  final VoidCallback? onTap;

  /// An arrow only ever shows on a row that leads somewhere: without [onTap]
  /// there is none.
  final bool showChevron;
  final double height;
  final double leadingInset;
  final Widget? trailing;
  final Color? titleColor;
  final String? subtitle;

  /// Null lets an explanatory subtitle wrap in full, as [SettingsSwitchRow]
  /// subtitles do; the default keeps short descriptions to two lines.
  final int? subtitleMaxLines;
  final bool enabled;

  /// The height a settings row of [height] actually resolves to. Exposed so a
  /// hand-rolled row that has to line up with the settings rows around it can
  /// read the rule instead of hard-coding a number and drifting on desktop,
  /// where rows compress well below [AppMetric.settingsRowHeight].
  static double resolveHeight([double height = AppMetric.settingsRowHeight]) =>
      isDesktopTargetPlatform() && height >= AppMetric.compactSettingsRowHeight
      ? 42.0
      : height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pointerDense = isDesktopTargetPlatform();
    final effectiveHeight = resolveHeight(height);
    final effectiveLeadingInset =
        pointerDense && leadingInset == AppMetric.settingsLeadingInset
        ? AppSpacing.lg
        : leadingInset;
    final horizontalGap = pointerDense ? AppSpacing.md : AppSpacing.lg;
    final verticalPadding = pointerDense ? AppSpacing.sm : AppSpacing.md;
    final trailingSwitch = trailing is AppSwitch
        ? trailing! as AppSwitch
        : null;
    return AppInteractiveSurface(
      enabled: enabled,
      onTap: enabled ? onTap : null,
      hoverColor: CardHoverTint.color,
      toggled: onTap == null ? null : trailingSwitch?.value,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: effectiveHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: effectiveLeadingInset,
            top: verticalPadding,
            right: pointerDense
                ? AppSpacing.lg
                : AppMetric.settingsTrailingInset,
            bottom: verticalPadding,
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                SizedBox(width: horizontalGap),
              ],
              Expanded(
                flex: trailing == null && value.isNotEmpty ? 3 : 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.l10n(context),
                      style: pointerDense
                          ? AppTextStyle.callout(
                              enabled
                                  ? titleColor ?? c.textPrimary
                                  : c.textTertiary,
                            )
                          : AppTextStyle.body(
                              enabled
                                  ? titleColor ?? c.textPrimary
                                  : c.textTertiary,
                            ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        subtitle!.l10n(context),
                        maxLines: subtitleMaxLines,
                        overflow: subtitleMaxLines == null
                            ? null
                            : TextOverflow.ellipsis,
                        style: AppTextStyle.footnote(c.textTertiary),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null || value.isNotEmpty) ...[
                SizedBox(width: horizontalGap),
                if (trailing != null)
                  onTap == null
                      ? trailing!
                      : ExcludeSemantics(
                          child: ExcludeFocus(
                            child: IgnorePointer(child: trailing!),
                          ),
                        )
                else
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: Text(
                          value.l10n(context),
                          textAlign: TextAlign.right,
                          style: pointerDense
                              ? AppTextStyle.caption(c.textTertiary)
                              : AppTextStyle.footnote(c.textTertiary),
                        ),
                      ),
                    ),
                  ),
              ],
              if (showChevron && onTap != null) ...[
                SizedBox(width: pointerDense ? AppSpacing.sm : AppSpacing.md),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: pointerDense ? AppIconSize.sm : AppIconSize.chevron,
                  color: c.textTertiary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One option of a pick-one list: the whole row selects, a tick marks the
/// current choice. Settings pages used five different marks for this.
class SettingsChoiceRow extends StatelessWidget {
  const SettingsChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.leading,
    this.enabled = true,
  });

  final String title;
  final bool selected;
  final VoidCallback? onTap;
  final String? subtitle;
  final Widget? leading;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    child: SettingsRow(
      title: title,
      subtitle: subtitle,
      subtitleMaxLines: null,
      leading: leading,
      enabled: enabled,
      showChevron: false,
      onTap: onTap,
      // The tick keeps its width when absent, so titles never re-wrap.
      trailing: SizedBox.square(
        dimension: AppIconSize.lg,
        child: selected
            ? AppIcon(
                HeroAppIcons.check,
                size: AppIconSize.lg,
                color: AppTheme.brand,
              )
            : null,
      ),
    ),
  );
}

/// A labelled text field drawn as a settings row.
class SettingsFieldRow extends StatelessWidget {
  const SettingsFieldRow({
    super.key,
    required this.label,
    required this.field,
    this.leading,
  });

  final String label;

  /// Usually a collapsed, right-aligned [TextField] styled with
  /// [SettingsMetrics.title].
  final Widget field;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: SettingsMetrics.rowHeight),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: SettingsMetrics.inset),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            SizedBox(width: SettingsMetrics.gap),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 72, maxWidth: 220),
            child: ExcludeSemantics(
              child: Text(
                label.l10n(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SettingsMetrics.title(context.colors.textPrimary),
              ),
            ),
          ),
          SizedBox(width: SettingsMetrics.gap),
          Expanded(
            // The label belongs to the field: read apart, the field had none.
            child: MergeSemantics(
              child: Semantics(label: label.l10n(context), child: field),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A text field that fills a [SettingsPanel]: one line, or a taller box when
/// [minLines] asks for it. The panel names it, so it carries only a hint.
class SettingsTextBox extends StatelessWidget {
  const SettingsTextBox({
    super.key,
    required this.controller,
    this.hint = '',
    this.prefix = '',
    this.maxLength,
    this.minLines = 1,
    this.maxLines = 1,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hint;

  /// Always shown in front of the text and not part of it: "@", "/".
  final String prefix;
  final int? maxLength;
  final int minLines;
  final int maxLines;
  final bool autofocus;

  static const double _inset = 14;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final field = TextField(
      controller: controller,
      autofocus: autofocus,
      autocorrect: maxLines > 1,
      maxLength: maxLength,
      minLines: minLines,
      maxLines: maxLines,
      style: SettingsMetrics.title(c.textPrimary),
      cursorColor: AppTheme.brand,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        counterText: '',
        contentPadding: EdgeInsetsDirectional.fromSTEB(
          prefix.isEmpty ? _inset : AppSpacing.xs,
          _inset,
          _inset,
          _inset,
        ),
        hintText: hint.l10n(context),
        hintStyle: SettingsMetrics.title(c.textTertiary),
      ),
    );
    if (prefix.isEmpty) return field;
    return Row(
      children: [
        const SizedBox(width: _inset),
        ExcludeSemantics(
          child: Text(prefix, style: SettingsMetrics.title(c.textSecondary)),
        ),
        Expanded(child: field),
      ],
    );
  }
}

enum SettingsButtonKind { primary, secondary, destructive }

/// The full-width button under a settings form.
class SettingsButton extends StatelessWidget {
  const SettingsButton({
    super.key,
    required this.label,
    required this.onTap,
    this.kind = SettingsButtonKind.primary,
    this.busy = false,
    this.icon,
  });

  final String label;

  /// Null draws the button dimmed and inert.
  final VoidCallback? onTap;
  final SettingsButtonKind kind;
  final bool busy;
  final AppIconData? icon;

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = switch (kind) {
      SettingsButtonKind.primary => (AppTheme.brand, AppTheme.onBrand),
      SettingsButtonKind.secondary => (context.colors.card, AppTheme.brand),
      SettingsButtonKind.destructive => (context.colors.card, AppTheme.tagRed),
    };
    final enabled = onTap != null && !busy;
    return Opacity(
      opacity: enabled || busy ? 1 : 0.4,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: AppInteractiveSurface(
          semanticLabel: label.l10n(context),
          enabled: enabled,
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: SettingsMetrics.buttonHeight,
              minWidth: double.infinity,
            ),
            child: Center(
              // Without it a bar at the bottom of a page grows to fill it.
              heightFactor: 1,
              child: busy
                  ? AppActivityIndicator(size: AppIconSize.lg, color: ink)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          AppIcon(icon!, size: AppIconSize.lg, color: ink),
                          const SizedBox(width: AppSpacing.md),
                        ],
                        Flexible(
                          child: Text(
                            label.l10n(context),
                            textAlign: TextAlign.center,
                            style: SettingsMetrics.title(
                              ink,
                            ).copyWith(fontWeight: AppTextWeight.medium),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Project-native switch used instead of Material/Cupertino controls.
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pointerDense = isDesktopTargetPlatform();
    final width = pointerDense ? 38.0 : 50.0;
    final height = pointerDense ? 22.0 : 30.0;
    final padding = pointerDense ? 2.0 : 2.0;
    final handleSize = pointerDense ? 18.0 : 26.0;
    final trackColor = value
        ? AppTheme.brand
        : c.textTertiary.withValues(alpha: 0.5);
    // The active handle sits on the accent, so it follows the theme's own
    // on-accent token rather than the page brightness — a light accent needs a
    // dark handle whatever the rest of the theme is doing. Off, the handle
    // sits on the neutral track and stays white.
    final handleColor = value ? c.onAccent : const Color(0xFFFFFFFF);
    return AppInteractiveSurface(
      semanticLabel:
          semanticLabel ??
          AppStrings.t(
            value
                ? AppStringKeys.privacyEnabled
                : AppStringKeys.privacyDisabled,
          ),
      toggled: value,
      onTap: enabled ? () => onChanged(!value) : null,
      enabled: enabled,
      borderRadius: BorderRadius.circular(height / 2),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1 : 0.45,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: width,
          height: height,
          padding: EdgeInsets.all(padding),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: handleSize,
              height: handleSize,
              decoration: BoxDecoration(
                color: handleColor,
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x30000000),
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Owned square selection control used where a persistent opt-in must be
/// explicit. It intentionally does not inherit platform checkbox styling.
class AppCheckbox extends StatelessWidget {
  const AppCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.size = 22,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final foreground = enabled ? c.textPrimary : c.textTertiary;
    return AppInteractiveSurface(
      checked: value,
      onTap: enabled ? () => onChanged(!value) : null,
      enabled: enabled,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: enabled ? 1 : 0.42,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: value ? AppTheme.brand : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: value ? AppTheme.brand : foreground,
              width: 1.6,
            ),
          ),
          child: value
              ? AppIcon(
                  HeroAppIcons.check,
                  size: size * 0.62,
                  color: const Color(0xFFFFFFFF),
                )
              : null,
        ),
      ),
    );
  }
}

/// Pill-shaped filter chip for a settings list's segmented header.
///
/// Data & Storage and Downloads each grew their own: different radii (8/18 vs
/// 16), different selected fills (a neutral wash vs an accent tint), one
/// density-aware and one not, one reachable by keyboard and screen reader and
/// one a bare GestureDetector. This is the union of the better halves, so a
/// new filter strip does not start a third dialect.
class SettingsFilterChip extends StatelessWidget {
  const SettingsFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.trailingLabel,
    this.expand = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final AppIconData? icon;

  /// Quiet secondary value after the label — a size, a count.
  final String? trailingLabel;

  /// Fills the available width, for a strip that divides a row evenly rather
  /// than sitting inline.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dense = isDesktopTargetPlatform();
    final radius = BorderRadius.circular(dense ? 8 : 18);
    // Selected reads as the accent, not a grey wash, and takes it from the
    // palette so an imported theme moves it.
    final foreground = selected ? c.linkBlue : c.textSecondary;
    final label$ = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: foreground,
        fontSize: dense ? AppTextSize.footnote : AppTextSize.callout,
        fontWeight: selected ? AppTextWeight.medium : AppTextWeight.regular,
      ),
    );
    return AppInteractiveSurface(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      borderRadius: radius,
      child: Container(
        constraints: BoxConstraints(minHeight: dense ? 36 : 42),
        padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 13),
        decoration: BoxDecoration(
          color: selected ? c.linkBlue.withValues(alpha: 0.13) : c.card,
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          // A vertical rail wants its glyphs on one straight edge to scan;
          // an inline chip centres its own content.
          mainAxisAlignment: expand
              ? MainAxisAlignment.start
              : MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              AppIcon(icon!, size: dense ? 15 : 18, color: foreground),
              const SizedBox(width: AppSpacing.sm),
            ],
            if (expand) Flexible(child: label$) else label$,
            if (trailingLabel != null && !expand) ...[
              const SizedBox(width: AppSpacing.sm),
              Text(
                trailingLabel!,
                style: TextStyle(
                  color: c.textTertiary,
                  fontSize: AppTextSize.tiny + 1,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.leading,
    this.subtitle,
    this.enabled = true,
    this.height = AppMetric.settingsRowHeight,
    this.leadingInset = AppMetric.settingsLeadingInset,
    this.titleColor,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget? leading;

  /// Explanatory line under the title, for a switch whose effect is not
  /// obvious from its label alone.
  final String? subtitle;

  /// A disabled row still reads, but dims and stops responding — used where
  /// the platform, not the user, decides.
  final bool enabled;

  final double height;
  final double leadingInset;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pointerDense = isDesktopTargetPlatform();
    final effectiveHeight = SettingsRow.resolveHeight(height);
    final effectiveLeadingInset =
        pointerDense && leadingInset == AppMetric.settingsLeadingInset
        ? AppSpacing.lg
        : leadingInset;
    final horizontalGap = pointerDense ? AppSpacing.md : AppSpacing.lg;
    final verticalPadding = pointerDense ? AppSpacing.sm : AppSpacing.md;
    return AppInteractiveSurface(
      toggled: value,
      enabled: enabled,
      onTap: enabled ? () => onChanged(!value) : null,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: effectiveHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: effectiveLeadingInset,
            top: verticalPadding,
            right: pointerDense
                ? AppSpacing.lg
                : AppMetric.settingsTrailingInset,
            bottom: verticalPadding,
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                SizedBox(width: horizontalGap),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.l10n(context),
                      style: pointerDense
                          ? AppTextStyle.callout(
                              enabled
                                  ? titleColor ?? c.textPrimary
                                  : c.textTertiary,
                            )
                          : AppTextStyle.body(
                              enabled
                                  ? titleColor ?? c.textPrimary
                                  : c.textTertiary,
                            ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        subtitle!.l10n(context),
                        style: AppTextStyle.footnote(c.textTertiary),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: horizontalGap),
              ExcludeSemantics(
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: AppSwitch(
                      value: value,
                      onChanged: onChanged,
                      enabled: enabled,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Project-owned activity glyph used instead of platform-styled progress
/// indicators.
class AppActivityIndicator extends StatefulWidget {
  const AppActivityIndicator({super.key, this.size = 26, this.color});

  final double size;
  final Color? color;

  @override
  State<AppActivityIndicator> createState() => _AppActivityIndicatorState();
}

class _AppActivityIndicatorState extends State<AppActivityIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppStrings.t(AppStringKeys.topicChatLoading),
    // Own layer, or the 60 Hz spin repaints whatever list or button hosts it.
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => Transform.rotate(
          angle: _controller.value * math.pi * 2,
          child: child,
        ),
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _ActivityRingPainter(
            widget.color ?? context.colors.linkBlue,
          ),
        ),
      ),
    ),
  );
}

/// A bright arc over a faint full ring. The spinner used to be the
/// refresh icon turning, which reads as a button.
class _ActivityRingPainter extends CustomPainter {
  const _ActivityRingPainter(
    this.color, {
    this.start = 0,
    this.sweep = math.pi * 0.75,
  });

  final Color color;
  final double start;
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = (size.shortestSide / 11).clamp(1.5, 3.0);
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      paint..color = color.withValues(alpha: color.a * 0.18),
    );
    canvas.drawArc(rect, start, sweep, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_ActivityRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.sweep != sweep;
}

/// How far something has come, as a ring; [value] null turns like
/// [AppActivityIndicator] until there is a number.
class AppProgressRing extends StatelessWidget {
  const AppProgressRing({
    super.key,
    required this.value,
    required this.size,
    this.color,
  });

  final double? value;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final progress = value?.clamp(0.0, 1.0);
    if (progress == null) return AppActivityIndicator(size: size, color: color);
    return Semantics(
      value: '${(progress * 100).round()}%',
      child: CustomPaint(
        size: Size.square(size),
        painter: _ActivityRingPainter(
          color ?? context.colors.linkBlue,
          start: -math.pi / 2,
          sweep: math.pi * 2 * progress,
        ),
      ),
    );
  }
}

/// Project-owned progress track. Without a [value] a short piece runs along
/// it: something is happening, and nobody knows yet how much is left.
class AppProgressBar extends StatelessWidget {
  const AppProgressBar({
    super.key,
    required this.value,
    this.height = 3,
    this.color,
    this.trackColor,
  });

  final double? value;
  final double height;
  final Color? color;
  final Color? trackColor;

  @override
  Widget build(BuildContext context) {
    final progress = value?.clamp(0.0, 1.0);
    if (progress == null) {
      return _RunningBar(
        height: height,
        color: color ?? context.colors.linkBlue,
        trackColor: trackColor ?? context.colors.divider,
      );
    }
    return Semantics(
      value: '${(progress * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: trackColor ?? context.colors.divider,
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  width: constraints.maxWidth * progress,
                  color: color ?? context.colors.linkBlue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RunningBar extends StatefulWidget {
  const _RunningBar({
    required this.height,
    required this.color,
    required this.trackColor,
  });

  final double height;
  final Color color;
  final Color trackColor;

  @override
  State<_RunningBar> createState() => _RunningBarState();
}

class _RunningBarState extends State<_RunningBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppStrings.t(AppStringKeys.topicChatLoading),
    // Own layer, or the page around it is painted again with every frame.
    child: RepaintBoundary(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: CustomPaint(
          painter: _RunningBarPainter(
            _controller,
            color: widget.color,
            trackColor: widget.trackColor,
          ),
        ),
      ),
    ),
  );
}

class _RunningBarPainter extends CustomPainter {
  _RunningBarPainter(
    this.position, {
    required this.color,
    required this.trackColor,
  }) : super(repaint: position);

  final Animation<double> position;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas
      ..clipRRect(shape)
      ..drawRRect(shape, Paint()..color = trackColor);
    final length = size.width * 0.32;
    final start =
        Curves.easeInOut.transform(position.value) * (size.width + length) -
        length;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(start, 0, length, size.height),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_RunningBarPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.trackColor != trackColor;
}

/// Project-owned single-value scrubber with pointer, keyboard and assistive
/// technology adjustment contracts.
class AppValueScrubber extends StatelessWidget {
  const AppValueScrubber({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.semanticLabel,
    this.semanticValue,
    this.semanticValueFormatter,
    this.step,
    this.divisions,
    this.compact = false,
    this.focusNode,
    this.onChangeEnd,
    this.color,
    this.trackColor,
  });

  final double value;
  final double min;
  final double max;

  /// Null shows the value and takes no input.
  final ValueChanged<double>? onChanged;

  /// Once a drag, a click or a key press is through.
  final ValueChanged<double>? onChangeEnd;

  /// Lets the thumb rest only on this many even steps.
  final int? divisions;
  final Color? color;
  final Color? trackColor;
  final String semanticLabel;
  final String? semanticValue;
  final String Function(double value)? semanticValueFormatter;
  final double? step;
  final FocusNode? focusNode;

  /// Slimmer track and thumb, for a scrubber sitting inline in a toolbar.
  final bool compact;

  /// One step up or down, as an arrow key does.
  void adjust(int direction) {
    final step = this.step ?? math.max(0.000001, max - min) / (divisions ?? 20);
    final next = (value + step * direction).clamp(min, max);
    onChanged?.call(next);
    onChangeEnd?.call(next);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final range = math.max(0.000001, max - min);
      final progress = ((value - min) / range).clamp(0.0, 1.0);
      final thumbRadius = compact ? 6.0 : 9.0;
      final trackWidth = math.max(1.0, constraints.maxWidth - thumbRadius * 2);
      final divisions = this.divisions;
      final adjustment = step ?? range / (divisions ?? 20);
      final onChanged = this.onChanged;
      var latest = value;
      void change(double next) {
        final steps = divisions;
        final snapped = steps == null
            ? next
            : min + ((next - min) / range * steps).round() * range / steps;
        latest = snapped.clamp(min, max);
        onChanged?.call(latest);
      }

      final decreased = (value - adjustment).clamp(min, max);
      final increased = (value + adjustment).clamp(min, max);
      String fallbackValue(double next) =>
          '${(((next - min) / range).clamp(0.0, 1.0) * 100).round()}%';
      String formattedValue(double next) =>
          semanticValueFormatter?.call(next) ?? fallbackValue(next);

      void updateFromOffset(double dx) => change(
        min + ((dx - thumbRadius) / trackWidth).clamp(0.0, 1.0) * range,
      );
      void adjust(int direction) {
        change((value + adjustment * direction).clamp(min, max));
        onChangeEnd?.call(latest);
      }

      return FocusableActionDetector(
        focusNode: focusNode,
        enabled: onChanged != null,
        shortcuts: _scrubberShortcuts,
        actions: <Type, Action<Intent>>{
          _ScrubberAdjustIntent: CallbackAction<_ScrubberAdjustIntent>(
            onInvoke: (intent) {
              adjust(intent.direction);
              return null;
            },
          ),
        },
        child: Semantics(
          slider: true,
          label: semanticLabel,
          value: semanticValue ?? formattedValue(value),
          increasedValue: formattedValue(increased),
          decreasedValue: formattedValue(decreased),
          onIncrease: onChanged == null ? null : () => adjust(1),
          onDecrease: onChanged == null ? null : () => adjust(-1),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapDown: onChanged == null
                ? null
                : (event) => updateFromOffset(event.localPosition.dx),
            onTapUp: onChanged == null
                ? null
                : (event) {
                    updateFromOffset(event.localPosition.dx);
                    onChangeEnd?.call(latest);
                  },
            onHorizontalDragUpdate: onChanged == null
                ? null
                : (event) => updateFromOffset(event.localPosition.dx),
            onHorizontalDragEnd: onChanged == null
                ? null
                : (event) {
                    updateFromOffset(event.localPosition.dx);
                    onChangeEnd?.call(latest);
                  },
            child: SizedBox(
              height: compact ? 44 : 48,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: thumbRadius,
                    right: thumbRadius,
                    child: Container(
                      height: compact ? 3 : 4,
                      decoration: BoxDecoration(
                        color: trackColor ?? context.colors.divider,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: thumbRadius,
                    width: trackWidth * progress,
                    child: Container(
                      height: compact ? 3 : 4,
                      decoration: BoxDecoration(
                        color: color ?? AppTheme.brand,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: thumbRadius + trackWidth * progress - thumbRadius,
                    child: Container(
                      width: compact ? 12 : 18,
                      height: compact ? 12 : 18,
                      decoration: BoxDecoration(
                        color: color ?? AppTheme.brand,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: context.colors.card,
                          width: compact ? 1.5 : 2,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x28000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Project-owned two-thumb scrubber for lossless trim bounds.
class AppRangeScrubber extends StatefulWidget {
  const AppRangeScrubber({
    super.key,
    required this.start,
    required this.end,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.semanticLabel,
    this.semanticValue,
    this.step,
    this.minimumGap = 0,
  });

  final double start;
  final double end;
  final double min;
  final double max;
  final double minimumGap;
  final void Function(double start, double end) onChanged;
  final String semanticLabel;
  final String? semanticValue;
  final double? step;

  @override
  State<AppRangeScrubber> createState() => _AppRangeScrubberState();
}

class _AppRangeScrubberState extends State<AppRangeScrubber> {
  bool _movesStart = false;

  void _selectThumb(double value) {
    _movesStart = (value - widget.start).abs() <= (value - widget.end).abs();
  }

  void _update(double value) {
    if (_movesStart) {
      widget.onChanged(
        value.clamp(widget.min, widget.end - widget.minimumGap),
        widget.end,
      );
    } else {
      widget.onChanged(
        widget.start,
        value.clamp(widget.start + widget.minimumGap, widget.max),
      );
    }
  }

  void _adjustThumb(bool start, int direction) {
    final range = math.max(0.000001, widget.max - widget.min);
    final adjustment = widget.step ?? range / 20;
    _movesStart = start;
    _update((start ? widget.start : widget.end) + adjustment * direction);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final range = math.max(0.000001, widget.max - widget.min);
      final start = ((widget.start - widget.min) / range).clamp(0.0, 1.0);
      final end = ((widget.end - widget.min) / range).clamp(0.0, 1.0);
      final trackWidth = math.max(1.0, constraints.maxWidth - 44);
      final normalizedAdjustment = widget.step == null
          ? 0.05
          : widget.step! / range;
      double valueAt(double dx) =>
          widget.min + ((dx - 22) / trackWidth).clamp(0.0, 1.0) * range;

      return GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        onTapDown: (event) {
          final value = valueAt(event.localPosition.dx);
          _selectThumb(value);
          _update(value);
        },
        onHorizontalDragStart: (event) =>
            _selectThumb(valueAt(event.localPosition.dx)),
        onHorizontalDragUpdate: (event) =>
            _update(valueAt(event.localPosition.dx)),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: widget.semanticLabel,
          value:
              widget.semanticValue ??
              '${(start * 100).round()}%–${(end * 100).round()}%',
          child: SizedBox(
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  left: 22,
                  right: 22,
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Positioned(
                  left: 22 + trackWidth * start,
                  width: trackWidth * (end - start),
                  child: Container(height: 4, color: AppTheme.brand),
                ),
                for (final thumb in [(true, start), (false, end)])
                  Positioned(
                    left: trackWidth * thumb.$2,
                    child: FocusableActionDetector(
                      onFocusChange: (focused) {
                        if (focused) _movesStart = thumb.$1;
                      },
                      shortcuts: _scrubberShortcuts,
                      actions: <Type, Action<Intent>>{
                        _ScrubberAdjustIntent:
                            CallbackAction<_ScrubberAdjustIntent>(
                              onInvoke: (intent) {
                                _adjustThumb(thumb.$1, intent.direction);
                                return null;
                              },
                            ),
                      },
                      child: Semantics(
                        slider: true,
                        label:
                            '${widget.semanticLabel}, ${AppStrings.t(thumb.$1 ? AppStringKeys.businessToolsStarts : AppStringKeys.businessToolsEnds)}',
                        value: '${(thumb.$2 * 100).round()}%',
                        increasedValue:
                            '${((thumb.$2 + normalizedAdjustment).clamp(0.0, 1.0) * 100).round()}%',
                        decreasedValue:
                            '${((thumb.$2 - normalizedAdjustment).clamp(0.0, 1.0) * 100).round()}%',
                        onIncrease: () => _adjustThumb(thumb.$1, 1),
                        onDecrease: () => _adjustThumb(thumb.$1, -1),
                        child: SizedBox(
                          width: 44,
                          height: 48,
                          child: Center(
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: AppTheme.brand,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: context.colors.card,
                                  width: 2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x28000000),
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ScrubberAdjustIntent extends Intent {
  const _ScrubberAdjustIntent(this.direction);

  final int direction;
}

const Map<ShortcutActivator, Intent> _scrubberShortcuts = {
  SingleActivator(LogicalKeyboardKey.arrowLeft): _ScrubberAdjustIntent(-1),
  SingleActivator(LogicalKeyboardKey.arrowDown): _ScrubberAdjustIntent(-1),
  SingleActivator(LogicalKeyboardKey.arrowRight): _ScrubberAdjustIntent(1),
  SingleActivator(LogicalKeyboardKey.arrowUp): _ScrubberAdjustIntent(1),
};

/// Centered gray timestamp separator in a conversation.
class TimeSeparator extends StatelessWidget {
  const TimeSeparator({super.key, required this.unix});
  final int unix;
  @override
  Widget build(BuildContext context) {
    final plate = servicePlateBackground(context.colors);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: plate,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Text(
            DateText.separatorLabel(unix),
            style: AppTextStyle.caption(servicePlateForeground(plate)),
          ),
        ),
      ),
    );
  }
}

/// Centered system/service banner (joins, pins, friendship notes).
class SystemBanner extends StatelessWidget {
  const SystemBanner({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final plate = servicePlateBackground(c);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: AppMetric.maxBannerWidth),
          padding: AppInsets.pill,
          decoration: BoxDecoration(
            color: plate,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppTextStyle.caption(servicePlateForeground(plate)),
          ),
        ),
      ),
    );
  }
}

/// Opaque semantic plate used for service events and date separators. Keeping
/// the plate opaque makes contrast deterministic even over bright or detailed
/// wallpapers.
Color servicePlateBackground(AppColors colors) =>
    colors.bubbleIncoming.withValues(alpha: 1);

Color servicePlateForeground(Color plate) => readableForeground(plate);

/// Chat-list preview: optional gray sender prefix + message, with a few "alert"
/// tags colored red.
class ChatPreviewText extends StatelessWidget {
  const ChatPreviewText({
    super.key,
    this.sender,
    required this.message,
    this.draft = false,
    this.alertPrefix,
    this.fontSize = AppTextSize.footnote,
    this.chatRowSizing = false,
  });
  final String? sender;
  final String message;
  final bool draft; // render a red "[草稿]" prefix and ignore sender
  final String? alertPrefix;
  final double fontSize;
  final bool chatRowSizing;

  static const _redTags = [
    AppStringKeys.commonUiNewFileBadge,
    AppStringKeys.commonUiMentionedBySomeoneBadge,
    AppStringKeys.commonUiDraftBadge,
    AppStringKeys.commonUiMentionMeBadge,
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isRed = _redTags.any(message.startsWith);
    final data = ContentSizeScope.of(context);
    final baseStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: chatRowSizing
            ? AppTextSize.chatRowPreviewMessageSize(data.appScale)
            : fontSize,
      ),
    );
    return RichText(
      // Row span sizes already include the app multiplier, not the OS scaler.
      textScaler: chatRowSizing
          ? data.systemTextScaler
          : ContentSizeScope.chatListPreviewScalerOf(context),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: baseStyle,
        children: [
          if (!draft && alertPrefix != null && alertPrefix!.isNotEmpty)
            TextSpan(
              text: '${alertPrefix!.l10n(context)} ',
              style: TextStyle(color: AppTheme.tagRed),
            ),
          if (draft)
            TextSpan(
              text: '${AppStringKeys.commonUiDraftBadge.l10n(context)} ',
              style: TextStyle(color: AppTheme.tagRed),
            )
          else if (sender != null && sender!.isNotEmpty)
            TextSpan(
              text: '$sender: ',
              style: TextStyle(
                color: c.textSecondary,
                fontSize: chatRowSizing
                    ? AppTextSize.chatRowPreviewSenderSize(data.appScale)
                    : null,
              ),
            ),
          TextSpan(
            text: _previewMessage(context),
            style: TextStyle(
              color: !draft && isRed ? AppTheme.tagRed : c.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  /// The longest preview a single row can show. Message text and captions run
  /// to 4096 characters, and a one-line ellipsized paragraph still shapes all
  /// of it, so each row would lay out kilobytes of text it never paints.
  static const _previewGraphemeLimit = 320;

  String _previewMessage(BuildContext context) {
    var text = message.length > _previewGraphemeLimit
        ? message.characters.take(_previewGraphemeLimit).toString()
        : message;
    text = text.replaceAll('\n', ' ');
    for (final tag in _redTags) {
      if (!text.startsWith(tag)) continue;
      text = text.replaceFirst(tag, tag.l10n(context));
      break;
    }
    return text;
  }
}
