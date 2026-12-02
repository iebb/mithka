//
//  message_name_colors_test.dart
//
//  Telegram's name-in-message palette is ordered red, orange, violet, green,
//  cyan, blue, pink. The avatar palette has a different order (blue first), so
//  using it here shifted every accent one hue — the blue accent 12 rendered
//  teal. This pins the name-specific palette and its collectible accent slot.
//

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/theme/message_name_colors.dart';

void main() {
  const fallback = Color(0xFF000000);

  Color colorFor(int accentColorId) => messageNameColorForSender(
    theme: null,
    accentColorId: accentColorId,
    showNameColors: true,
    nameColorsDisabledFallback: fallback,
  );

  test('built-in accents keep Telegram name-color order', () {
    expect(colorFor(0), const Color(0xFFCC5049)); // red
    expect(colorFor(4), const Color(0xFF309EBA)); // cyan
    expect(colorFor(5), const Color(0xFF368AD1)); // blue
    expect(colorFor(6), const Color(0xFFC7508B)); // pink
  });

  test('the blue split accent resolves to blue, not the avatar teal', () {
    // Accent 12 is Telegram's collectible blue; 12 % 7 = 5, which must be the
    // blue slot in the name palette (the old avatar palette put teal there).
    expect(colorFor(12), const Color(0xFF368AD1));
  });

  test('the name-colour switch still yields the caller fallback', () {
    expect(
      messageNameColorForSender(
        theme: null,
        accentColorId: 12,
        showNameColors: false,
        nameColorsDisabledFallback: fallback,
      ),
      fallback,
    );
  });

  test('a collectible accent uses its own split palette', () {
    final update = <String, dynamic>{
      'colors': [
        {
          'id': 12,
          'built_in_accent_color_id': 5,
          'light_theme_colors': [0x3391D4, 0x7DD3F0],
          'dark_theme_colors': [0x52BFFF, 0x0B5494],
        },
      ],
    };
    final light = messageNameColorsForSender(
      theme: null,
      accentColorId: 12,
      showNameColors: true,
      nameColorsDisabledFallback: fallback,
      accentColorsUpdate: update,
    );
    expect(light, const [Color(0xFF3391D4), Color(0xFF7DD3F0)]);
    final dark = messageNameColorsForSender(
      theme: null,
      accentColorId: 12,
      showNameColors: true,
      nameColorsDisabledFallback: fallback,
      brightness: Brightness.dark,
      accentColorsUpdate: update,
    );
    expect(dark, const [Color(0xFF52BFFF), Color(0xFF0B5494)]);
  });
}
