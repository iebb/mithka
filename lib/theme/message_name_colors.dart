import 'package:flutter/widgets.dart';
import '../tdlib/td_client.dart';
import 'telegram_cloud_theme.dart';

// Telegram's seven built-in sender-name colours, in `accent_color_id` order:
// red, orange, violet, green, cyan, blue, pink. These are the name-in-message
// colours (ThemeColors.avatar_nameInMessage*), NOT AppTheme.avatarPalette —
// that palette starts at blue and is assigned by title hash for avatars, so
// using it here shifted every name one hue (blue accent 12 landed on teal).
const List<Color> kBuiltInNameColors = [
  Color(0xFFCC5049), // 0 red
  Color(0xFFD67722), // 1 orange
  Color(0xFF955CDB), // 2 violet
  Color(0xFF40A920), // 3 green
  Color(0xFF309EBA), // 4 cyan
  Color(0xFF368AD1), // 5 blue
  Color(0xFFC7508B), // 6 pink
];

/// Telegram's seven assigned sender-name colours in `accent_color_id` order.
///
/// Imported themes use the clearest available platform variables. Android
/// names are preferred, followed by iOS, macOS, and Telegram Desktop aliases.
List<Color> messageNameColorsForTheme(TelegramCloudTheme? theme) {
  return theme?.senderNameColors ?? kBuiltInNameColors;
}

/// Resolves the palette for a sender accent.
///
/// Built-in ids 0–6 use the seven base colours. Telegram's collectible /
/// premium accents (7+) carry their own two-colour palette in the
/// `updateAccentColors` update; using `id % 7` there paints a different hue
/// (the blue split accent 12 used to render teal). The first colour is the
/// name/marker ink, the second is the split-colour companion.
List<Color> messageNameColorsForSender({
  required TelegramCloudTheme? theme,
  required int accentColorId,
  required bool showNameColors,
  required Color nameColorsDisabledFallback,
  Brightness brightness = Brightness.light,
  TdClient? client,
  Map<String, dynamic>? accentColorsUpdate,
}) {
  if (!showNameColors) return [nameColorsDisabledFallback];

  final update =
      accentColorsUpdate ??
      (client ?? TdClient.shared).latestAccentColorsUpdate;
  final premium = _premiumAccentColors(update, accentColorId, brightness);
  if (premium != null) return premium;

  final colors = messageNameColorsForTheme(theme);
  // A collectible accent still carries the built-in hue it derives from; use
  // that slot when the palette update has not arrived yet.
  final builtIn = _builtInAccentId(update, accentColorId);
  final index = (builtIn ?? accentColorId) % colors.length;
  return [colors[index]];
}

/// The first (or only) colour of [messageNameColorsForSender].
///
/// Kept as the single-colour entry point for callers that draw one ink —
/// borders, backgrounds and the ring around a custom emoji.
Color messageNameColorForSender({
  required TelegramCloudTheme? theme,
  required int accentColorId,
  required bool showNameColors,
  required Color nameColorsDisabledFallback,
  Brightness brightness = Brightness.light,
  TdClient? client,
  Map<String, dynamic>? accentColorsUpdate,
}) {
  return messageNameColorsForSender(
    theme: theme,
    accentColorId: accentColorId,
    showNameColors: showNameColors,
    nameColorsDisabledFallback: nameColorsDisabledFallback,
    brightness: brightness,
    client: client,
    accentColorsUpdate: accentColorsUpdate,
  ).first;
}

Map<String, dynamic>? _accentEntry(
  Map<String, dynamic>? update,
  int accentColorId,
) {
  if (update == null) return null;
  final colors = update['colors'];
  if (colors is! List) return null;
  for (final value in colors.whereType<Map>()) {
    if ((value['id'] as num?)?.toInt() == accentColorId) {
      return Map<String, dynamic>.from(value);
    }
  }
  return null;
}

int? _builtInAccentId(Map<String, dynamic>? update, int accentColorId) =>
    (_accentEntry(update, accentColorId)?['built_in_accent_color_id'] as num?)
        ?.toInt();

List<Color>? _premiumAccentColors(
  Map<String, dynamic>? update,
  int accentColorId,
  Brightness brightness,
) {
  final entry = _accentEntry(update, accentColorId);
  if (entry == null) return null;
  final raw =
      entry[brightness == Brightness.dark
          ? 'dark_theme_colors'
          : 'light_theme_colors'];
  final values = switch (raw) {
    final List list => list,
    final Map map => map['palette_colors'],
    _ => null,
  };
  if (values is! List || values.isEmpty) return null;
  final colors = <Color>[];
  for (final value in values) {
    final argb = (value as num?)?.toInt();
    if (argb == null) continue;
    colors.add(Color(0xFF000000 | (argb & 0xFFFFFF)));
  }
  return colors.isEmpty ? null : List.unmodifiable(colors);
}
