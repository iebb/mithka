import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  late SharedPreferences prefs;
  late KeywordBlocker blocker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    blocker = KeywordBlocker.shared;
    blocker.initialize(prefs);
    blocker.setPackRules(const []);
  });

  test('setPackRules does not pollute the manual keywords', () {
    blocker.add('manualword');
    blocker.setPackRules(['re:packpattern', 'plainpack']);

    expect(blocker.keywords, ['manualword']);
    expect(prefs.getStringList('spamBlockKeywords'), [
      'manualword',
    ], reason: 'pack rules must never be persisted as manual keywords');
    expect(blocker.packRules, ['re:packpattern', 'plainpack']);
  });

  test('matches with pack regex rules (case-insensitive)', () {
    blocker.setPackRules(['re:vpn']);
    expect(blocker.matches('buy VPN now'), isTrue);
    expect(blocker.matches('a vpn offer'), isTrue);
    expect(blocker.matches('hello world'), isFalse);
  });

  test('matches with plain pack keywords (case-folded)', () {
    blocker.setPackRules(['spamword']);
    expect(blocker.matches('this is SPAMWORD'), isTrue);
    expect(blocker.matches('nothing here'), isFalse);
  });

  test('manual and pack rules both match independently', () {
    blocker.add('manualword');
    blocker.setPackRules(['re:packpattern']);
    expect(blocker.matches('a manualword here'), isTrue);
    expect(blocker.matches('a packpattern here'), isTrue);
    expect(blocker.matches('neither'), isFalse);
  });

  test('hasTextRules and isEnabled account for pack rules', () {
    expect(blocker.hasTextRules, isFalse);
    expect(blocker.isEnabled, isFalse);
    blocker.setPackRules(['re:x']);
    expect(blocker.hasTextRules, isTrue);
    expect(blocker.isEnabled, isTrue);
    blocker.setPackRules(const []);
    expect(blocker.hasTextRules, isFalse);
    expect(blocker.isEnabled, isFalse);
  });

  test('an invalid pack regex is silently dropped, valid ones still match', () {
    blocker.setPackRules(['re:[invalid', 're:good']);
    expect(blocker.matches('a good message'), isTrue);
    expect(blocker.matches('unrelated'), isFalse);
  });

  test('clearing pack rules stops matching them but keeps manual rules', () {
    blocker.add('manualword');
    blocker.setPackRules(['re:packpattern']);
    blocker.setPackRules(const []);
    expect(blocker.matches('a packpattern here'), isFalse);
    expect(blocker.matches('a manualword here'), isTrue);
  });

  test('compile cache reuses RegExp instances for unchanged rules', () {
    blocker.setPackRules(['re:cacheprobe1', 're:cacheprobe2']);
    final first = blocker.debugCompiledRuleFor('re:cacheprobe1');
    expect(first, isNotNull);
    final compilesAfterFirst = blocker.debugRegexCompiles;

    // Re-deriving the union (a pack toggle) must not recompile unchanged
    // rules: dropping and re-adding the same rule reuses the instance.
    blocker.setPackRules(['re:cacheprobe1']);
    expect(blocker.debugRegexCompiles, compilesAfterFirst);
    expect(
      identical(blocker.debugCompiledRuleFor('re:cacheprobe1'), first),
      isTrue,
    );
    blocker.setPackRules(['re:cacheprobe1', 're:cacheprobe2']);
    expect(
      blocker.debugRegexCompiles,
      compilesAfterFirst,
      reason:
          'both rules were compiled before; the union re-derivation is free',
    );
    expect(
      identical(blocker.debugCompiledRuleFor('re:cacheprobe1'), first),
      isTrue,
    );

    // Only a genuinely new rule compiles.
    blocker.setPackRules(['re:cacheprobe1', 're:cacheprobe3']);
    expect(blocker.debugRegexCompiles, compilesAfterFirst + 1);
    expect(blocker.matches('a cacheprobe3 here'), isTrue);
  });

  test('an unchanged union does not notify listeners', () {
    var notifications = 0;
    void listener() => notifications++;
    blocker.addListener(listener);
    addTearDown(() => blocker.removeListener(listener));

    blocker.setPackRules(['re:noopp probe']);
    expect(notifications, 1);
    blocker.setPackRules(['re:noopp probe']);
    expect(
      notifications,
      1,
      reason: 'a no-op sync must not re-filter every chat preview',
    );
    blocker.setPackRules(['re:noopp probe', 're:another']);
    expect(notifications, 2);
  });

  test('invalid rules are memoized and never recompiled', () {
    blocker.setPackRules(['re:[invalidmemo']);
    final compiles = blocker.debugRegexCompiles;
    blocker.setPackRules(['re:[invalidmemo', 're:validmemo']);
    blocker.setPackRules(['re:[invalidmemo']);
    expect(
      blocker.debugRegexCompiles,
      compiles + 1,
      reason: 'only the new valid rule compiles; the invalid one is memoized',
    );
  });

  test(
    'capture-dependent pack rules stay independent of the combined union',
    () {
      // `(b)\1` needs two identical characters; merged with `(a)` its back
      // reference must not resolve against another rule's capture group, so a
      // lone `b` stays unmatched while `bb` still matches.
      blocker.setPackRules(['re:(a)', r're:(b)\1']);
      expect(
        blocker.matches('b'),
        isFalse,
        reason: 'no rule matches a single b',
      );
      expect(
        blocker.matches('bb'),
        isTrue,
        reason: 'the backreference rule matches',
      );
      expect(
        blocker.matches('a'),
        isTrue,
        reason: 'the plain rule still matches',
      );
    },
  );

  test('pack deduplication preserves regex case and escapes', () {
    blocker.setPackRules(['/ABC/', '/abc/', '/ABC/', r're:^\d$', r're:^\D$']);
    expect(blocker.matches('ABC'), isTrue);
    expect(blocker.matches('abc'), isTrue);
    expect(blocker.matches('Abc'), isFalse);
    expect(blocker.matches('9'), isTrue);
    expect(blocker.matches('x'), isTrue);
    expect(blocker.packRules, hasLength(4));
  });

  test('case-sensitive capture-dependent pack rule stays independent', () {
    blocker.setPackRules(['/(a)/', r'/(b)\1/']);
    expect(blocker.matches('b'), isFalse, reason: 'no rule matches a single b');
    expect(
      blocker.matches('bb'),
      isTrue,
      reason: 'the backreference rule matches',
    );
    expect(
      blocker.matches('a'),
      isTrue,
      reason: 'the plain rule still matches',
    );
    expect(
      blocker.matches('B'),
      isFalse,
      reason: 'case-sensitive single B matches nothing',
    );
  });
}
