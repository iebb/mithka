//
//  text_theme_mapping.dart
//
//  Applies one style transform to every slot of a Material or Cupertino text
//  theme. Fonts and typography locale reach text through these themes, so a
//  slot left out keeps Flutter's default face and no locale.
//

import 'package:flutter/cupertino.dart' show CupertinoTextThemeData;
import 'package:flutter/material.dart';

TextTheme mapTextTheme(TextTheme theme, TextStyle Function(TextStyle) map) {
  TextStyle? apply(TextStyle? style) => style == null ? null : map(style);
  return theme.copyWith(
    displayLarge: apply(theme.displayLarge),
    displayMedium: apply(theme.displayMedium),
    displaySmall: apply(theme.displaySmall),
    headlineLarge: apply(theme.headlineLarge),
    headlineMedium: apply(theme.headlineMedium),
    headlineSmall: apply(theme.headlineSmall),
    titleLarge: apply(theme.titleLarge),
    titleMedium: apply(theme.titleMedium),
    titleSmall: apply(theme.titleSmall),
    bodyLarge: apply(theme.bodyLarge),
    bodyMedium: apply(theme.bodyMedium),
    bodySmall: apply(theme.bodySmall),
    labelLarge: apply(theme.labelLarge),
    labelMedium: apply(theme.labelMedium),
    labelSmall: apply(theme.labelSmall),
  );
}

/// Flutter's Cupertino defaults are `inherit: false` styles on the
/// `CupertinoSystemText` sentinel with no fallbacks and no locale, so a
/// Cupertino text field, button or picker ignores the Material theme's fonts
/// unless its own theme is mapped too. The primary colour is kept.
CupertinoTextThemeData mapCupertinoTextTheme(
  CupertinoTextThemeData theme,
  TextStyle Function(TextStyle) map,
) => theme.copyWith(
  textStyle: map(theme.textStyle),
  actionTextStyle: map(theme.actionTextStyle),
  actionSmallTextStyle: map(theme.actionSmallTextStyle),
  tabLabelTextStyle: map(theme.tabLabelTextStyle),
  navTitleTextStyle: map(theme.navTitleTextStyle),
  navLargeTitleTextStyle: map(theme.navLargeTitleTextStyle),
  navActionTextStyle: map(theme.navActionTextStyle),
  pickerTextStyle: map(theme.pickerTextStyle),
  dateTimePickerTextStyle: map(theme.dateTimePickerTextStyle),
);
