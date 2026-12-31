import 'dart:async';

import 'package:flutter/widgets.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

/// What a bot is writing right now. Telegram sends it in growing pieces and
/// follows with the finished message, which takes its place.
class PendingBotReply {
  const PendingBotReply({
    required this.draftId,
    required this.topicId,
    required this.message,
    required this.canStop,
    required this.staysWhenStopped,
  });

  final int draftId;
  final int topicId;
  final ChatMessage message;
  final bool canStop;
  final bool staysWhenStopped;

  static PendingBotReply? parse(
    Map<String, dynamic> update, {
    required int? botUserId,
    required int date,
  }) {
    final content = update.obj('content');
    final draftId = update.int64('draft_id');
    if (content == null || draftId == null) return null;
    final message = TDParse.message({
      '@type': 'message',
      // Never the id of a real message: those are positive.
      'id': -(draftId.abs() + 1),
      'chat_id': update.int64('chat_id'),
      'date': date,
      'is_outgoing': false,
      if (botUserId != null)
        'sender_id': {'@type': 'messageSenderUser', 'user_id': botUserId},
      'content': content,
    });
    if (message == null) return null;
    // An empty piece only says that the bot is thinking.
    if (message.text.trim().isEmpty && message.richBlocks.isEmpty) {
      message.text = '…';
    }
    return PendingBotReply(
      draftId: draftId,
      topicId: update.integer('forum_topic_id') ?? 0,
      message: message,
      canStop: update.boolean('can_stop') ?? false,
      staysWhenStopped: update.boolean('keep_on_stop') ?? false,
    );
  }

  PendingBotReply stopped() => PendingBotReply(
    draftId: draftId,
    topicId: topicId,
    message: message,
    canStop: false,
    staysWhenStopped: true,
  );
}

/// The reply being written in the open chat, and how long it may stay without
/// news from the bot.
class PendingBotReplyController extends ValueNotifier<PendingBotReply?> {
  PendingBotReplyController() : super(null);

  /// Telegram's `pending_text_message_period`, in seconds.
  int period = 30;
  Timer? _expiry;

  void show(PendingBotReply reply) {
    value = reply;
    _expiry?.cancel();
    _expiry = Timer(Duration(seconds: period), clear);
  }

  void clear() {
    _expiry?.cancel();
    value = null;
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }
}

/// Ends the reply above it.
class StopBotReplyButton extends StatelessWidget {
  const StopBotReplyButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.divider, width: 0.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(HeroAppIcons.xmark, size: 14, color: c.textSecondary),
            const SizedBox(width: 6),
            Text(
              AppStrings.t(AppStringKeys.remoteAssistStop),
              style: TextStyle(fontSize: 13, color: c.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}
