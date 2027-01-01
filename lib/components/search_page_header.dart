//
//  search_page_header.dart
//
//  The header of a page that is all about searching: back, the field, and
//  room for an action behind it.
//

import 'package:flutter/material.dart';

import '../app/ipad_window_chrome.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'labeled_tap.dart';
import 'settings_window_chrome.dart';
import 'ui_components.dart';

class SearchPageHeader extends StatelessWidget {
  const SearchPageHeader({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onChanged,
    required this.onSubmitted,
    this.onBack,
    this.trailing,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  /// Null in a window of its own, which has nothing to go back to.
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: headerChromePaddingOf(context),
      decoration: BoxDecoration(
        color: c.navBar,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: SizedBox(
        height: 50,
        child: Stack(
          children: [
            // The header's own empty chrome carries the drag the missing
            // title bar used to provide. It sits behind the row, so the
            // search field keeps every gesture of its own.
            Positioned.fill(
              child: settingsWindowDragRegion(context, const SizedBox.expand()),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  if (onBack != null)
                    LabeledTap(
                      label: AppStrings.t(AppStringKeys.navigationBack),
                      onTap: onBack,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: AppIcon(
                          HeroAppIcons.chevronLeft,
                          size: 22,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  Expanded(
                    child: SettingsSearchField(
                      hintText: hintText,
                      controller: controller,
                      focusNode: focusNode,
                      onWhite: true,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 10),
                    trailing!,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
