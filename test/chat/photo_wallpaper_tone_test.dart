import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/appearance/chat_wallpaper.dart';
import 'package:mithka/chat/reverse_geocode.dart';

void main() {
  test('a photo is judged by its average colour', () {
    expect(averagePixelColor(Uint8List(0)), isNull);
    expect(
      averagePixelColor(Uint8List.fromList([0, 0, 0, 255, 100, 200, 50, 255])),
      const Color(0xFF326419),
    );
  });

  test('an address is asked for in the language of the app', () {
    expect(geocodeLanguages(const Locale('en')), 'en');
    expect(geocodeLanguages(const Locale('ja', 'JP')), 'ja,en');
    expect(
      geocodeLanguages(
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'TW',
        ),
      ),
      'zh-Hant,zh,en',
    );
  });
}
