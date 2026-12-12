//
//  l10n_key_coverage_test.dart
//
//  An AppStringKeys constant without a catalogue entry renders as its own
//  name: the topic menu shipped a literal "channelDeleteTopic" row because
//  nothing compared the two sides. ISO country keys are codes resolved through
//  the country table, so they are the only ones allowed to skip the XML.
//

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every AppStringKeys constant has a string in all eight catalogues', () {
    final source = File('lib/l10n/app_localizations.dart').readAsStringSync();
    final constants = RegExp(r"static const (\w+) = '\1';")
        .allMatches(source)
        .map((match) => match.group(1)!)
        .where((key) => !RegExp(r'^country[A-Z]{2}$').hasMatch(key))
        .toSet();
    expect(constants.length, greaterThan(3000));

    for (final locale in [
      'en-US',
      'zh-Hans-CN',
      'zh-Hant-TW',
      'ja-JP',
      'ko-KR',
      'de-DE',
      'fr-FR',
      'es-ES',
    ]) {
      final xml = File(
        'translations/strings/$locale/strings.xml',
      ).readAsStringSync();
      final missing = constants
          .where((key) => !xml.contains('name="$key"'))
          .toList();
      expect(missing, isEmpty, reason: '$locale is missing: $missing');
    }
  });
}
