//
//  root_tab_header.dart
//
//  Shared top bar for the four root tabs (Messages, Channels, Contacts,
//  Moments). All four draw the exact same bar — same tint, chrome padding,
//  row height, avatar footprint, title typography and trailing hit targets —
//  so flipping between the tabs never moves or restyles the top of the screen.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/ipad_window_chrome.dart';
import '../platform/system_ui.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';
import 'photo_avatar.dart';

/// Geometry shared by every root-tab header row.
///
/// The avatar slot is always the full hit target, with the artwork hugging
/// the leading edge; the gap after it is the remainder of the 12pt
/// artwork-to-title distance. Keeping the math here means a page cannot
/// drift its title or avatar off the other tabs' line.
abstract final class RootTabHeaderMetrics {
  static const double horizontalInset = AppSpacing.xxl;
  static const double verticalInset = AppSpacing.md + AppSpacing.xxs;

  static const EdgeInsets rowPadding = EdgeInsets.symmetric(
    horizontal: horizontalInset,
    vertical: verticalInset,
  );

  /// Horizontal space between the leading hit box and the title.
  static double get leadingGap =>
      AppSpacing.lg -
      (AppMetric.chatHeaderHitTarget() - AppMetric.chatHeaderAvatarSize());
}

/// Text style shared by every root-tab title.
TextStyle rootTabHeaderTitleStyle(BuildContext context) => AppTextStyle.title(
  context.colors.textPrimary,
  weight: AppTextWeight.semibold,
);

/// The avatar button shared by the root-tab headers.
///
/// Its box is the header hit target for every tab; the avatar artwork sits at
/// the leading edge so the visual left inset stays 16pt on touch platforms.
class RootTabAvatar extends StatelessWidget {
  const RootTabAvatar({
    super.key,
    required this.title,
    this.photo,
    required this.onTap,
    this.semanticLabel,
    this.avatarSize,
  });

  final String title;
  final TdFileRef? photo;
  final VoidCallback onTap;
  final String? semanticLabel;

  /// Optional artwork size; the hit target stays the shared header metric.
  final double? avatarSize;

  @override
  Widget build(BuildContext context) {
    final size = avatarSize ?? AppMetric.chatHeaderAvatarSize();
    final hit = AppMetric.chatHeaderHitTarget();
    return AppInteractiveSurface(
      semanticLabel: semanticLabel,
      onTap: onTap,
      borderRadius: BorderRadius.circular(size / 2),
      child: SizedBox(
        width: hit,
        height: hit,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: PhotoAvatar(
            title: title,
            photo: photo,
            size: size,
            allowAnimation: false,
          ),
        ),
      ),
    );
  }
}

/// A trailing header action: a full hit target around a header-sized glyph.
class RootTabHeaderAction extends StatelessWidget {
  const RootTabHeaderAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.semanticLabel,
    this.color,
    this.iconKey,
  });

  final AppIconData icon;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Color? color;
  final Key? iconKey;

  @override
  Widget build(BuildContext context) {
    final hit = AppMetric.chatHeaderHitTarget();
    return AppInteractiveSurface(
      semanticLabel: semanticLabel,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox(
        width: hit,
        height: hit,
        child: Center(
          child: AppIcon(
            icon,
            key: iconKey,
            size: AppMetric.chatHeaderAddSize(),
            color: color ?? context.colors.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// One root tab's top bar.
///
/// Mirrors the chat list's header: `listHeaderTint` band, chrome padding,
/// 16/10 row inset, a full-44pt leading avatar slot, 17pt semibold title and
/// full-44pt trailing actions.
class RootTabHeader extends StatelessWidget {
  const RootTabHeader({
    super.key,
    this.leading,
    required this.title,
    this.titleSuffix = const <Widget>[],
    this.subtitle,
    this.trailing,
    this.bottomPadding = RootTabHeaderMetrics.verticalInset,
  });

  final Widget? leading;
  final String title;
  final List<Widget> titleSuffix;
  final Widget? subtitle;
  final Widget? trailing;

  /// Bottom inset under the row. The chat list passes 0 while a folder tab
  /// strip follows directly underneath.
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: rootTabHeaderTitleStyle(context),
          ),
        ),
        ...titleSuffix,
      ],
    );
    final titleColumn = subtitle == null
        ? titleRow
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titleRow, subtitle!],
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiOverlayStyleForSurface(c.listHeaderTint),
      child: Container(
        color: c.listHeaderTint,
        padding: headerChromePaddingOf(context),
        child: Padding(
          padding: EdgeInsets.only(
            left: RootTabHeaderMetrics.horizontalInset,
            right: RootTabHeaderMetrics.horizontalInset,
            top: RootTabHeaderMetrics.verticalInset,
            bottom: bottomPadding,
          ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                SizedBox(width: RootTabHeaderMetrics.leadingGap),
              ],
              Expanded(child: titleColumn),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
