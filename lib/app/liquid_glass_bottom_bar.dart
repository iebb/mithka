import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

const _indicatorWhite = Color(0xFFFFFFFF);

/// Motion of the glass bar's selection.
///
/// The capsule and the picked glyph share one duration and curve so they
/// settle together. A front-loaded curve (the dialog-oriented
/// `AppMotion.emphasized` puts 70% of the distance into the first 6% of the
/// time) made a five-tab jump read as a teleport: measured at 16 ms, the
/// capsule had already crossed two thirds of the bar while the glyph was
/// still growing. `standard` starts from rest and decelerates into the slot.
Duration glassSelectionDuration(BuildContext context) =>
    AppMotion.duration(context, AppMotion.deliberate);

const Curve glassSelectionCurve = AppMotion.standard;

/// The painted animated selection capsule for the non-iOS glass fallback.
/// iOS draws its selected material natively in the same host as the outer glass;
/// this widget does not paint over that native selected layer.
class GlassSelectionIndicator extends StatelessWidget {
  const GlassSelectionIndicator({
    super.key,
    required this.selection,
    required this.itemCount,
  }) : assert(itemCount > 0),
       assert(selection >= 0 && selection < itemCount);

  final int selection;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.navBar.computeLuminance() < 0.5;
    final highContrast = MediaQuery.highContrastOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          AnimatedPositionedDirectional(
            duration: glassSelectionDuration(context),
            curve: glassSelectionCurve,
            start: constraints.maxWidth * selection / itemCount,
            width: constraints.maxWidth / itemCount,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey('liquid-glass-selection'),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    constraints.maxHeight / 2,
                  ),
                  color: colors.linkBlue.withValues(
                    alpha: highContrast ? 0.22 : (dark ? 0.19 : 0.10),
                  ),
                  border: Border.all(
                    color: highContrast
                        ? colors.linkBlue
                        : _indicatorWhite.withValues(alpha: dark ? 0.16 : 0.70),
                    width: 0.8,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Glass fallback for non-iOS hosts. The shell overlays this transparent
/// surface above the scrollable content, with no opaque backing strip.
class LiquidGlassBottomBar extends StatelessWidget {
  const LiquidGlassBottomBar({
    super.key,
    required this.selection,
    required this.itemCount,
    required this.child,
  }) : assert(itemCount > 0),
       assert(selection >= 0 && selection < itemCount);

  final int selection;
  final int itemCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.navBar.computeLuminance() < 0.5;
    final highContrast = MediaQuery.highContrastOf(context);
    const white = _indicatorWhite;
    const black = Color(0xFF000000);
    const radius = BorderRadius.all(Radius.circular(AppRadius.pill));
    final rim = white.withValues(alpha: dark ? 0.22 : 0.85);
    final tint = colors.navBar.withValues(alpha: dark ? 0.78 : 0.64);

    return SafeArea(
      key: const ValueKey('liquid-glass-bottom-bar'),
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
        // The pill hugs its tabs: the host hands the bar the window's width,
        // and Align loosens it so the surface sizes to the measured row and
        // sits centred instead of stretching into a stadium.
        child: Align(
          heightFactor: 1,
          child: DecoratedBox(
            key: const ValueKey('liquid-glass-pill'),
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: black.withValues(alpha: dark ? 0.24 : 0.09),
                  blurRadius: 20,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                children: [
                  // The blurred glass itself never changes while a tab is
                  // picked: keeping it in its own cached layer stops the
                  // moving capsule and the icon animations from forcing a
                  // full backdrop re-blur on every frame.
                  Positioned.fill(
                    child: RepaintBoundary(
                      key: const ValueKey('liquid-glass-backdrop'),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        enabled: !highContrast,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            color: highContrast ? colors.navBar : null,
                            gradient: highContrast
                                ? null
                                : LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color.alphaBlend(
                                        white.withValues(
                                          alpha: dark ? 0.09 : 0.48,
                                        ),
                                        tint,
                                      ),
                                      tint,
                                      Color.alphaBlend(
                                        colors.linkBlue.withValues(
                                          alpha: 0.045,
                                        ),
                                        tint,
                                      ),
                                    ],
                                    stops: const [0, 0.52, 1],
                                  ),
                            border: Border.all(
                              color: highContrast ? colors.textSecondary : rim,
                            ),
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(5),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: GlassSelectionIndicator(
                            selection: selection,
                            itemCount: itemCount,
                          ),
                        ),
                        child,
                      ],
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
