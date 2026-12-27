import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/photo_avatar.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'app_theme.dart';
import 'theme_controller.dart';

/// How the account's chat with itself is named: with the user's own profile,
/// or as Saved Messages. One setting decides it for every surface.
abstract final class SavedMessagesIdentity {
  /// Mirrors [ThemeController.showSavedMessagesIdentity] for code that has no
  /// [BuildContext], such as search models and notifications.
  static bool enabled = false;

  /// Whether a widget showing this chat should name it Saved Messages.
  /// Rebuilds the widget when the setting changes.
  static bool shownFor(BuildContext context, {required bool isOwnChat}) =>
      isOwnChat &&
      (context.watch<ThemeController?>()?.showSavedMessagesIdentity ?? enabled);

  static String titleFor(String title, {required bool isOwnChat}) =>
      enabled && isOwnChat ? AppStrings.t(AppStringKeys.savedMessages) : title;
}

extension SavedMessagesChatTitle on ChatSummary {
  /// [title], or Saved Messages for the account's own chat when the user
  /// chose that name.
  String get visibleTitle =>
      SavedMessagesIdentity.titleFor(title, isOwnChat: isSavedMessages);
}

/// Marks [chat] when it is the active account's own chat. The chat list does
/// this for its own rows; a chat fetched on its own arrives unmarked.
Future<ChatSummary?> flagOwnChat(ChatSummary? chat) async {
  final peerUserId = chat?.peerUserId;
  if (chat == null || peerUserId == null) return chat;
  try {
    final me = await TdClient.shared.query({'@type': 'getMe'});
    chat.isSavedMessages = me.int64('id') == peerUserId;
  } catch (_) {
    // Without an identity the chat keeps its ordinary name.
  }
  return chat;
}

/// The bookmark that stands in for the user's own photo.
class SavedMessagesAvatar extends StatelessWidget {
  const SavedMessagesAvatar({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => AvatarSurface(
    size: size,
    background: AppTheme.brand,
    centerChild: true,
    child: AppIcon(
      HeroAppIcons.bookmark,
      size: size * 0.46,
      color: AppTheme.onBrand,
    ),
  );
}
