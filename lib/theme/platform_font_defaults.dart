//
//  platform_font_defaults.dart
//
//  Platform- and locale-aware default font chains, monospace defaults, emoji
//  fallbacks, BCP-47 typography locale normalization, and local font ranking.
//

import 'dart:ui' show Locale;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

/// Which regional Han glyph standard leads the CJK fallback groups.
///
/// [traditionalChinese] is the Taiwan standard (zh-Hant-TW) and
/// [hongKongChinese] the Hong Kong one (zh-Hant-HK, also used for Macau).
enum CjkScriptPreference {
  simplifiedChinese,
  traditionalChinese,
  hongKongChinese,
  japanese,
  korean,
}

class PlatformFontDefaults {
  PlatformFontDefaults._();

  static TargetPlatform get _currentPlatform => defaultTargetPlatform;

  static Locale? normalizeTypographyLocale(Locale? locale) {
    if (locale == null) return null;
    var language = locale.languageCode.trim();
    if (language.isEmpty) return null;

    var rawScript = locale.scriptCode?.trim() ?? '';
    var rawCountry = locale.countryCode?.trim() ?? '';

    // Handle callers that pass an unsplit tag inside languageCode, such as Locale('zh_CN').
    if (rawScript.isEmpty &&
        rawCountry.isEmpty &&
        (language.contains('_') || language.contains('-'))) {
      final parts = language
          .replaceAll('_', '-')
          .split('-')
          .where((part) => part.trim().isNotEmpty)
          .toList();
      if (parts.isEmpty) return null;
      language = parts.first;
      for (final part in parts.skip(1)) {
        if (part.length == 4 && rawScript.isEmpty) {
          rawScript = part;
        } else if ((part.length == 2 || part.length == 3) &&
            rawCountry.isEmpty) {
          rawCountry = part;
        }
      }
    }

    language = language.toLowerCase();
    if (language.isEmpty || language == 'und') return null;

    var script = rawScript.isEmpty
        ? null
        : rawScript.substring(0, 1).toUpperCase() +
              rawScript.substring(1).toLowerCase();

    final country = rawCountry.isEmpty ? null : rawCountry.toUpperCase();

    // Bare "zh" causes Windows DirectWrite MapCharacters to fall back to
    // Yu Gothic UI instead of Microsoft YaHei UI. Supply an explicit
    // Hans/Hant script subtag unless another explicit script (e.g. Latn) was given.
    if (language == 'zh' &&
        (script == null || script == 'Hans' || script == 'Hant')) {
      final isTraditional =
          script == 'Hant' ||
          (script == null && const {'TW', 'HK', 'MO'}.contains(country));
      script = isTraditional ? 'Hant' : 'Hans';
    }

    return Locale.fromSubtags(
      languageCode: language,
      scriptCode: script,
      countryCode: country,
    );
  }

  static Locale? effectiveTypographyLocale({
    Locale? appLocale,
    Locale? systemLocale,
  }) =>
      normalizeTypographyLocale(appLocale) ??
      normalizeTypographyLocale(systemLocale);

  static CjkScriptPreference? _cjkPreferenceFromLocale(Locale? locale) {
    final normalized = normalizeTypographyLocale(locale);
    if (normalized == null) return null;
    return switch (normalized.languageCode) {
      'zh' =>
        normalized.scriptCode != 'Hant'
            ? CjkScriptPreference.simplifiedChinese
            : const {'HK', 'MO'}.contains(normalized.countryCode)
            ? CjkScriptPreference.hongKongChinese
            : CjkScriptPreference.traditionalChinese,
      'ja' => CjkScriptPreference.japanese,
      'ko' => CjkScriptPreference.korean,
      _ => null,
    };
  }

  /// The app language decides when it is Chinese, Japanese or Korean; any
  /// other app language (or none) defers to the system locale, and the final
  /// fallback is Simplified Chinese.
  static CjkScriptPreference cjkPreferenceFor({
    Locale? appLocale,
    Locale? systemLocale,
  }) =>
      _cjkPreferenceFromLocale(appLocale) ??
      _cjkPreferenceFromLocale(systemLocale) ??
      CjkScriptPreference.simplifiedChinese;

