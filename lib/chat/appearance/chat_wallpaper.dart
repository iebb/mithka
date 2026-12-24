import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as image_lib;
import 'package:path_provider/path_provider.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import '../../platform/ohos_support.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';

enum ChatWallpaperKind { preset, image, telegram, theme }

enum ChatThemeKind { emoji, gift }

enum GlobalChatThemeStock { classic, dark, day, night }

/// Chooses the wallpaper used by global chat surfaces and their previews.
/// A wallpaper explicitly selected by the user takes precedence over the
/// active cloud or global chat theme's bundled wallpaper.
ChatWallpaper? selectGlobalChatWallpaper({
  required ChatWallpaper? defaultWallpaper,
  required ChatWallpaper? cloudThemeWallpaper,
  required ChatWallpaper? globalThemeWallpaper,
}) => defaultWallpaper ?? cloudThemeWallpaper ?? globalThemeWallpaper;

@immutable
class ChatWallpaper {
  const ChatWallpaper._({
    required this.kind,
    this.presetId,
    this.imagePath,
    this.backgroundName,
    this.themeName,
    this.themeKind = ChatThemeKind.emoji,
    this.backgroundId = 0,
    this.fileId = 0,
    this.remoteType,
    this.mimeType,
    this.colors = const [],
    this.rotationAngle = 0,
    this.intensity = 0,
    this.isInverted = false,
    this.isBlurred = false,
    this.isMoving = false,
    this.isTiled = false,
    this.darkThemeDimming = 0,
  });

  const ChatWallpaper.preset(String presetId)
    : this._(kind: ChatWallpaperKind.preset, presetId: presetId);

  const ChatWallpaper.image(
    String imagePath, {
    bool isBlurred = false,
    bool isMoving = false,
  }) : this._(
         kind: ChatWallpaperKind.image,
         imagePath: imagePath,
         isBlurred: isBlurred,
         isMoving: isMoving,
       );

  const ChatWallpaper.theme(
    String themeName, {
    ChatThemeKind themeKind = ChatThemeKind.emoji,
  }) : this._(
         kind: ChatWallpaperKind.theme,
         themeName: themeName,
         themeKind: themeKind,
       );

  const ChatWallpaper.telegram({
    required int backgroundId,
    required String remoteType,
    int fileId = 0,
    String? imagePath,
    String? backgroundName,
    String? mimeType,
    String? themeName,
    List<int> colors = const [],
    int rotationAngle = 0,
    int intensity = 0,
    bool isInverted = false,
    bool isBlurred = false,
    bool isMoving = false,
    bool isTiled = false,
    int darkThemeDimming = 0,
  }) : this._(
         kind: ChatWallpaperKind.telegram,
         backgroundId: backgroundId,
         remoteType: remoteType,
         fileId: fileId,
         imagePath: imagePath,
         backgroundName: backgroundName,
         mimeType: mimeType,
         themeName: themeName,
         colors: colors,
         rotationAngle: rotationAngle,
         intensity: intensity,
         isInverted: isInverted,
         isBlurred: isBlurred,
         isMoving: isMoving,
         isTiled: isTiled,
         darkThemeDimming: darkThemeDimming,
       );

  final ChatWallpaperKind kind;
  final String? presetId;
  final String? imagePath;

  /// Telegram's stable background name/slug, when supplied by TDLib.
  final String? backgroundName;
  final String? themeName;
  final ChatThemeKind themeKind;
  final int backgroundId;
  final int fileId;
  final String? remoteType;
  final String? mimeType;
  final List<int> colors;
  final int rotationAngle;
  final int intensity;
  final bool isInverted;
  final bool isBlurred;
  final bool isMoving;
  final bool isTiled;
  final int darkThemeDimming;

  bool get isRemoteFile =>
      kind == ChatWallpaperKind.telegram &&
      (remoteType == 'wallpaper' || remoteType == 'pattern');

  bool get supportsBlur =>
      kind == ChatWallpaperKind.image ||
      (kind == ChatWallpaperKind.telegram && remoteType == 'wallpaper');

  bool get supportsMotion =>
      kind == ChatWallpaperKind.image ||
      (kind == ChatWallpaperKind.telegram &&
          (remoteType == 'wallpaper' || remoteType == 'pattern'));

  bool get supportsIntensity =>
      kind == ChatWallpaperKind.telegram && remoteType == 'pattern';

  ChatWallpaper withImagePath(String path) => ChatWallpaper.telegram(
    backgroundId: backgroundId,
    remoteType: remoteType ?? 'wallpaper',
    fileId: fileId,
    imagePath: path,
    backgroundName: backgroundName,
    mimeType: mimeType,
    themeName: themeName,
    colors: colors,
    rotationAngle: rotationAngle,
    intensity: intensity,
    isInverted: isInverted,
    isBlurred: isBlurred,
    isMoving: isMoving,
    isTiled: isTiled,
    darkThemeDimming: darkThemeDimming,
  );

  /// A fill-only representation for compact theme cards. Pattern documents
  /// are intentionally omitted so simply opening the picker doesn't download,
  /// decompress, or rasterize every Telegram pattern.
  ChatWallpaper withoutPatternDocument() => ChatWallpaper.telegram(
    backgroundId: backgroundId,
    remoteType: remoteType ?? 'pattern',
    backgroundName: backgroundName,
    themeName: themeName,
    colors: colors,
    rotationAngle: rotationAngle,
    intensity: intensity,
    isInverted: isInverted,
    isBlurred: isBlurred,
    isMoving: isMoving,
    isTiled: isTiled,
    darkThemeDimming: darkThemeDimming,
  );

  ChatWallpaper withBlurred(bool value) {
    if (kind == ChatWallpaperKind.image) {
      return ChatWallpaper.image(
        imagePath ?? '',
        isBlurred: value,
        isMoving: isMoving,
      );
    }
    return _copyTelegram(isBlurred: value);
  }

  ChatWallpaper withMoving(bool value) {
    if (kind == ChatWallpaperKind.image) {
      return ChatWallpaper.image(
        imagePath ?? '',
        isBlurred: isBlurred,
        isMoving: value,
      );
    }
    return _copyTelegram(isMoving: value);
  }

  ChatWallpaper withIntensity(int value) =>
      _copyTelegram(intensity: value.clamp(0, 100));

  ChatWallpaper withColors(List<int> value) =>
      _copyTelegram(colors: List<int>.unmodifiable(value));

  ChatWallpaper withRotationAngle(int value) =>
      _copyTelegram(rotationAngle: value % 360);

  ChatWallpaper _copyTelegram({
    bool? isBlurred,
    bool? isMoving,
    int? intensity,
    List<int>? colors,
    int? rotationAngle,
  }) => ChatWallpaper.telegram(
    backgroundId: backgroundId,
    remoteType: remoteType ?? 'wallpaper',
    fileId: fileId,
    imagePath: imagePath,
    backgroundName: backgroundName,
    mimeType: mimeType,
    themeName: themeName,
    colors: colors ?? this.colors,
    rotationAngle: rotationAngle ?? this.rotationAngle,
    intensity: intensity ?? this.intensity,
    isInverted: isInverted,
    isBlurred: isBlurred ?? this.isBlurred,
    isMoving: isMoving ?? this.isMoving,
    isTiled: isTiled,
    darkThemeDimming: darkThemeDimming,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (presetId != null) 'preset_id': presetId,
    if (imagePath != null) 'image_path': imagePath,
    if (backgroundName != null) 'background_name': backgroundName,
    if (kind == ChatWallpaperKind.image) ...{
      'is_blurred': isBlurred,
      'is_moving': isMoving,
    },
    if (themeName != null) 'theme_name': themeName,
    if (themeKind != ChatThemeKind.emoji) 'theme_kind': themeKind.name,
    if (kind == ChatWallpaperKind.telegram) ...{
      'background_id': backgroundId,
      'file_id': fileId,
      if (remoteType != null) 'remote_type': remoteType,
      if (mimeType != null) 'mime_type': mimeType,
      'colors': colors,
      'rotation_angle': rotationAngle,
      'intensity': intensity,
      'is_inverted': isInverted,
      'is_blurred': isBlurred,
      'is_moving': isMoving,
      'is_tiled': isTiled,
      'dark_theme_dimming': darkThemeDimming,
    },
  };

