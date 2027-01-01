//
//  keyword_blocker_match_perf_test.dart
//
//  Matcher performance regressions: the enabled pack union scans as ONE
//  combined regex per text (not one engine scan per pack), matches() results
//  are memoized per rule revision with results identical to the uncached
//  matcher, case-sensitive rules are never folded into the case-insensitive
//  union, and the per-rule compile-cache seams keep working.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/keyword_blocker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A realistic enabled-pack union: a few hundred alternation items spread
/// over the shape the rule packs ship (case-insensitive `re:` rules).
List<String> _packUnion(int count) => [
  for (var i = 0; i < count; i++) 're:packtoken$i(?:offer|deal)',
];

/// The uncached per-rule matcher as it ran before the combined union: each
/// rule is compiled and scanned independently. Used as the correctness
/// reference and as the "before" side of the benchmark.
bool _perRuleMatches(String text, List<String> manual, List<String> pack) {
  if (text.trim().isEmpty) return false;
  if (manual.isEmpty && pack.isEmpty) return false;
  bool ruleMatch(String rule) {
    final trimmed = rule.trim();
    if (trimmed.startsWith('re:') || trimmed.startsWith('regex:')) {
      final pattern = trimmed.substring(trimmed.indexOf(':') + 1).trim();
      if (pattern.isEmpty) return false;
      try {
        return RegExp(pattern, caseSensitive: false).hasMatch(text);
      } catch (_) {
        return text.toLowerCase().contains(trimmed.toLowerCase());
      }
    }
    if (trimmed.length >= 2 && trimmed.startsWith('/')) {
      final lastSlash = trimmed.lastIndexOf('/');
      if (lastSlash > 0) {
        final pattern = trimmed.substring(1, lastSlash);
        final flags = trimmed.substring(lastSlash + 1);
        try {
          return RegExp(
            pattern,
            caseSensitive: !flags.contains('i'),
          ).hasMatch(text);
        } catch (_) {
          return text.toLowerCase().contains(trimmed.toLowerCase());
        }
      }
    }
    return text.toLowerCase().contains(trimmed.toLowerCase());
  }

  return manual.any(ruleMatch) || pack.any(ruleMatch);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!allowTelegramTosViolations) {
    test('message-filter feature requires the compile-time opt-in', () {
      expect(allowTelegramTosViolations, isFalse);
    });
    return;
  }

  late KeywordBlocker blocker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    blocker = KeywordBlocker.shared;
    blocker.initialize(await SharedPreferences.getInstance());
    blocker.replaceAll(const []);
    blocker.setPackRules(const []);
  });

  test(
    'a batch of texts does ONE combined pack scan per text, not per rule',
    () {
      final rules = _packUnion(300);
      blocker.setPackRules(rules);
      final texts = [
        for (var i = 0; i < 200; i++)
          'ordinary message number $i about nothing',
      ];
      final before = blocker.debugPackRegexScans;
      for (final text in texts) {
        expect(blocker.matches(text), isFalse);
      }
      expect(
        blocker.debugPackRegexScans - before,
        texts.length,
        reason:
            'one combined union scan per text; the old per-pack loop did '
            '${texts.length} x ${rules.length} scans',
      );
    },
  );

  test('matching texts still short-circuit within the combined scan', () {
    blocker.setPackRules(_packUnion(300));
    final texts = [
      for (var i = 0; i < 100; i++) 'a packtoken${i}offer inside text $i',
    ];
    final before = blocker.debugPackRegexScans;
    for (final text in texts) {
      expect(blocker.matches(text), isTrue);
    }
    final scans = blocker.debugPackRegexScans - before;
    expect(scans, greaterThan(0));
    expect(
      scans,
      lessThanOrEqualTo(texts.length),
      reason: 'at most one combined scan per text, never one per pack rule',
    );
  });

  test('memo returns identical results to the uncached per-rule matcher', () {
    final manual = [
      'manualword',
      r're:manual\d+',
      '/Secret/', // case-SENSITIVE manual rule
      're:[invalid', // invalid regex falls back to a plain keyword
    ];
    final pack = [..._packUnion(40), 'spamword', '/PackOnly/'];
    for (final rule in manual) {
      blocker.add(rule);
    }
    blocker.setPackRules(pack);

    final texts = [
      'a manualword here',
      'a MANUALWORD here',
      'manual42 digits',
      'Secret capital',
      'secret lowercase',
      're:[invalid literal',
      'a packtoken7deal inside',
      'PACKTOKEN7OFFER uppercase',
      'this is SPAMWORD',
      'PackOnly exact',
      'packonly lowercase',
      'nothing matches here',
      '',
      '   ',
    ];
    for (final text in texts) {
      expect(
        blocker.matches(text),
        _perRuleMatches(text, manual, pack),
        reason: 'cached matcher diverged on "$text"',
      );
    }

    // A second pass over the same texts is answered from the memo with the
    // exact same results.
    final hitsBefore = blocker.debugMatchCacheHits;
    for (final text in texts) {
      expect(blocker.matches(text), _perRuleMatches(text, manual, pack));
    }
    expect(
      blocker.debugMatchCacheHits - hitsBefore,
      texts.where((t) => t.trim().isNotEmpty).length,
      reason: 'every non-empty text must hit the memo on the second pass',
    );
  });

  test('a rule change invalidates the memo and re-evaluates correctly', () {
    blocker.setPackRules(['re:alpha']);
    expect(blocker.matches('an alpha here'), isTrue);
    expect(blocker.matches('a beta here'), isFalse);

    blocker.setPackRules(['re:beta']);
    expect(
      blocker.matches('an alpha here'),
      isFalse,
      reason: 'the old revision result must not survive the rule change',
    );
    expect(blocker.matches('a beta here'), isTrue);

    blocker.add('gamma');
    expect(blocker.matches('a gamma here'), isTrue);
    expect(blocker.matches('a beta here'), isTrue);
    blocker.setPackRules(const []);
    expect(blocker.matches('a beta here'), isFalse);
    expect(blocker.matches('a gamma here'), isTrue);
  });

  test('case-sensitive rules are never folded into the insensitive union', () {
    blocker.add('/Secret/');
    blocker.setPackRules(['re:alpha', '/Beta/']);
    expect(blocker.matches('SECRET upper'), isFalse);
    expect(blocker.matches('Secret exact'), isTrue);
    expect(blocker.matches('ALPHA upper'), isTrue);
    expect(blocker.matches('beta lower'), isFalse);
    expect(blocker.matches('Beta exact'), isTrue);
  });

  test('the memo is bounded and eviction keeps results correct', () {
    blocker.setPackRules(['re:needle']);
    for (var i = 0; i < 6000; i++) {
      expect(blocker.matches('unique text $i'), isFalse);
    }
    expect(blocker.debugMatchCacheLength, lessThanOrEqualTo(4096));
    // The oldest entries were evicted; re-testing recomputes correctly.
    expect(blocker.matches('unique text 0'), isFalse);
    expect(blocker.matches('a needle here'), isTrue);
  });

  test('compile-cache seams still work with the combined union', () {
    blocker.setPackRules(['re:cacheprobe1', 're:cacheprobe2']);
    final first = blocker.debugCompiledRuleFor('re:cacheprobe1');
    expect(first, isNotNull);
    final compiles = blocker.debugRegexCompiles;

    blocker.setPackRules(['re:cacheprobe1']);
    expect(blocker.debugRegexCompiles, compiles);
    expect(
      identical(blocker.debugCompiledRuleFor('re:cacheprobe1'), first),
      isTrue,
    );
    blocker.setPackRules(['re:cacheprobe1', 're:cacheprobe2']);
    expect(
      blocker.debugRegexCompiles,
      compiles,
      reason: 're-deriving the union reuses the cached per-rule instances',
    );
    expect(blocker.matches('a cacheprobe2 here'), isTrue);
  });

  test('off-isolate snapshot computation mirrors matches() exactly', () {
    final manual = ['manualword', r're:manual\d+', '/Secret/'];
    final pack = [..._packUnion(40), 'spamword', '/PackOnly/'];
    for (final rule in manual) {
      blocker.add(rule);
    }
    blocker.setPackRules(pack);
    final texts = [
      'a manualword here',
      'manual42 digits',
      'Secret capital',
      'secret lowercase',
      'a packtoken7deal inside',
      'this is SPAMWORD',
      'PackOnly exact',
      'packonly lowercase',
      'nothing matches here',
      '',
    ];
    final snapshot = KeywordBlocker.computeMatchesSnapshot((
      manual,
      pack,
      texts,
    ));
    for (final text in texts) {
      expect(snapshot[text], blocker.matches(text), reason: 'text "$text"');
      expect(snapshot[text], _perRuleMatches(text, manual, pack));
    }
  });

  test(
    'withMatchSnapshot seedAll memoizes unaccessed snapshot entries for later reads',
    () {
      blocker.add('triggerword');
      const accessed = 'preview text with triggerword';
      const fallbackClean = 'clean fallback line';
      const fallbackMatch = 'older fallback with triggerword';
      final texts = [accessed, fallbackClean, fallbackMatch];
      final snapshot = KeywordBlocker.computeMatchesSnapshot((
        blocker.keywords,
        blocker.packRules,
        texts,
      ));
      expect(snapshot[accessed], isTrue);
      expect(snapshot[fallbackClean], isFalse);
      expect(snapshot[fallbackMatch], isTrue);

      final evaluationsBefore = blocker.debugMatchEvaluations;
      final hitsBefore = blocker.debugMatchCacheHits;
      blocker.withMatchSnapshot(
        snapshot,
        revision: blocker.rulesRevision,
        seedAll: true,
        rebuild: () {
          expect(blocker.matches(accessed), isTrue);
        },
      );

      // Fallback texts are read after the rebuild, outside the snapshot scope.
      expect(blocker.matches(fallbackClean), isFalse);
      expect(blocker.matches(fallbackMatch), isTrue);
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        0,
        reason: 'both unaccessed fallback texts must come from the seeded memo',
      );
      expect(blocker.debugMatchCacheHits - hitsBefore, 3);
    },
  );

  test(
    'withMatchSnapshot default seedAll only memoizes entries read in rebuild',
    () {
      blocker.add('triggerword');
      const accessed = 'transcript line with triggerword';
      const unaccessed = 'unread fallback text';
      final snapshot = <String, bool>{accessed: true, unaccessed: false};

      blocker.withMatchSnapshot(
        snapshot,
        revision: blocker.rulesRevision,
        rebuild: () {
          expect(blocker.matches(accessed), isTrue);
        },
      );

      expect(blocker.debugMatchCacheLength, 1);
      final evaluationsBefore = blocker.debugMatchEvaluations;
      expect(blocker.matches(accessed), isTrue);
      expect(blocker.debugMatchEvaluations, evaluationsBefore);

      expect(blocker.matches(unaccessed), isFalse);
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        1,
        reason: 'unaccessed snapshot entries are not seeded by default',
      );
    },
  );

  test(
    'withMatchSnapshot seedAll does not seed stale results after rebuild rule change',
    () {
      blocker.add('old-token');
      const staleText = 'old-token later fallback';
      final revision = blocker.rulesRevision;

      blocker.withMatchSnapshot(
        const {staleText: true},
        revision: revision,
        seedAll: true,
        rebuild: () {
          blocker.replaceAll(const ['new-token']);
        },
      );

      expect(blocker.rulesRevision, isNot(revision));
      final evaluationsBefore = blocker.debugMatchEvaluations;
      expect(blocker.matches(staleText), isFalse);
      expect(
        blocker.debugMatchEvaluations - evaluationsBefore,
        1,
        reason: 'superseded snapshot results must not populate the memo',
      );
      expect(blocker.matches('a new-token message'), isTrue);
    },
  );

  test('benchmark: one combined scan beats the per-pack loop', () {
    final rules = _packUnion(400);
    blocker.setPackRules(rules);
    final texts = [
      for (var i = 0; i < 1500; i++)
        'a perfectly ordinary message $i with no trigger words at all',
    ];

    final combined = Stopwatch()..start();
    for (final text in texts) {
      blocker.matches(text);
    }
    combined.stop();

    // The old shape: every pack rule scanned independently per text.
    final compiled = [
      for (final rule in rules) RegExp(rule.substring(3), caseSensitive: false),
    ];
    final perRule = Stopwatch()..start();
    for (final text in texts) {
      for (final regex in compiled) {
        if (regex.hasMatch(text)) break;
      }
    }
    perRule.stop();

    expect(
      combined.elapsedMicroseconds,
      lessThan(perRule.elapsedMicroseconds),
      reason:
          'combined ${combined.elapsedMilliseconds}ms vs per-rule '
          '${perRule.elapsedMilliseconds}ms for ${texts.length} texts x '
          '${rules.length} rules',
    );
  });
}
