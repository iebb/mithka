//
//  message_self_destruct.dart
//
//  Media that Telegram takes back once it was seen: sent to be viewed once, or
//  for some seconds. It is kept apart from the other media of a message, so
//  nothing that shows, saves, copies or forwards media can come across it.
//

import 'json_helpers.dart';
import 'td_models.dart';

enum SelfDestructKind { photo, video, videoNote, voice }

class MessageSelfDestruct {
  const MessageSelfDestruct({
    required this.kind,
    required this.file,
    required this.seconds,
    this.left = 0,
    this.thumbnail,
    this.width = 0,
    this.height = 0,
    this.duration = 0,
  });

  final SelfDestructKind kind;
  final TdFileRef file;

  /// How long it can be seen after it was opened; 0 when it goes as soon as it
  /// is closed.
  final int seconds;

  /// What is left of [seconds] when it was opened before, otherwise 0.
  final double left;
  final TdFileRef? thumbnail;
  final int width;
  final int height;
  final int duration;

  bool get viewOnce => seconds == 0;

  static const _expired = {
    'messagePhoto': 'messageExpiredPhoto',
    'messageVideo': 'messageExpiredVideo',
    'messageAnimation': 'messageExpiredVideo',
    'messageVideoNote': 'messageExpiredVideoNote',
    'messageVoiceNote': 'messageExpiredVoiceNote',
  };

  /// Messages seen in this run whose removal Telegram has not confirmed yet.
  static final Set<(int, int, int)> _spent = {};

  static (int, int, int) _key(Map<String, dynamic> message) => (
    message.int64('chat_id') ?? 0,
    message.int64('id') ?? 0,
    message.integer('date') ?? 0,
  );

  static void markSpent(ChatMessage message) =>
      _spent.add((message.chatId ?? 0, message.id, message.date));

  static bool _isOnce(Map<String, dynamic> message) =>
      message.obj('self_destruct_type')?.type ==
      'messageSelfDestructTypeImmediately';

  /// The content to show for [message]: what was opened once already reads as
  /// gone, even before Telegram says so.
  static Map<String, dynamic>? contentOf(Map<String, dynamic> message) {
    final content = message.obj('content');
    if (message.boolean('is_outgoing') ?? false) return content;
    final gone = _expired[content?.type];
    if (gone == null) return content;
    final opened =
        _isOnce(message) && (message.dbl('self_destruct_in') ?? 0) > 0;
    return opened || _spent.contains(_key(message)) ? {'@type': gone} : content;
  }

  /// Null for everything a message may show openly. What this account sent
  /// itself stays as it is until the other side has seen it.
  static MessageSelfDestruct? parse(
    Map<String, dynamic> message,
    Map<String, dynamic>? content,
  ) {
    final type = message.obj('self_destruct_type');
    if (type == null || content == null) return null;
    if (message.boolean('is_outgoing') ?? false) return null;
    if (!(content.boolean('is_secret') ?? false) && !_isOnce(message)) {
      return null;
    }
    final seconds = _isOnce(message)
        ? 0
        : (type.integer('self_destruct_time') ?? 1);
    final left = message.dbl('self_destruct_in') ?? 0;
    MessageSelfDestruct? make(
      SelfDestructKind kind,
      TdFileRef? file, {
      TdFileRef? thumbnail,
      int? width,
      int? height,
      int? duration,
    }) => file == null
        ? null
        : MessageSelfDestruct(
            kind: kind,
            file: file,
            seconds: seconds,
            left: left,
            thumbnail: thumbnail,
            width: width ?? 0,
            height: height ?? 0,
            duration: duration ?? 0,
          );
    final media = TDParse.mediaAttachment(content);
    return switch (content.type) {
      'messagePhoto' => make(
        SelfDestructKind.photo,
        media.image,
        thumbnail: media.image,
        width: media.width,
        height: media.height,
      ),
      'messageVideo' || 'messageAnimation' || 'messageVideoNote' => make(
        content.type == 'messageVideoNote'
            ? SelfDestructKind.videoNote
            : SelfDestructKind.video,
        media.video,
        thumbnail: media.image,
        width: media.width,
        height: media.height,
        duration: media.videoDuration,
      ),
      'messageVoiceNote' => make(
        SelfDestructKind.voice,
        TDParse.voiceAttachment(content)?.file,
        duration: content.obj('voice_note')?.integer('duration'),
      ),
      _ => null,
    };
  }
}