  static ChatWallpaper? fromJson(Object? value) {
    if (value is! Map) return null;
    final kind = value['kind'];
    if (kind == ChatWallpaperKind.preset.name) {
      final id = value['preset_id'];
      return id is String && chatWallpaperPreset(id) != null
          ? ChatWallpaper.preset(id)
          : null;
    }
    if (kind == ChatWallpaperKind.image.name) {
      final path = value['image_path'];
      return path is String && path.isNotEmpty
          ? ChatWallpaper.image(
              path,
              isBlurred: value['is_blurred'] == true,
              isMoving: value['is_moving'] == true,
            )
          : null;
    }
    if (kind == ChatWallpaperKind.theme.name) {
      final name = value['theme_name'];
      final themeKind = ChatThemeKind.values.firstWhere(
        (item) => item.name == value['theme_kind'],
        orElse: () => ChatThemeKind.emoji,
      );
      return name is String && name.isNotEmpty
          ? ChatWallpaper.theme(name, themeKind: themeKind)
          : null;
    }
    if (kind == ChatWallpaperKind.telegram.name) {
      final remoteType = value['remote_type'];
      if (remoteType is! String || remoteType.isEmpty) return null;
      final colors = value['colors'];
      return ChatWallpaper.telegram(
        backgroundId: _jsonInt(value['background_id']),
        remoteType: remoteType,
        fileId: _jsonInt(value['file_id']),
        imagePath: value['image_path'] as String?,
        backgroundName: value['background_name'] as String?,
        mimeType: value['mime_type'] as String?,
        themeName: value['theme_name'] as String?,
        colors: colors is List
            ? colors.map(_jsonInt).toList(growable: false)
            : const [],
        rotationAngle: _jsonInt(value['rotation_angle']),
        intensity: _jsonInt(value['intensity']),
        isInverted: value['is_inverted'] == true,
        isBlurred: value['is_blurred'] == true,
        isMoving: value['is_moving'] == true,
        isTiled: value['is_tiled'] == true,
        darkThemeDimming: _jsonInt(value['dark_theme_dimming']),
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is ChatWallpaper &&
      other.kind == kind &&
      other.presetId == presetId &&
      other.imagePath == imagePath &&
      other.backgroundName == backgroundName &&
      other.themeName == themeName &&
      other.themeKind == themeKind &&
      other.backgroundId == backgroundId &&
      other.fileId == fileId &&
      other.remoteType == remoteType &&
      other.mimeType == mimeType &&
      listEquals(other.colors, colors) &&
      other.rotationAngle == rotationAngle &&
      other.intensity == intensity &&
      other.isInverted == isInverted &&
      other.isBlurred == isBlurred &&
      other.isMoving == isMoving &&
      other.isTiled == isTiled &&
      other.darkThemeDimming == darkThemeDimming;

  @override
  int get hashCode => Object.hash(
    kind,
    presetId,
    imagePath,
    backgroundName,
    themeName,
    themeKind,
    backgroundId,
    fileId,
    remoteType,
    mimeType,
    Object.hashAll(colors),
    rotationAngle,
    intensity,
    isInverted,
    isBlurred,
    isMoving,
    isTiled,
    darkThemeDimming,
  );
}

int _jsonInt(Object? value) => switch (value) {
  final int number => number,
  final num number => number.toInt(),
  final String text => int.tryParse(text) ?? 0,
  _ => 0,
};

@immutable
class ChatWallpaperPreset {
  const ChatWallpaperPreset({required this.id, required this.colors});

  final String id;
  final List<Color> colors;
}

const chatWallpaperPresets = <ChatWallpaperPreset>[
  ChatWallpaperPreset(
    id: 'sky',
    colors: [Color(0xFF91C8EA), Color(0xFFB8E0D2), Color(0xFFF2D6A2)],
  ),
  ChatWallpaperPreset(
    id: 'aurora',
    colors: [Color(0xFF354A78), Color(0xFF786FA6), Color(0xFFE0A2B4)],
  ),
  ChatWallpaperPreset(
    id: 'mint',
    colors: [Color(0xFF80C9B8), Color(0xFFC7DFB7), Color(0xFFF5E8B7)],
  ),
  ChatWallpaperPreset(
    id: 'sunset',
    colors: [Color(0xFFF4A58A), Color(0xFFE98DA6), Color(0xFF9A7FC2)],
  ),
  ChatWallpaperPreset(
    id: 'ocean',
    colors: [Color(0xFF176B87), Color(0xFF64CCC5), Color(0xFFDAFFFB)],
  ),
  ChatWallpaperPreset(
    id: 'night',
    colors: [Color(0xFF111827), Color(0xFF27365C), Color(0xFF634B7A)],
  ),
];

ChatWallpaperPreset? chatWallpaperPreset(String id) {
  for (final preset in chatWallpaperPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

@immutable
class ChatThemeStyle {
  const ChatThemeStyle({
    required this.outgoingColors,
    required this.accentColor,
    this.outgoingMessageAccentColor = 0,
    required this.isDark,
  });

  final List<int> outgoingColors;
  final int accentColor;
  final int outgoingMessageAccentColor;
  final bool isDark;

  Color? get outgoingColor {
    if (outgoingColors.isEmpty) return null;
    if (outgoingColors.length == 1) return _rgbColor(outgoingColors.first);
    final first = _rgbColor(outgoingColors.first);
    final last = _rgbColor(outgoingColors.last);
    return Color.lerp(first, last, 0.5);
  }

  Color get incomingColor {
    final base = isDark ? const Color(0xFF202427) : const Color(0xFFFFFFFF);
    if (accentColor == 0) return base;
    return Color.alphaBlend(
      _rgbColor(accentColor).withValues(alpha: isDark ? 0.20 : 0.10),
      base,
    );
  }

  Color get incomingTextColor => incomingColor.computeLuminance() > 0.58
      ? const Color(0xFF171717)
      : const Color(0xFFF4F4F4);

  Color get outgoingTextColor {
    final color = outgoingColor;
    return color != null && color.computeLuminance() > 0.58
        ? const Color(0xFF171717)
        : const Color(0xFFFFFFFF);
  }

  Color get nameColor => accentColor == 0
      ? (isDark ? const Color(0xFF8FB8F8) : const Color(0xFF377FD1))
      : _rgbColor(accentColor);

  Color get outgoingAccentColor => outgoingMessageAccentColor == 0
      ? nameColor
      : _rgbColor(outgoingMessageAccentColor);
}

@immutable
class ChatThemeOption {
  const ChatThemeOption({
    required this.name,
    required this.kind,
    required this.label,
    required this.wallpaper,
    required this.style,
  });

  final String name;
  final ChatThemeKind kind;
  final String label;
  final ChatWallpaper? wallpaper;
  final ChatThemeStyle style;
}

@immutable
class GlobalChatThemeOption {
  const GlobalChatThemeOption({
    required this.id,
    required this.label,
    required this.wallpaper,
    required this.style,
    this.emoji,
    this.stock,
  });

  final String id;
  final String label;
  final String? emoji;
  final GlobalChatThemeStock? stock;
  final ChatWallpaper? wallpaper;
  final ChatThemeStyle style;

  bool get isOfficialEmoji => emoji != null;
}

@immutable
class ChatWallpaperSearchResult {
  const ChatWallpaperSearchResult({
    required this.id,
    required this.preview,
    required this.fileId,
    required this.width,
    required this.height,
    this.title = '',
    this.description = '',
  });

  final String id;
  final TdFileRef preview;
  final int fileId;
  final int width;
  final int height;
  final String title;
  final String description;
}

@immutable
class ChatWallpaperSearchPage {
  const ChatWallpaperSearchPage({
    required this.results,
    required this.nextOffset,
    required this.providerUsername,
  });

  final List<ChatWallpaperSearchResult> results;
  final String nextOffset;
  final String providerUsername;
}

@immutable
class ChatWallpaperBoostAccess {
  const ChatWallpaperBoostAccess({
    required this.isBoostedChat,
    required this.currentLevel,
    required this.requiredLevel,
    required this.allowed,
  });

  const ChatWallpaperBoostAccess.unrestricted()
    : isBoostedChat = false,
      currentLevel = 0,
      requiredLevel = 0,
      allowed = true;

  final bool isBoostedChat;
  final int currentLevel;
  final int requiredLevel;
  final bool allowed;
}

typedef TdWallpaperQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

/// The default background a theme with its own wallpaper replaced, plus the
/// wallpaper that theme applied. Restoring only makes sense while [applied] is
/// still what the account shows: a background the reader picked afterwards
/// wins over the old one.
class _ThemeWallpaperBackup {
  const _ThemeWallpaperBackup({required this.previous, required this.applied});

  final ChatWallpaper? previous;
  final ChatWallpaper? applied;

  Map<String, Object?> toJson() => <String, Object?>{
    'previous': previous?.toJson(),
    'applied': applied?.toJson(),
  };

  static _ThemeWallpaperBackup? fromJson(Object? value) {
    if (value is! Map) return null;
    return _ThemeWallpaperBackup(
      previous: ChatWallpaper.fromJson(value['previous']),
      applied: ChatWallpaper.fromJson(value['applied']),
    );
  }
}

class ChatWallpaperController extends ChangeNotifier {
  ChatWallpaperController({
    Future<SharedPreferences> Function()? preferences,
    Future<Directory> Function()? supportDirectory,
    int Function()? activeSlot,
    bool Function()? hasActiveClient,
    TdWallpaperQuery? query,
    Stream<Map<String, dynamic>> Function()? subscribe,
    Map<String, dynamic>? Function()? latestEmojiChatThemes,
    bool listenForUpdates = true,
  }) : _preferences = preferences ?? SharedPreferences.getInstance,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _activeSlot = activeSlot ?? (() => TdClient.shared.activeSlot),
       _hasActiveClient =
           hasActiveClient ?? (() => TdClient.shared.hasActiveClient),
       _query = query ?? TdClient.shared.query,
       _latestEmojiChatThemes =
           latestEmojiChatThemes ??
           (() => TdClient.shared.latestEmojiChatThemesUpdate) {
    if (listenForUpdates) {
      _updateSubscription = (subscribe ?? TdClient.shared.subscribe)().listen(
        _handleTdUpdate,
      );
    }
  }

  static final shared = ChatWallpaperController();

  final Future<SharedPreferences> Function() _preferences;
  final Future<Directory> Function() _supportDirectory;
  final int Function() _activeSlot;
  final bool Function() _hasActiveClient;
  final TdWallpaperQuery _query;
  final Map<String, dynamic>? Function() _latestEmojiChatThemes;
  StreamSubscription<Map<String, dynamic>>? _updateSubscription;

  final Map<String, ChatWallpaper?> _localValues = {};
  final Map<String, ChatWallpaper?> _serverBackgrounds = {};
  final Map<String, String?> _themeNames = {};
  final Map<String, ChatThemeKind> _themeKinds = {};
  final Map<String, String?> _chatTypes = {};
  final Map<String, int> _chatSupergroupIds = {};
  final Map<String, bool> _chatIsChannel = {};
  final Map<String, int> _chatBoostLevels = {};
  final Map<String, Map<String, dynamic>> _chatBoostFeatures = {};
  final Map<int, List<Map<String, dynamic>>> _emojiThemes = {};
  final Map<int, List<Map<String, dynamic>>> _giftThemes = {};
  final Set<int> _loadingGiftThemes = {};
  final Set<int> _loadedGiftThemes = {};
  final Map<String, String> _resolvedFilePaths = {};
  final Set<String> _wallpaperFileKeys = {};
  final Set<String> _loadedLocal = {};
  final Set<String> _loading = {};
  final Set<String> _resolvingFiles = {};
  Future<void> _patternPreparationTail = Future<void>.value();
  final Map<String, List<ChatWallpaper>> _installedBackgrounds = {};
  final Map<String, ChatWallpaper?> _defaultBackgrounds = {};
  final Map<String, _ThemeWallpaperBackup?> _themeWallpaperBackups = {};
  final Set<String> _loadedThemeWallpaperBackups = {};
  final Map<int, List<ChatWallpaper>> _savedBackgrounds = {};
  final Set<int> _loadedSavedBackgrounds = {};
  final Map<String, String?> _globalChatThemeSelections = {};
  final Set<String> _loadedGlobalChatThemeSelections = {};
  final Map<int, String> _photoSearchBotUsernames = {};
  final Map<int, int> _photoSearchBotUserIds = {};
  final Map<int, int> _photoSearchBotChatIds = {};
  bool _notificationScheduled = false;
  bool _disposed = false;

  /// A wallpaper load can be started by a widget while another route is still
  /// building. ChangeNotifier dispatch is synchronous, so notifying an open
  /// chat in that phase would make it call setState during the active build.
  /// Defer and coalesce only those notifications; all other updates remain
  /// synchronous.
  @override
  void notifyListeners() {
    if (_disposed) return;
    SchedulerBinding? binding;
    try {
      binding = SchedulerBinding.instance;
    } catch (_) {
      // The controller also supports pure Dart consumers and unit tests that
      // intentionally have no Flutter binding. There is no widget build to
      // guard in that environment, so dispatch synchronously.
      super.notifyListeners();
      return;
    }
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_notificationScheduled) return;
      _notificationScheduled = true;
      binding.addPostFrameCallback((_) {
        _notificationScheduled = false;
        if (!_disposed) super.notifyListeners();
      });
      return;
    }
    super.notifyListeners();
  }

  String _id(int chatId) => '${_activeSlot()}:$chatId';
  String _fileKey(int fileId) => '${_activeSlot()}:$fileId';
  String _preferenceKey(int chatId) => 'mithka.chatWallpaper.v1.${_id(chatId)}';
  String _globalId(bool dark) => '${_activeSlot()}:${dark ? 'dark' : 'light'}';
  String _globalChatThemePreferenceKey(bool dark) =>
      'mithka.globalChatTheme.v1.${_globalId(dark)}';
  String _savedBackgroundsPreferenceKey() =>
      'mithka.savedChatWallpapers.v1.${_activeSlot()}';

  /// The wallpaper in force before a theme's own background was applied, per
  /// brightness. Kept apart from the default-background slot so returning to a
  /// theme without a bundled wallpaper can put the reader's own background
  /// back instead of leaving the previous theme's image on the chat.
  String _themeWallpaperBackupKey(bool dark) =>
      'mithka.chatWallpaper.themeBackup.v1.${_globalId(dark)}';

  static String _stockGlobalThemeId(GlobalChatThemeStock stock) =>
      'stock:${stock.name}';

  static String _emojiGlobalThemeId(String emoji) => 'emoji:$emoji';

  ChatWallpaper? wallpaperFor(int chatId, {bool dark = false}) {
    final id = _id(chatId);
    final explicit = _serverBackgrounds[id];
    if (explicit != null && explicit.remoteType == 'chatTheme') {
      return themeWallpaper(explicit.themeName ?? '', dark: dark) ?? explicit;
    }
    if (explicit != null) return _withResolvedFile(explicit);
    final themeName = _themeNames[id];
    if (themeName != null && themeName.isNotEmpty) {
      return themeWallpaper(
        themeName,
        kind: _themeKinds[id] ?? ChatThemeKind.emoji,
        dark: dark,
      );
    }
    return _localValues[id];
  }

  ChatWallpaper? selectionFor(int chatId) {
    final id = _id(chatId);
    final explicit = _serverBackgrounds[id];
    if (explicit != null) return _withResolvedFile(explicit);
    final themeName = _themeNames[id];
    if (themeName != null && themeName.isNotEmpty) {
      return ChatWallpaper.theme(
        themeName,
        themeKind: _themeKinds[id] ?? ChatThemeKind.emoji,
      );
    }
    return _localValues[id];
  }

  ChatWallpaper? wallpaperSelectionFor(int chatId) {
    final id = _id(chatId);
    final explicit = _serverBackgrounds[id];
    if (explicit != null && explicit.remoteType != 'chatTheme') {
      return _withResolvedFile(explicit);
    }
    return _localValues[id];
  }

  ChatWallpaper? themeSelectionFor(int chatId) {
    final id = _id(chatId);
    final explicit = _serverBackgrounds[id];
    if (explicit?.remoteType == 'chatTheme') {
      final name = explicit?.themeName;
      return name == null || name.isEmpty ? null : ChatWallpaper.theme(name);
    }
    final name = _themeNames[id];
    return name == null || name.isEmpty
        ? null
        : ChatWallpaper.theme(
            name,
            themeKind: _themeKinds[id] ?? ChatThemeKind.emoji,
          );
  }

  ChatWallpaper resolvedWallpaper(ChatWallpaper wallpaper) =>
      _withResolvedFile(wallpaper);

  /// Decodes a TDLib `background` for a transient preview without changing
  /// the selected wallpaper.
  ChatWallpaper? previewWallpaperFromBackground(
    Map<String, dynamic>? background, {
    int darkThemeDimming = 0,
  }) => _parseBackground(background, dimming: darkThemeDimming);

  /// Decodes the `chatBackground` wrapper carried by
  /// `messageChatSetBackground`.
  ChatWallpaper? previewWallpaperFromChatBackground(
    Map<String, dynamic>? chatBackground,
  ) => _parseChatBackground(chatBackground);

  /// Resolves the compact theme descriptor carried by
  /// `messageChatSetTheme` against the current Telegram theme catalog.
  ChatThemeOption? previewThemeFromChatTheme(
    Map<String, dynamic>? chatTheme, {
    required bool dark,
  }) {
    if (chatTheme == null) return null;
    if (chatTheme.type == 'chatThemeGift') {
      final giftTheme = chatTheme.obj('gift_theme');
      return giftTheme == null
          ? null
          : _themeOption(giftTheme, kind: ChatThemeKind.gift, dark: dark);
    }
    if (chatTheme.type != 'chatThemeEmoji') return null;
    final name = chatTheme.str('name');
    if (name == null || name.isEmpty) return null;
    for (final theme in _themeSource(ChatThemeKind.emoji)) {
      if (_themeName(theme, ChatThemeKind.emoji) == name) {
        return _themeOption(theme, kind: ChatThemeKind.emoji, dark: dark);
      }
    }
    return null;
  }

  bool canApplyOnlyForSelf(int chatId) {
    final type = _chatTypes[_id(chatId)];
    return type == 'chatTypePrivate' || type == 'chatTypeSecret';
  }

  bool canApplyTheme(int chatId) => switch (_chatTypes[_id(chatId)]) {
    'chatTypePrivate' || 'chatTypeSecret' || 'chatTypeSupergroup' => true,
    _ => false,
  };

  bool isBoostedChat(int chatId) =>
      _chatTypes[_id(chatId)] == 'chatTypeSupergroup';

  int boostLevelFor(int chatId) => _chatBoostLevels[_id(chatId)] ?? 0;

  ChatWallpaperBoostAccess accessFor(int chatId, ChatWallpaper? wallpaper) {
    final id = _id(chatId);
    if (_chatTypes[id] != 'chatTypeSupergroup' || wallpaper == null) {
      return const ChatWallpaperBoostAccess.unrestricted();
    }
    final level = _chatBoostLevels[id] ?? 0;
    final featureSet = _chatBoostFeatures[id];
    if (featureSet == null) {
      return ChatWallpaperBoostAccess(
        isBoostedChat: true,
        currentLevel: level,
        requiredLevel: 0,
        allowed: true,
      );
    }
    final levels = featureSet.objects('features') ?? const [];
    final current = _featureForLevel(levels, level);
    if (wallpaper.kind == ChatWallpaperKind.theme ||
        wallpaper.remoteType == 'chatTheme') {
      final themes = availableThemes(dark: false, chatId: chatId);
      final index = themes.indexWhere(
        (item) =>
            item.name == wallpaper.themeName &&
            item.kind == wallpaper.themeKind,
      );
      final target = index < 0 ? 0 : index;
      final allowedCount = current?.integer('chat_theme_background_count') ?? 0;
      final required = _firstFeatureLevel(
        levels,
        (item) => (item.integer('chat_theme_background_count') ?? 0) > target,
        fallback:
            featureSet.integer('min_chat_theme_background_boost_level') ?? 1,
      );
      return ChatWallpaperBoostAccess(
        isBoostedChat: true,
        currentLevel: level,
        requiredLevel: required,
        allowed: allowedCount > target,
      );
    }
    final allowed = current?.boolean('can_set_custom_background') ?? false;
    return ChatWallpaperBoostAccess(
      isBoostedChat: true,
      currentLevel: level,
      requiredLevel:
          featureSet.integer('min_custom_background_boost_level') ?? 1,
      allowed: allowed,
    );
  }

  Map<String, dynamic>? _featureForLevel(
    List<Map<String, dynamic>> levels,
    int level,
  ) {
    Map<String, dynamic>? result;
    for (final item in levels) {
      final itemLevel = item.integer('level') ?? 0;
      if (itemLevel <= level &&
          (result == null || itemLevel > (result.integer('level') ?? 0))) {
        result = item;
      }
    }
    return result;
  }

  int _firstFeatureLevel(
    List<Map<String, dynamic>> levels,
    bool Function(Map<String, dynamic>) test, {
    required int fallback,
  }) {
    var result = 1 << 30;
    for (final item in levels) {
      final level = item.integer('level') ?? 0;
      if (test(item) && level < result) result = level;
    }
    return result == 1 << 30 ? fallback : result;
  }

  bool canApplyGiftTheme(int chatId) =>
      _chatTypes[_id(chatId)] == 'chatTypePrivate';

  List<ChatThemeOption> availableThemes({
    required bool dark,
    int? chatId,
    bool resolvePatterns = true,
  }) {
    final includeGifts = chatId == null || canApplyGiftTheme(chatId);
    return [
      for (final theme in _emojiThemes[_activeSlot()] ?? const [])
        ?_themeOption(
          theme,
          kind: ChatThemeKind.emoji,
          dark: dark,
          resolvePattern: resolvePatterns,
        ),
      if (includeGifts)
        for (final theme in _giftThemes[_activeSlot()] ?? const [])
          ?_themeOption(
            theme,
            kind: ChatThemeKind.gift,
            dark: dark,
            resolvePattern: resolvePatterns,
          ),
    ];
  }

  Future<void> loadGlobalChatThemes() async {
    _ingestEmojiThemes(_latestEmojiChatThemes());
    for (final dark in const [false, true]) {
      final key = _globalId(dark);
      if (!_loadedGlobalChatThemeSelections.add(key)) continue;
      try {
        _globalChatThemeSelections[key] = (await _preferences()).getString(
          _globalChatThemePreferenceKey(dark),
        );
      } catch (_) {
        _globalChatThemeSelections[key] = null;
      }
    }
    notifyListeners();
  }

  List<GlobalChatThemeOption> globalThemeOptions({
    required bool dark,
    bool resolvePatterns = false,
  }) => [
    _stockThemeOption(
      dark ? GlobalChatThemeStock.night : GlobalChatThemeStock.classic,
    ),
    for (final theme in _emojiThemes[_activeSlot()] ?? const [])
      ?_globalEmojiThemeOption(
        theme,
        dark: dark,
        resolvePattern: resolvePatterns,
      ),
  ];

  /// Telegram's four app-level built-ins are separate from the emoji chat
  /// theme carousel. During automatic night mode the official client limits
  /// this list to the dark built-ins.
  List<GlobalChatThemeOption> stockGlobalThemeOptions({
    bool autoNightModeTriggered = false,
  }) => [
    if (!autoNightModeTriggered)
      _stockThemeOption(GlobalChatThemeStock.classic),
    _stockThemeOption(GlobalChatThemeStock.dark),
    if (!autoNightModeTriggered) _stockThemeOption(GlobalChatThemeStock.day),
    _stockThemeOption(GlobalChatThemeStock.night),
  ];

  GlobalChatThemeOption globalThemeSelectionFor({required bool dark}) {
    final options = globalThemeOptions(dark: dark);
    final selectedId = _globalChatThemeSelections[_globalId(dark)];
    if (selectedId != null) {
      for (final option in options) {
        if (option.id == selectedId) return option;
      }
    }
    return options.firstWhere(
      (option) =>
          option.stock ==
          (dark ? GlobalChatThemeStock.night : GlobalChatThemeStock.classic),
    );
  }

  bool hasExplicitGlobalThemeSelection({required bool dark}) =>
      _globalChatThemeSelections[_globalId(dark)] != null;

  ChatThemeStyle globalThemeStyleFor({required bool dark}) =>
      globalThemeSelectionFor(dark: dark).style;

  ChatWallpaper? globalThemeWallpaperFor({required bool dark}) {
    final selection = globalThemeSelectionFor(dark: dark);
    if (!selection.isOfficialEmoji) return selection.wallpaper;
    final theme = (_emojiThemes[_activeSlot()] ?? const []).where(
      (item) => item.str('name') == selection.emoji,
    );
    if (theme.isEmpty) return selection.wallpaper;
    return _themeOption(
      theme.first,
      kind: ChatThemeKind.emoji,
      dark: dark,
    )?.wallpaper;
  }

  Future<void> setGlobalChatTheme(String? name, {required bool dark}) async {
    final normalized = _normalizeGlobalThemeId(name);
    if (normalized != null &&
        !globalThemeOptions(
          dark: dark,
        ).any((option) => option.id == normalized)) {
      throw ArgumentError.value(name, 'name', 'Unknown global chat theme');
    }
    final key = _globalId(dark);
    _loadedGlobalChatThemeSelections.add(key);
    _globalChatThemeSelections[key] = normalized;
    final preferences = await _preferences();
    if (normalized == null) {
      await preferences.remove(_globalChatThemePreferenceKey(dark));
    } else {
      await preferences.setString(
        _globalChatThemePreferenceKey(dark),
        normalized,
      );
    }
    notifyListeners();
  }

  String? _normalizeGlobalThemeId(String? name) {
    final value = name?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('stock:') || value.startsWith('emoji:')) return value;
    for (final stock in GlobalChatThemeStock.values) {
      if (value == stock.name) return _stockGlobalThemeId(stock);
    }
    return _emojiGlobalThemeId(value);
  }

  GlobalChatThemeOption? _globalEmojiThemeOption(
    Map<String, dynamic> theme, {
    required bool dark,
    required bool resolvePattern,
  }) {
    final option = _themeOption(
      theme,
      kind: ChatThemeKind.emoji,
      dark: dark,
      resolvePattern: resolvePattern,
    );
    if (option == null) return null;
    return GlobalChatThemeOption(
      id: _emojiGlobalThemeId(option.name),
      label: option.name,
      emoji: option.name,
      wallpaper: option.wallpaper,
      style: option.style,
    );
  }

  GlobalChatThemeOption _stockThemeOption(GlobalChatThemeStock stock) {
    final (label, background, outgoing, accent, dark) = switch (stock) {
      GlobalChatThemeStock.classic => (
        'Classic',
        0xFFD9E8EA,
        0xFF4FA3E3,
        0xFF168ACD,
        false,
      ),
      GlobalChatThemeStock.day => (
        'Day',
        0xFFE7F1F8,
        0xFF3E9FE6,
        0xFF168ACD,
        false,
      ),
      GlobalChatThemeStock.dark => (
        'Dark',
        0xFF17212B,
        0xFF2B5278,
        0xFF6AB3F3,
        true,
      ),
      GlobalChatThemeStock.night => (
        'Night',
        0xFF0E1621,
        0xFF2B5278,
        0xFF5AA7E8,
        true,
      ),
    };
    return GlobalChatThemeOption(
      id: _stockGlobalThemeId(stock),
      label: label,
      stock: stock,
      wallpaper: ChatWallpaper.telegram(
        backgroundId: 0,
        remoteType: 'fill',
        colors: [background & 0x00FFFFFF],
      ),
      style: ChatThemeStyle(
        outgoingColors: [outgoing & 0x00FFFFFF],
        accentColor: accent & 0x00FFFFFF,
        isDark: dark,
      ),
    );
  }

  ChatWallpaper? themeWallpaper(
    String name, {
    ChatThemeKind kind = ChatThemeKind.emoji,
    required bool dark,
  }) {
    final raw = _themeSource(
      kind,
    ).where((theme) => _themeName(theme, kind) == name);
    if (raw.isEmpty) return null;
    return _themeOption(raw.first, kind: kind, dark: dark)?.wallpaper;
  }

  ChatThemeStyle? themeStyleFor(int chatId, {required bool dark}) {
    final name = _themeNames[_id(chatId)];
    if (name == null || name.isEmpty) return null;
    final kind = _themeKinds[_id(chatId)] ?? ChatThemeKind.emoji;
    return styleForTheme(name, kind: kind, dark: dark);
  }

  ChatThemeStyle? styleForTheme(
    String name, {
    ChatThemeKind kind = ChatThemeKind.emoji,
    required bool dark,
  }) {
    final raw = _themeSource(
      kind,
    ).where((theme) => _themeName(theme, kind) == name);
    if (raw.isEmpty) return null;
    return _themeOption(raw.first, kind: kind, dark: dark)?.style;
  }

  Future<void> loadGiftThemes() async {
    final slot = _activeSlot();
    if (!_hasActiveClient() ||
        _loadedGiftThemes.contains(slot) ||
        !_loadingGiftThemes.add(slot)) {
      return;
    }
    try {
      var offset = '';
      final themes = <Map<String, dynamic>>[];
      do {
        final response = await _query({
          '@type': 'getGiftChatThemes',
          'offset': offset,
          'limit': 100,
        });
        themes.addAll(response.objects('themes') ?? const []);
        offset = response.str('next_offset') ?? '';
      } while (offset.isNotEmpty);
      _giftThemes[slot] = themes;
      _loadedGiftThemes.add(slot);
      notifyListeners();
    } catch (_) {
      // Gift themes are optional; emoji themes must remain usable when this
      // account has no eligible collectible themes or is temporarily offline.
      _giftThemes.putIfAbsent(slot, () => const []);
      _loadedGiftThemes.add(slot);
    } finally {
      _loadingGiftThemes.remove(slot);
    }
  }

  Future<void> load(int chatId) async {
    final id = _id(chatId);
    _ingestEmojiThemes(_latestEmojiChatThemes());
    if (!_loadedLocal.contains(id)) {
      _loadedLocal.add(id);
      await _loadLocal(chatId);
    }
    if (!_hasActiveClient() || !_loading.add(id)) return;
    try {
      final chat = await _query({'@type': 'getChat', 'chat_id': chatId});
      _ingestChat(chat);
      await _loadBoostAccess(chatId, chat);
    } catch (_) {
      // The legacy local value remains usable while TDLib reconnects.
    } finally {
      _loading.remove(id);
    }
  }

  Future<void> _loadBoostAccess(int chatId, Map<String, dynamic> chat) async {
    final type = chat.obj('type');
    if (type?.type != 'chatTypeSupergroup') return;
    final supergroupId = type?.int64('supergroup_id');
    if (supergroupId == null) return;
    final id = _id(chatId);
    _chatSupergroupIds[id] = supergroupId;
    try {
      final supergroup = await _query({
        '@type': 'getSupergroup',
        'supergroup_id': supergroupId,
      });
      final isChannel = supergroup.boolean('is_channel') ?? false;
      _chatIsChannel[id] = isChannel;
      _chatBoostLevels[id] = supergroup.integer('boost_level') ?? 0;
      final features = await _query({
        '@type': 'getChatBoostFeatures',
        'is_channel': isChannel,
      });
      if (features.type == 'chatBoostFeatures') {
        _chatBoostFeatures[id] = features;
      } else {
        _chatBoostFeatures.remove(id);
      }
      try {
        final status = await _query({
          '@type': 'getChatBoostStatus',
          'chat_id': chatId,
        });
        _chatBoostLevels[id] = status.integer('level') ?? _chatBoostLevels[id]!;
      } catch (_) {
        // Non-admins can still use the boost level included in supergroup.
      }
      notifyListeners();
    } catch (_) {
      // Appearance remains visible, but gated, until TDLib can resolve levels.
    }
  }

  Future<List<ChatWallpaper>> installedBackgrounds({required bool dark}) async {
    final key = _globalId(dark);
    final cached = _installedBackgrounds[key];
    if (cached != null) return cached;
    if (!_hasActiveClient()) return const [];
    final response = await _query({
      '@type': 'getInstalledBackgrounds',
      'for_dark_theme': dark,
    });
    final result = <ChatWallpaper>[];
    for (final raw in response.objects('backgrounds') ?? const []) {
      final parsed = _parseBackground(raw, dimming: 0, resolvePattern: false);
      if (parsed != null) result.add(parsed);
    }
    _installedBackgrounds[key] = List.unmodifiable(result);
    return _installedBackgrounds[key]!;
  }

  List<ChatWallpaper> get savedBackgrounds =>
      List.unmodifiable(_savedBackgrounds[_activeSlot()] ?? const []);

  Future<List<ChatWallpaper>> loadSavedBackgrounds() async {
    final slot = _activeSlot();
    if (_loadedSavedBackgrounds.add(slot)) {
      final values = <ChatWallpaper>[];
      try {
        final raw = (await _preferences()).getString(
          _savedBackgroundsPreferenceKey(),
        );
        final decoded = raw == null ? null : jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final wallpaper = ChatWallpaper.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            );
            if (wallpaper != null && _canRememberWallpaper(wallpaper)) {
              values.add(wallpaper);
            }
          }
        }
      } catch (_) {}
      _savedBackgrounds[slot] = values;
    }
    return savedBackgrounds;
  }

  Future<void> saveBackground(ChatWallpaper wallpaper) =>
      _rememberWallpaper(wallpaper, notify: true);

  Future<void> removeSavedBackground(ChatWallpaper wallpaper) async {
    await loadSavedBackgrounds();
    final values = _savedBackgrounds[_activeSlot()] ?? <ChatWallpaper>[];
    values.removeWhere(
      (candidate) =>
          _wallpaperMemoryKey(candidate) == _wallpaperMemoryKey(wallpaper),
    );
    await _persistSavedBackgrounds(values);
    notifyListeners();
  }

  bool _canRememberWallpaper(ChatWallpaper wallpaper) =>
      wallpaper.kind != ChatWallpaperKind.theme &&
      wallpaper.remoteType != 'chatTheme';

  String _wallpaperMemoryKey(ChatWallpaper wallpaper) {
    if (wallpaper.backgroundId != 0) return 'remote:${wallpaper.backgroundId}';
    return '${wallpaper.kind.name}:${wallpaper.presetId}:${wallpaper.imagePath}:'
        '${wallpaper.remoteType}:${wallpaper.fileId}:${wallpaper.colors.join(',')}:'
        '${wallpaper.rotationAngle}:${wallpaper.intensity}:${wallpaper.isInverted}';
  }

  Future<void> _rememberWallpaper(
    ChatWallpaper wallpaper, {
    bool notify = false,
  }) async {
    if (!_canRememberWallpaper(wallpaper)) return;
    await loadSavedBackgrounds();
    final values = _savedBackgrounds.putIfAbsent(_activeSlot(), () => []);
    final key = _wallpaperMemoryKey(wallpaper);
    values.removeWhere((candidate) => _wallpaperMemoryKey(candidate) == key);
    values.insert(0, wallpaper);
    if (values.length > 24) values.removeRange(24, values.length);
    await _persistSavedBackgrounds(values);
    if (notify) notifyListeners();
  }

  Future<void> _persistSavedBackgrounds(List<ChatWallpaper> values) async {
    await (await _preferences()).setString(
      _savedBackgroundsPreferenceKey(),
      jsonEncode(values.map((wallpaper) => wallpaper.toJson()).toList()),
    );
  }

  ChatWallpaper? defaultWallpaper({required bool dark}) =>
      _defaultBackgrounds[_globalId(dark)];

  /// Brightnesses whose default background has been read from the client at
  /// least once this session.
  final Set<bool> _defaultsLoaded = <bool>{};
  final Map<bool?, Future<void>> _defaultsInFlight = <bool?, Future<void>>{};

  /// Reads the default background, preferring what is already cached.
  ///
  /// The only way to ask TDLib for it is `getCurrentState`, which serialises the
  /// client's entire state — every chat, user and setting — to answer a question
  /// about one field. Opening a chat asked for it twice, once per brightness, so
  /// every chat open dumped that state twice and the garbage it made dominated
  /// the frames after it. It does not need asking: the value is read once at
  /// `authorizationStateReady` and TDLib pushes `updateDefaultBackground`
  /// thereafter, so the cache is authoritative. [refresh] forces the read anyway,
  /// for the settings screens where the user is looking straight at the value.
  Future<void> loadDefaultWallpaper({
    required bool dark,
    bool refresh = false,
  }) {
    if (!refresh && _defaultsLoaded.contains(dark)) return Future.value();
    return _loadDefaultWallpapers(dark: dark);
  }

  Future<void> _loadDefaultWallpapers({bool? dark}) {
    // A chat open fires light and dark together, and both would otherwise put
    // their own getCurrentState on the wire.
    final existing = _defaultsInFlight[dark];
    if (existing != null) return existing;
    final load = _readDefaultWallpapers(dark: dark);
    _defaultsInFlight[dark] = load;
    return load.whenComplete(() => _defaultsInFlight.remove(dark));
  }

  Future<void> _readDefaultWallpapers({bool? dark}) async {
    if (!_hasActiveClient()) return;
    try {
      final state = await _query({'@type': 'getCurrentState'});
      var ingested = false;
      for (final update
          in state.objects('updates') ?? const <Map<String, dynamic>>[]) {
        if (update.type != 'updateDefaultBackground') continue;
        final updateDark = update.boolean('for_dark_theme') ?? false;
        if (dark != null && updateDark != dark) continue;
        _ingestDefaultBackground(update);
        ingested = true;
      }
      // Marked on a clean read, not on a hit: a failed query must stay
      // retryable, or a chat opened during a reconnect would cache nothing and
      // never look again.
      if (dark != null) {
        _defaultsLoaded.add(dark);
      } else {
        _defaultsLoaded
          ..add(false)
          ..add(true);
      }
      if (ingested) notifyListeners();
    } catch (_) {}
  }

  Future<void> applyDefaultWallpaper(
    ChatWallpaper? wallpaper, {
    required bool dark,
    TdWallpaperQuery? query,
    bool clearThemeBackup = true,
  }) async {
    final queryAccount = query ?? _query;
    if (query == null && !_hasActiveClient()) {
      throw UnsupportedError('Telegram is not connected');
    }
    if (wallpaper == null) {
      await queryAccount({
        '@type': 'deleteDefaultBackground',
        'for_dark_theme': dark,
      });
      _defaultBackgrounds[_globalId(dark)] = null;
    } else {
      if (wallpaper.kind == ChatWallpaperKind.theme) {
        throw UnsupportedError('Chat themes cannot be global wallpapers');
      }
      final payload = await _wallpaperRequestPayload(wallpaper);
      final response = await queryAccount({
        '@type': 'setDefaultBackground',
        'background': payload.background,
        'type': payload.type,
        'for_dark_theme': dark,
      });
      _defaultBackgrounds[_globalId(dark)] =
          _parseBackground(response, dimming: payload.darkThemeDimming) ??
          wallpaper;
      await _rememberWallpaper(
        _defaultBackgrounds[_globalId(dark)] ?? wallpaper,
      );
    }
    _installedBackgrounds.remove(_globalId(dark));
    // A background the reader picked here supersedes any theme's bundled one,
    // so a later switch to an official theme must not pull the old one back.
    if (clearThemeBackup) {
      await _writeThemeWallpaperBackup(dark, null);
    }
    notifyListeners();
  }

  /// Applies a cloud theme's bundled wallpaper, remembering what it replaced.
  ///
  /// Only the FIRST theme wallpaper in a run records the previous background:
  /// switching theme A → theme B must still return to the reader's own
  /// wallpaper, not to A's image.
  Future<void> applyThemeWallpaper(
    ChatWallpaper wallpaper, {
    required bool dark,
  }) async {
    await loadDefaultWallpaper(dark: dark);
    final backup = await _loadThemeWallpaperBackup(dark);
    final previous = backup?.previous ?? defaultWallpaper(dark: dark);
    await applyDefaultWallpaper(wallpaper, dark: dark, clearThemeBackup: false);
    await _writeThemeWallpaperBackup(
      dark,
      _ThemeWallpaperBackup(
        previous: previous,
        applied: defaultWallpaper(dark: dark) ?? wallpaper,
      ),
    );
  }

  /// Puts the pre-theme background back when a theme brings no wallpaper of
  /// its own (the official themes): the reported "switching back to the
  /// official theme left the previous theme's wallpaper in place".
  ///
  /// Returns whether a background was restored. A wallpaper the reader picked
  /// after the theme applied its own is left alone; the stale record is dropped
  /// either way.
  Future<bool> restoreThemeWallpaper({required bool dark}) async {
    final backup = await _loadThemeWallpaperBackup(dark);
    if (backup == null) return false;
    final applied = backup.applied;
    if (applied == null) {
      await _writeThemeWallpaperBackup(dark, null);
      return false;
    }
    await loadDefaultWallpaper(dark: dark);
    final current = defaultWallpaper(dark: dark);
    if (current != null &&
        _wallpaperMemoryKey(current) != _wallpaperMemoryKey(applied)) {
      // The reader picked this one after the theme; it wins.
      await _writeThemeWallpaperBackup(dark, null);
      return false;
    }
    // Keep the record until the write lands, so a failed restore can be
    // retried on the next theme switch instead of losing the old background.
    await applyDefaultWallpaper(
      backup.previous,
      dark: dark,
      clearThemeBackup: false,
    );
    await _writeThemeWallpaperBackup(dark, null);
    return true;
  }

  Future<_ThemeWallpaperBackup?> _loadThemeWallpaperBackup(bool dark) async {
    final key = _globalId(dark);
    if (!_loadedThemeWallpaperBackups.add(key)) {
      return _themeWallpaperBackups[key];
    }
    try {
      final raw = (await _preferences()).getString(
        _themeWallpaperBackupKey(dark),
      );
      _themeWallpaperBackups[key] = raw == null
          ? null
          : _ThemeWallpaperBackup.fromJson(jsonDecode(raw));
    } catch (_) {
      _themeWallpaperBackups[key] = null;
    }
    return _themeWallpaperBackups[key];
  }

  Future<void> _writeThemeWallpaperBackup(
    bool dark,
    _ThemeWallpaperBackup? backup,
  ) async {
    final key = _globalId(dark);
    _loadedThemeWallpaperBackups.add(key);
    _themeWallpaperBackups[key] = backup;
    final prefs = await _preferences();
    if (backup == null) {
      await prefs.remove(_themeWallpaperBackupKey(dark));
    } else {
      await prefs.setString(
        _themeWallpaperBackupKey(dark),
        jsonEncode(backup.toJson()),
      );
    }
  }

  Future<ChatWallpaperSearchPage> searchBackgroundImages(
    String query, {
    String offset = '',
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const ChatWallpaperSearchPage(
        results: [],
        nextOffset: '',
        providerUsername: 'pic',
      );
    }
    final bot = await _photoSearchBot();
    Map<String, dynamic>? response;
    Object? lastError;
    // TDLib normally accepts the bot's private chat here. Accounts that have
    // never opened that dialog can still query the same inline bot with an
    // unspecified chat, so try both contexts before reporting a failure.
    for (final chatId in <int>{bot.$3, 0}) {
      try {
        response = await _query({
          '@type': 'getInlineQueryResults',
          'bot_user_id': bot.$2,
          'chat_id': chatId,
          'user_location': null,
          'query': trimmed,
          'offset': offset,
        });
        break;
      } catch (error) {
        lastError = error;
      }
    }
    if (response == null) {
      throw StateError('Wallpaper search failed: $lastError');
    }
    final results = <ChatWallpaperSearchResult>[];
    for (final raw
        in response.objects('results') ?? const <Map<String, dynamic>>[]) {
      if (raw['@type'] != 'inlineQueryResultPhoto') continue;
      final photo = raw.obj('photo');
      final sizes = photo?.objects('sizes') ?? const [];
      if (sizes.isEmpty) continue;
      final best = TDParse.bestPhotoSize(sizes);
      final previewSize = TDParse.photoThumbnailSize(sizes, best) ?? best;
      final mini = TDParse.decodeMiniThumb(photo?.obj('minithumbnail'));
      final preview = TDParse.fileRef(
        previewSize.obj('photo'),
        miniThumb: mini,
      );
      final fullId = best.obj('photo')?.integer('id') ?? 0;
      if (preview == null || fullId == 0) continue;
      results.add(
        ChatWallpaperSearchResult(
          id: raw.str('id') ?? '$fullId',
          title: raw.str('title') ?? '',
          description: raw.str('description') ?? '',
          preview: preview,
          fileId: fullId,
          width: best.integer('width') ?? 0,
          height: best.integer('height') ?? 0,
        ),
      );
    }
    return ChatWallpaperSearchPage(
      results: results,
      nextOffset: response.str('next_offset') ?? '',
      providerUsername: bot.$1,
    );
  }

  Future<(String, int, int)> _photoSearchBot() async {
    final slot = _activeSlot();
    final cachedName = _photoSearchBotUsernames[slot];
    final cachedUser = _photoSearchBotUserIds[slot];
    final cachedChat = _photoSearchBotChatIds[slot];
    if (cachedName != null && cachedUser != null && cachedChat != null) {
      return (cachedName, cachedUser, cachedChat);
    }
    var username = 'pic';
    try {
      final option = await _query({
        '@type': 'getOption',
        'name': 'photo_search_bot_username',
      });
      final configured = option.str('value')?.replaceFirst('@', '').trim();
      if (configured != null && configured.isNotEmpty) username = configured;
    } catch (_) {}
    final chat = await _query({
      '@type': 'searchPublicChat',
      'username': username,
    });
    final userId = chat.obj('type')?.int64('user_id');
    final chatId = chat.int64('id');
    if (userId == null || chatId == null) {
      throw StateError('Wallpaper search bot is unavailable');
    }
    _photoSearchBotUsernames[slot] = username;
    _photoSearchBotUserIds[slot] = userId;
    _photoSearchBotChatIds[slot] = chatId;
    return (username, userId, chatId);
  }

  Future<String?> downloadSearchResult(ChatWallpaperSearchResult result) =>
      TdFileCenter.shared.path(result.fileId);

  Future<void> refresh(int chatId) async {
    if (!_hasActiveClient()) return;
    final chat = await _query({'@type': 'getChat', 'chat_id': chatId});
    _ingestChat(chat);
  }

  Future<void> applyWallpaper(
    int chatId,
    ChatWallpaper? wallpaper, {
    required bool onlyForSelf,
  }) async {
    if (wallpaper?.kind == ChatWallpaperKind.theme) {
      if (onlyForSelf) {
        throw UnsupportedError('Telegram chat themes are shared by both users');
      }
      await applyTheme(
        chatId,
        wallpaper?.themeName,
        kind: wallpaper?.themeKind ?? ChatThemeKind.emoji,
      );
      return;
    }
    if (!_hasActiveClient()) {
      await _applyLocally(chatId, wallpaper);
      return;
    }
    if (onlyForSelf && !canApplyOnlyForSelf(chatId)) {
      throw UnsupportedError('This chat cannot use a personal wallpaper');
    }
    final access = accessFor(chatId, wallpaper);
    if (!access.allowed) {
      throw StateError('Chat boost level ${access.requiredLevel} is required');
    }
    if (wallpaper == null) {
      await _query({
        '@type': 'deleteChatBackground',
        'chat_id': chatId,
        'restore_previous': false,
      });
    } else {
      final payload = await _wallpaperRequestPayload(wallpaper);
      await _query({
        '@type': 'setChatBackground',
        'chat_id': chatId,
        'background': payload.background,
        'type': payload.type,
        'dark_theme_dimming': payload.darkThemeDimming,
        'only_for_self': onlyForSelf,
      });
    }
    // A successful mutation is authoritative. TDLib can briefly return the old
    // chat from getChat immediately afterwards, which used to overwrite the
    // new wallpaper and leave the open chat unchanged until it was reopened.
    // Keep an optimistic explicit value; updateChatBackground will replace it
    // with TDLib's normalized remote representation when available.
    _serverBackgrounds[_id(chatId)] = wallpaper;
    await _discardLocalSilently(chatId, notify: false);
    if (wallpaper != null) await _rememberWallpaper(wallpaper);
    notifyListeners();
  }

  Future<void> applyTheme(
    int chatId,
    String? themeName, {
    ChatThemeKind kind = ChatThemeKind.emoji,
  }) async {
    if (!_hasActiveClient()) {
      throw UnsupportedError('Telegram is not connected');
    }
    if (!canApplyTheme(chatId)) {
      throw UnsupportedError('Telegram themes are unavailable in this chat');
    }
    final id = _id(chatId);
    final isGroup = _chatTypes[id] == 'chatTypeSupergroup';
    if (isGroup) {
      final selection = themeName == null || themeName.isEmpty
          ? null
          : ChatWallpaper.theme(themeName, themeKind: kind);
      final access = accessFor(chatId, selection);
      if (!access.allowed) {
        throw StateError(
          'Chat boost level ${access.requiredLevel} is required',
        );
      }
      if (selection == null) {
        await _query({
          '@type': 'deleteChatBackground',
          'chat_id': chatId,
          'restore_previous': false,
        });
        _serverBackgrounds[id] = null;
      } else {
        await _query({
          '@type': 'setChatBackground',
          'chat_id': chatId,
          'background': null,
          'type': {'@type': 'backgroundTypeChatTheme', 'theme_name': themeName},
          'dark_theme_dimming': 0,
          'only_for_self': false,
        });
        _serverBackgrounds[id] = ChatWallpaper.telegram(
          backgroundId: 0,
          remoteType: 'chatTheme',
          themeName: themeName,
        );
      }
      _themeNames[id] = null;
      _themeKinds.remove(id);
      unawaited(_discardLocalSilently(chatId, notify: false));
      notifyListeners();
      return;
    }
    await _query({
      '@type': 'setChatTheme',
      'chat_id': chatId,
      'theme': themeName == null || themeName.isEmpty
          ? null
          : {
              '@type': kind == ChatThemeKind.gift
                  ? 'inputChatThemeGift'
                  : 'inputChatThemeEmoji',
              'name': themeName,
            },
    });
    // setChatTheme returning successfully is the authoritative save result.
    // Do not turn a successful save into an error because getChat is briefly
    // stale/unavailable or local preference cleanup fails afterwards.
    _themeNames[id] = themeName == null || themeName.isEmpty ? null : themeName;
    if (themeName == null || themeName.isEmpty) {
      _themeKinds.remove(id);
    } else {
      _themeKinds[id] = kind;
    }
    unawaited(_discardLocalSilently(chatId, notify: false));
    notifyListeners();
  }

  Future<void> clearAppearance(int chatId) async {
    if (!_hasActiveClient()) {
      await clear(chatId);
      return;
    }
    final id = _id(chatId);
    if (_serverBackgrounds[id] != null) {
      await _query({
        '@type': 'deleteChatBackground',
        'chat_id': chatId,
        'restore_previous': false,
      });
    }
    if (_chatTypes[id] != 'chatTypeSupergroup' &&
        (_themeNames[id] ?? '').isNotEmpty &&
        canApplyTheme(chatId)) {
      await _query({'@type': 'setChatTheme', 'chat_id': chatId, 'theme': null});
    }
    await _discardLocal(chatId);
    await refresh(chatId);
  }

  // Legacy local APIs stay available for offline/debug builds and migration.
  Future<void> setPreset(int chatId, String presetId) async {
    if (chatWallpaperPreset(presetId) == null) return;
    await _replaceLocal(chatId, ChatWallpaper.preset(presetId));
  }

  Future<void> setImage(int chatId, String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) return;
    final current = _localValues[_id(chatId)];
    if (current?.kind == ChatWallpaperKind.image &&
        current?.imagePath == sourcePath) {
      return;
    }
    final support = await _supportDirectory();
    final folder = Directory(
      '${support.path}/chat_wallpapers/${_activeSlot()}',
    );
    await folder.create(recursive: true);
    final dot = sourcePath.lastIndexOf('.');
    final rawExtension = dot >= 0
        ? sourcePath.substring(dot).toLowerCase()
        : '';
    final extension = RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(rawExtension)
        ? rawExtension
        : '.jpg';
    final destination = File('${folder.path}/$chatId$extension');
    if (await destination.exists()) await destination.delete();
    await source.copy(destination.path);
    if (current?.kind == ChatWallpaperKind.image &&
        current?.imagePath != destination.path) {
      await _deleteImage(current?.imagePath);
    }
    await _storeLocal(chatId, ChatWallpaper.image(destination.path));
  }

  Future<void> clear(int chatId) async => _discardLocal(chatId);

  Future<void> _loadLocal(int chatId) async {
    final id = _id(chatId);
    try {
      final encoded = (await _preferences()).getString(_preferenceKey(chatId));
      final value = encoded == null
          ? null
          : ChatWallpaper.fromJson(jsonDecode(encoded));
      if (value?.kind == ChatWallpaperKind.image &&
          !File(value!.imagePath!).existsSync()) {
        _localValues[id] = null;
      } else {
        _localValues[id] = value;
      }
    } catch (_) {
      _localValues[id] = null;
    }
    notifyListeners();
  }

  void _handleTdUpdate(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateAuthorizationState':
        if (update.obj('authorization_state')?.type ==
            'authorizationStateReady') {
          unawaited(_loadDefaultWallpapers());
        }
      case 'updateEmojiChatThemes':
        _ingestEmojiThemes(update);
        notifyListeners();
      case 'updateChatBackground':
        final chatId = update.int64('chat_id');
        if (chatId == null) return;
        _serverBackgrounds[_id(chatId)] = _parseChatBackground(
          update.obj('background'),
        );
        if (update.obj('background') == null) unawaited(_discardLocal(chatId));
        notifyListeners();
      case 'updateChatTheme':
        final chatId = update.int64('chat_id');
        if (chatId == null) return;
        final theme = update.obj('theme');
        _ingestCurrentGiftTheme(theme);
        _themeNames[_id(chatId)] = _chatThemeName(theme);
        _themeKinds[_id(chatId)] = _chatThemeKind(theme);
        notifyListeners();
      case 'updateDefaultBackground':
        // The push is the authoritative source, so it also satisfies the cache
        // a later loadDefaultWallpaper would otherwise fill with a full
        // getCurrentState.
        _defaultsLoaded.add(update.boolean('for_dark_theme') ?? false);
        _ingestDefaultBackground(update);
        notifyListeners();
      case 'updateFile':
        final file = update.obj('file');
        final fileId = file?.integer('id');
        final path = file?.obj('local')?.str('path');
        if (fileId == null || path == null || path.isEmpty) return;
        final key = _fileKey(fileId);
        if (!_wallpaperFileKeys.contains(key)) return;
        final previous = _resolvedFilePaths[key];
        if (previous == path ||
            (previous != null && _isPreparedPatternPath(previous))) {
          return;
        }
        _resolvedFilePaths[key] = path;
        notifyListeners();
    }
  }

  void _ingestChat(Map<String, dynamic> chat) {
    final chatId = chat.int64('id');
    if (chatId == null) return;
    final id = _id(chatId);
    _chatTypes[id] = chat.obj('type')?.type;
    final background = _parseChatBackground(chat.obj('background'));
    _serverBackgrounds[id] = background;
    if (background != null) unawaited(_rememberWallpaper(background));
    final theme = chat.obj('theme');
    _ingestCurrentGiftTheme(theme);
    _themeNames[id] = _chatThemeName(theme);
    _themeKinds[id] = _chatThemeKind(theme);
    // Once TDLib has returned the chat, its server-backed appearance is the
    // source of truth. Keeping the old preference would resurrect a stale
    // local wallpaper after it was reset from another Telegram client.
    if (_localValues[id] != null) unawaited(_discardLocal(chatId));
    notifyListeners();
  }

  void _ingestDefaultBackground(Map<String, dynamic> update) {
    final dark = update.boolean('for_dark_theme') ?? false;
    final background = _parseBackground(update.obj('background'), dimming: 0);
    _defaultBackgrounds[_globalId(dark)] = background;
    if (background != null) unawaited(_rememberWallpaper(background));
  }

  void _ingestEmojiThemes(Map<String, dynamic>? update) {
    if (update?.type != 'updateEmojiChatThemes') return;
    _emojiThemes[_activeSlot()] = update?.objects('chat_themes') ?? const [];
  }

  void _ingestCurrentGiftTheme(Map<String, dynamic>? theme) {
    if (theme?.type != 'chatThemeGift') return;
    final giftTheme = theme?.obj('gift_theme');
    final name = giftTheme?.obj('gift')?.str('name');
    if (giftTheme == null || name == null || name.isEmpty) return;
    final themes = _giftThemes.putIfAbsent(_activeSlot(), () => []);
    themes.removeWhere((item) => item.obj('gift')?.str('name') == name);
    themes.add(giftTheme);
  }

  String? _chatThemeName(Map<String, dynamic>? theme) {
    return switch (theme?.type) {
      'chatThemeEmoji' => theme?.str('name'),
      'chatThemeGift' => theme?.obj('gift_theme')?.obj('gift')?.str('name'),
      _ => null,
    };
  }

  ChatThemeKind _chatThemeKind(Map<String, dynamic>? theme) =>
      theme?.type == 'chatThemeGift' ? ChatThemeKind.gift : ChatThemeKind.emoji;

  List<Map<String, dynamic>> _themeSource(ChatThemeKind kind) =>
      kind == ChatThemeKind.gift
      ? _giftThemes[_activeSlot()] ?? const []
      : _emojiThemes[_activeSlot()] ?? const [];

  String? _themeName(Map<String, dynamic> theme, ChatThemeKind kind) =>
      kind == ChatThemeKind.gift
      ? theme.obj('gift')?.str('name')
      : theme.str('name');

  ChatThemeOption? _themeOption(
    Map<String, dynamic> theme, {
    required ChatThemeKind kind,
    required bool dark,
    bool resolvePattern = true,
  }) {
    final gift = kind == ChatThemeKind.gift ? theme.obj('gift') : null;
    final name = _themeName(theme, kind);
    if (name == null || name.isEmpty) return null;
    final settings = theme.obj(dark ? 'dark_settings' : 'light_settings');
    if (settings == null) return null;
    final wallpaper = _parseBackground(
      settings.obj('background'),
      dimming: 0,
      resolvePattern: resolvePattern,
    );
    final outgoing = _fillColors(settings.obj('outgoing_message_fill'));
    final displayWallpaper = wallpaper == null
        ? null
        : wallpaper.remoteType == 'pattern' && !resolvePattern
        ? wallpaper.withoutPatternDocument()
        : _withResolvedFile(wallpaper);
    return ChatThemeOption(
      name: name,
      kind: kind,
      label: kind == ChatThemeKind.gift
          ? gift?.str('title') ?? gift?.str('name') ?? name
          : name,
      wallpaper: displayWallpaper,
      style: ChatThemeStyle(
        outgoingColors: outgoing,
        accentColor:
            settings.integer('accent_color') ??
            settings.integer('outgoing_message_accent_color') ??
            0,
        outgoingMessageAccentColor:
            settings.integer('outgoing_message_accent_color') ??
            settings.integer('accent_color') ??
            0,
        isDark:
            settings.obj('base_theme')?.type == 'builtInThemeNight' ||
            settings.obj('base_theme')?.type == 'builtInThemeTinted' ||
            dark,
      ),
    );
  }

  ChatWallpaper? _parseChatBackground(Map<String, dynamic>? chatBackground) {
    if (chatBackground == null) return null;
    return _parseBackground(
      chatBackground.obj('background'),
      dimming: chatBackground.integer('dark_theme_dimming') ?? 0,
    );
  }

  ChatWallpaper? _parseBackground(
    Map<String, dynamic>? background, {
    required int dimming,
    bool resolvePattern = true,
  }) {
    if (background == null) return null;
    final type = background.obj('type');
    final remoteType = switch (type?.type) {
      'backgroundTypeWallpaper' => 'wallpaper',
      'backgroundTypePattern' => 'pattern',
      'backgroundTypeFill' => 'fill',
      'backgroundTypeChatTheme' => 'chatTheme',
      _ => null,
    };
    if (remoteType == null) return null;
    final document = background.obj('document');
    final file = document?.obj('document');
    final fileId = file?.integer('id') ?? 0;
    final shouldResolveFile =
        fileId != 0 && (remoteType != 'pattern' || resolvePattern);
    if (shouldResolveFile) _wallpaperFileKeys.add(_fileKey(fileId));
    final embeddedPath = file?.obj('local')?.str('path');
    final resolvedPath = fileId == 0
        ? embeddedPath
        : _resolvedFilePaths[_fileKey(fileId)] ?? embeddedPath;
    final fill = type?.obj('fill');
    final wallpaper = ChatWallpaper.telegram(
      backgroundId: background.int64('id') ?? 0,
      remoteType: remoteType,
      fileId: fileId,
      imagePath: resolvedPath,
      backgroundName: background.str('name'),
      mimeType: document?.str('mime_type'),
      themeName: type?.str('theme_name'),
      colors: _fillColors(fill),
      rotationAngle: fill?.integer('rotation_angle') ?? 0,
      intensity: type?.integer('intensity') ?? 0,
      isInverted: type?.boolean('is_inverted') ?? false,
      isBlurred: type?.boolean('is_blurred') ?? false,
      isMoving: type?.boolean('is_moving') ?? false,
      darkThemeDimming: dimming,
    );
    if (shouldResolveFile && (resolvedPath == null || resolvedPath.isEmpty)) {
      _scheduleFileResolution(wallpaper);
    } else if (resolvePattern &&
        wallpaper.remoteType == 'pattern' &&
        resolvedPath != null) {
      _scheduleFileResolution(wallpaper);
    }
    return wallpaper;
  }

  List<int> _fillColors(Map<String, dynamic>? fill) {
    return switch (fill?.type) {
      'backgroundFillSolid' => [fill?.integer('color') ?? 0],
      'backgroundFillGradient' => [
        fill?.integer('top_color') ?? 0,
        fill?.integer('bottom_color') ?? 0,
      ],
      'backgroundFillFreeformGradient' =>
        fill?.int64Array('colors') ?? const <int>[],
      _ => const <int>[],
    };
  }

  ChatWallpaper _withResolvedFile(ChatWallpaper wallpaper) {
    if (!wallpaper.isRemoteFile || wallpaper.fileId == 0) return wallpaper;
    final key = _fileKey(wallpaper.fileId);
    _wallpaperFileKeys.add(key);
    final path = _resolvedFilePaths[key];
    if (path != null && path.isNotEmpty) {
      final resolved = path == wallpaper.imagePath
          ? wallpaper
          : wallpaper.withImagePath(path);
      if (wallpaper.remoteType != 'pattern' || _isPreparedPatternPath(path)) {
        return resolved;
      }
      _scheduleFileResolution(resolved);
      return resolved;
    }
    _scheduleFileResolution(wallpaper);
    return wallpaper;
  }

  void _scheduleFileResolution(ChatWallpaper wallpaper) {
    if (wallpaper.fileId == 0) return;
    final key = _fileKey(wallpaper.fileId);
    _wallpaperFileKeys.add(key);
    final current = _resolvedFilePaths[key];
    if (wallpaper.remoteType == 'pattern') {
      if (current != null && _isPreparedPatternPath(current)) return;
      final embedded = wallpaper.imagePath;
      if (embedded != null && _isPreparedPatternPath(embedded)) {
        _resolvedFilePaths.putIfAbsent(key, () => embedded);
        return;
      }
    } else if (current != null && current.isNotEmpty) {
      return;
    }
    if (!_resolvingFiles.add(key)) return;
    unawaited(() async {
      try {
        var path = wallpaper.imagePath;
        if (path == null || path.isEmpty || !await File(path).exists()) {
          path = await TdFileCenter.shared.path(wallpaper.fileId);
        }
        if (path == null || path.isEmpty) return;
        if (wallpaper.remoteType == 'pattern') {
          path = await _queuePatternPreparation(
            () => _preparePatternFile(wallpaper.fileId, path!),
          );
        }
        if (_resolvedFilePaths[key] != path) {
          _resolvedFilePaths[key] = path;
          notifyListeners();
        }
      } catch (_) {
        // File preparation is opportunistic. A raw preview can remain visible
        // when storage/plugins are unavailable (notably widget tests).
      } finally {
        _resolvingFiles.remove(key);
      }
    }());
  }

  Future<String> _queuePatternPreparation(Future<String> Function() operation) {
    final result = Completer<String>();
    _patternPreparationTail = _patternPreparationTail.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  Future<String> _preparePatternFile(int fileId, String sourcePath) async {
    if (_isRasterizedPatternPath(sourcePath)) return sourcePath;
    final support = await _supportDirectory();
    final folder = Directory(
      '${support.path}/chat_wallpapers/${_activeSlot()}/telegram',
    );
    await folder.create(recursive: true);
    // Cache the rendered transparent mask rather than only the normalized SVG.
    // Image.file then shares Flutter's in-memory image cache across previews
    // and chats, while this file avoids parsing/rasterizing again after restart.
    final destination = File('${folder.path}/pattern_raster_v1_$fileId.png');
    if (await destination.exists() && await destination.length() > 0) {
      return destination.path;
    }

    // Reuse the normalized v4 document left by an earlier build as the source
    // for this one-time raster migration.
    var source = File(sourcePath);
    for (final extension in const ['png', 'svg']) {
      final prepared = File(
        '${folder.path}/pattern_document_v4_$fileId.$extension',
      );
      if (await prepared.exists() && await prepared.length() > 0) {
        source = prepared;
        break;
      }
    }
    // Telegram's pattern documents are authored as the final alpha mask. In
    // particular, the official Paris asset already contains fine, rounded
    // `fill:none` strokes. flutter_svg does not resolve the Illustrator CSS
    // class blocks used by these files, so preserve the authored declarations
    // by moving them onto each element instead of inventing new fill/stroke
    // rules. PNG payloads are already directly renderable.
    final document = await compute(
      _inflatePatternDocument,
      await source.readAsBytes(),
    );
    if (document is Uint8List) {
      await destination.writeAsBytes(document, flush: true);
    } else {
      await destination.writeAsBytes(
        await _rasterizePatternSvg(document as String),
        flush: true,
      );
    }
    return destination.path;
  }

  Future<_WallpaperRequestPayload> _wallpaperRequestPayload(
    ChatWallpaper wallpaper,
  ) async {
    switch (wallpaper.kind) {
      case ChatWallpaperKind.preset:
        final preset = chatWallpaperPreset(wallpaper.presetId ?? '');
        if (preset == null) throw ArgumentError('Unknown wallpaper preset');
        return _WallpaperRequestPayload(
          background: null,
          type: {
            '@type': 'backgroundTypeFill',
            'fill': {
              '@type': 'backgroundFillFreeformGradient',
              'colors': preset.colors
                  .map((color) => color.toARGB32() & 0x00FFFFFF)
                  .toList(growable: false),
            },
          },
          darkThemeDimming: 25,
        );
      case ChatWallpaperKind.image:
        final path = await _prepareWallpaperJpeg(wallpaper.imagePath ?? '');
        return _WallpaperRequestPayload(
          background: {
            '@type': 'inputBackgroundLocal',
            'background': {'@type': 'inputFileLocal', 'path': path},
          },
          type: {
            '@type': 'backgroundTypeWallpaper',
            'is_blurred': wallpaper.isBlurred,
            'is_moving': wallpaper.isMoving,
          },
          darkThemeDimming: 30,
        );
      case ChatWallpaperKind.telegram:
        Map<String, dynamic>? background;
        if (wallpaper.backgroundId != 0 &&
            wallpaper.remoteType != 'chatTheme') {
          background = {
            '@type': 'inputBackgroundRemote',
            'background_id': wallpaper.backgroundId,
          };
        } else if (wallpaper.remoteType == 'wallpaper' &&
            (wallpaper.imagePath ?? '').isNotEmpty) {
          // Imported `.attheme` / `.tgios-theme` wallpapers are represented as
          // Telegram wallpapers so their theme metadata survives. They don't
          // have a remote background id, though, and must be uploaded from the
          // extracted local image instead of asking TDLib to invent an empty
          // wallpaper for a null input background.
          final path = await _prepareWallpaperJpeg(wallpaper.imagePath!);
          background = {
            '@type': 'inputBackgroundLocal',
            'background': {'@type': 'inputFileLocal', 'path': path},
          };
        }
        return _WallpaperRequestPayload(
          background: background,
          type: _backgroundTypePayload(wallpaper),
          darkThemeDimming: wallpaper.darkThemeDimming,
        );
      case ChatWallpaperKind.theme:
        throw UnsupportedError('A theme must be applied with setChatTheme');
    }
  }

  Map<String, dynamic> _backgroundTypePayload(ChatWallpaper wallpaper) {
    final fill = _fillPayload(wallpaper.colors, wallpaper.rotationAngle);
    return switch (wallpaper.remoteType) {
      'pattern' => {
        '@type': 'backgroundTypePattern',
        'fill': fill,
        'intensity': wallpaper.intensity,
        'is_inverted': wallpaper.isInverted,
        'is_moving': wallpaper.isMoving,
      },
      'fill' => {'@type': 'backgroundTypeFill', 'fill': fill},
      'chatTheme' => {
        '@type': 'backgroundTypeChatTheme',
        'theme_name': wallpaper.themeName ?? '',
      },
      _ => {
        '@type': 'backgroundTypeWallpaper',
        'is_blurred': wallpaper.isBlurred,
        'is_moving': wallpaper.isMoving,
      },
    };
  }

  Map<String, dynamic> _fillPayload(List<int> colors, int rotationAngle) {
    if (colors.length >= 3) {
      return {'@type': 'backgroundFillFreeformGradient', 'colors': colors};
    }
    if (colors.length == 2) {
      return {
        '@type': 'backgroundFillGradient',
        'top_color': colors.first,
        'bottom_color': colors.last,
        'rotation_angle': rotationAngle,
      };
    }
    return {
      '@type': 'backgroundFillSolid',
      'color': colors.isEmpty ? 0 : colors.first,
    };
  }

  Future<String> _prepareWallpaperJpeg(String sourcePath) async {
    final source = File(sourcePath);
    if (sourcePath.isEmpty || !await source.exists()) {
      throw ArgumentError('Wallpaper image is missing');
    }
    final lower = sourcePath.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return sourcePath;
    final decoded = image_lib.decodeImage(await source.readAsBytes());
    if (decoded == null) throw const FormatException('Unsupported image');
    final support = await _supportDirectory();
    final folder = Directory(
      '${support.path}/chat_wallpapers/${_activeSlot()}',
    );
    await folder.create(recursive: true);
    final output = File(
      '${folder.path}/upload_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await output.writeAsBytes(
      image_lib.encodeJpg(
        decoded,
        quality: 90,
        chroma: image_lib.JpegChroma.yuv420,
      ),
      flush: true,
    );
    return output.path;
  }

  Future<void> _applyLocally(int chatId, ChatWallpaper? wallpaper) async {
    if (wallpaper == null) return clear(chatId);
    if (wallpaper.kind == ChatWallpaperKind.preset) {
      return setPreset(chatId, wallpaper.presetId ?? '');
    }
    if (wallpaper.kind == ChatWallpaperKind.image) {
      return setImage(chatId, wallpaper.imagePath ?? '');
    }
    await _replaceLocal(chatId, wallpaper);
  }

  Future<void> _replaceLocal(int chatId, ChatWallpaper wallpaper) async {
    final old = _localValues[_id(chatId)];
    if (old?.kind == ChatWallpaperKind.image) {
      await _deleteImage(old?.imagePath);
    }
    await _storeLocal(chatId, wallpaper);
  }

  Future<void> _storeLocal(int chatId, ChatWallpaper wallpaper) async {
    final id = _id(chatId);
    _loadedLocal.add(id);
    _localValues[id] = wallpaper;
    await (await _preferences()).setString(
      _preferenceKey(chatId),
      jsonEncode(wallpaper.toJson()),
    );
    notifyListeners();
  }

  Future<void> _discardLocal(int chatId, {bool notify = true}) async {
    final id = _id(chatId);
    final old = _localValues[id];
    if (old?.kind == ChatWallpaperKind.image) {
      await _deleteImage(old?.imagePath);
    }
    _loadedLocal.add(id);
    _localValues[id] = null;
    await (await _preferences()).remove(_preferenceKey(chatId));
    if (notify) notifyListeners();
  }

  Future<void> _discardLocalSilently(int chatId, {bool notify = true}) async {
    try {
      await _discardLocal(chatId, notify: notify);
    } catch (_) {
      // The remote appearance is already saved. A stale local preference can
      // be cleaned up on a later load and must not report that save as failed.
    }
  }

  Future<void> _deleteImage(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_updateSubscription?.cancel());
    super.dispose();
  }
}

