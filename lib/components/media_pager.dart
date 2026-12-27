import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../platform/adaptive_platform.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'app_interactive_surface.dart';
import 'desktop_affordances.dart';

/// Pictures side by side, with dots for how many there are. A finger or a
/// trackpad swipes; a mouse cannot, so a desktop also gets an arrow on each
/// side that still leads somewhere.
class MediaPager extends StatefulWidget {
  const MediaPager({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.height,
    this.activeDot,
    this.idleDot,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double height;

  /// Dot colours for a pager that sits on a coloured bubble.
  final Color? activeDot;
  final Color? idleDot;

  /// Past this many the row of dots says less than it costs.
  static const _maxDots = 12;

  @override
  State<MediaPager> createState() => _MediaPagerState();
}

class _MediaPagerState extends State<MediaPager> {
  final _pages = PageController();
  var _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _turn(int by) {
    final page = _page + by;
    if (AppMotion.isReduced(context)) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: AppMotion.responsive,
        curve: AppMotion.emphasized,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopTargetPlatform();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              Positioned.fill(
                child: PageView.builder(
                  controller: _pages,
                  itemCount: widget.itemCount,
                  onPageChanged: (page) => setState(() => _page = page),
                  itemBuilder: widget.itemBuilder,
                ),
              ),
              if (desktop && _page > 0)
                _arrow(
                  alignment: Alignment.centerLeft,
                  icon: HeroAppIcons.chevronLeft,
                  label: AppStringKeys.musicPlayerPreviousTrack,
                  by: -1,
                ),
              if (desktop && _page < widget.itemCount - 1)
                _arrow(
                  alignment: Alignment.centerRight,
                  icon: HeroAppIcons.chevronRight,
                  label: AppStringKeys.musicPlayerNextTrack,
                  by: 1,
                ),
            ],
          ),
        ),
        if (widget.itemCount > 1) ...[
          const SizedBox(height: 7),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (
                var i = 0;
                i < widget.itemCount && i < MediaPager._maxDots;
                i++
              )
                Container(
                  width: i == _page ? 7 : 5,
                  height: i == _page ? 7 : 5,
                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                  decoration: BoxDecoration(
                    color: i == _page
                        ? widget.activeDot ?? AppTheme.brand
                        : widget.idleDot ?? context.colors.textTertiary,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _arrow({
    required Alignment alignment,
    required AppIconData icon,
    required String label,
    required int by,
  }) {
    final name = label.l10n(context);
    return Align(
      alignment: alignment,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: DesktopTooltip(
          message: name,
          child: AppInteractiveSurface(
            semanticLabel: name,
            isButton: true,
            onTap: () => _turn(by),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0x99000000),
                shape: BoxShape.circle,
              ),
              child: AppIcon(icon, size: 18, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}
