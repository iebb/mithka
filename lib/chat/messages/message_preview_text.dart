//
//  message_preview_text.dart
//
//  One-line summary of a message for every surface that quotes it: the
//  composer's reply banner, the reply marker inside a bubble, and a forward
//  row. These used to each keep their own short switch, so a music file (whose
//  title lives in `message.music`, not in `text`) produced an EMPTY reply
//  marker and a contact/poll/video-note reply said nothing at all. The reference client
//  uses one `MessageObject.messageText` for all of them; this is that one
//  place. `messagePreviewLabel` supplies the per-kind fallback, so every media
//  type has a name even when it carries no text.
//

import '../../call/call_elapsed_text.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/td_models.dart';
import 'message_preview_label.dart';

/// A single line describing [message], never empty for a renderable message.
String messagePreviewText(ChatMessage message) {
  final music = message.music;
  if (music != null) {
    final title = music.title.trim();
    final performer = (music.performer ?? '').trim();
    if (performer.isNotEmpty && title.isNotEmpty) {
      return '$performer – $title';
    }
    if (title.isNotEmpty) return title;
    if (performer.isNotEmpty) return performer;
  }
  final voice = message.voice;
  if (voice != null) {
    final transcription = voice.transcription.trim();
    if (transcription.isNotEmpty) return transcription;
    return AppStrings.t(AppStringKeys.composerVoicePreview);
  }
  final document = message.document;
  if (document != null) {
    return AppStrings.t(AppStringKeys.composerFilePreview, {
      'value1': document.fileName,
    });
  }
  final contact = message.contact;
  if (contact != null) {
    final name = contact.displayName.trim();
    return name.isEmpty ? contact.phoneNumber : name;
  }
  final poll = message.poll;
  if (poll != null) {
    final question = poll.question.trim();
    if (question.isNotEmpty) return question;
  }
  if (message.story != null) {
    final text = message.text.trim();
    return text.isEmpty ? AppStrings.t(AppStringKeys.messageStoryShared) : text;
  }
  if (message.isDice) {
    final emoji = message.diceEmoji?.trim() ?? '';
    if (emoji.isNotEmpty) return emoji;
  }
  if (message.isAnimatedEmoji) {
    final text = message.text.trim();
    if (text.isNotEmpty) return text;
  }
  if (message.isCall) {
    if (message.callDuration > 0) {
      return AppStrings.t(AppStringKeys.messageBubbleCallDuration, {
        'value1': formatCallDuration(message.callDuration),
      });
    }
    return switch (message.callDiscardReason) {
      'callDiscardReasonDeclined' => AppStrings.t(
        message.isOutgoing
            ? AppStringKeys.messageBubbleCallDeclinedByOther
            : AppStringKeys.messageBubbleCallDeclined,
      ),
      'callDiscardReasonMissed' => AppStrings.t(
        message.isOutgoing
            ? AppStringKeys.messageBubbleCallNoAnswer
            : AppStringKeys.messageBubbleCallMissed,
      ),
      _ => AppStrings.t(AppStringKeys.messageBubbleCallCanceled),
    };
  }
  final text = message.text.trim();
  final label = messagePreviewLabel(message);
  if (text.isNotEmpty && text != label) return text;
  return label;
}
