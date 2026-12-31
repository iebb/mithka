import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';

/// The keys a bot asks to have shown under the composer.
///
/// Telegram names one message per chat whose keyboard is in force
/// (`chat.reply_markup_message_id`, `updateChatReplyMarkup`), and none once the
/// bot takes it back. Keyboards of other messages are history.
class BotKeyboard {
  const BotKeyboard({
    required this.message,
    required this.rows,
    this.isOneTime = false,
    this.asksForReply = false,
  });

  final ChatMessage message;
  final List<List<MessageButton>> rows;

  /// Goes away with the first key pressed.
  final bool isOneTime;

  /// The bot wants its message answered as a reply.
  final bool asksForReply;

  static BotKeyboard? parse(Map<String, dynamic> raw, ChatMessage message) {
    final markup = raw.obj('reply_markup');
    final rows = markup?.type == 'replyMarkupShowKeyboard'
        ? TDParse.messageButtonRows(markup)
        : const <List<MessageButton>>[];
    final asksForReply =
        markup?.type == 'replyMarkupForceReply' ||
        (markup?.boolean('force_reply') ?? false);
    if (rows.isEmpty && !asksForReply) return null;
    return BotKeyboard(
      message: message,
      rows: rows,
      isOneTime: markup?.boolean('one_time') ?? false,
      asksForReply: asksForReply,
    );
  }
}
