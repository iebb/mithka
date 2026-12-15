import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/theme/emoji_font_catalog.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The bundled-apple default round: the switch-free contract.
/// - fresh installs select the bundled Apple font (label resolved without a
///   stored label because it is a fork-known entry);
/// - the system row is a plain selectable row (no override switch anywhere);
/// - picking a pack stores the choice, picking system clears it;
/// - legacy installs that only stored the "no pack" sentinel migrate to apple.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a fresh install selects the bundled Apple font', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    expect(theme.emojiFontChoice.key, 'apple');
    expect(theme.emojiFontChoice.label, 'Apple Color Emoji');
    // Until the pack loads, the engine handles the platform's emoji itself.
    expect(theme.effectiveEmojiFontFamilies, isEmpty);
    expect(
      theme.effectiveFontFamilyChain(),
      isNot(contains('Noto Color Emoji')),
    );
    expect(prefs.getString('emojiFontChoice'), 'apple');
  });

  test(
    'a legacy install with only the sentinel key migrates to apple',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      // Pre-switch Android default: no explicit pack ever chosen, switch on.
      SharedPreferences.setMockInitialValues({'emojiUseSystemFont': true});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);

      expect(theme.emojiFontChoice.key, 'apple');
    },
  );

  test('a stored pack selection survives untouched', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'emojiFontChoice': 'twemoji',
      'emojiFontLabel': 'Twemoji (jdecked)',
      'emojiUseSystemFont': false,
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    expect(theme.emojiFontChoice.key, 'twemoji');
    expect(theme.emojiFontChoice.label, 'Twemoji (jdecked)');
  });

  test('a deliberate system selection survives the migration', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    // The system row writes the choice key and the schema stamp itself; that
    // is a real selection and must not be dragged back to apple.
    SharedPreferences.setMockInitialValues({
      'emojiFontChoice': 'system',
      'emojiFontChoiceSchema': 1,
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    expect(theme.emojiFontChoice.isSystem, isTrue);
  });

  test('system row clears the pack override without a switch', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'emojiFontChoice': 'twemoji',
      'emojiFontLabel': 'Twemoji (jdecked)',
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    theme.debugSetEmojiFontFamilyForTesting('MithkaEmoji_twemoji');
    expect(theme.effectiveEmojiFontFamilies, ['MithkaEmoji_twemoji']);
    theme.useSystemEmojiFont();
    expect(theme.emojiFontChoice.isSystem, isTrue);
    expect(prefs.getString('emojiFontChoice'), 'system');
    expect(prefs.getString('emojiFontLabel'), isNull);
    expect(theme.effectiveEmojiFontFamilies, isEmpty);
    expect(
      theme.effectiveFontFamilyChain(),
      isNot(contains('Noto Color Emoji')),
    );
  });

  test('only the loaded private alias follows the text fonts', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'emojiFontChoice': 'twemoji',
      'emojiFontLabel': 'Twemoji (jdecked)',
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);

    // Simulate the pack family being registered.
    final alias = EmojiFontChoice.runtimeFamilyForKey('twemoji');
    theme.debugSetEmojiFontFamilyForTesting(alias);
    final chain = theme.effectiveFontFamilyChain();
    expect(chain.last, alias);
    expect(chain, isNot(contains('Noto Color Emoji')));
    expect(
      chain.where((f) => f.startsWith('MithkaEmoji_')).length,
      1,
      reason: 'the pack family appears exactly once',
    );
    expect(
      chain.indexOf('MithkaEmoji_twemoji'),
      greaterThan(chain.indexOf('Roboto')),
      reason: 'a text face precedes the emoji family',
    );
    expect(
      chain.indexOf('MithkaEmoji_twemoji'),
      greaterThan(chain.indexOf('Noto Sans CJK SC')),
      reason: 'CJK text faces also precede the emoji family',
    );
    final code = theme.codeTextStyle(const TextStyle());
    expect(code.fontFamilyFallback!.last, alias);
    expect(code.fontFamilyFallback, isNot(contains('Noto Color Emoji')));

    theme.debugSetEmojiFontFamilyForTesting('Noto Color Emoji');
    expect(theme.effectiveEmojiFontFamilies, isEmpty);
    expect(
      theme.effectiveFontFamilyChain(),
      isNot(contains('Noto Color Emoji')),
    );
  });
}
