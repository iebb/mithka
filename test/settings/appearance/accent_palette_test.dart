// The accent palette must offer the full Premium range, not just the built-in
// seven, and mark the hues the account may not wear as unavailable.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/appearance/accent_palette.dart';

void main() {
  Map<String, dynamic> nameColor(
    int id,
    int light,
    int dark, {
    int builtIn = -1,
  }) => {
    '@type': 'accentColor',
    'id': id,
    'built_in_accent_color_id': builtIn,
    'light_theme_colors': [light],
    'dark_theme_colors': [dark],
  };

  Map<String, dynamic> profileColor(int id, int light, int dark) => {
    '@type': 'profileAccentColor',
    'id': id,
    'light_theme_colors': {
      '@type': 'profileAccentColors',
      'background_colors': [light],
      'palette_colors': [],
      'story_colors': [],
    },
    'dark_theme_colors': {
      '@type': 'profileAccentColors',
      'background_colors': [dark],
      'palette_colors': [],
      'story_colors': [],
    },
  };

  test('no update falls back to the seven built-ins, all selectable', () {
    final entries = accentPalette(update: null, dark: false, profile: false);
    expect(entries.length, kAccentColors.length);
    expect(entries.every((e) => e.available), isTrue);
    expect(entries.first.id, 0);
    expect(entries.first.color, kAccentColors[0]);
  });

  test('premium hues appear and are locked when not available', () {
    final update = {
      '@type': 'updateAccentColors',
      'available_accent_color_ids': [0, 1, 2, 3, 4, 5, 6],
      'colors': [
        for (var i = 0; i < 7; i++)
          nameColor(i, 0x111111, 0x222222, builtIn: i),
        nameColor(7, 0x123456, 0x654321),
        nameColor(8, 0xABCDEF, 0xFEDCBA),
      ],
    };
    final entries = accentPalette(update: update, dark: false, profile: false);
    expect(entries.length, 9);
    final seven = entries.firstWhere((e) => e.id == 7);
    expect(seven.color, const Color(0xFF123456));
    expect(seven.available, isFalse);
    expect(entries.firstWhere((e) => e.id == 0).available, isTrue);
  });

  test('available premium hues are selectable', () {
    final update = {
      '@type': 'updateAccentColors',
      'available_accent_color_ids': [0, 1, 2, 3, 4, 5, 6, 7],
      'colors': [nameColor(7, 0x123456, 0x654321)],
    };
    final entries = accentPalette(update: update, dark: false, profile: false);
    expect(entries.firstWhere((e) => e.id == 7).available, isTrue);
  });

  test('dark theme reads the dark colours', () {
    final update = {
      '@type': 'updateAccentColors',
      'available_accent_color_ids': [7],
      'colors': [nameColor(7, 0x123456, 0x654321)],
    };
    final entries = accentPalette(update: update, dark: true, profile: false);
    expect(entries.firstWhere((e) => e.id == 7).color, const Color(0xFF654321));
  });

  test('profile palette reads background colours', () {
    final update = {
      '@type': 'updateProfileAccentColors',
      'available_accent_color_ids': [7],
      'colors': [profileColor(7, 0xAABBCC, 0x112233)],
    };
    final entries = accentPalette(update: update, dark: false, profile: true);
    final seven = entries.firstWhere((e) => e.id == 7);
    expect(seven.color, const Color(0xFFAABBCC));
    expect(seven.available, isTrue);
  });
}
