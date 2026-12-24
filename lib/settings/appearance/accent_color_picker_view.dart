//
//  accent_color_picker_view.dart
//
//  The accent swatch picker for a Telegram name colour (setAccentColor) or
//  profile colour (setProfileAccentColor). Renders the FULL palette — the
//  built-in seven plus the Premium hues from updateAccentColors /
//  updateProfileAccentColors — and locks the hues the account may not wear.
//  Picking a swatch returns its id in one gesture (or -1 for "none").
//

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/labeled_tap.dart';
import '../../components/toast.dart';
import '../../components/ui_components.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import 'accent_palette.dart';

export 'accent_palette.dart' show kAccentColors;

/// A full-page picker. Returns the chosen id via Navigator.pop (or -1 for
/// "none" when allowed), or null when dismissed without a choice.
class AccentColorPickerView extends StatelessWidget {
  const AccentColorPickerView({
    super.key,
    required this.title,
    required this.selectedId,
    this.allowNone = false,
    this.profile = false,
    this.footnote,
  });

  final String title;
  final int selectedId;
  final bool allowNone; // profile color may be cleared (id -1)
  final bool profile; // profile background palette vs name palette
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: title,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          SettingsPanel(
            padding: const EdgeInsets.all(AppSpacing.xxl),
            child: _AccentPaletteGrid(
              selectedId: selectedId,
              allowNone: allowNone,
              profile: profile,
              onPick: (id) => Navigator.of(context).pop(id),
            ),
          ),
          if (footnote case final footnote?) SettingsNote(text: footnote),
        ],
      ),
    );
  }
}

/// The same swatch grid as [AccentColorPickerView], presented as a bottom
/// sheet. Tapping a swatch selects it and closes the sheet in one gesture —
/// no separate page push and 保存 step. Returns the chosen id (or -1 for
/// "none" when allowed), or null when dismissed without a choice.
Future<int?> showAccentColorPickerSheet(
  BuildContext context, {
  required String title,
  required int selectedId,
  bool allowNone = false,
  bool profile = false,
  String? footnote,
}) {
  return showAppCupertinoModalPopup<int>(
    context: context,
    builder: (sheetContext) {
      final c = sheetContext.colors;
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.7;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SettingsPanel(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.title(
                      c.textPrimary,
                    ).copyWith(fontSize: 17),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Flexible(
                    child: SingleChildScrollView(
                      child: _AccentPaletteGrid(
                        selectedId: selectedId,
                        allowNone: allowNone,
                        profile: profile,
                        onPick: (id) => Navigator.of(sheetContext).pop(id),
                      ),
                    ),
                  ),
                  if (footnote case final footnote?) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      footnote,
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The shared swatch grid: the full palette for the current theme, the
/// "none" option when allowed, a check on the selected hue and a lock on the
/// hues the account may not wear (tapping one explains the Premium gate).
class _AccentPaletteGrid extends StatelessWidget {
  const _AccentPaletteGrid({
    required this.selectedId,
    required this.allowNone,
    required this.profile,
    required this.onPick,
  });

  final int selectedId;
  final bool allowNone;
  final bool profile;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final update = profile
        ? TdClient.shared.latestProfileAccentColorsUpdate
        : TdClient.shared.latestAccentColorsUpdate;
    final entries = accentPalette(update: update, dark: dark, profile: profile);
    return Wrap(
      spacing: AppSpacing.xxl,
      runSpacing: AppSpacing.xxl,
      children: [
        if (allowNone) _swatch(context, id: -1, color: null, available: true),
        for (final entry in entries)
          _swatch(
            context,
            id: entry.id,
            color: entry.color,
            available: entry.available,
          ),
      ],
    );
  }

  void _locked(BuildContext context) {
    showToast(context, AppStrings.t(AppStringKeys.profileToolsPremiumRequired));
  }

  Widget _swatch(
    BuildContext context, {
    required int id,
    required Color? color,
    required bool available,
  }) {
    final c = context.colors;
    final selected = selectedId == id;
    return LabeledTap(
      key: ValueKey('accent-swatch-$id'),
      label: color == null
          ? AppStrings.t(AppStringKeys.groupAppearanceNone)
          : '${AppStrings.t(AppStringKeys.appearanceColor)} ${id + 1}',
      selected: selected,
      explainOnHover: false,
      borderRadius: BorderRadius.circular(999),
      onTap: () => available ? onPick(id) : _locked(context),
      child: Opacity(
        opacity: available ? 1 : 0.45,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? (color ?? c.textSecondary) : Colors.transparent,
              width: 2,
            ),
          ),
          child: Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color ?? c.groupedBackground,
              shape: BoxShape.circle,
              border: color == null
                  ? Border.all(color: c.textTertiary, width: 1.5)
                  : null,
            ),
            child: selected
                ? AppIcon(
                    HeroAppIcons.check,
                    size: 20,
                    color: color == null
                        ? c.textSecondary
                        : readableForeground(color),
                  )
                : (color == null
                      ? AppIcon(
                          HeroAppIcons.ban,
                          size: 18,
                          color: c.textTertiary,
                        )
                      : (!available
                            ? AppIcon(
                                HeroAppIcons.lock,
                                size: 16,
                                color: readableForeground(color),
                              )
                            : null)),
          ),
        ),
      ),
    );
  }
}
