//
//  l10n_chinese_no_english_test.dart
//
//  Chinese copy must read as Chinese. A brand or a protocol name may stay in
//  Latin script, but a phrase copied from the English source ("Saved
//  Messages", "Live Stories", "QR Code") is a translation bug the
//  per-locale key checks cannot see.
//

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Values that intentionally carry Latin text: sample chats for the text-size
/// preview and a shell command in the profiler note.
const _exemptKeyPrefixes = [
  'contentSizePreview',
  'developerPerformanceProfiler',
];

/// Multi-word Latin phrases that are names, not copy.
const _allowedPhrases = {
  'Telegram Passport',
  'API URL',
  'App Store',
  'Apple Intelligence',
  'Base URL',
  'Face ID',
  'Firebase Cloud Messaging',
  'Google Cloud API',
  'Google Cloud Translation',
  'Google Fonts',
  'Google Play',
  'Google Play Billing',
  'HTTPS API URL',
  'K Token',
  'ML Kit',
  'Mithka',
  'RTMP URL',
  'Telegram AI',
  'Telegram API',
  'Telegram Business',
  'Telegram Premium',
  'Telegram ID',
  'Telegram Stars',
  'tg URL',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Map<String, String>> catalogue(String tag) async {
    final raw = await rootBundle.loadString('assets/l10n/$tag.json');
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return (json['strings'] as Map<String, dynamic>).cast<String, String>();
  }

  final phrase = RegExp(
    r"[A-Za-z][A-Za-z0-9'.\-]*(?:\s+[A-Za-z][A-Za-z0-9'.\-]*)+",
  );
  final cjk = RegExp(r'[\u4e00-\u9fff]');

  for (final locale in ['zh-Hans-CN', 'zh-Hant-TW']) {
    test('$locale carries no English sentence fragments', () async {
      final strings = await catalogue(locale);
      final leftovers = <String>[];
      for (final entry in strings.entries) {
        if (_exemptKeyPrefixes.any(entry.key.startsWith)) continue;
        if (!cjk.hasMatch(entry.value)) continue;
        for (final match in phrase.allMatches(entry.value)) {
          final text = match.group(0)!;
          if (!_allowedPhrases.contains(text)) {
            leftovers.add('${entry.key}: $text');
          }
        }
      }
      expect(leftovers, isEmpty, reason: leftovers.join('\n'));
    });
  }
}
