//
//  accent_palette.dart
//
//  The full selectable accent palette. Telegram ships the seven built-in
//  hues plus a Premium palette delivered through `updateAccentColors` /
//  `updateProfileAccentColors`; `available_accent_color_ids` says which of
//  them the account may actually wear. The picker and the profile swatches
//  both resolve through here so a Premium hue is never shown as "default".
//

import 'package:flutter/widgets.dart';

import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';

/// The 7 built-in Telegram peer/name accent colors (ids 0–6, light theme).
/// These ids are universal across clients; higher ids are premium palettes
/// delivered via updateAccentColors / updateProfileAccentColors.
const List<Color> kAccentColors = [
  Color(0xFFCC5049), // 0 red
  Color(0xFFD67722), // 1 orange
  Color(0xFF955CDB), // 2 purple
  Color(0xFF40A920), // 3 green
  Color(0xFF309EBA), // 4 cyan
  Color(0xFF368AD1), // 5 blue
  Color(0xFFC7508B), // 6 pink
];

/// One selectable hue: its id, the colour to paint for the current theme,
/// and whether the account is allowed to select it.
class AccentPaletteEntry {
  const AccentPaletteEntry({
    required this.id,
    required this.color,
    required this.available,
  });

  final int id;
  final Color color;
  final bool available;
}

Color _rgb(int value) => Color(0xFF000000 | (value & 0xFFFFFF));

/// Builds the palette from a TDLib accent-colour update. [profile] reads the
/// profile background colours; otherwise the flat name colours. When the
/// update has not arrived the built-in seven stand in, all selectable.
List<AccentPaletteEntry> accentPalette({
  required Map<String, dynamic>? update,
  required bool dark,
  required bool profile,
}) {
  final theme = dark ? 'dark_theme_colors' : 'light_theme_colors';
  final availableIds =
      (update?.int64Array('available_accent_color_ids') ?? const <int>[])
          .toSet();
  bool isAvailable(int id) =>
      update == null ? id < kAccentColors.length : availableIds.contains(id);

  final entries = <AccentPaletteEntry>[];
  final seen = <int>{};
  for (final entry
      in update?.objects('colors') ?? const <Map<String, dynamic>>[]) {
    final id = entry.integer('id');
    if (id == null || !seen.add(id)) continue;
    final color = _entryColor(entry, theme: theme, profile: profile);
    if (color == null) continue;
    entries.add(
      AccentPaletteEntry(id: id, color: color, available: isAvailable(id)),
    );
  }
  // The built-in seven are always offered, even before the update lands.
  for (var i = 0; i < kAccentColors.length; i++) {
    if (seen.add(i)) {
      entries.add(
        AccentPaletteEntry(
          id: i,
          color: kAccentColors[i],
          available: isAvailable(i),
        ),
      );
    }
  }
  entries.sort((a, b) => a.id.compareTo(b.id));
  return entries;
}

Color? _entryColor(
  Map<String, dynamic> entry, {
  required String theme,
  required bool profile,
}) {
  if (profile) {
    final values =
        entry.obj(theme)?.int64Array('background_colors') ?? const [];
    return values.isEmpty ? null : _rgb(values.first);
  }
  final values = entry.int64Array(theme) ?? const [];
  if (values.isNotEmpty) return _rgb(values.first);
  final builtIn = entry.integer('built_in_accent_color_id') ?? -1;
  return (builtIn >= 0 && builtIn < kAccentColors.length)
      ? kAccentColors[builtIn]
      : null;
}

/// Resolves a single accent id to its colour for the current theme, reading
/// the live TDLib palette. Null for "none" / an id that cannot be resolved.
Color? accentColorById(int id, {required bool dark, required bool profile}) {
  final list = accentColorListById(id, dark: dark, profile: profile);
  return (list == null || list.isEmpty) ? null : list.first;
}

/// The raw colour(s) behind an accent id: a single hue for a name colour, the
/// one or two background tones for a profile colour (its header is a
/// gradient). Null when the id cannot be resolved.
List<Color>? accentColorListById(
  int id, {
  required bool dark,
  required bool profile,
}) {
  if (id < 0) return null;
  // The built-in seven resolve the same for name and profile; the Premium
  // hues (ids past seven) need the live TDLib palette.
  if (id < kAccentColors.length) return [kAccentColors[id]];
  final update = profile
      ? TdClient.shared.latestProfileAccentColorsUpdate
      : TdClient.shared.latestAccentColorsUpdate;
  final theme = dark ? 'dark_theme_colors' : 'light_theme_colors';
  for (final entry
      in update?.objects('colors') ?? const <Map<String, dynamic>>[]) {
    if (entry.integer('id') != id) continue;
    if (profile) {
      final values =
          entry.obj(theme)?.int64Array('background_colors') ?? const [];
      if (values.isNotEmpty) {
        return [for (final v in values.take(2)) _rgb(v)];
      }
    } else {
      final color = _entryColor(entry, theme: theme, profile: false);
      if (color != null) return [color];
    }
  }
  return null;
}
