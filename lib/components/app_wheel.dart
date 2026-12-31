//
//  app_wheel.dart
//
//  A turning list for choosing one of many short values: a month, a year, an
//  hour. It turns under a finger or the mouse wheel, and on a computer a click
//  or the arrow keys pick a value as well.
//

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_interactive_surface.dart';

class AppWheel extends StatefulWidget {
  const AppWheel({
    super.key,
    required this.labels,
    required this.initial,
    required this.onChanged,
    this.semanticLabel,
  });

  final List<String> labels;
  final int initial;
  final ValueChanged<int> onChanged;
  final String? semanticLabel;

  @override
  State<AppWheel> createState() => _AppWheelState();
}

class _AppWheelState extends State<AppWheel> {
  static const _extent = 36.0;

  late final _scroll = FixedExtentScrollController(initialItem: widget.initial);
  late int _selected = widget.initial;
  bool _focused = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pick(int index) {
    final target = index.clamp(0, widget.labels.length - 1);
    if (AppMotion.isReduced(context)) {
      _scroll.jumpToItem(target);
      return;
    }
    _scroll.animateToItem(
      target,
      duration: AppMotion.responsive,
      curve: AppMotion.standard,
    );
  }

  void _changed(int index) {
    setState(() => _selected = index);
    widget.onChanged(index);
  }

  String? _label(int index) =>
      index < 0 || index >= widget.labels.length ? null : widget.labels[index];

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        _pick(_selected - 1);
      case LogicalKeyboardKey.arrowDown:
        _pick(_selected + 1);
      case LogicalKeyboardKey.home:
        _pick(0);
      case LogicalKeyboardKey.end:
        _pick(widget.labels.length - 1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Focus(
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: Semantics(
        container: true,
        label: widget.semanticLabel,
        value: _label(_selected),
        increasedValue: _label(_selected + 1),
        decreasedValue: _label(_selected - 1),
        onIncrease: _selected + 1 < widget.labels.length
            ? () => _pick(_selected + 1)
            : null,
        onDecrease: _selected > 0 ? () => _pick(_selected - 1) : null,
        excludeSemantics: true,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: _extent,
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              decoration: BoxDecoration(
                color: c.insetFill,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: _focused
                    ? Border.all(color: c.linkBlue, width: 2)
                    : null,
              ),
            ),
            ListWheelScrollView.useDelegate(
              controller: _scroll,
              itemExtent: _extent,
              diameterRatio: 1.6,
              physics: const FixedExtentScrollPhysics(),
              onSelectedItemChanged: _changed,
              // The finger, not a tap target, turns the wheel; a click goes to
              // the row it hits.
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: widget.labels.length,
                builder: (context, index) => MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _pick(index),
                    child: Center(
                      child: Text(
                        widget.labels[index],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          color: index == _selected
                              ? c.textPrimary
                              : c.textSecondary,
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
    );
  }
}

/// The panel around one or more [AppWheel]s: Cancel, a title, Done.
class AppWheelSheet extends StatelessWidget {
  const AppWheelSheet({
    super.key,
    this.title,
    required this.onDone,
    required this.wheels,
    this.footer,
  });

  final String? title;
  final VoidCallback onDone;
  final List<Widget> wheels;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget action(String label, Color color, VoidCallback onTap) =>
        AppInteractiveSurface(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: Text(
              label,
              style: AppTextStyle.bodyLarge(
                color,
                weight: AppTextWeight.medium,
              ),
            ),
          ),
        );
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: Container(
        height: footer == null ? 284 : 332,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: Row(
                  children: [
                    action(
                      AppStrings.t(AppStringKeys.countryPickerCancel),
                      c.textSecondary,
                      () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Text(
                        title ?? '',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodyLarge(
                          c.textPrimary,
                          weight: AppTextWeight.medium,
                        ),
                      ),
                    ),
                    action(
                      AppStrings.t(AppStringKeys.addMembersDone),
                      AppTheme.brand,
                      onDone,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  child: Row(children: wheels),
                ),
              ),
              ?footer,
            ],
          ),
        ),
      ),
    );
  }
}