class _WallpaperRequestPayload {
  const _WallpaperRequestPayload({
    required this.background,
    required this.type,
    required this.darkThemeDimming,
  });

  final Map<String, dynamic>? background;
  final Map<String, dynamic> type;
  final int darkThemeDimming;
}

/// Blurred and moving wallpapers are drawn this much larger than their box.
const double _wallpaperOverscan = 1.08;

/// The smallest decode size at which a [sourceWidth] × [sourceHeight] image
/// still aspect-fills a [width] × [height] box without upscaling, or null when
/// the source is already no larger than that.
({int width, int height})? coverDecodeSize({
  required int sourceWidth,
  required int sourceHeight,
  required int width,
  required int height,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0 || width <= 0 || height <= 0) {
    return null;
  }
  final scale = math.max(width / sourceWidth, height / sourceHeight);
  if (scale >= 1) return null;
  return (
    width: math.min(sourceWidth, (sourceWidth * scale).ceil()),
    height: math.min(sourceHeight, (sourceHeight * scale).ceil()),
  );
}

/// A file image decoded no larger than needed to aspect-fill a
/// [width] × [height] physical-pixel box. Unlike [ResizeImage], which can only
/// fit an image inside a box, this keeps the shorter side at full coverage.
@immutable
class CoverSizedFileImage extends ImageProvider<CoverSizedFileImage> {
  const CoverSizedFileImage(
    this.file, {
    required this.width,
    required this.height,
  });

