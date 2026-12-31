import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_dialog.dart';
import '../components/app_interactive_surface.dart';
import '../theme/app_theme.dart';

Future<String?> showStoryTextEntry(
  BuildContext context, {
  required String title,
  String hint = '',
  String initial = '',
  TextInputType? keyboardType,
}) => showAppTextEntryDialog(
  context,
  title: title,
  actionLabel: AppStrings.t(AppStringKeys.addMembersDone),
  hint: hint,
  initial: initial,
  keyboardType: keyboardType,
);

class StoryDialogAction extends StatelessWidget {
  const StoryDialogAction({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = destructive
        ? AppTheme.tagRed
        : primary
        ? AppTheme.brand
        : c.insetFill;
    final foreground = primary || destructive ? Colors.white : c.textPrimary;
    return AppInteractiveSurface(
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: primary || destructive ? null : Border.all(color: c.divider),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class StoryProgressBar extends StatefulWidget {
  const StoryProgressBar({super.key});

  @override
  State<StoryProgressBar> createState() => _StoryProgressBarState();
}

class _StoryProgressBarState extends State<StoryProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: AppStrings.t(AppStringKeys.storyUiComponentsWorking),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: AppTheme.brand.withValues(alpha: 0.16),
                ),
              ),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Positioned(
                  left: (constraints.maxWidth + 70) * _controller.value - 70,
                  top: 0,
                  bottom: 0,
                  width: 70,
                  child: child!,
                ),
                child: ColoredBox(color: AppTheme.brand),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