  static String primaryFontFamily({TargetPlatform? platform}) {
    final target = platform ?? _currentPlatform;
    return switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => '.AppleSystemUIFont',
      TargetPlatform.android => 'Roboto',
      TargetPlatform.windows => 'Segoe UI',
      TargetPlatform.linux => 'Noto Sans',
      _ => 'Noto Sans',
    };
  }

  static List<String> fallbackFontChain({
    TargetPlatform? platform,
    Locale? appLocale,
    Locale? systemLocale,
  }) {
    final target = platform ?? _currentPlatform;
    final cjkPref = cjkPreferenceFor(
      appLocale: appLocale,
      systemLocale: systemLocale,
    );
    return _dedupe(switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => _appleFallback(cjkPref),
      TargetPlatform.android => _androidFallback(cjkPref),
      TargetPlatform.windows => _windowsFallback(cjkPref),
      TargetPlatform.linux => _linuxFallback(cjkPref),
      _ => _windowsFallback(cjkPref),
    });
  }

  static List<String> effectiveFontChain({
    TargetPlatform? platform,
    Locale? appLocale,
    Locale? systemLocale,
  }) {
    final target = platform ?? _currentPlatform;
    final seen = <String>{};
    return [
      for (final family in [
        primaryFontFamily(platform: target),
        ...fallbackFontChain(
          platform: target,
          appLocale: appLocale,
          systemLocale: systemLocale,
        ),
        ...emojiFontFallback(platform: target),
      ])
        if (family.isNotEmpty && seen.add(family)) family,
    ];
  }

  static String monospaceFontFamily({TargetPlatform? platform}) {
    final target = platform ?? _currentPlatform;
    return switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'Menlo',
      TargetPlatform.windows => 'Consolas',
      TargetPlatform.android => 'monospace',
      TargetPlatform.linux => 'Noto Sans Mono',
      _ => 'monospace',
    };
  }

  static List<String> monospaceFontFallback({TargetPlatform? platform}) {
    final target = platform ?? _currentPlatform;
    return switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => const [
        'SF Mono',
        'Menlo',
        'Monaco',
        'Courier New',
      ],
      TargetPlatform.windows => const [
        'Cascadia Mono',
        'Cascadia Code',
        'Consolas',
        'Courier New',
        'Lucida Console',
      ],
      TargetPlatform.android => const [
        'monospace',
        'Roboto Mono',
        'Noto Sans Mono',
      ],
      TargetPlatform.linux => const [
        'Noto Sans Mono',
        'DejaVu Sans Mono',
        'Liberation Mono',
        'Ubuntu Mono',
        'monospace',
      ],
      _ => const ['monospace', 'Courier New'],
    };
  }

  static List<String> emojiFontFallback({TargetPlatform? platform}) {
    final target = platform ?? _currentPlatform;
    return switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => const ['Apple Color Emoji'],
      TargetPlatform.android => const ['Noto Color Emoji'],
      TargetPlatform.windows => const [
        'Segoe UI Emoji',
        'Segoe UI Symbol',
        'Noto Color Emoji',
      ],
      TargetPlatform.linux => const [
        'Noto Color Emoji',
        'Twitter Color Emoji',
        'EmojiOne Color',
      ],
      _ => const ['Noto Color Emoji', 'Apple Color Emoji'],
    };
  }

  static Map<String, int> popularSystemFontPriority({
    TargetPlatform? platform,
    Locale? appLocale,
    Locale? systemLocale,
  }) {
    final target = platform ?? _currentPlatform;
    final cjkPref = cjkPreferenceFor(
      appLocale: appLocale,
      systemLocale: systemLocale,
    );
    final ordered = switch (target) {
      TargetPlatform.iOS || TargetPlatform.macOS => [
        '.AppleSystemUIFont',
        ..._orderedCjkGroups(
          cjkPref,
          sc: _appleSc,
          tc: _appleTc,
          hk: _appleHk,
          ja: _appleJa,
          ko: _appleKo,
        ),
        'SF Pro',
        'SF Pro Text',
        'SF Pro Display',
        'Helvetica Neue',
        'Helvetica',
        'Avenir Next',
        'Avenir',
        'Futura',
        'Gill Sans',
        'Optima',
        'Palatino',
        'Georgia',
        'Times New Roman',
        'Didot',
        'American Typewriter',
        'Courier New',
        'Menlo',
        'SF Mono',
        'Inter',
        'Roboto',
        'Arial',
      ],
      TargetPlatform.windows => [
        'Segoe UI',
        'Segoe UI Variable',
        ..._orderedCjkGroups(
          cjkPref,
          sc: const [
            ..._windowsSc,
            'HarmonyOS Sans SC',
            'MiSans',
            'PingFang SC',
            'SimHei',
            'KaiTi',
            'FangSong',
          ],
          tc: const [..._windowsTc, 'PingFang TC'],
          hk: const [..._windowsHk, 'PingFang HK'],
          ja: _windowsJa,
          ko: _windowsKo,
        ),
        'Cascadia Mono',
        'Cascadia Code',
        'Consolas',
        'Courier New',
        'Inter',
        'Roboto',
        'Calibri',
        'Arial',
        'Cambria',
        'Georgia',
        'Times New Roman',
        'Verdana',
      ],
      TargetPlatform.android => [
        'Roboto',
        ..._orderedCjkGroups(
          cjkPref,
          sc: const [..._androidSc, 'Noto Sans SC'],
          tc: const [..._androidTc, 'Noto Sans TC'],
          hk: const [..._androidHk, 'Noto Sans HK'],
          ja: const [..._androidJa, 'Noto Sans JP'],
          ko: const [..._androidKo, 'Noto Sans KR'],
        ),
        'Noto Sans',
        'Noto Serif',
        'Droid Sans',
        'sans',
        'sans-serif',
        'monospace',
        'serif',
      ],
      TargetPlatform.linux => [
        'Ubuntu',
        'Cantarell',
        ..._orderedCjkGroups(
          cjkPref,
          sc: _linuxSc,
          tc: _linuxTc,
          hk: _linuxHk,
          ja: _linuxJa,
          ko: _linuxKo,
        ),
        'Noto Sans',
        'DejaVu Sans',
        'Liberation Sans',
        'Noto Serif',
        'DejaVu Serif',
        'DejaVu Sans Mono',
        'Liberation Mono',
        'Ubuntu Mono',
        'monospace',
        'sans-serif',
        'serif',
      ],
      _ => [
        'Roboto',
        ..._orderedCjkGroups(
          cjkPref,
          sc: _linuxSc,
          tc: _linuxTc,
          hk: _linuxHk,
          ja: _linuxJa,
          ko: _linuxKo,
        ),
        'Noto Sans',
        'Arial',
        'Georgia',
        'Times New Roman',
        'Courier New',
        'monospace',
        'sans-serif',
        'serif',
      ],
    };
    // A family listed by two groups (the HK group repeats JhengHei) keeps the
    // position of its first appearance.
    final deduped = _dedupe(ordered);
    return <String, int>{
      for (var i = 0; i < deduped.length; i++) deduped[i]: i,
    };
  }

  /// Ranks [family] using [popularSystemFontPriority], matching exact names first
  /// and then optical/weight variants (without promoting unrelated icon/emoji
  /// families such as `Segoe UI Emoji` ahead of body text fonts).
  static int rankSystemFontFamily(
    String family, {
    TargetPlatform? platform,
    Locale? appLocale,
    Locale? systemLocale,
  }) {
    final priorities = popularSystemFontPriority(
      platform: platform,
      appLocale: appLocale,
      systemLocale: systemLocale,
    );
    final normalized = family.trim().toLowerCase();
    for (final entry in priorities.entries) {
      if (entry.key.toLowerCase() == normalized) return entry.value;
    }
    if (normalized.contains('emoji') ||
        normalized.contains('symbol') ||
        normalized.contains('historic') ||
        normalized.contains('icons') ||
        normalized.contains('assets')) {
      return priorities.length + 1;
    }
    for (final entry in priorities.entries) {
      final candidate = entry.key.toLowerCase();
      if (normalized.startsWith('$candidate ') ||
          normalized.startsWith('$candidate-')) {
        return entry.value;
      }
    }
    return priorities.length + 1;
  }

  // Per-group font lists. The first installed family of a group wins, so
  // each list runs from the preferred face to the broadest last resort.
  static const _windowsSc = [
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'DengXian',
    'Noto Sans SC',
    'Source Han Sans SC',
    'Noto Sans CJK SC',
    'SimSun',
  ];
  static const _windowsTc = [
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'Noto Sans TC',
    'Source Han Sans TC',
    'Noto Sans CJK TC',
    'PMingLiU',
  ];
  // Windows ships no Hong Kong-standard UI face; JhengHei is the closest
  // stock design, and MingLiU_HKSCS covers HKSCS-only characters.
  static const _windowsHk = [
    'Noto Sans HK',
    'Source Han Sans HC',
    'Noto Sans CJK HK',
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'MingLiU_HKSCS',
  ];
  static const _windowsJa = [
    'Yu Gothic UI',
    'Yu Gothic',
    'Meiryo UI',
    'Meiryo',
    'Noto Sans JP',
    'Noto Sans CJK JP',
    'MS PGothic',
  ];
  static const _windowsKo = [
    'Malgun Gothic',
    'Noto Sans KR',
    'Noto Sans CJK KR',
  ];

  static const _appleSc = ['PingFang SC'];
  static const _appleTc = ['PingFang TC'];
  static const _appleHk = ['PingFang HK', 'PingFang TC'];
  static const _appleJa = ['Hiragino Sans'];
  static const _appleKo = ['Apple SD Gothic Neo'];

  static const _linuxSc = [
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
    'WenQuanYi Micro Hei',
  ];
  static const _linuxTc = [
    'Noto Sans CJK TC',
    'Noto Sans TC',
    'Source Han Sans TC',
  ];
  static const _linuxHk = [
    'Noto Sans CJK HK',
    'Noto Sans HK',
    'Source Han Sans HC',
  ];
  static const _linuxJa = [
    'Noto Sans CJK JP',
    'Noto Sans JP',
    'Source Han Sans',
  ];
  static const _linuxKo = [
    'Noto Sans CJK KR',
    'Noto Sans KR',
    'Source Han Sans K',
  ];

  static const _androidSc = ['Noto Sans CJK SC'];
  static const _androidTc = ['Noto Sans CJK TC'];
  static const _androidHk = ['Noto Sans CJK HK'];
  static const _androidJa = ['Noto Sans CJK JP'];
  static const _androidKo = ['Noto Sans CJK KR'];

  static List<String> _appleFallback(CjkScriptPreference pref) => [
    ..._orderedCjkGroups(
      pref,
      sc: _appleSc,
      tc: _appleTc,
      hk: _appleHk,
      ja: _appleJa,
      ko: _appleKo,
    ),
    'Helvetica Neue',
    'Arial',
  ];

  static List<String> _androidFallback(CjkScriptPreference pref) => [
    ..._orderedCjkGroups(
      pref,
      sc: _androidSc,
      tc: _androidTc,
      hk: _androidHk,
      ja: _androidJa,
      ko: _androidKo,
    ),
    'Noto Sans',
    'sans-serif',
  ];

  static List<String> _windowsFallback(CjkScriptPreference pref) => [
    ..._orderedCjkGroups(
      pref,
      sc: _windowsSc,
      tc: _windowsTc,
      hk: _windowsHk,
      ja: _windowsJa,
      ko: _windowsKo,
    ),
    'Segoe UI',
    'Arial',
    // Last resort for CJK Extension B ideographs, which none of the faces
    // above cover; it sits after every group so it never wins ordinary Han.
    'SimSun-ExtB',
  ];

  static List<String> _linuxFallback(CjkScriptPreference pref) => [
    ..._orderedCjkGroups(
      pref,
      sc: _linuxSc,
      tc: _linuxTc,
      hk: _linuxHk,
      ja: _linuxJa,
      ko: _linuxKo,
    ),
    'Noto Sans',
    'Ubuntu',
    'DejaVu Sans',
    'sans-serif',
  ];

  /// The designer's group order for each app language. Deduping keeps the
  /// first position of a family shared by two groups.
  static List<String> _orderedCjkGroups(
    CjkScriptPreference pref, {
    required List<String> sc,
    required List<String> tc,
    required List<String> hk,
    required List<String> ja,
    required List<String> ko,
  }) => _dedupe(switch (pref) {
    CjkScriptPreference.simplifiedChinese => [
      ...sc,
      ...tc,
      ...hk,
      ...ja,
      ...ko,
    ],
    CjkScriptPreference.traditionalChinese => [
      ...tc,
      ...hk,
      ...sc,
      ...ja,
      ...ko,
    ],
    CjkScriptPreference.hongKongChinese => [...hk, ...tc, ...sc, ...ja, ...ko],
    CjkScriptPreference.japanese => [...ja, ...sc, ...tc, ...hk, ...ko],
    CjkScriptPreference.korean => [...ko, ...sc, ...tc, ...hk, ...ja],
  });

  static List<String> _dedupe(Iterable<String> families) {
    final seen = <String>{};
    return [
      for (final family in families)
        if (family.isNotEmpty && seen.add(family)) family,
    ];
  }
}