  final File file;
  final int width;
  final int height;

  @override
  Future<CoverSizedFileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CoverSizedFileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    CoverSizedFileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(key),
    scale: 1,
    debugLabel: key.file.path,
  );

  static Future<ui.Codec> _load(CoverSizedFileImage key) async {
    final bytes = await key.file.readAsBytes();
    if (bytes.isEmpty) {
      // The file is still being written; let a later attempt read it.
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('${key.file.path} is empty and cannot be decoded.');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (sourceWidth, sourceHeight) {
        final size = coverDecodeSize(
          sourceWidth: sourceWidth,
          sourceHeight: sourceHeight,
          width: key.width,
          height: key.height,
        );
        return ui.TargetImageSize(width: size?.width, height: size?.height);
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoverSizedFileImage &&
      other.file.path == file.path &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(file.path, width, height);

  @override
  String toString() => 'CoverSizedFileImage("${file.path}", $width×$height)';
}

/// Tells what is drawn straight on the wallpaper how light or dark it is.
class ChatBackdropTone extends InheritedWidget {
  const ChatBackdropTone({super.key, this.color, required super.child});

  /// Null on the plain chat background, and on a photo nobody measured.
  final Color? color;

  static Color? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBackdropTone>()?.color;

  @override
  bool updateShouldNotify(ChatBackdropTone oldWidget) =>
      oldWidget.color != color;
}

class ChatWallpaperBackground extends StatelessWidget {
  const ChatWallpaperBackground({
    super.key,
    required this.wallpaper,
    required this.fallbackColor,
    this.brightness,
    this.child,
    this.imageScrim = const Color(0x12000000),
    this.measuresPhoto = false,
  });

  final ChatWallpaper? wallpaper;
  final Color fallbackColor;
  final Brightness? brightness;
  final Widget? child;
  final Color imageScrim;

  /// Also works out how light or dark a photo is. Only worth decoding it for
  /// where sender names are drawn on it, not for a grid of small previews.
  final bool measuresPhoto;

  /// The colour behind the messages, when the wallpaper is made of colours.
  Color? get _tone {
    final value = wallpaper;
    if (value == null) return null;
    if (value.kind == ChatWallpaperKind.preset) {
      final preset = chatWallpaperPreset(value.presetId ?? '');
      return preset == null
          ? null
          : _representativeFillColor([
              for (final color in preset.colors) color.toARGB32(),
            ]);
    }
    if (value.kind != ChatWallpaperKind.telegram ||
        value.remoteType == 'wallpaper' ||
        value.colors.isEmpty) {
      return null;
    }
    return value.remoteType == 'pattern' && value.isInverted
        ? const Color(0xFF000000)
        : _representativeFillColor(value.colors);
  }

  @override
  Widget build(BuildContext context) => _MeasuredBackdropTone(
    color: _tone,
    photoPath: measuresPhoto ? _photoPath : null,
    veil: Color.alphaBlend(
      imageScrim,
      Color.fromRGBO(0, 0, 0, _dimming(context)),
    ),
    child: _backdrop(context),
  );

  String? get _photoPath {
    final value = wallpaper;
    final photo =
        value?.kind == ChatWallpaperKind.image ||
        (value?.kind == ChatWallpaperKind.telegram &&
            value?.remoteType == 'wallpaper');
    final path = photo ? value?.imagePath : null;
    return path == null || path.isEmpty ? null : path;
  }

  /// How much black the dark theme lays over a Telegram wallpaper.
  double _dimming(BuildContext context) {
    final value = wallpaper;
    if (value == null || value.kind != ChatWallpaperKind.telegram) return 0;
    final dark =
        (brightness ?? MediaQuery.platformBrightnessOf(context)) ==
        Brightness.dark;
    return dark ? value.darkThemeDimming.clamp(0, 100) / 100 : 0;
  }

  Widget _backdrop(BuildContext context) {
    final value = wallpaper;
    if (value == null || value.kind == ChatWallpaperKind.theme) {
      return ColoredBox(color: fallbackColor, child: child);
    }
    if (value.kind == ChatWallpaperKind.image) {
      return _localImage(context, value);
    }
    if (value.kind == ChatWallpaperKind.telegram) {
      return _telegramBackground(context, value);
    }
    final preset = chatWallpaperPreset(value.presetId ?? '');
    if (preset == null) return ColoredBox(color: fallbackColor, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: preset.colors,
        ),
      ),
      child: child,
    );
  }

  Widget _localImage(BuildContext context, ChatWallpaper value) {
    final path = value.imagePath;
    if (path == null || path.isEmpty) {
      return ColoredBox(color: fallbackColor, child: child);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: fallbackColor),
        _wallpaperEffects(
          value,
          RepaintBoundary(
            child: Image(
              image: _coverImage(context, path),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
        ColoredBox(color: imageScrim),
        ?child,
      ],
    );
  }

  /// A gallery photo decodes to tens of megabytes at its source resolution,
  /// far more than a phone screen can show. Phones decode just enough pixels
  /// to aspect-fill the screen; desktop windows resize continuously, where a
  /// size-keyed decode would repeat on every drag frame.
  ImageProvider _coverImage(BuildContext context, String path) {
    final file = File(path);
    if (!Platform.isAndroid && !Platform.isIOS) return FileImage(file);
    final screen =
        MediaQuery.sizeOf(context) *
        MediaQuery.devicePixelRatioOf(context) *
        _wallpaperOverscan;
    if (screen.isEmpty) return FileImage(file);
    return CoverSizedFileImage(
      file,
      width: screen.width.ceil(),
      height: screen.height.ceil(),
    );
  }

  Widget _telegramBackground(BuildContext context, ChatWallpaper value) {
    final fill = _fillDecoration(value.colors, value.rotationAngle);
    final hasFreeformGradient = value.colors.length >= 3;
    final path = value.imagePath;
    final hasFile = path != null && path.isNotEmpty;
    // TDLib exposes the downloaded pattern path before the asynchronous
    // normalizer/rasterizer finishes. Rendering that raw file here can race a
    // temporary-file move or feed malformed Telegram SVG into flutter_svg.
    // Keep the fill visible until the controller publishes its cached PNG.
    final hasPreparedPattern =
        hasFile &&
        value.remoteType == 'pattern' &&
        _isPreparedPatternPath(path);
    final invertedPattern = hasPreparedPattern && value.isInverted;
    final dimming = _dimming(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The backdrop is a sibling layer, not the chat UI's parent. Sharing a
        // layer meant a composer caret blink, a music-bar tick or the
        // jump-to-bottom spinner re-shaded the full-screen fill and the three
        // freeform radial gradients behind them.
        RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: invertedPattern
                    ? const BoxDecoration(color: Color(0xFF000000))
                    : fill ?? BoxDecoration(color: fallbackColor),
              ),
              if (!invertedPattern && hasFreeformGradient)
                _TelegramFreeformGradient(colors: value.colors),
              if (value.remoteType == 'wallpaper' && hasFile)
                _wallpaperEffects(
                  value,
                  RepaintBoundary(
                    child: Image(
                      // A tile repeats at its native size, so only the
                      // aspect-filled case can decode smaller.
                      image: value.isTiled
                          ? FileImage(File(path))
                          : _coverImage(context, path),
                      fit: value.isTiled ? BoxFit.none : BoxFit.cover,
                      repeat: value.isTiled
                          ? ImageRepeat.repeat
                          : ImageRepeat.noRepeat,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              if (hasPreparedPattern)
                _wallpaperEffects(
                  value,
                  RepaintBoundary(
                    child: Opacity(
                      opacity: (value.intensity.abs().clamp(0, 100) / 100)
                          .toDouble(),
                      child: _patternDocument(
                        path,
                        color: invertedPattern
                            ? _representativeFillColor(value.colors)
                            : const Color(0xFF000000),
                      ),
                    ),
                  ),
                ),
              if (dimming > 0)
                ColoredBox(color: Color.fromRGBO(0, 0, 0, dimming)),
              if (value.remoteType == 'wallpaper')
                ColoredBox(color: imageScrim),
            ],
          ),
        ),
        ?child,
      ],
    );
  }

  Widget _patternDocument(String path, {required Color color}) {
    final file = File(path);
    if (path.toLowerCase().endsWith('.png')) {
      return ClipRect(
        child: Transform.scale(
          // Telegram pattern documents sometimes carry a transparent edge.
          // A tiny overscan prevents a one-pixel seam after aspect-fill.
          scale: 1.012,
          child: Image.file(
            file,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            color: color,
            colorBlendMode: BlendMode.srcIn,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
    }
    return ClipRect(
      child: Transform.scale(
        scale: 1.012,
        child: SvgPicture.file(
          file,
          fit: BoxFit.cover,
          renderingStrategy: RenderingStrategy.raster,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _wallpaperEffects(ChatWallpaper value, Widget image) {
    if (!value.isBlurred && !value.isMoving) return ClipRect(child: image);
    Widget result = image;
    if (value.isBlurred) {
      result = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: result,
      );
    }
    result = Transform.scale(scale: _wallpaperOverscan, child: result);
    // The parallax offset changes up to 30x a second. Retain the blurred,
    // scaled result so a sample only re-composites it instead of re-running
    // the sigma-12 gaussian over the whole viewport.
    if (value.isMoving) {
      result = _WallpaperMotion(child: RepaintBoundary(child: result));
    }
    // The outer boundary keeps those samples from marking the backdrop layer
    // — and everything painted with it — dirty.
    return ClipRect(child: RepaintBoundary(child: result));
  }
}

/// Publishes a [ChatBackdropTone], averaging the photo at [photoPath] when the
/// wallpaper has no colour of its own.
class _MeasuredBackdropTone extends StatefulWidget {
  const _MeasuredBackdropTone({
    required this.color,
    required this.photoPath,
    required this.veil,
    required this.child,
  });

  final Color? color;
  final String? photoPath;

  /// What is laid over the photo.
  final Color veil;
  final Widget child;

  @override
  State<_MeasuredBackdropTone> createState() => _MeasuredBackdropToneState();
}

class _MeasuredBackdropToneState extends State<_MeasuredBackdropTone> {
  static final _measured = <String, Color>{};

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  @override
  void didUpdateWidget(_MeasuredBackdropTone oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoPath != widget.photoPath) unawaited(_measure());
  }

  Future<void> _measure() async {
    final path = widget.photoPath;
    if (path == null || _measured.containsKey(path)) return;
    try {
      final color = averagePixelColor(
        await _smallPixels(await File(path).readAsBytes()),
      );
      if (color == null) return;
      _measured[path] = color;
      if (mounted && widget.photoPath == path) setState(() {});
    } catch (_) {
      // Without a tone the names keep the colours of the theme.
    }
  }

  static Future<Uint8List> _smallPixels(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 16,
      targetHeight: 16,
    );
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    try {
      final data = await image.toByteData();
      return data?.buffer.asUint8List() ?? Uint8List(0);
    } finally {
      image.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _measured[widget.photoPath];
    return ChatBackdropTone(
      color:
          widget.color ??
          (photo == null ? null : Color.alphaBlend(widget.veil, photo)),
      child: widget.child,
    );
  }
}

/// The mean colour of RGBA pixels, or null when there are none.
@visibleForTesting
Color? averagePixelColor(Uint8List rgba) {
  final count = rgba.length ~/ 4;
  if (count == 0) return null;
  var red = 0, green = 0, blue = 0;
  for (var i = 0; i < count * 4; i += 4) {
    red += rgba[i];
    green += rgba[i + 1];
    blue += rgba[i + 2];
  }
  return Color.fromARGB(255, red ~/ count, green ~/ count, blue ~/ count);
}

class _WallpaperMotion extends StatefulWidget {
  const _WallpaperMotion({required this.child});

  final Widget child;

  @override
  State<_WallpaperMotion> createState() => _WallpaperMotionState();
}

class _WallpaperMotionState extends State<_WallpaperMotion>
    with WidgetsBindingObserver {
  static const _samplePeriod = Duration(milliseconds: 33);
  static const _filterResponse = 0.16;
  static const _calibrationSampleCount = 4;

  StreamSubscription<AccelerometerEvent>? _subscription;
  Offset _offset = Offset.zero;
  double? _filteredX;
  double? _filteredY;
  double _calibrationX = 0;
  double _calibrationY = 0;
  double? _baselineX;
  double? _baselineY;
  int _calibrationSamples = 0;
  bool _sensorFailed = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered route keeps this element mounted. Without the ticker gate the
    // sensor kept repainting a wallpaper nobody can see, at 30 Hz.
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (_tickerEnabled) {
      _startListening();
    } else {
      _stopListening();
      _resetCalibration();
    }
  }

  void _startListening() {
    if (_subscription != null ||
        _sensorFailed ||
        !_tickerEnabled ||
        !_supportsWallpaperTilt) {
      return;
    }
    _resetCalibration();
    try {
      _subscription = accelerometerEventStream(samplingPeriod: _samplePeriod)
          .listen(
            _handleAccelerometerEvent,
            onError: _handleSensorError,
            onDone: () => _subscription = null,
            cancelOnError: false,
          );
    } catch (error) {
      _handleSensorError(error);
    }
  }

  void _handleAccelerometerEvent(AccelerometerEvent event) {
    final filteredX = _filteredX == null
        ? event.x
        : _filteredX! + (event.x - _filteredX!) * _filterResponse;
    final filteredY = _filteredY == null
        ? event.y
        : _filteredY! + (event.y - _filteredY!) * _filterResponse;
    _filteredX = filteredX;
    _filteredY = filteredY;

    if (_calibrationSamples < _calibrationSampleCount) {
      _calibrationX += event.x;
      _calibrationY += event.y;
      _calibrationSamples++;
      if (_calibrationSamples == _calibrationSampleCount) {
        _baselineX = _calibrationX / _calibrationSampleCount;
        _baselineY = _calibrationY / _calibrationSampleCount;
      }
      return;
    }

    final next = wallpaperParallaxOffset(
      gravityX: filteredX,
      gravityY: filteredY,
      baselineX: _baselineX ?? filteredX,
      baselineY: _baselineY ?? filteredY,
    );
    if (!mounted || (next - _offset).distance < 0.12) return;
    setState(() => _offset = next);
  }

  void _handleSensorError(Object _) {
    _sensorFailed = true;
    _subscription?.cancel();
    _subscription = null;
    if (mounted && _offset != Offset.zero) {
      setState(() => _offset = Offset.zero);
    }
  }

  void _resetCalibration() {
    _offset = Offset.zero;
    _filteredX = null;
    _filteredY = null;
    _calibrationX = 0;
    _calibrationY = 0;
    _baselineX = null;
    _baselineY = null;
    _calibrationSamples = 0;
  }

  void _stopListening() {
    final subscription = _subscription;
    _subscription = null;
    subscription?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _sensorFailed = false;
        _startListening();
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _stopListening();
        _resetCalibration();
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Transform.translate(offset: _offset, child: widget.child);
  }
}

bool get _supportsWallpaperTilt => isMobilePlatform;

/// Maps the gravity-vector change since a wallpaper was opened to a bounded
/// parallax translation. The baseline keeps an upright phone centered just as
/// a flat phone is, while real changes in device tilt move the wallpaper.
@visibleForTesting
Offset wallpaperParallaxOffset({
  required double gravityX,
  required double gravityY,
  required double baselineX,
  required double baselineY,
  double maximumOffset = 10,
  double fullTravelAcceleration = 3.5,
}) {
  if (!gravityX.isFinite ||
      !gravityY.isFinite ||
      !baselineX.isFinite ||
      !baselineY.isFinite ||
      maximumOffset <= 0 ||
      fullTravelAcceleration <= 0) {
    return Offset.zero;
  }

  double component(double gravity, double baseline) {
    final normalized = ((gravity - baseline) / fullTravelAcceleration).clamp(
      -1.0,
      1.0,
    );
    return -normalized * maximumOffset;
  }

  return Offset(component(gravityX, baselineX), component(gravityY, baselineY));
}

BoxDecoration? _fillDecoration(List<int> colors, int rotationAngle) {
  if (colors.isEmpty) return null;
  final resolved = colors.map(_rgbColor).toList(growable: false);
  if (resolved.length == 1) return BoxDecoration(color: resolved.first);
  if (resolved.length >= 3) return null;
  final (begin, end) = telegramLinearGradientAlignments(rotationAngle);
  return BoxDecoration(
    gradient: LinearGradient(begin: begin, end: end, colors: resolved),
  );
}

/// TDLib's two-color gradients start at the top at zero degrees and rotate
/// clockwise, matching Telegram iOS' Core Graphics wallpaper renderer.
@visibleForTesting
(Alignment, Alignment) telegramLinearGradientAlignments(int rotationAngle) {
  final radians = rotationAngle * math.pi / 180;
  final direction = Alignment(math.sin(radians), math.cos(radians));
  return (Alignment(-direction.x, -direction.y), direction);
}

class _TelegramFreeformGradient extends StatelessWidget {
  const _TelegramFreeformGradient({required this.colors});

  final List<int> colors;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _TelegramFreeformGradientPainter(colors),
    size: Size.infinite,
    // One full-screen radial shader per extra colour, and the colours never
    // change while a chat is open: worth a raster-cache entry.
    isComplex: true,
  );
}

class _TelegramFreeformGradientPainter extends CustomPainter {
  const _TelegramFreeformGradientPainter(this.values);

  final List<int> values;

  static const _anchors = <Alignment>[
    Alignment(-0.88, -0.82),
    Alignment(0.92, -0.68),
    Alignment(-0.58, 0.92),
    Alignment(0.84, 0.78),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final colors = values.map(_rgbColor).toList(growable: false);
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.first);
    final radius = math.max(size.width, size.height) * 0.86;
    for (var index = 1; index < colors.length; index++) {
      final anchor = _anchors[index % _anchors.length];
      final center = Offset(
        (anchor.x + 1) * size.width / 2,
        (anchor.y + 1) * size.height / 2,
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            radius,
            [colors[index], colors[index].withValues(alpha: 0)],
            const [0, 1],
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_TelegramFreeformGradientPainter oldDelegate) =>
      !listEquals(values, oldDelegate.values);
}

Color _rgbColor(int value) => Color(0xFF000000 | (value & 0x00FFFFFF));

Color _representativeFillColor(List<int> colors) {
  if (colors.isEmpty) return const Color(0xFFFFFFFF);
  var color = _rgbColor(colors.first);
  for (var index = 1; index < colors.length; index++) {
    color = Color.lerp(color, _rgbColor(colors[index]), 1 / (index + 1))!;
  }
  return color;
}

/// Inflating a pattern document and inlining its CSS are pure-Dart passes over
/// hundreds of KB, and they run while the chat-open transition is animating.
/// Keep them off the UI isolate; returns PNG bytes or the normalized SVG.
Object _inflatePatternDocument(Uint8List bytes) {
  final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  final decoded = isGzip
      ? Uint8List.fromList(const GZipDecoder().decodeBytes(bytes))
      : bytes;
  final isPng =
      decoded.length >= 8 &&
      decoded[0] == 0x89 &&
      decoded[1] == 0x50 &&
      decoded[2] == 0x4e &&
      decoded[3] == 0x47;
  if (isPng) return decoded;
  return inlineTelegramPatternSvgStyles(
    utf8.decode(decoded, allowMalformed: true),
  );
}

Future<List<int>> _rasterizePatternSvg(String source) async {
  final pictureInfo = await vg.loadPicture(SvgStringLoader(source), null);
  ui.Picture? scaledPicture;
  ui.Image? raster;
  try {
    final sourceWidth =
        pictureInfo.size.width.isFinite && pictureInfo.size.width > 0
        ? pictureInfo.size.width
        : 1024.0;
    final sourceHeight =
        pictureInfo.size.height.isFinite && pictureInfo.size.height > 0
        ? pictureInfo.size.height
        : 1024.0;
    const targetLongEdge = 1536.0;
    final scale = targetLongEdge / math.max(sourceWidth, sourceHeight);
    final targetWidth = math.max(1, (sourceWidth * scale).round());
    final targetHeight = math.max(1, (sourceHeight * scale).round());

    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..scale(targetWidth / sourceWidth, targetHeight / sourceHeight)
      ..drawPicture(pictureInfo.picture);
    scaledPicture = recorder.endRecording();
    raster = await scaledPicture.toImage(targetWidth, targetHeight);
    final bytes = await raster.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('Could not rasterize pattern SVG');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    raster?.dispose();
    scaledPicture?.dispose();
    pictureInfo.picture.dispose();
  }
}

bool _isRasterizedPatternPath(String path) {
  final lower = path.toLowerCase();
  return lower.contains('pattern_raster_v1_') && lower.endsWith('.png');
}

bool _isPreparedPatternPath(String path) {
  final lower = path.toLowerCase();
  return _isRasterizedPatternPath(path) ||
      (lower.contains('pattern_document_v4_') && lower.endsWith('.png'));
}

/// `flutter_svg` intentionally supports presentation attributes but not the
/// `<style>.st0{...}</style>` blocks emitted by Telegram's Illustrator assets.
/// Inline those declarations without changing their authored values. Without
/// this step classed paths fall back to SVG's black fill, which turns the
/// official Paris line art into large silhouettes.
@visibleForTesting
String inlineTelegramPatternSvgStyles(String source) {
  final styleBlocks = RegExp(
    r'<style\b[^>]*>([\s\S]*?)<\/style\s*>',
    caseSensitive: false,
  );
  final rules = <String, Map<String, String>>{};
  for (final block in styleBlocks.allMatches(source)) {
    final css = block.group(1) ?? '';
    for (final rule in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(css)) {
      final declarations = <String, String>{};
      for (final declaration in (rule.group(2) ?? '').split(';')) {
        final separator = declaration.indexOf(':');
        if (separator <= 0) continue;
        final name = declaration.substring(0, separator).trim();
        final value = declaration.substring(separator + 1).trim();
        if (name.isNotEmpty && value.isNotEmpty) declarations[name] = value;
      }
      for (final selector in (rule.group(1) ?? '').split(',')) {
        final match = RegExp(
          r'^\.([A-Za-z_][\w-]*)$',
        ).firstMatch(selector.trim());
        if (match != null && declarations.isNotEmpty) {
          rules[match.group(1)!] = declarations;
        }
      }
    }
  }
  if (rules.isEmpty) return source;

  final withoutStyles = source.replaceAll(styleBlocks, '');
  final element = RegExp(
    r'<([A-Za-z][\w:.-]*)(\s[^<>]*?)?\s*(\/?)>',
    multiLine: true,
  );
  final classAttribute = RegExp(
    r'''\bclass\s*=\s*(["'])(.*?)\1''',
    caseSensitive: false,
  );
  final classSeparator = RegExp(r'\s+');
  // Compiling these per matched element per declaration was thousands of
  // RegExp compiles per document; there are only a handful of property names.
  final attributePatterns = <String, RegExp>{};
  return withoutStyles.replaceAllMapped(element, (match) {
    final attributes = match.group(2) ?? '';
    final classMatch = classAttribute.firstMatch(attributes);
    if (classMatch == null) return match.group(0)!;
    final declarations = <String, String>{};
    for (final name in (classMatch.group(2) ?? '').split(classSeparator)) {
      declarations.addAll(rules[name] ?? const <String, String>{});
    }
    if (declarations.isEmpty) return match.group(0)!;

    var resultAttributes = attributes;
    for (final entry in declarations.entries) {
      final existing = attributePatterns.putIfAbsent(
        entry.key,
        () => RegExp(
          '\\s${RegExp.escape(entry.key)}\\s*=\\s*(["\']).*?\\1',
          caseSensitive: false,
        ),
      );
      final escaped = entry.value
          .replaceAll('&', '&amp;')
          .replaceAll('"', '&quot;');
      final replacement = ' ${entry.key}="$escaped"';
      resultAttributes = existing.hasMatch(resultAttributes)
          ? resultAttributes.replaceFirst(existing, replacement)
          : '$resultAttributes$replacement';
    }
    return '<${match.group(1)}$resultAttributes${match.group(3) ?? ''}>';
  });
}
