part of 'td_models.dart';

// MARK: - Parsing

abstract final class TDParse {
  static bool isBotUser(Map<String, dynamic> user) {
    final type = user.obj('type');
    return type?.type == 'userTypeBot' ||
        type?.type == 'userTypeRegularBot' ||
        user.boolean('is_bot') == true;
  }

  static bool botUserHasTopics(Map<String, dynamic> user) =>
      isBotUser(user) && (user.obj('type')?.boolean('has_topics') ?? false);

  /// A bot user object whose `userTypeBot` carries no `has_topics` field
  /// at all — a partial/cached user that predates the bot's topic
  /// capabilities. Distinct from an explicit `false`, which is the server's
  /// authoritative answer that the bot has no topics.
  static bool botUserTopicsAreUnresolved(Map<String, dynamic> user) {
    final type = user.obj('type');
    if (type == null) return false;
    switch (type.type) {
      case 'userTypeBot':
      case 'userTypeRegularBot':
        return type.boolean('has_topics') == null;
    }
    return false;
  }

  static ChatKind chatKind(Map<String, dynamic> chat) {
    final t = chat.obj('type');
    switch (t?.type) {
      case 'chatTypePrivate':
        return ChatKind.privateChat;
      case 'chatTypeSecret':
        return ChatKind.secret;
      case 'chatTypeBasicGroup':
        return ChatKind.group;
      case 'chatTypeSupergroup':
        return (t?.boolean('is_channel') ?? false)
            ? ChatKind.channel
            : ChatKind.group;
      default:
        return ChatKind.unknown;
    }
  }

  /// The visible name of a chat. A private chat whose user has no name left —
  /// a deleted account, like a bot removed through BotFather — shows the
  /// deleted-account label instead of an empty title; the reference client
  /// falls back to HiddenName the same way whenever a dialog's name is empty.
  static String chatTitle(Map<String, dynamic> chat, {String fallback = '—'}) {
    final title = (chat.str('title') ?? '').trim();
    if (title.isNotEmpty) return title;
    final kind = chatKind(chat);
    if (kind == ChatKind.privateChat || kind == ChatKind.secret) {
      return AppStrings.t(AppStringKeys.chatDeletedAccountName);
    }
    return fallback;
  }

  /// A private chat whose user has been deleted (no name comes back): its
  /// avatar shows the deleted-account silhouette and nothing can be sent.
  static bool isDeletedPrivateChat(Map<String, dynamic> chat) {
    final kind = chatKind(chat);
    if (kind != ChatKind.privateChat && kind != ChatKind.secret) return false;
    return (chat.str('title') ?? '').trim().isEmpty;
  }

  static ChatSummary? chat(Map<String, dynamic> chat) {
    final id = chat.int64('id');
    if (id == null) return null;
    final kind = chatKind(chat);
    final isChannel = kind == ChatKind.channel;
    final title = chatTitle(chat);
    final unread = chat.integer('unread_count') ?? 0;

    var lastText = '';
    var lastMessageId = 0;
    var date = 0;
    ChatMessage? lastChatMessage;
    final last = chat.obj('last_message');
    if (last != null) {
      lastMessageId = last.int64('id') ?? 0;
      date = last.integer('date') ?? 0;
      lastChatMessage = message(last, isChannel: isChannel);
      final content = last.obj('content');
      if (content != null) {
        lastText = messageText(content, isChannel: isChannel);
      }
    }

    int order = 0, archiveOrder = 0;
    bool pinned = false;
    final positions = chat.objects('positions');
    if (positions != null) {
      for (final pos in positions) {
        switch (pos.obj('list')?.type) {
          case 'chatListMain':
            order = pos.int64('order') ?? 0;
            pinned = pos.boolean('is_pinned') ?? false;
          case 'chatListArchive':
            archiveOrder = pos.int64('order') ?? 0;
        }
      }
    }

    final notificationSettings = chat.obj('notification_settings');
    final useDefaultMuteFor =
        notificationSettings?.boolean('use_default_mute_for') ?? true;
    final muteForOverride = notificationSettings?.integer('mute_for') ?? 0;
    final muted = useDefaultMuteFor
        ? ScopeNotificationSettings.shared.getMuteForScope(
                ScopeNotificationSettings.shared.scopeTagForKind(
                  chatKind(chat),
                ),
              ) >
              0
        : muteForOverride > 0;

    final type = chat.obj('type');
    return ChatSummary(
      id: id,
      title: title,
      lastMessage: lastText,
      lastMessageId: lastMessageId,
      date: date,
      unreadCount: unread,
      lastReadInboxMessageId: chat.int64('last_read_inbox_message_id') ?? 0,
      unreadMentionCount: chat.integer('unread_mention_count') ?? 0,
      unreadReactionCount: chat.integer('unread_reaction_count') ?? 0,
      unreadPollVoteCount: chat.integer('unread_poll_vote_count') ?? 0,
      order: order,
      isMuted: muted,
      kind: chatKind(chat),
      peerIsDeleted: isDeletedPrivateChat(chat),
      useDefaultMuteFor: useDefaultMuteFor,
      muteForOverride: muteForOverride,
      photo: smallPhoto(chat.obj('photo')),
      isPinned: pinned,
      archiveOrder: archiveOrder,
      isMarkedUnread: chat.boolean('is_marked_as_unread') ?? false,
      draftText: draftText(chat.obj('draft_message')),
      peerUserId: switch (type?.type) {
        'chatTypePrivate' || 'chatTypeSecret' => type?.int64('user_id'),
        _ => null,
      },
      isForum: chat.boolean('view_as_topics') ?? false,
      lastChatMessage: lastChatMessage,
    );
  }

  /// Text of a chat's unsent draft, or '' if none.
  static String draftText(Map<String, dynamic>? draft) {
    if (draft == null) return '';
    final content = draft.obj('content');
    if (content?.type == 'draftMessageContentText') {
      return content?.obj('text')?.str('text') ?? '';
    }
    // Keep old cached fixtures readable during an in-place upgrade. Current
    // TDLib responses always use draftMessageContentText above.
    final legacy = draft.obj('input_message_text');
    if (legacy?.type != 'inputMessageText') return '';
    return legacy?.obj('text')?.str('text') ?? '';
  }

  static ChatMessage? message(
    Map<String, dynamic> message, {
    bool isChannel = false,
  }) {
    final id = message.int64('id');
    if (id == null) return null;
    final chatId = message.int64('chat_id');
    final outgoing = message.boolean('is_outgoing') ?? false;
    final date = message.integer('date') ?? 0;
    final content = MessageSelfDestruct.contentOf(message);
    final selfDestruct = MessageSelfDestruct.parse(message, content);
    final restrictionReason = restrictionReasonFor(message);
    final restrictionReasonCode = restrictionReasonCodeFor(message);
    final isContentRestricted = restrictionReason != null;
    final rawService = isServiceContent(content?.type);
    final service = !isContentRestricted && rawService;
    final isCall = !isContentRestricted && content?.type == 'messageCall';
    final callIsVideo = isCall && (content?.boolean('is_video') ?? false);
    final callDuration = isCall ? (content?.integer('duration') ?? 0) : 0;
    final callDiscardReason = isCall
        ? content?.obj('discard_reason')?.type
        : null;
    final contentText = rawService
        ? serviceText(content, isChannel: isChannel)
        : (content != null
              ? messageContentText(content)
              : AppStrings.t(AppStringKeys.chatSearchMessageResultLabel));
    final text = restrictionReason ?? contentText;

    int? senderId;
    final sender = message.obj('sender_id');
    switch (sender?.type) {
      case 'messageSenderUser':
        senderId = sender?.int64('user_id');
      case 'messageSenderChat':
        senderId = sender?.int64('chat_id');
    }

    final media = selfDestruct == null
        ? mediaAttachment(content)
        : const MediaAttachment();
    final gift = giftAttachment(message, content);
    final gramTransfer = MessageGramTransfer.parse(message, content);

    // 转发: forward_info.origin identifies the original author.
    final forwardInfo = message.obj('forward_info');
    final origin = forwardInfo?.obj('origin');
    final forwardSource = forwardInfo?.obj('source');
    String? fwdName, fwdAuthorSignature;
    int? fwdUserId, fwdChatId, fwdMessageId;
    switch (origin?.type) {
      case 'messageOriginUser':
        fwdUserId = origin?.int64('sender_user_id');
      case 'messageOriginChat':
        fwdChatId = origin?.int64('sender_chat_id');
        fwdAuthorSignature = origin?.str('author_signature');
      case 'messageOriginChannel':
        fwdChatId = origin?.int64('chat_id');
        fwdMessageId = origin?.int64('message_id');
        fwdAuthorSignature = origin?.str('author_signature');
      case 'messageOriginHiddenUser':
        fwdName = origin?.str('sender_name');
    }
    // A few TDLib versions put the navigable source in forward_info.source
    // instead of repeating it in messageOriginChannel. Keep both forms so a
    // forwarded channel post remains actionable across cached message shapes.
    fwdChatId ??=
        forwardSource?.int64('chat_id') ??
        forwardSource?.int64('sender_chat_id');
    fwdMessageId ??= forwardSource?.int64('message_id');
    if (fwdMessageId != null && fwdMessageId <= 0) fwdMessageId = null;

    final rawViaBotUserId = message.int64('via_bot_user_id');
    final viaBotUserId = rawViaBotUserId != null && rawViaBotUserId > 0
        ? rawViaBotUserId
        : null;

    // 引用: reply_to is messageReplyToMessage { chat_id, message_id, … }.
    final replyTo = message.obj('reply_to');
    final replyToMessageId = replyTo?.type == 'messageReplyToMessage'
        ? replyTo?.int64('message_id')
        : null;
    final rawReplyToChatId = replyTo?.type == 'messageReplyToMessage'
        ? replyTo?.int64('chat_id')
        : null;
    final replyToChatId = rawReplyToChatId == null || rawReplyToChatId == 0
        ? null
        : rawReplyToChatId;

    // Which forum topic this message belongs to. TDLib reports it as a
    // MessageTopic: messageTopicForum carries the forum topic id, while
    // messageTopicThread is a non-forum thread this view never sections.
    final topicRef = message.obj('topic_id');
    final forumTopicId = topicRef?.type == 'messageTopicForum'
        ? topicRef?.integer('forum_topic_id')
        : null;

    final parsedEntities = messageTextEntities(content);
    final interactionInfo = message.obj('interaction_info');
    final replyInfo = interactionInfo?.obj('reply_info');
    var contentDisplayText = contentText;
    var contentDisplayEntities = parsedEntities;
    final contentRichBlocks = <RichMessageBlock>[...richMessageBlocks(content)];
    if (content?.type == 'messageRichMessage' && contentRichBlocks.isNotEmpty) {
      contentDisplayText = '';
      contentDisplayEntities = const [];
    }
    if (content?.type != 'messageRichMessage') {
      final extracted = _extractMarkdownTables(
        contentDisplayText,
        contentDisplayEntities,
      );
      contentDisplayText = extracted.text;
      contentDisplayEntities = extracted.entities;
      contentRichBlocks.addAll(extracted.blocks);
    }
    final displayText = isContentRestricted ? text : contentDisplayText;
    final displayEntities = isContentRestricted
        ? const <MessageTextEntity>[]
        : contentDisplayEntities;
    final richBlocks = contentRichBlocks;

    return ChatMessage(
        id: id,
        isOutgoing: outgoing,
        text: displayText,
        date: date,
        chatId: chatId,
        forumTopicId: forumTopicId,
        isService: service,
        isCall: isCall,
        callIsVideo: callIsVideo,
        callDiscardReason: callDiscardReason,
        callDuration: callDuration,
        contentType: isContentRestricted ? 'messageText' : content?.type,
        serviceTitle: content?.type == 'messageChatChangeTitle'
            ? content?.str('title')
            : null,
        restrictionReason: restrictionReason,
        restrictionReasonCode: restrictionReasonCode,
        restrictedContentText: isContentRestricted ? contentDisplayText : null,
        restrictedContentTextEntities: isContentRestricted
            ? contentDisplayEntities
            : const [],
        containsUnreadMention:
            message.boolean('contains_unread_mention') ?? false,
        hasUnreadPollVotes:
            message.boolean('contains_unread_poll_votes') ?? false,
        hasUnreadReactions:
            (message.objects('unread_reactions') ?? const []).isNotEmpty,
        senderId: senderId,
        senderIsChat: sender?.type == 'messageSenderChat',
        senderTitle:
            _cleanString(message.str('sender_tag')) ??
            _cleanString(message.str('author_signature')),
        mediaAlbumId: message.int64('media_album_id') ?? 0,
        image: media.image,
        imageWidth: media.width,
        imageHeight: media.height,
        document: media.document,
        music: media.music,
        animatedSticker: media.animated,
        videoSticker: media.videoSticker,
        video: media.video,
        videoDuration: media.videoDuration,
        videoFileSize: media.videoFileSize,
        hasSpoiler: content?.boolean('has_spoiler') ?? false,
        videoNoteTranscription: selfDestruct == null
            ? videoNoteSpeech(content).$1
            : '',
        videoNoteTranscriptionPending: videoNoteSpeech(content).$2,
        videoNoteTranscriptionError: videoNoteSpeech(content).$3,
        diceEmoji: content?.type == 'messageDice'
            ? content?.str('emoji')
            : null,
        diceValue: content?.type == 'messageDice'
            ? content?.integer('value')
            : null,
        stickerFileId: media.stickerFileId,
        stickerSetId: media.stickerSetId,
        isAnimatedEmoji: media.isAnimatedEmoji,
        location: locationAttachment(content),
        voice: selfDestruct == null ? voiceAttachment(content) : null,
        selfDestruct: selfDestruct,
        isVideoNoteViewed: content?.boolean('is_viewed') ?? true,
        contact: contactAttachment(content),
        poll: pollAttachment(content),
        checklist: checklistAttachment(content),
        widget: widgetAttachment(content),
        story: storyAttachment(content),
        gift: gift,
        gramTransfer: gramTransfer,
        suggestedPostInfo: suggestedPostInfo(
          message.obj('suggested_post_info'),
        ),
        summaryCard: summaryCard(content),
        summaryLanguageCode: message.str('summary_language_code') ?? '',
        replyToMessageId: isContentRestricted ? null : replyToMessageId,
        replyToChatId: isContentRestricted ? null : replyToChatId,
        replyToQuote: isContentRestricted
            ? null
            : textQuote(replyTo?.obj('quote')),
        textQuoteSource: isContentRestricted
            ? null
            : formattedTextForContent(content)?.str('text'),
        textQuoteSourceEntities: isContentRestricted ? null : parsedEntities,
        factCheck: MessageFactCheck.parse(message.obj('fact_check')),
        serviceUserIds: isContentRestricted
            ? const []
            : serviceUserIds(content, senderId),
        appearancePreview: isContentRestricted
            ? null
            : MessageAppearancePreview.fromContent(content),
        communityPreview: isContentRestricted
            ? null
            : MessageCommunityPreview.fromContent(content),
        customEmoji: isContentRestricted
            ? const []
            : customEmojiEntitiesFrom(parsedEntities),
        textEntities: displayEntities,
        linkPreview: linkPreview(content?.obj('link_preview')),
        buttonRows: isContentRestricted
            ? const []
            : inlineButtonRows(message.obj('reply_markup'), content),
        richBlocks: richBlocks,
        richMessageIsFull:
            isContentRestricted ||
            content?.type != 'messageRichMessage' ||
            (content?.obj('message')?.boolean('is_full') ?? false),
        isEdited: (message.integer('edit_date') ?? 0) > 0,
        isSending:
            message.obj('sending_state')?.type == 'messageSendingStatePending',
        isSendFailed:
            message.obj('sending_state')?.type == 'messageSendingStateFailed',
        canRetrySend:
            message.obj('sending_state')?.boolean('can_retry') ?? false,
        viewCount: interactionInfo?.integer('view_count') ?? 0,
        forwardCount: interactionInfo?.integer('forward_count') ?? 0,
        hasCommentThread: !isContentRestricted && replyInfo != null,
        commentCount: isContentRestricted
            ? 0
            : (replyInfo?.integer('reply_count') ??
                  replyInfo?.integer('comment_count') ??
                  0),
        lastCommentMessageId: isContentRestricted
            ? null
            : replyInfo?.int64('last_message_id'),
        commentThreadMetadataKnown: interactionInfo != null,
      )
      ..reactions = reactionsFrom(message)
      ..reactionsCanSeeList = reactionsCanSeeListFrom(message)
      ..forwardOrigin = isContentRestricted ? null : fwdName
      ..forwardAuthorSignature = isContentRestricted ? null : fwdAuthorSignature
      ..forwardFromUserId = isContentRestricted ? null : fwdUserId
      ..forwardFromChatId = isContentRestricted ? null : fwdChatId
      ..forwardFromMessageId = isContentRestricted ? null : fwdMessageId
      ..viaBotUserId = isContentRestricted ? null : viaBotUserId;
  }

  /// Returns the server-provided reason that makes a chat or message
  /// unavailable on this client platform.
  static String? restrictionReasonFor(Map<String, dynamic>? object) =>
      _cleanString(
        object?.obj('restriction_info')?.str('restriction_reason'),
      ) ??
      _cleanString(object?.obj('restriction_info')?.str('text'));

  /// Returns the machine-readable restriction reason such as `porno` or
  /// `terms` when TDLib includes it.
  static String? restrictionReasonCodeFor(Map<String, dynamic>? object) {
    final restrictionInfo = object?.obj('restriction_info');
    return _cleanString(
      restrictionInfo?.str('reason') ??
          restrictionInfo?.str('restriction_reason_code'),
    )?.toLowerCase();
  }

  static bool hasSensitiveRestriction(Map<String, dynamic>? object) =>
      object?.obj('restriction_info')?.boolean('has_sensitive_content') ??
      false;

  static bool isBlockingRestriction(Map<String, dynamic>? object) =>
      restrictionReasonFor(object) != null;

  static bool isPornographicRestriction(Map<String, dynamic>? object) {
    final code = restrictionReasonCodeFor(object);
    final text = restrictionReasonFor(object);
    return isPornographicRestrictionText(code) ||
        isPornographicRestrictionText(text);
  }

  static bool isTermsRestriction(Map<String, dynamic>? object) {
    final code = restrictionReasonCodeFor(object);
    final text = restrictionReasonFor(object);
    if (hasSensitiveRestriction(object) ||
        isPornographicRestrictionText(code) ||
        isPornographicRestrictionText(text)) {
      return false;
    }
    return code == 'terms' || isTelegramTermsRestrictionText(text);
  }

  static bool isPornographicRestrictionText(String? value) {
    final normalized = _normalizedRestrictionText(value);
    return normalized.contains('porn') ||
        normalized.contains('pornographic material');
  }

  static bool isTelegramTermsRestrictionText(String? value) {
    final normalized = _normalizedRestrictionText(value);
    final cannotDisplay =
        normalized.contains("can't be displayed") ||
        normalized.contains("couldn't be displayed") ||
        normalized.contains('cannot be displayed') ||
        normalized.contains('could not be displayed');
    final telegramTerms =
        normalized.contains('terms of service') ||
        normalized.contains('violated telegram');
    return cannotDisplay && telegramTerms;
  }

  static String _normalizedRestrictionText(String? value) =>
      (value ?? '').toLowerCase().replaceAll('’', "'");

  static String? _cleanString(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  static MessageLinkPreview? linkPreview(Map<String, dynamic>? preview) {
    if (preview == null) return null;
    final type = preview.obj('type');
    final media = linkPreviewMedia(type);
    final description = preview.obj('description');
    final link = MessageLinkPreview(
      url: preview.str('url') ?? '',
      displayUrl: preview.str('display_url') ?? '',
      siteName: preview.str('site_name') ?? '',
      title: preview.str('title') ?? '',
      description: description?.str('text') ?? '',
      descriptionEntities: textEntities(description),
      image: media.image,
      imageWidth: media.width,
      imageHeight: media.height,
      video: media.video,
      videoDuration: media.videoDuration,
      showLargeMedia: preview.boolean('show_large_media') ?? false,
      showMediaAboveDescription:
          preview.boolean('show_media_above_description') ?? false,
      showAboveText: preview.boolean('show_above_text') ?? false,
      type: type?.type ?? '',
      instantViewVersion: preview.integer('instant_view_version') ?? 0,
    );
    return link.hasText || link.hasMedia ? link : null;
  }

  static MediaAttachment linkPreviewMedia(Map<String, dynamic>? type) {
    if (type == null) return const MediaAttachment();
    switch (type.type) {
      case 'linkPreviewTypeArticle':
      case 'linkPreviewTypePhoto':
      case 'linkPreviewTypeBackground':
      case 'linkPreviewTypeTheme':
        return photoAttachment(type.obj('photo'));
      case 'linkPreviewTypeVideo':
      case 'linkPreviewTypeEmbeddedVideoPlayer':
      case 'linkPreviewTypeExternalVideo':
        return videoAttachment(type.obj('video'), type);
      case 'linkPreviewTypeAnimation':
      case 'linkPreviewTypeEmbeddedAnimationPlayer':
        return animationAttachment(type.obj('animation'), type);
      case 'linkPreviewTypeAlbum':
        final media = type['media'];
        if (media is List) {
          for (final item in media.whereType<Map<String, dynamic>>()) {
            final attachment = switch (item.type) {
              'linkPreviewAlbumMediaPhoto' => photoAttachment(
                item.obj('photo'),
              ),
              'linkPreviewAlbumMediaVideo' => videoAttachment(
                item.obj('video'),
                item,
              ),
              _ => const MediaAttachment(),
            };
            if (attachment.image != null || attachment.video != null) {
              return attachment;
            }
          }
        }
      case 'linkPreviewTypeDocument':
        final document = type.obj('document');
        return MediaAttachment(
          image: fileRef(document?.obj('thumbnail')?.obj('file')),
        );
      case 'linkPreviewTypeAudio':
      case 'linkPreviewTypeEmbeddedAudioPlayer':
      case 'linkPreviewTypeExternalAudio':
        final audio = type.obj('audio');
        return MediaAttachment(
          image: fileRef(audio?.obj('album_cover_thumbnail')?.obj('file')),
        );
    }
    return const MediaAttachment();
  }

  static MediaAttachment photoAttachment(Map<String, dynamic>? photo) {
    if (photo == null) return const MediaAttachment();
    final mini = decodeMiniThumb(photo.obj('minithumbnail'));
    final sizes = photo.objects('sizes');
    if (sizes == null || sizes.isEmpty) return const MediaAttachment();
    final best = bestPhotoSize(sizes);
    final thumbnail = photoThumbnailSize(sizes, best);
    return MediaAttachment(
      image: fileRef(
        best.obj('photo'),
        miniThumb: mini,
        thumbnail: fileRef(thumbnail?.obj('photo'), miniThumb: mini),
      ),
      width: best.integer('width'),
      height: best.integer('height'),
    );
  }

  static MediaAttachment videoAttachment(
    Map<String, dynamic>? video, [
    Map<String, dynamic>? fallback,
  ]) {
    if (video == null) {
      return MediaAttachment(
        width: fallback?.integer('width'),
        height: fallback?.integer('height'),
        videoDuration: fallback?.integer('duration'),
      );
    }
    final mini = decodeMiniThumb(video.obj('minithumbnail'));
    return MediaAttachment(
      image: fileRef(video.obj('thumbnail')?.obj('file'), miniThumb: mini),
      video: fileRef(
        video.obj('video'),
        fileName: video.str('file_name'),
        mimeType: video.str('mime_type'),
      ),
      videoDuration: video.integer('duration') ?? fallback?.integer('duration'),
      width: video.integer('width') ?? fallback?.integer('width'),
      height: video.integer('height') ?? fallback?.integer('height'),
    );
  }

  static MediaAttachment animationAttachment(
    Map<String, dynamic>? animation, [
    Map<String, dynamic>? fallback,
  ]) {
    if (animation == null) {
      return MediaAttachment(
        width: fallback?.integer('width'),
        height: fallback?.integer('height'),
        videoDuration: fallback?.integer('duration'),
      );
    }
    final mini = decodeMiniThumb(animation.obj('minithumbnail'));
    final thumb =
        fileRef(animation.obj('thumbnail')?.obj('file'), miniThumb: mini) ??
        fileRef(animation.obj('animation'), miniThumb: mini);
    return MediaAttachment(
      image: thumb,
      video: fileRef(animation.obj('animation'), miniThumb: mini),
      videoDuration:
          animation.integer('duration') ?? fallback?.integer('duration'),
      width: animation.integer('width') ?? fallback?.integer('width'),
      height: animation.integer('height') ?? fallback?.integer('height'),
    );
  }

  /// Parses message.interaction_info.reactions into reaction buckets.
  ///
  /// TDLib 1.8.69 reports the last senders per bucket as
  /// `reactionCount.recent_sender_ids` (at most three `MessageSender`s). The
  /// reference client draws their avatars instead of a small count, so each
  /// bucket keeps the ids that belong to its own reaction. Older captures —
  /// and fixtures written against them — still carry the
  /// `messageReactions.recent_reactions` (`messagePeerReaction`) list, which
  /// stays as a per-bucket fallback.
  static List<MessageReaction> reactionsFrom(Map<String, dynamic> message) {
    final reactions = message.obj('interaction_info')?.obj('reactions');
    final list = reactions?.objects('reactions');
    if (list == null) return const [];
    final legacyRecent = reactions?.objects('recent_reactions') ?? const [];

    List<MessageReactor> directReactors(Map<String, dynamic> bucket) {
      final senders = bucket.objects('recent_sender_ids');
      if (senders == null || senders.isEmpty) return const [];
      final out = <MessageReactor>[];
      for (final sender in senders) {
        final senderId = switch (sender.type) {
          'messageSenderUser' => sender.int64('user_id') ?? 0,
          'messageSenderChat' => sender.int64('chat_id') ?? 0,
          _ => 0,
        };
        if (senderId == 0) continue;
        out.add(MessageReactor(senderId: senderId));
      }
      return out;
    }

    List<MessageReactor> legacyReactorsFor(String? emoji, int customEmojiId) {
      final out = <MessageReactor>[];
      for (final entry in legacyRecent) {
        final type = entry.obj('reaction') ?? entry.obj('type');
        final matches = customEmojiId != 0
            ? type?.type == 'reactionTypeCustomEmoji' &&
                  (type?.int64('custom_emoji_id') ?? 0) == customEmojiId
            : type?.type == 'reactionTypeEmoji' && type?.str('emoji') == emoji;
        if (!matches) continue;
        final sender = entry.obj('peer_id') ?? entry.obj('sender_id');
        final senderId = switch (sender?.type) {
          'messageSenderUser' => sender?.int64('user_id') ?? 0,
          'messageSenderChat' => sender?.int64('chat_id') ?? 0,
          _ => 0,
        };
        if (senderId == 0) continue;
        out.add(
          MessageReactor(senderId: senderId, date: entry.integer('date') ?? 0),
        );
      }
      return out;
    }

    return list.map((r) {
      final type = r.obj('type');
      final emoji = type?.type == 'reactionTypeEmoji'
          ? type?.str('emoji')
          : null;
      final customEmojiId = type?.type == 'reactionTypeCustomEmoji'
          ? (type?.int64('custom_emoji_id') ?? 0)
          : 0;
      final direct = directReactors(r);
      return MessageReaction(
        emoji: emoji,
        customEmojiId: customEmojiId,
        isPaid: type?.type == 'reactionTypePaid',
        count: r.integer('total_count') ?? 0,
        chosen: r.boolean('is_chosen') ?? false,
        reactors: direct.isNotEmpty
            ? direct
            : legacyReactorsFor(emoji, customEmojiId),
      );
    }).toList();
  }

  /// TDLib `messageReactions.can_get_added_reactions`: whether this account may
  /// enumerate the reactors of [message]. A channel reports false because its
  /// reactions are anonymous; a message without the flag (Bot API, an older
  /// capture) keeps the list.
  static bool reactionsCanSeeListFrom(Map<String, dynamic> message) =>
      message
          .obj('interaction_info')
          ?.obj('reactions')
          ?.boolean('can_get_added_reactions') ??
      true;

  /// The buttons that belong to the message itself. A keyboard for the
  /// composer is not among them: see `BotKeyboard`.
  static List<List<MessageButton>> inlineButtonRows(
    Map<String, dynamic>? replyMarkup, [
    Map<String, dynamic>? content,
  ]) {
    final rows = replyMarkup?.type == 'replyMarkupInlineKeyboard'
        ? messageButtonRows(replyMarkup)
        : const <List<MessageButton>>[];
    final receiptId = content?.type == 'messageInvoice'
        ? content?.int64('receipt_message_id') ?? 0
        : 0;
    if (receiptId > 0) {
      // Paid: what offered to pay now shows the receipt.
      final receipt = MessageButton(
        text: AppStrings.t(AppStringKeys.paymentReceipt),
        type: 'mithkaReceipt',
        receiptMessageId: receiptId,
      );
      if (rows.isEmpty) {
        return [
          [receipt],
        ];
      }
      return [
        for (final row in rows)
          [for (final button in row) button.isBuy ? receipt : button],
      ];
    }
    if (rows.isNotEmpty || content == null) return rows;
    // Without buttons of the bot's own, a bill or a game still needs the one
    // that pays or starts it.
    return switch (content.type) {
      'messageInvoice' when (content.str('currency') ?? '').isNotEmpty => [
        [
          MessageButton(
            text: AppStrings.t(AppStringKeys.telegramInvoiceCheckoutPayValue1, {
              'value1': formatMinorCurrency(
                content.str('currency')!,
                content.int64('total_amount') ?? 0,
              ),
            }),
            type: 'inlineKeyboardButtonTypeBuy',
          ),
        ],
      ],
      'messageGame' => [
        [
          MessageButton(
            text: AppStrings.t(AppStringKeys.musicPlayerPlay),
            type: 'inlineKeyboardButtonTypeCallbackGame',
          ),
        ],
      ],
      _ => rows,
    };
  }

  static List<List<MessageButton>> messageButtonRows(
    Map<String, dynamic>? replyMarkup,
  ) {
    if (replyMarkup == null) return const [];
    final type = replyMarkup.type;
    if (type != 'replyMarkupInlineKeyboard' &&
        type != 'replyMarkupShowKeyboard') {
      return const [];
    }
    final rows = replyMarkup['rows'];
    if (rows is! List) return const [];
    final out = <List<MessageButton>>[];
    for (final row in rows) {
      if (row is! List) continue;
      final buttons = row
          .whereType<Map<String, dynamic>>()
          .map(
            (button) => _messageButton(
              button,
              isReplyKeyboard: type == 'replyMarkupShowKeyboard',
            ),
          )
          .whereType<MessageButton>()
          .toList();
      if (buttons.isNotEmpty) out.add(buttons);
    }
    return out;
  }

  static MessageButton? _messageButton(
    Map<String, dynamic> button, {
    required bool isReplyKeyboard,
  }) {
    final text = (button.str('text') ?? '').trim();
    if (text.isEmpty) return null;
    final type = button.obj('type');
    final typeName = type?.type ?? '';
    final loginUrl = type?.obj('url');
    final webApp = type?.obj('web_app');
    final copyText = type?.obj('copy_text')?.str('text');
    final switchInlineTarget =
        typeName == 'inlineKeyboardButtonTypeSwitchInline'
        ? _switchInlineTarget(type)
        : null;
    return MessageButton(
      text: text,
      type: typeName,
      url: type?.str('url') ?? loginUrl?.str('url') ?? webApp?.str('url'),
      data: type?.str('data'),
      userId: type?.int64('user_id'),
      copyText: type?.str('text') ?? copyText,
      switchInlineQuery: type?.str('query'),
      switchInlineTarget: switchInlineTarget,
      requestId: type?.integer('id'),
      request: typeName.startsWith('keyboardButtonTypeRequest') ? type : null,
      suggestedName: type?.str('suggested_name'),
      suggestedUsername: type?.str('suggested_username'),
      style: _richButtonStyle(button['style']),
      iconCustomEmojiId: button.int64('icon_custom_emoji_id') ?? 0,
      isReplyKeyboard: isReplyKeyboard,
    );
  }

  static SwitchInlineTarget _switchInlineTarget(Map<String, dynamic>? type) {
    final targetChat = type?.obj('target_chat');
    if (targetChat != null) {
      switch (targetChat.type) {
        case 'targetChatCurrent':
          return const SwitchInlineTarget.currentChat();
        case 'targetChatChosen':
          final types = targetChat.obj('types');
          if (types == null) return const SwitchInlineTarget.chooseChat();
          return SwitchInlineTarget.chooseChat(
            allowUserChats: types.boolean('allow_user_chats') ?? false,
            allowBotChats: types.boolean('allow_bot_chats') ?? false,
            allowGroupChats: types.boolean('allow_group_chats') ?? false,
            allowChannelChats: types.boolean('allow_channel_chats') ?? false,
          );
        case 'targetChatInternalLink':
          final link = targetChat.obj('link');
          if (link != null) return SwitchInlineTarget.internalLink(link);
      }
    }
    if (type?.boolean('in_current_chat') == true) {
      return const SwitchInlineTarget.currentChat();
    }
    return const SwitchInlineTarget.chooseChat();
  }

  /// Extracts textEntityTypeCustomEmoji spans from a formattedText object.
  static List<CustomEmojiEntity> customEmojiEntities(Map<String, dynamic>? ft) {
    return customEmojiEntitiesFrom(textEntities(ft));
  }

  static List<CustomEmojiEntity> customEmojiEntitiesFrom(
    List<MessageTextEntity> entities,
  ) {
    return entities
        .where((e) => e.customEmojiId != null)
        .map((e) => CustomEmojiEntity(e.offset, e.length, e.customEmojiId!))
        .toList();
  }

  static List<CustomEmojiEntity> customEmojiEntitiesForContent(
    Map<String, dynamic>? content,
  ) {
    return customEmojiEntitiesFrom(messageTextEntities(content));
  }

  static Map<String, dynamic>? formattedTextForContent(
    Map<String, dynamic>? content,
  ) {
    if (content == null) return null;
    if (content.type == 'messageText') return content.obj('text');

    // TDLib uses the same formattedText `caption` field for every captionable
    // attachment. Read it structurally instead of maintaining a media-type
    // allowlist, so a newly introduced attachment type cannot regress into
    // rendering its preview label as a caption.
    return content.obj('caption');
  }

  static List<MessageTextEntity> messageTextEntities(
    Map<String, dynamic>? content,
  ) {
    if (content == null) return const [];
    if (content.type == 'messageRichMessage') {
      return _richMessageText(content.obj('message'))?.entities ?? const [];
    }
    return textEntities(formattedTextForContent(content));
  }

  static MessageTextQuote? textQuote(Map<String, dynamic>? quote) {
    final formatted = quote?.obj('text');
    final text = formatted?.str('text');
    if (text == null || text.isEmpty) return null;
    return MessageTextQuote(
      text: text,
      position: quote?.integer('position') ?? 0,
      entities: textEntities(formatted),
      isManual: quote?.boolean('is_manual') ?? true,
    );
  }

  static List<MessageTextEntity> textEntities(Map<String, dynamic>? ft) {
    final raw = ft?.objects('entities');
    if (raw == null) return const [];
    final out = <MessageTextEntity>[];
    for (final e in raw) {
      final type = e.obj('type');
      final typeName = type?.type;
      final offset = e.integer('offset');
      final length = e.integer('length');
      if (typeName == null || offset == null || length == null || length <= 0) {
        continue;
      }
      out.add(
        MessageTextEntity(
          offset: offset,
          length: length,
          type: typeName,
          url: type?.str('url'),
          userId: type?.int64('user_id'),
          customEmojiId: type?.int64('custom_emoji_id'),
          language: type?.str('language'),
          typeData: Map<String, dynamic>.of(type ?? const {}),
        ),
      );
    }
    return out;
  }

  static String richTextText(Map<String, dynamic>? value) {
    return _richText(value).text;
  }

  static List<MessageTextEntity> richTextEntities(Map<String, dynamic>? value) {
    return _richText(value).entities;
  }

  static List<RichMessageBlock> richMessageBlocks(
    Map<String, dynamic>? content,
  ) {
    if (content?.type != 'messageRichMessage') return const [];
    final blocks = content?.obj('message')?.objects('blocks');
    if (blocks == null || blocks.isEmpty) return const [];
    final out = <RichMessageBlock>[];
    for (final block in blocks) {
      _appendRichBlocks(out, block);
    }
    return out;
  }

  static void _appendRichBlocks(
    List<RichMessageBlock> out,
    Map<String, dynamic> block,
  ) {
    final parsed = _parseRichBlock(block);
    if (parsed != null) out.add(parsed);
  }

  static String? _richBlockType(Map<String, dynamic> block) {
    final tdType = block.type;
    if (tdType != null && tdType.isNotEmpty) return tdType;
    final rawType = block['type'];
    if (rawType is! String) return null;
    return switch (rawType) {
      'paragraph' => 'pageBlockParagraph',
      'heading' || 'section_heading' => 'pageBlockSectionHeading',
      'pre' || 'preformatted' => 'pageBlockPreformatted',
      'footer' => 'pageBlockFooter',
      'thinking' => 'pageBlockThinking',
      'divider' => 'pageBlockDivider',
      'anchor' => 'pageBlockAnchor',
      'button_row' || 'buttons' => 'pageBlockButtonRow',
      'list' => 'pageBlockList',
      'blockquote' || 'block_quote' => 'pageBlockBlockQuote',
      'expandable_blockquote' ||
      'expandable_block_quote' => 'pageBlockExpandableBlockQuote',
      'pullquote' || 'pull_quote' => 'pageBlockPullQuote',
      'table' => 'pageBlockTable',
      'mathematical_expression' => 'pageBlockMathematicalExpression',
      'photo' => 'pageBlockPhoto',
      'video' => 'pageBlockVideo',
      'animation' => 'pageBlockAnimation',
      'audio' => 'pageBlockAudio',
      'document' => 'pageBlockDocument',
      'voice_note' => 'pageBlockVoiceNote',
      'map' => 'pageBlockMap',
      'collage' => 'pageBlockCollage',
      'slideshow' => 'pageBlockSlideshow',
      'details' => 'pageBlockDetails',
      'cover' => 'pageBlockCover',
      _ => rawType,
    };
  }

  static MessageButton? _richMessageButton(Map<String, dynamic> source) {
    final nested = source.obj('button');
    final button = nested ?? source;
    final label = _richText(button['text']).text.trim();
    if (label.isEmpty) return null;

    final rawAction = button['type'];
    final action = rawAction is Map<String, dynamic>
        ? rawAction
        : const <String, dynamic>{};
    final webApp = button.obj('web_app') ?? action.obj('web_app');
    final copyText = button.obj('copy_text') ?? action.obj('copy_text');
    final actionType =
        action.type ??
        switch (button) {
          {'url': final Object? url} when '$url'.isNotEmpty =>
            'inlineKeyboardButtonTypeUrl',
          {'web_app': final Object? webApp} when webApp != null =>
            'inlineKeyboardButtonTypeWebApp',
          {'callback_data': final Object? data} when data != null =>
            'inlineKeyboardButtonTypeCallback',
          {'copy_text': final Object? copy} when copy != null =>
            'inlineKeyboardButtonTypeCopyText',
          {'switch_inline_query_current_chat': final Object? query}
              when query != null =>
            'inlineKeyboardButtonTypeSwitchInline',
          {'switch_inline_query': final Object? query} when query != null =>
            'inlineKeyboardButtonTypeSwitchInline',
          {'switch_inline_query_chosen_chat': final Object? chosen}
              when chosen != null =>
            'inlineKeyboardButtonTypeSwitchInline',
          _ => '',
        };
    final chosenChat =
        button.obj('switch_inline_query_chosen_chat') ??
        action.obj('switch_inline_query_chosen_chat');
    final switchInlineTarget =
        actionType == 'inlineKeyboardButtonTypeSwitchInline'
        ? action.obj('target_chat') != null ||
                  action.containsKey('in_current_chat')
              ? _switchInlineTarget(action)
              : button.containsKey('switch_inline_query_current_chat')
              ? const SwitchInlineTarget.currentChat()
              : chosenChat != null
              ? SwitchInlineTarget.chooseChat(
                  allowUserChats:
                      chosenChat.boolean('allow_user_chats') ?? false,
                  allowBotChats: chosenChat.boolean('allow_bot_chats') ?? false,
                  allowGroupChats:
                      chosenChat.boolean('allow_group_chats') ?? false,
                  allowChannelChats:
                      chosenChat.boolean('allow_channel_chats') ?? false,
                )
              : const SwitchInlineTarget.chooseChat()
        : null;
    return MessageButton(
      text: label,
      type: actionType,
      url: action.str('url') ?? button.str('url') ?? webApp?.str('url'),
      data: action.str('data') ?? button.str('callback_data'),
      userId: action.int64('user_id'),
      copyText:
          action.str('text') ??
          copyText?.str('text') ??
          button.str('copy_text'),
      switchInlineQuery:
          action.str('query') ??
          button.str('switch_inline_query_current_chat') ??
          button.str('switch_inline_query') ??
          chosenChat?.str('query'),
      switchInlineTarget: switchInlineTarget,
      style: _richButtonStyle(button['style']),
      iconCustomEmojiId: button.int64('icon_custom_emoji_id') ?? 0,
    );
  }

  static MessageButtonStyle _richButtonStyle(Object? value) {
    final type = value is Map<String, dynamic> ? value.type : value;
    return switch (type) {
      'buttonStylePrimary' || 'primary' => MessageButtonStyle.primary,
      'buttonStyleDanger' || 'danger' => MessageButtonStyle.danger,
      'buttonStyleSuccess' || 'success' => MessageButtonStyle.success,
      _ => MessageButtonStyle.standard,
    };
  }

  /// A missing `align` is Telegram's FILL: the row stretches its buttons
  /// across the message width (pageBlockButtonRow's flagless default). Only
  /// an explicit left/center/right keeps content-sized buttons.
  static String _richHorizontalAlignment(Object? value) {
    if (value == null) return 'fill';
    final type = value is Map<String, dynamic> ? value.type : value;
    if (type == null || '$type'.isEmpty) return 'fill';
    if (type == 'center' || '$type'.toLowerCase().contains('center')) {
      return 'center';
    }
    if (type == 'right' || '$type'.toLowerCase().contains('right')) {
      return 'right';
    }
    return 'left';
  }

  static RichMessageBlock? _parseRichBlock(Map<String, dynamic> block) {
    switch (_richBlockType(block)) {
      case 'pageBlockParagraph':
      case 'RichBlockParagraph':
        final text = _richBlockText(block['text']);
        return RichMessageBlock.text(
          kind: RichMessageBlockKind.paragraph,
          text: text.text,
          entities: text.entities,
        );
      case 'pageBlockSectionHeading':
      case 'RichBlockSectionHeading':
        final text = _richBlockText(block['text']);
        return RichMessageBlock.text(
          kind: RichMessageBlockKind.heading,
          text: text.text,
          entities: text.entities,
          size: (block.integer('size') ?? 1).clamp(1, 6),
        );
      case 'pageBlockPreformatted':
      case 'RichBlockPreformatted':
        final text = _richBlockText(block['text']);
        return RichMessageBlock.text(
          kind: RichMessageBlockKind.preformatted,
          text: text.text,
          entities: text.entities,
          language: block.str('language') ?? '',
        );
      case 'pageBlockFooter':
      case 'RichBlockFooter':
        final text = _richBlockText(block['footer'] ?? block['text']);
        return RichMessageBlock.text(
          kind: RichMessageBlockKind.footer,
          text: text.text,
          entities: text.entities,
        );
      case 'pageBlockThinking':
      case 'RichBlockThinking':
        final text = _richBlockText(block['text']);
        return RichMessageBlock.text(
          kind: RichMessageBlockKind.thinking,
          text: text.text,
          entities: text.entities,
        );
      case 'pageBlockDivider':
      case 'RichBlockDivider':
        return const RichMessageBlock.container(
          kind: RichMessageBlockKind.divider,
        );
      case 'pageBlockAnchor':
      case 'RichBlockAnchor':
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.anchor,
          name: block.str('name') ?? '',
        );
      case 'pageBlockButtonRow':
      case 'RichBlockButtonRow':
        final buttons = (block.objects('buttons') ?? const [])
            .map(_richMessageButton)
            .whereType<MessageButton>()
            .toList(growable: false);
        if (buttons.isEmpty) return null;
        return RichMessageBlock.buttonRow(
          buttons,
          horizontalAlignment: _richHorizontalAlignment(block['align']),
        );
      case 'pageBlockList':
      case 'RichBlockList':
        final items = <RichMessageListItem>[];
        for (final item
            in block.objects('items') ?? const <Map<String, dynamic>>[]) {
          items.add(
            RichMessageListItem(
              blocks: _parseRichChildren(item.objects('blocks')),
              label: item.str('label') ?? '',
              hasCheckbox: item.boolean('has_checkbox') ?? false,
              isChecked: item.boolean('is_checked') ?? false,
              value: item.integer('value') ?? 0,
              numberingType: item.str('type') ?? '',
            ),
          );
        }
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.list,
          listItems: items,
        );
      case 'pageBlockBlockQuote':
      case 'RichBlockBlockQuotation':
      // An expandable quote is the same quote with its body folded; text
      // quotes fold here already, so the two render alike.
      case 'pageBlockExpandableBlockQuote':
      case 'RichBlockExpandableBlockQuotation':
        final credit = _richBlockText(block['credit']);
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.blockQuote,
          children: _parseRichChildren(block.objects('blocks')),
          caption: credit.text,
          captionEntities: credit.entities,
        );
      case 'pageBlockPullQuote':
      case 'RichBlockPullQuotation':
        final text = _richBlockText(block['text']);
        final credit = _richBlockText(block['credit']);
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.pullQuote,
          text: text.text,
          textEntities: text.entities,
          caption: credit.text,
          captionEntities: credit.entities,
        );
      case 'pageBlockTable':
      case 'RichBlockTable':
        final rows = _richTableRows(block['cells'] ?? block['rows']);
        if (rows.isEmpty) return null;
        final caption = _richBlockCaption(block['caption']);
        return RichMessageBlock.captionedTable(
          tableRows: rows,
          caption: caption.text,
          captionEntities: caption.entities,
          isBordered:
              block.boolean('is_bordered') ??
              block.boolean('isBordered') ??
              block.boolean('bordered') ??
              false,
          isStriped:
              block.boolean('is_striped') ??
              block.boolean('isStriped') ??
              block.boolean('striped') ??
              false,
        );
      case 'pageBlockMathematicalExpression':
      case 'RichBlockMathematicalExpression':
        final expression =
            block.str('expression') ??
            block.str('formula') ??
            block.str('source') ??
            '';
        return expression.trim().isEmpty
            ? null
            : RichMessageBlock.math(expression);
      case 'pageBlockPhoto':
      case 'RichBlockPhoto':
        return _richMediaBlock(block, RichMessageBlockKind.photo, {
          '@type': 'messagePhoto',
          'photo': block['photo'],
        });
      case 'pageBlockVideo':
      case 'RichBlockVideo':
        return _richMediaBlock(block, RichMessageBlockKind.video, {
          '@type': 'messageVideo',
          'video': block['video'],
        });
      case 'pageBlockAnimation':
      case 'RichBlockAnimation':
        return _richMediaBlock(block, RichMessageBlockKind.animation, {
          '@type': 'messageAnimation',
          'animation': block['animation'],
        });
      case 'pageBlockAudio':
      case 'RichBlockAudio':
        return _richMediaBlock(block, RichMessageBlockKind.audio, {
          '@type': 'messageAudio',
          'audio': block['audio'],
        });
      case 'pageBlockDocument':
      case 'RichBlockDocument':
        // Files attached to a rich post arrive as document blocks. Without
        // this case they were dropped and the post showed no files at all.
        final caption = _richBlockCaption(block['caption']);
        return RichMessageBlock.media(
          kind: RichMessageBlockKind.document,
          document: mediaAttachment({
            '@type': 'messageDocument',
            'document': block['document'],
          }).document,
          caption: caption.text,
          captionEntities: caption.entities,
        );
      case 'pageBlockVoiceNote':
      case 'RichBlockVoiceNote':
        final caption = _richBlockCaption(block['caption']);
        final voice = voiceAttachment({
          '@type': 'messageVoiceNote',
          'voice_note': block['voice_note'] ?? block['voice'],
        });
        return RichMessageBlock.media(
          kind: RichMessageBlockKind.voiceNote,
          voice: voice,
          caption: caption.text,
          captionEntities: caption.entities,
        );
      case 'pageBlockMap':
      case 'richBlockMap':
      case 'RichBlockMap':
      case 'map':
        final location = block.obj('location');
        final latitude =
            location?.dbl('latitude') ??
            location?.dbl('lat') ??
            block.dbl('latitude') ??
            block.dbl('lat');
        final longitude =
            location?.dbl('longitude') ??
            location?.dbl('long') ??
            location?.dbl('lon') ??
            block.dbl('longitude') ??
            block.dbl('long') ??
            block.dbl('lon');
        if (latitude == null || longitude == null) return null;
        final caption = _richBlockCaption(block['caption']);
        return RichMessageBlock.map(
          mapLocation: MessageLocation(
            latitude: latitude,
            longitude: longitude,
            title: caption.text.isEmpty ? null : caption.text,
          ),
          mapZoom: (block.integer('zoom') ?? 16).clamp(0, 24),
          mapWidth: (block.integer('width') ?? 220).clamp(1, 10000),
          mapHeight: (block.integer('height') ?? 120).clamp(1, 10000),
          caption: caption.text,
          captionEntities: caption.entities,
        );
      case 'pageBlockCollage':
      case 'RichBlockCollage':
        final caption = _richBlockCaption(block['caption']);
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.collage,
          children: _parseRichChildren(block.objects('blocks')),
          caption: caption.text,
          captionEntities: caption.entities,
        );
      case 'pageBlockSlideshow':
      case 'RichBlockSlideshow':
        final caption = _richBlockCaption(block['caption']);
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.slideshow,
          children: _parseRichChildren(block.objects('blocks')),
          caption: caption.text,
          captionEntities: caption.entities,
        );
      case 'pageBlockDetails':
      case 'RichBlockDetails':
        final header = _richBlockText(block['header'] ?? block['summary']);
        return RichMessageBlock.container(
          kind: RichMessageBlockKind.details,
          text: header.text,
          textEntities: header.entities,
          children: _parseRichChildren(block.objects('blocks')),
          isOpen: block.boolean('is_open') ?? block.boolean('isOpen') ?? false,
        );
      case 'pageBlockCover':
      case 'RichBlockCover':
        final cover = block.obj('cover');
        return cover == null ? null : _parseRichBlock(cover);
    }
    return null;
  }

  static List<RichMessageBlock> _parseRichChildren(
    List<Map<String, dynamic>>? blocks,
  ) {
    if (blocks == null) return const [];
    return blocks.map(_parseRichBlock).whereType<RichMessageBlock>().toList();
  }

  static _ParsedMarkdownText _richBlockText(Object? value) {
    if (value == null) return const _ParsedMarkdownText('', []);
    return _richText(value);
  }

  static RichMessageBlock _richMediaBlock(
    Map<String, dynamic> block,
    RichMessageBlockKind kind,
    Map<String, dynamic> content,
  ) {
    final media = mediaAttachment(content);
    final caption = _richBlockCaption(block['caption']);
    return RichMessageBlock.media(
      kind: kind,
      image: media.image,
      imageWidth: media.width,
      imageHeight: media.height,
      video: media.video,
      videoDuration: media.videoDuration ?? 0,
      music: media.music,
      hasSpoiler: block.boolean('has_spoiler') ?? false,
      caption: caption.text,
      captionEntities: caption.entities,
    );
  }

  static _ParsedMarkdownText _richBlockCaption(Object? caption) {
    if (caption == null) return const _ParsedMarkdownText('', []);
    if (caption is! Map<String, dynamic>) return _richText(caption);
    final builder = _RichTextBuilder();
    _appendRichText(builder, caption.obj('text') ?? caption);
    _appendCredit(builder, caption.obj('credit'));
    final text = builder.buffer.toString();
    if (text.trim().isEmpty) return const _ParsedMarkdownText('', []);
    return _ParsedMarkdownText(text, builder.entities);
  }

  static List<List<RichMessageTableCell>> _richTableRows(Object? rows) {
    if (rows is! List) return const [];
    final out = <List<RichMessageTableCell>>[];
    for (final rawRow in rows) {
      final rawCells = rawRow is Map<String, dynamic>
          ? (rawRow['cells'] as Object?)
          : rawRow;
      if (rawCells is! List) continue;
      final row = <RichMessageTableCell>[];
      for (final rawCell in rawCells) {
        if (rawCell is! Map<String, dynamic>) continue;
        final parsed = _richText(rawCell['text'] ?? rawCell['content']);
        row.add(
          RichMessageTableCell(
            text: parsed.text,
            entities: parsed.entities,
            isHeader:
                rawCell.boolean('is_header') ??
                rawCell.boolean('isHeader') ??
                false,
            horizontalAlignment: _richTableHorizontalAlignment(rawCell),
            verticalAlignment: _richTableVerticalAlignment(rawCell),
          ),
        );
      }
      if (row.isNotEmpty) out.add(row);
    }
    return out;
  }

  static String _richTableHorizontalAlignment(Map<String, dynamic> cell) {
    final raw = cell['align'];
    if (raw is String && const {'left', 'center', 'right'}.contains(raw)) {
      return raw;
    }
    final type = raw is Map<String, dynamic> ? (raw.type ?? '') : '';
    if (type.toLowerCase().contains('center')) return 'center';
    if (type.toLowerCase().contains('right')) return 'right';
    return 'left';
  }

  static String _richTableVerticalAlignment(Map<String, dynamic> cell) {
    final raw = cell['valign'];
    if (raw is String && const {'top', 'middle', 'bottom'}.contains(raw)) {
      return raw;
    }
    final type = raw is Map<String, dynamic> ? (raw.type ?? '') : '';
    if (type.toLowerCase().contains('middle')) return 'middle';
    if (type.toLowerCase().contains('bottom')) return 'bottom';
    return 'top';
  }

  static ({
    String text,
    List<MessageTextEntity> entities,
    List<RichMessageBlock> blocks,
  })
  _extractMarkdownTables(String text, List<MessageTextEntity> entities) {
    final lines = text.split('\n');
    final starts = <int>[];
    var offset = 0;
    for (final line in lines) {
      starts.add(offset);
      offset += line.length + 1;
    }
    final removals = <({int start, int end})>[];
    final blocks = <RichMessageBlock>[];
    var i = 0;
    while (i < lines.length - 1) {
      if (!_looksLikeMarkdownTableRow(lines[i]) ||
          !_looksLikeMarkdownSeparatorRow(lines[i + 1])) {
        i++;
        continue;
      }
      final rows = <List<RichMessageTableCell>>[
        _markdownTableCells(lines[i], isHeader: true),
      ];
      var endLine = i + 2;
      while (endLine < lines.length &&
          _looksLikeMarkdownTableRow(lines[endLine])) {
        rows.add(_markdownTableCells(lines[endLine]));
        endLine++;
      }
      if (rows.length > 1) {
        blocks.add(RichMessageBlock.table(rows));
        if (endLine < lines.length && lines[endLine].trim().isEmpty) {
          endLine++;
        }
        final start = starts[i];
        final end = endLine >= lines.length ? text.length : starts[endLine];
        removals.add((start: start, end: end));
        i = endLine;
      } else {
        i++;
      }
    }
    if (removals.isEmpty) {
      return (text: text, entities: entities, blocks: const []);
    }
    final buffer = StringBuffer();
    var cursor = 0;
    for (final removal in removals) {
      buffer.write(text.substring(cursor, removal.start));
      cursor = removal.end;
    }
    buffer.write(text.substring(cursor));
    final stripped = buffer.toString().trimRight();
    final adjusted = <MessageTextEntity>[];
    for (final entity in entities) {
      var removedBefore = 0;
      var overlaps = false;
      for (final removal in removals) {
        if (entity.end <= removal.start) continue;
        if (entity.offset >= removal.end) {
          removedBefore += removal.end - removal.start;
          continue;
        }
        overlaps = true;
        break;
      }
      if (overlaps) continue;
      adjusted.add(
        MessageTextEntity(
          offset: entity.offset - removedBefore,
          length: entity.length,
          type: entity.type,
          url: entity.url,
          userId: entity.userId,
          customEmojiId: entity.customEmojiId,
          language: entity.language,
          button: entity.button,
          typeData: entity.typeData,
        ),
      );
    }
    return (text: stripped, entities: adjusted, blocks: blocks);
  }

  static bool _looksLikeMarkdownTableRow(String line) {
    final trimmed = line.trim();
    return trimmed.startsWith('|') &&
        trimmed.endsWith('|') &&
        _splitMarkdownTableRow(trimmed).length >= 2;
  }

  static final _markdownSeparatorCell = RegExp(r'^:?-{3,}:?$');

  static bool _looksLikeMarkdownSeparatorRow(String line) {
    final cells = _splitMarkdownTableRow(line);
    if (cells.length < 2) return false;
    return cells.every((cell) => _markdownSeparatorCell.hasMatch(cell.trim()));
  }

  static List<RichMessageTableCell> _markdownTableCells(
    String line, {
    bool isHeader = false,
  }) {
    return _splitMarkdownTableRow(line)
        .map(
          (cell) => RichMessageTableCell(
            text: cell.replaceAll(r'\|', '|').trim(),
            isHeader: isHeader,
          ),
        )
        .toList();
  }

  static List<String> _splitMarkdownTableRow(String line) {
    final trimmed = line.trim();
    final start = trimmed.startsWith('|') ? 1 : 0;
    final end = trimmed.endsWith('|') ? trimmed.length - 1 : trimmed.length;
    if (end <= start) return const [];
    final content = trimmed.substring(start, end);
    final cells = <String>[];
    final buffer = StringBuffer();
    var escaped = false;
    for (final codeUnit in content.codeUnits) {
      final char = String.fromCharCode(codeUnit);
      if (escaped) {
        buffer.write(char);
        escaped = false;
      } else if (char == '\\') {
        buffer.write(char);
        escaped = true;
      } else if (char == '|') {
        cells.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    cells.add(buffer.toString());
    return cells;
  }

  static _ParsedMarkdownText _richText(Object? value) {
    final builder = _RichTextBuilder();
    _appendRichText(builder, value);
    return _ParsedMarkdownText(builder.buffer.toString(), builder.entities);
  }

  static void _appendRichText(_RichTextBuilder builder, Object? value) {
    if (value == null) return;
    if (value is String) {
      builder.write(value);
      return;
    }
    if (value is List) {
      for (final item in value) {
        _appendRichText(builder, item);
      }
      return;
    }
    if (value is! Map<String, dynamic>) return;

    final type = _richTextType(value);
    final normalizedType = _normalizedRichTextType(type);
    switch (type) {
      case 'textEmpty':
      case 'richTextAnchor':
      case 'RichTextAnchor':
      case 'textAnchor':
        return;
      case 'richTextPlain':
      case 'RichTextPlain':
      case 'textPlain':
        builder.write(value.str('text') ?? '');
        return;
      case 'richTexts':
      case 'RichTexts':
      case 'RichText':
      case 'textConcat':
        for (final item
            in value.objects('texts') ?? const <Map<String, dynamic>>[]) {
          _appendRichText(builder, item);
        }
        return;
      case 'richTextCustomEmoji':
      case 'RichTextCustomEmoji':
        final alt =
            value.str('alternative_text') ??
            value.str('text') ??
            value.str('emoji') ??
            '';
        if (alt.isEmpty) return;
        final start = builder.length;
        builder.write(alt);
        builder.entity(
          start,
          'textEntityTypeCustomEmoji',
          customEmojiId: value.int64('custom_emoji_id'),
        );
        return;
      case 'richTextIcon':
      case 'RichTextIcon':
      case 'textImage':
        builder.write(AppStrings.t(AppStringKeys.composerImagePreview));
        return;
      case 'richTextMathematicalExpression':
      case 'RichTextMathematicalExpression':
        final expression =
            value.str('expression') ??
            value.str('formula') ??
            value.str('source') ??
            '';
        final start = builder.length;
        builder.write(expression);
        builder.entity(start, 'textEntityTypeMathematicalExpression');
        return;
      case 'richTextButton':
      case 'RichTextButton':
        final buttonSource = value.obj('button') ?? value;
        final button = _richMessageButton(buttonSource);
        if (button == null) return;
        final start = builder.length;
        builder.write('\uFFFC');
        builder.entity(start, 'textEntityTypeButton', button: button);
        return;
    }

    final child = value['text'];
    final start = builder.length;
    if (child != null) {
      _appendRichText(builder, child);
    } else {
      builder.write(_richTextFallbackText(normalizedType, value));
    }
    final entityType = _richTextEntityType(type);
    if (entityType == null) return;
    builder.entity(
      start,
      entityType,
      url: _richTextEntityUrl(type, value),
      userId: _richTextUserId(value),
      typeData: _richTextEntityTypeData(entityType, value),
    );
  }

  static String? _richTextType(Map<String, dynamic> value) {
    final tdType = value.type;
    if (tdType != null && tdType.isNotEmpty) return tdType;
    final rawType = value['type'];
    if (rawType is! String) return null;
    return switch (rawType) {
      'empty' => 'textEmpty',
      'plain' => 'richTextPlain',
      'concat' => 'richTexts',
      'bold' => 'richTextBold',
      'italic' => 'richTextItalic',
      'underline' => 'richTextUnderline',
      'strikethrough' => 'richTextStrikethrough',
      'spoiler' => 'richTextSpoiler',
      'date_time' => 'richTextDateTime',
      'text_mention' => 'richTextMentionName',
      'code' => 'richTextFixed',
      'url' => 'richTextUrl',
      'email_address' => 'richTextEmailAddress',
      'phone_number' => 'richTextPhoneNumber',
      'bank_card_number' => 'richTextBankCardNumber',
      'mention' => 'richTextMention',
      'hashtag' => 'richTextHashtag',
      'cashtag' => 'richTextCashtag',
      'bot_command' => 'richTextBotCommand',
      'marked' => 'richTextMarked',
      'subscript' => 'richTextSubscript',
      'superscript' => 'richTextSuperscript',
      'anchor' => 'richTextAnchor',
      'anchor_link' => 'richTextAnchorLink',
      'reference' => 'richTextReference',
      'reference_link' => 'richTextReferenceLink',
      'custom_emoji' => 'richTextCustomEmoji',
      'mathematical_expression' => 'richTextMathematicalExpression',
      'button' => 'richTextButton',
      _ => rawType,
    };
  }

  static Map<String, dynamic> _richTextEntityTypeData(
    String entityType,
    Map<String, dynamic> value,
  ) {
    if (entityType != 'textEntityTypeDateTime') return const {};
    final unixTime = value.integer('unix_time');
    final formattingType = value.obj('formatting_type');
    final copiedFormattingType = formattingType == null
        ? null
        : Map<String, dynamic>.of(formattingType);
    return {'unix_time': ?unixTime, 'formatting_type': ?copiedFormattingType};
  }

  static String _normalizedRichTextType(String? type) {
    if (type == null || type.isEmpty) return '';
    if (type.startsWith('RichText')) {
      return 'richText${type.substring('RichText'.length)}';
    }
    return type;
  }

  static String _richTextFallbackText(
    String normalizedType,
    Map<String, dynamic> value,
  ) {
    final direct = value.str('text') ?? value.str('alternative_text');
    if (direct != null) return direct;
    switch (normalizedType) {
      case 'richTextDateTime':
        return value.str('time_text') ??
            value.str('datetime') ??
            value.str('format') ??
            '';
      case 'richTextEmailAddress':
        return value.str('email_address') ?? '';
      case 'richTextPhoneNumber':
        return value.str('phone_number') ?? '';
      case 'richTextBankCardNumber':
        return value.str('bank_card_number') ?? value.str('number') ?? '';
      case 'richTextMention':
        final username = value.str('username');
        return username == null || username.isEmpty ? '' : '@$username';
      case 'richTextHashtag':
        final hashtag = value.str('hashtag');
        return hashtag == null || hashtag.isEmpty ? '' : '#$hashtag';
      case 'richTextCashtag':
        final cashtag = value.str('cashtag');
        return cashtag == null || cashtag.isEmpty ? '' : '\$$cashtag';
      case 'richTextBotCommand':
        final command = value.str('bot_command') ?? value.str('command');
        return command == null || command.isEmpty ? '' : '/$command';
      case 'richTextAnchorLink':
      case 'richTextReferenceLink':
        return value.str('name') ?? value.str('url') ?? '';
      case 'richTextReference':
        return value.str('name') ?? '';
      default:
        return '';
    }
  }

  static int? _richTextUserId(Map<String, dynamic> value) {
    return value.int64('user_id') ??
        value.obj('user')?.int64('id') ??
        value.obj('text_mention')?.int64('user_id') ??
        value.obj('text_mention')?.obj('user')?.int64('id');
  }

  static String? _richTextEntityType(String? type) {
    switch (_normalizedRichTextType(type)) {
      case 'richTextBold':
      case 'textBold':
        return 'textEntityTypeBold';
      case 'richTextItalic':
      case 'textItalic':
        return 'textEntityTypeItalic';
      case 'richTextUnderline':
      case 'textUnderline':
        return 'textEntityTypeUnderline';
      case 'richTextStrikethrough':
      case 'textStrike':
        return 'textEntityTypeStrikethrough';
      case 'richTextSpoiler':
        return 'textEntityTypeSpoiler';
      case 'richTextCode':
      case 'richTextFixed':
      case 'textFixed':
        return 'textEntityTypeCode';
      case 'richTextTextMention':
      case 'richTextMentionName':
        return 'textEntityTypeMentionName';
      case 'richTextUrl':
      case 'textUrl':
      case 'richTextReferenceLink':
      case 'richTextAnchorLink':
        return 'textEntityTypeTextUrl';
      case 'richTextMention':
        return 'textEntityTypeTextUrl';
      case 'richTextEmailAddress':
      case 'textEmail':
        return 'textEntityTypeEmailAddress';
      case 'richTextPhoneNumber':
      case 'textPhone':
        return 'textEntityTypePhoneNumber';
      case 'richTextHashtag':
        return 'textEntityTypeHashtag';
      case 'richTextCashtag':
        return 'textEntityTypeCashtag';
      case 'richTextBotCommand':
        return 'textEntityTypeBotCommand';
      case 'richTextBankCardNumber':
        return 'textEntityTypeBankCardNumber';
      case 'richTextMarked':
      case 'textMarked':
        return 'textEntityTypeMarked';
      case 'richTextSubscript':
      case 'textSubscript':
        return 'textEntityTypeSubscript';
      case 'richTextSuperscript':
      case 'textSuperscript':
        return 'textEntityTypeSuperscript';
      case 'richTextDateTime':
        return 'textEntityTypeDateTime';
      default:
        return null;
    }
  }

  static String? _richTextEntityUrl(String? type, Map<String, dynamic> value) {
    switch (_normalizedRichTextType(type)) {
      case 'richTextUrl':
      case 'textUrl':
      case 'richTextReferenceLink':
      case 'richTextAnchorLink':
        final url = value.str('url') ?? value.str('href');
        if (url != null && url.isNotEmpty) return url;
        final name =
            value.str('anchor_name') ??
            value.str('reference_name') ??
            value.str('name');
        return name == null || name.isEmpty ? null : '#$name';
      case 'richTextMention':
        final username = value.str('username');
        return username == null || username.isEmpty
            ? null
            : 'https://t.me/$username';
      default:
        return null;
    }
  }

  static _ParsedMarkdownText? _richMessageText(Map<String, dynamic>? message) {
    final blocks = message?.objects('blocks');
    if (blocks == null || blocks.isEmpty) return null;
    final builder = _RichTextBuilder();
    for (final block in blocks) {
      final before = builder.length;
      _appendPageBlock(builder, block);
      if (builder.length > before) builder.blankLine();
    }
    final text = builder.buffer.toString().trimRight();
    if (text.isEmpty) return null;
    final entities = builder.entities
        .where((entity) => entity.offset < text.length)
        .map(
          (entity) => MessageTextEntity(
            offset: entity.offset,
            length:
                entity.end.clamp(entity.offset, text.length) - entity.offset,
            type: entity.type,
            url: entity.url,
            userId: entity.userId,
            customEmojiId: entity.customEmojiId,
            language: entity.language,
            button: entity.button,
            typeData: entity.typeData,
          ),
        )
        .where((entity) => entity.length > 0)
        .toList();
    return _ParsedMarkdownText(text, entities);
  }

  static void _appendPageBlock(
    _RichTextBuilder builder,
    Map<String, dynamic> block,
  ) {
    final start = builder.length;
    switch (_richBlockType(block)) {
      case 'pageBlockTitle':
        _appendRichText(builder, block.obj('title'));
      case 'pageBlockSubtitle':
        _appendRichText(builder, block.obj('subtitle'));
      case 'pageBlockAuthorDate':
        _appendRichText(builder, block.obj('author'));
      case 'pageBlockHeader':
        _appendRichText(builder, block.obj('header'));
      case 'pageBlockSubheader':
        _appendRichText(builder, block.obj('subheader'));
      case 'pageBlockSectionHeading':
      case 'pageBlockParagraph':
      case 'pageBlockThinking':
        _appendRichText(builder, block['text']);
      case 'pageBlockKicker':
        _appendRichText(builder, block.obj('kicker'));
      case 'pageBlockFooter':
        _appendRichText(builder, block['footer']);
      case 'pageBlockPreformatted':
        _appendRichText(builder, block['text']);
        builder.entity(
          start,
          'textEntityTypePreCode',
          language: block.str('language'),
        );
      case 'pageBlockMathematicalExpression':
        return;
      case 'pageBlockList':
        _appendPageBlockList(builder, block.objects('items'));
      case 'pageBlockBlockQuote':
        _appendPageBlocks(builder, block.objects('blocks'));
        _appendCredit(builder, block.obj('credit'));
        builder.entity(start, 'textEntityTypeBlockQuote');
      case 'pageBlockExpandableBlockQuote':
        _appendPageBlocks(builder, block.objects('blocks'));
        _appendCredit(builder, block.obj('credit'));
        builder.entity(start, 'textEntityTypeExpandableBlockQuote');
      case 'pageBlockPullQuote':
        _appendRichText(builder, block['text']);
        _appendCredit(builder, block.obj('credit'));
        builder.entity(start, 'textEntityTypeBlockQuote');
      case 'pageBlockAnimation':
      case 'pageBlockAudio':
      case 'pageBlockPhoto':
      case 'pageBlockVideo':
      case 'pageBlockVoiceNote':
      case 'pageBlockEmbedded':
        _appendCaption(builder, block.obj('caption'));
      case 'pageBlockDocument':
        final document = block.obj('document');
        final caption = block.obj('caption');
        final captionStart = builder.length;
        _appendCaption(builder, caption);
        // A file without a caption is still named in previews and search.
        if (builder.length == captionStart) {
          builder.buffer.write(document?.str('file_name') ?? '');
        }
      case 'pageBlockMap':
      case 'richBlockMap':
      case 'RichBlockMap':
      case 'map':
        return;
      case 'pageBlockCover':
        final cover = block.obj('cover');
        if (cover != null) _appendPageBlock(builder, cover);
      case 'pageBlockEmbeddedPost':
      case 'pageBlockCollage':
      case 'pageBlockSlideshow':
        _appendPageBlocks(builder, block.objects('blocks'));
        _appendCaption(builder, block.obj('caption'));
      case 'pageBlockTable':
      case 'pageBlockButtonRow':
        return;
      case 'pageBlockDetails':
        _appendRichText(builder, block['header'] ?? block['summary']);
        builder.lineBreak();
        _appendPageBlocks(builder, block.objects('blocks'));
      case 'pageBlockRelatedArticles':
        _appendRichText(builder, block.obj('header'));
        _appendRelatedArticles(builder, block.objects('articles'));
      case 'pageBlockChatLink':
        builder.write(block.str('title') ?? '');
      case 'pageBlockDivider':
      case 'pageBlockAnchor':
        return;
    }
  }

  static void _appendPageBlocks(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? blocks,
  ) {
    if (blocks == null) return;
    for (final block in blocks) {
      final before = builder.length;
      _appendPageBlock(builder, block);
      if (builder.length > before) builder.lineBreak();
    }
  }

  static void _appendPageBlockList(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? items,
  ) {
    if (items == null) return;
    for (final item in items) {
      final label = item.str('label');
      final checked = item.boolean('is_checked') ?? false;
      if (item.boolean('has_checkbox') ?? false) {
        builder.write(checked ? '[x] ' : '[ ] ');
      } else if (label != null && label.isNotEmpty) {
        builder.write('$label ');
      } else {
        builder.write('- ');
      }
      _appendPageBlocks(builder, item.objects('blocks'));
    }
  }

  static void _appendCaption(
    _RichTextBuilder builder,
    Map<String, dynamic>? caption,
  ) {
    if (caption == null) return;
    _appendRichText(builder, caption.obj('text'));
    _appendCredit(builder, caption.obj('credit'));
  }

  static void _appendCredit(
    _RichTextBuilder builder,
    Map<String, dynamic>? credit,
  ) {
    if (credit == null) return;
    if (richTextText(credit).trim().isEmpty) return;
    builder.lineBreak();
    _appendRichText(builder, credit);
  }

  static void _appendRelatedArticles(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? articles,
  ) {
    if (articles == null) return;
    for (final article in articles) {
      builder.lineBreak();
      final title = article.str('title') ?? article.str('url') ?? '';
      if (title.isNotEmpty) builder.write('- $title');
    }
  }

  static MessageLocation? locationAttachment(Map<String, dynamic>? content) {
    if (content == null) return null;
    switch (content.type) {
      case 'messageLocation':
        final l = content.obj('location');
        final lat = l?.dbl('latitude'), lon = l?.dbl('longitude');
        if (lat != null && lon != null) {
          return MessageLocation(latitude: lat, longitude: lon);
        }
      case 'messageLiveLocation':
        final live = content.obj('location');
        final l = live?.obj('location');
        final lat = l?.dbl('latitude'), lon = l?.dbl('longitude');
        if (lat != null && lon != null) {
          final left = content.integer('expires_in') ?? 0;
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          return MessageLocation(
            latitude: lat,
            longitude: lon,
            liveUntil: left > 0 && live?.integer('live_period') == 0x7FFFFFFF
                ? 0
                : now + left,
          );
        }
      case 'messageVenue':
        final v = content.obj('venue');
        final l = v?.obj('location');
        final lat = l?.dbl('latitude'), lon = l?.dbl('longitude');
        if (lat != null && lon != null) {
          return MessageLocation(
            latitude: lat,
            longitude: lon,
            title: v?.str('title'),
            address: v?.str('address'),
          );
        }
    }
    return null;
  }

  static MessageVoice? voiceAttachment(Map<String, dynamic>? content) {
    if (content == null || content.type != 'messageVoiceNote') return null;
    final note = content.obj('voice_note');
    if (note == null) return null;
    final speech = note.obj('speech_recognition_result');
    return MessageVoice(
      file: fileRef(note.obj('voice')),
      duration: note.integer('duration') ?? 0,
      waveform: note.str('waveform') ?? '',
      isListened: content.boolean('is_listened') ?? true,
      transcription: speech?.type == 'speechRecognitionResultText'
          ? speech?.str('text') ?? ''
          : speech?.type == 'speechRecognitionResultPending'
          ? speech?.str('partial_text') ?? ''
          : '',
      transcriptionPending: speech?.type == 'speechRecognitionResultPending',
      transcriptionError: speech?.type == 'speechRecognitionResultError'
          ? speech?.obj('error')?.str('message')
          : null,
    );
  }

  static (String, bool, String?) videoNoteSpeech(
    Map<String, dynamic>? content,
  ) {
    if (content?.type != 'messageVideoNote') return ('', false, null);
    final speech = content?.obj('video_note')?.obj('speech_recognition_result');
    return (
      speech?.type == 'speechRecognitionResultText'
          ? speech?.str('text') ?? ''
          : speech?.type == 'speechRecognitionResultPending'
          ? speech?.str('partial_text') ?? ''
          : '',
      speech?.type == 'speechRecognitionResultPending',
      speech?.type == 'speechRecognitionResultError'
          ? speech?.obj('error')?.str('message')
          : null,
    );
  }

  static MessageContactCard? contactAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageContact') return null;
    final contact = content?.obj('contact');
    if (contact == null) return null;
    return MessageContactCard(
      phoneNumber: contact.str('phone_number') ?? '',
      firstName: contact.str('first_name') ?? '',
      lastName: contact.str('last_name') ?? '',
      vcard: contact.str('vcard') ?? '',
      userId: contact.int64('user_id') ?? 0,
    );
  }

  static MessagePoll? pollAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messagePoll') return null;
    final poll = content?.obj('poll');
    if (poll == null) return null;
    final type = poll.obj('type');
    final options = <MessagePollOption>[];
    final rawOptions =
        poll.objects('options') ?? const <Map<String, dynamic>>[];
    for (var index = 0; index < rawOptions.length; index++) {
      final option = rawOptions[index];
      options.add(
        MessagePollOption(
          index: index,
          id: option.str('id') ?? '$index',
          text: option.obj('text')?.str('text') ?? '',
          voterCount: option.integer('voter_count') ?? 0,
          votePercentage: option.integer('vote_percentage') ?? 0,
          isChosen: option.boolean('is_chosen') ?? false,
          isBeingChosen: option.boolean('is_being_chosen') ?? false,
        ),
      );
    }
    final media = _pollMediaAttachment(content?.obj('media'));
    return MessagePoll(
      id: poll.int64('id') ?? 0,
      question: poll.obj('question')?.str('text') ?? '',
      description: content?.obj('description')?.str('text') ?? '',
      options: options,
      totalVoterCount: poll.integer('total_voter_count') ?? 0,
      canGetVoters: poll.boolean('can_get_voters') ?? false,
      canSeeResults: poll.boolean('can_see_results') ?? false,
      isAnonymous: poll.boolean('is_anonymous') ?? false,
      allowsMultipleAnswers: poll.boolean('allows_multiple_answers') ?? false,
      allowsRevoting: poll.boolean('allows_revoting') ?? false,
      isQuiz: type?.type == 'pollTypeQuiz',
      isClosed: poll.boolean('is_closed') ?? false,
      canAddOption: content?.boolean('can_add_option') ?? false,
      correctOptionId:
          type?.int64Array('correct_option_ids')?.firstOrNull ?? -1,
      explanation: type?.obj('explanation')?.str('text') ?? '',
      media: media.image,
    );
  }

  static MediaAttachment _pollMediaAttachment(Map<String, dynamic>? media) {
    if (media == null) return const MediaAttachment();
    return switch (media.type) {
      'pollMediaPhoto' => photoAttachment(media.obj('photo')),
      'pollMediaVideo' => videoAttachment(media.obj('video'), media),
      'pollMediaAnimation' => animationAttachment(media.obj('animation')),
      'pollMediaDocument' => MediaAttachment(
        image: fileRef(media.obj('document')?.obj('thumbnail')?.obj('file')),
      ),
      'pollMediaSticker' => _stickerMedia(media.obj('sticker')),
      _ => const MediaAttachment(),
    };
  }

  static MessageChecklist? checklistAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageChecklist') return null;
    final checklist = content?.obj('list');
    if (checklist == null) return null;
    final tasks = <MessageChecklistTask>[];
    for (final task
        in checklist.objects('tasks') ?? const <Map<String, dynamic>>[]) {
      final completedBy = task.obj('completed_by');
      tasks.add(
        MessageChecklistTask(
          id: task.integer('id') ?? 0,
          text: task.obj('text')?.str('text') ?? '',
          isCompleted: completedBy != null,
          completedByUserId: completedBy?.type == 'messageSenderUser'
              ? completedBy?.int64('user_id')
              : null,
          completedByChatId: completedBy?.type == 'messageSenderChat'
              ? completedBy?.int64('chat_id')
              : null,
          completionDate: task.integer('completion_date') ?? 0,
        ),
      );
    }
    return MessageChecklist(
      title: checklist.obj('title')?.str('text') ?? '',
      tasks: tasks,
      othersCanAddTasks: checklist.boolean('others_can_add_tasks') ?? false,
      canAddTasks: checklist.boolean('can_add_tasks') ?? false,
      othersCanMarkTasksAsDone:
          checklist.boolean('others_can_mark_tasks_as_done') ?? false,
      canMarkTasksAsDone: checklist.boolean('can_mark_tasks_as_done') ?? false,
    );
  }

  /// A bot's HTML widget. The code and state are untrusted bot data: they are
  /// only ever rendered inside the network-less widget sandbox.
  static MessageWidget? widgetAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageWidget') return null;
    final html = content?.str('html') ?? '';
    if (html.isEmpty) return null;
    return MessageWidget(
      width: content?.integer('width') ?? 0,
      height: content?.integer('height') ?? 0,
      html: html,
      publicData: content?.str('public_data') ?? '',
      chatData: content?.str('chat_data') ?? '',
      widgetId: content?.int64('widget_id') ?? 0,
      showCaptionAboveMedia:
          content?.boolean('show_caption_above_media') ?? false,
      isCopy: content?.boolean('is_copy') ?? false,
      canSendQueries: content?.boolean('can_send_queries') ?? false,
      canSendBackgroundQueries:
          content?.boolean('can_send_background_queries') ?? false,
    );
  }

  static MessageStoryReference? storyAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageStory') return null;
    final posterChatId = content?.int64('story_poster_chat_id');
    final storyId = content?.integer('story_id');
    if (posterChatId == null || storyId == null) return null;
    return MessageStoryReference(
      posterChatId: posterChatId,
      storyId: storyId,
      viaMention: content?.boolean('via_mention') ?? false,
    );
  }

  /// TDLib content types parsed into [ChatMessage.gift].
  static const giftContentTypes = {
    'messageGift',
    'messageUpgradedGift',
    'messageRefundedGift',
    'messageRefundedUpgradedGift',
    'messageUpgradedGiftPurchaseOffer',
    'messageUpgradedGiftPurchaseOfferRejected',
    'messageGiftedPremium',
    'messagePremiumGiftCode',
    'messageGiftedStars',
    'messageGiveawayPrizeStars',
    'messageGiftedGrams',
    'messageGiftedTon',
  };

  static bool isGiftContent(String? type) => giftContentTypes.contains(type);

  /// Parses every gift content type. [message] supplies the direction and
  /// the message sender, which TDLib omits from Premium / Stars / Gram gifts
  /// the current user sent.
  static MessageGift? giftAttachment(
    Map<String, dynamic> message,
    Map<String, dynamic>? content,
  ) {
    if (content == null) return null;
    final type = content.type;
    final kind = switch (type) {
      'messageGift' => MessageGiftKind.regular,
      'messageUpgradedGift' => MessageGiftKind.upgraded,
      'messageRefundedGift' => MessageGiftKind.refunded,
      'messageRefundedUpgradedGift' => MessageGiftKind.refundedUpgraded,
      'messageUpgradedGiftPurchaseOffer' => MessageGiftKind.purchaseOffer,
      'messageUpgradedGiftPurchaseOfferRejected' =>
        MessageGiftKind.purchaseOfferRejected,
      'messageGiftedPremium' => MessageGiftKind.premium,
      'messagePremiumGiftCode' => MessageGiftKind.premiumCode,
      'messageGiftedStars' => MessageGiftKind.stars,
      'messageGiveawayPrizeStars' => MessageGiftKind.giveawayStars,
      'messageGiftedGrams' || 'messageGiftedTon' => MessageGiftKind.gram,
      _ => null,
    };
    if (type == null || kind == null) return null;
    final outgoing = message.boolean('is_outgoing') ?? false;
    final note = content.obj('text');
    final noteText = note?.str('text') ?? '';

    switch (kind) {
      case MessageGiftKind.regular:
      case MessageGiftKind.upgraded:
      case MessageGiftKind.refunded:
      case MessageGiftKind.refundedUpgraded:
      case MessageGiftKind.purchaseOffer:
      case MessageGiftKind.purchaseOfferRejected:
        final gift = content.obj('gift');
        final upgraded = gift?.type == 'upgradedGift' ? gift : null;
        final sender = _giftParty(content.obj('sender_id'));
        final receiver = _giftParty(content.obj('receiver_id'));
        final rawOrigin = content.obj('origin');
        final originPrice = _giftResalePrice(rawOrigin?.obj('price'));
        final offerPrice = _giftResalePrice(content.obj('price'));
        final price = offerPrice ?? originPrice;
        final colors = upgraded?.obj('backdrop')?.obj('colors');
        final hasSenderConcept =
            kind != MessageGiftKind.purchaseOffer &&
            kind != MessageGiftKind.purchaseOfferRejected;
        return MessageGift(
          kind: kind,
          contentType: type,
          origin: _giftOrigin(rawOrigin?.type),
          offerState: _giftOfferState(kind, content),
          senderUserId: sender.userId,
          senderChatId: sender.chatId,
          receiverUserId: receiver.userId,
          receiverChatId: receiver.chatId,
          isSenderHidden:
              hasSenderConcept &&
              sender.userId == null &&
              sender.chatId == null,
          isPrivate: content.boolean('is_private') ?? false,
          note: noteText,
          noteEntities: textEntities(note),
          sticker: _giftSticker(
            upgraded != null
                ? upgraded.obj('model')?.obj('sticker')
                : gift?.obj('sticker'),
          ),
          starCount: price?.stars ?? gift?.int64('star_count') ?? 0,
          gramUnits: price?.gramUnits ?? 0,
          sellStarCount: content.int64('sell_star_count') ?? 0,
          prepaidUpgradeStarCount:
              content.int64('prepaid_upgrade_star_count') ?? 0,
          giftId: gift?.int64('id') ?? 0,
          upgradedName: upgraded?.str('name')?.trim() ?? '',
          upgradedTitle: upgraded?.str('title')?.trim() ?? '',
          upgradedNumber: upgraded?.integer('number') ?? 0,
          backdropColors: colors == null
              ? null
              : MessageGiftBackdropColors(
                  centerColor: _opaqueColor(colors.integer('center_color')),
                  edgeColor: _opaqueColor(colors.integer('edge_color')),
                  symbolColor: _opaqueColor(colors.integer('symbol_color')),
                  textColor: _opaqueColor(colors.integer('text_color')),
                ),
          isSaved: content.boolean('is_saved') ?? false,
          canBeUpgraded: content.boolean('can_be_upgraded') ?? false,
          wasConverted: content.boolean('was_converted') ?? false,
          wasUpgraded: content.boolean('was_upgraded') ?? false,
          wasRefunded: content.boolean('was_refunded') ?? false,
          wasTransferred: content.boolean('was_transferred') ?? false,
          offerExpirationDate: content.integer('expiration_date') ?? 0,
        );
      case MessageGiftKind.premium:
      case MessageGiftKind.stars:
      case MessageGiftKind.gram:
        // gifter_user_id is 0 when the gift is anonymous or outgoing, and
        // receiver_user_id is 0 when it is incoming (i.e. to the current user).
        final gifter = content.int64('gifter_user_id') ?? 0;
        final receiver = content.int64('receiver_user_id') ?? 0;
        final messageSender = message.obj('sender_id');
        final ownUserId = outgoing && messageSender?.type == 'messageSenderUser'
            ? messageSender?.int64('user_id')
            : null;
        final senderUserId = gifter > 0 ? gifter : ownUserId;
        return MessageGift(
          kind: kind,
          contentType: type,
          senderUserId: senderUserId,
          receiverUserId: receiver > 0 ? receiver : null,
          receiverIsCurrentUser: receiver <= 0 && !outgoing,
          isSenderHidden: senderUserId == null,
          note: noteText,
          noteEntities: textEntities(note),
          sticker: _giftSticker(content.obj('sticker')),
          starCount: kind == MessageGiftKind.stars
              ? content.int64('star_count') ?? 0
              : 0,
          gramUnits: kind == MessageGiftKind.gram
              ? content.int64('gram_amount') ?? content.int64('ton_amount') ?? 0
              : 0,
          premiumMonthCount: kind == MessageGiftKind.premium
              ? content.integer('month_count') ?? 0
              : 0,
          premiumDayCount: kind == MessageGiftKind.premium
              ? content.integer('day_count') ?? 0
              : 0,
        );
      case MessageGiftKind.premiumCode:
        final creator = _giftParty(content.obj('creator_id'));
        return MessageGift(
          kind: kind,
          contentType: type,
          senderUserId: creator.userId,
          senderChatId: creator.chatId,
          receiverIsCurrentUser: true,
          isSenderHidden: creator.userId == null && creator.chatId == null,
          note: noteText,
          noteEntities: textEntities(note),
          sticker: _giftSticker(content.obj('sticker')),
          premiumMonthCount: content.integer('month_count') ?? 0,
          premiumDayCount: content.integer('day_count') ?? 0,
          isFromGiveaway: content.boolean('is_from_giveaway') ?? false,
          isUnclaimed: content.boolean('is_unclaimed') ?? false,
        );
      case MessageGiftKind.giveawayStars:
        final boostedChatId = content.int64('boosted_chat_id') ?? 0;
        return MessageGift(
          kind: kind,
          contentType: type,
          senderChatId: boostedChatId != 0 ? boostedChatId : null,
          receiverIsCurrentUser: true,
          sticker: _giftSticker(content.obj('sticker')),
          starCount: content.int64('star_count') ?? 0,
          isFromGiveaway: true,
          isUnclaimed: content.boolean('is_unclaimed') ?? false,
        );
    }
  }

  static ({int? userId, int? chatId}) _giftParty(Map<String, dynamic>? sender) {
    return switch (sender?.type) {
      'messageSenderUser' => (userId: sender?.int64('user_id'), chatId: null),
      'messageSenderChat' => (userId: null, chatId: sender?.int64('chat_id')),
      _ => (userId: null, chatId: null),
    };
  }

  static MessageGiftOfferState? _giftOfferState(
    MessageGiftKind kind,
    Map<String, dynamic> content,
  ) {
    if (kind == MessageGiftKind.purchaseOfferRejected) {
      return (content.boolean('was_expired') ?? false)
          ? MessageGiftOfferState.expired
          : MessageGiftOfferState.declined;
    }
    if (kind != MessageGiftKind.purchaseOffer) return null;
    return switch (content.obj('state')?.type) {
      'giftPurchaseOfferStatePending' => MessageGiftOfferState.pending,
      'giftPurchaseOfferStateAccepted' => MessageGiftOfferState.accepted,
      'giftPurchaseOfferStateRejected' => MessageGiftOfferState.declined,
      _ => null,
    };
  }

  static MessageGiftOrigin _giftOrigin(String? type) => switch (type) {
    'upgradedGiftOriginUpgrade' => MessageGiftOrigin.upgrade,
    'upgradedGiftOriginTransfer' => MessageGiftOrigin.transfer,
    'upgradedGiftOriginResale' => MessageGiftOrigin.resale,
    'upgradedGiftOriginBlockchain' => MessageGiftOrigin.blockchain,
    'upgradedGiftOriginPrepaidUpgrade' => MessageGiftOrigin.prepaidUpgrade,
    'upgradedGiftOriginOffer' => MessageGiftOrigin.offer,
    'upgradedGiftOriginCraft' => MessageGiftOrigin.craft,
    _ => MessageGiftOrigin.unknown,
  };

  /// TDLib `GiftResalePrice`; a Gram price arrives in hundredths of a Gram.
  static ({int stars, int gramUnits})? _giftResalePrice(
    Map<String, dynamic>? price,
  ) {
    return switch (price?.type) {
      'giftResalePriceStar' => (
        stars: price?.int64('star_count') ?? 0,
        gramUnits: 0,
      ),
      'giftResalePriceGram' => (
        stars: 0,
        gramUnits:
            (price?.int64('gram_cent_count') ?? 0) *
            (GramAmount.unitsPerGram ~/ 100),
      ),
      _ => null,
    };
  }

  /// TDLib colours are 24-bit RGB.
  static int _opaqueColor(int? rgb) => 0xFF000000 | ((rgb ?? 0) & 0xFFFFFF);

  /// The full gift sticker, built like a `messageSticker`: TGS / WebM files
  /// for the animated players, the thumbnail (with its minithumbnail, as the
  /// summary card always had) as placeholder.
  static MessageGiftSticker? _giftSticker(Map<String, dynamic>? sticker) {
    if (sticker == null) return null;
    final media = _messageStickerMedia(sticker);
    final thumbnail = sticker.obj('thumbnail');
    return MessageGiftSticker(
      image: media.image,
      thumbnail: fileRef(
        thumbnail?.obj('file'),
        miniThumb: decodeMiniThumb(sticker.obj('minithumbnail')),
      ),
      hasStaticThumbnail: switch (thumbnail?.obj('format')?.type) {
        'thumbnailFormatWebp' ||
        'thumbnailFormatJpeg' ||
        'thumbnailFormatPng' => true,
        _ => false,
      },
      uniqueId: sticker.obj('sticker')?.obj('remote')?.str('unique_id') ?? '',
      animated: media.animated,
      video: media.videoSticker,
      width: media.width,
      height: media.height,
      fileId: media.stickerFileId,
      setId: media.stickerSetId,
      emoji: sticker.str('emoji') ?? '',
    );
  }

  static SuggestedPostPrice? suggestedPostPrice(Map<String, dynamic>? price) {
    if (price == null) return null;
    return switch (price.type) {
      'suggestedPostPriceStar' => SuggestedPostPrice(
        kind: SuggestedPostPriceKind.stars,
        amount: price.int64('star_count') ?? 0,
      ),
      'suggestedPostPriceGram' => SuggestedPostPrice(
        kind: SuggestedPostPriceKind.ton,
        amount: price.int64('gram_cent_count') ?? 0,
      ),
      _ => null,
    };
  }

  static MessageSuggestedPostInfo? suggestedPostInfo(
    Map<String, dynamic>? info,
  ) {
    if (info == null) return null;
    final state = switch (info.obj('state')?.type) {
      'suggestedPostStatePending' => SuggestedPostState.pending,
      'suggestedPostStateApproved' => SuggestedPostState.approved,
      'suggestedPostStateDeclined' => SuggestedPostState.declined,
      _ => SuggestedPostState.unknown,
    };
    return MessageSuggestedPostInfo(
      price: suggestedPostPrice(info.obj('price')),
      sendDate: info.integer('send_date') ?? 0,
      state: state,
      canBeApproved: info.boolean('can_be_approved') ?? false,
      canBeDeclined: info.boolean('can_be_declined') ?? false,
    );
  }

  static MessageSummaryCard? summaryCard(Map<String, dynamic>? content) {
    if (content == null) return null;
    // Every message comes through here; few are giveaways.
    late final winners = AppStrings.plural(
      AppStringKeys.messageGiveawayWinners,
      content.integer('winner_count') ?? 0,
    );
    switch (content.type) {
      case 'messageGame':
        final game = content.obj('game');
        if (game == null) return null;
        final animation = animationAttachment(game.obj('animation'));
        final photo = photoAttachment(game.obj('photo'));
        return MessageSummaryCard(
          kind: MessageSummaryKind.game,
          title: game.str('title') ?? AppStrings.t(AppStringKeys.tdMessageGame),
          subtitle:
              game.str('description') ?? game.obj('text')?.str('text') ?? '',
          image: animation.image ?? photo.image,
          video: animation.video,
        );
      case 'messageInvoice':
        final product = content.obj('product_info');
        final amount = content.int64('total_amount') ?? 0;
        final currency = content.str('currency') ?? '';
        return MessageSummaryCard(
          kind: MessageSummaryKind.invoice,
          title:
              product?.str('title') ??
              AppStrings.t(AppStringKeys.tdMessageProduct),
          subtitle: product?.obj('description')?.str('text') ?? '',
          detail: currency.isEmpty ? '' : formatMinorCurrency(currency, amount),
          image: photoAttachment(product?.obj('photo')).image,
        );
      case 'messageGiveaway':
        final prize = content.obj('prize');
        final parameters = content.obj('parameters');
        final prizeLabel = switch (prize?.type) {
          'giveawayPrizePremium' => AppStrings.plural(
            AppStringKeys.messageGiveawayPremiumMonths,
            prize?.integer('month_count') ?? 0,
          ),
          'giveawayPrizeStars' => AppStrings.plural(
            AppStringKeys.messageGiveawayStars,
            prize?.int64('star_count') ?? 0,
          ),
          _ => parameters?.str('prize_description') ?? '',
        };
        return MessageSummaryCard(
          kind: MessageSummaryKind.giveaway,
          title: AppStrings.t(AppStringKeys.messageGiveawayTitle),
          subtitle: prizeLabel,
          detail: winners,
          image: _stickerMedia(content.obj('sticker')).image,
        );
      case 'messageGiveawayWinners':
        return MessageSummaryCard(
          kind: MessageSummaryKind.giveaway,
          title: AppStrings.t(AppStringKeys.messageGiveawayTitle),
          subtitle: content.str('prize_description') ?? '',
          detail: winners,
        );
      case 'messageGiveawayCompleted':
      case 'messageGiveawayCreated':
        return MessageSummaryCard(
          kind: MessageSummaryKind.giveaway,
          title: AppStrings.t(AppStringKeys.messageGiveawayTitle),
          detail: content.type == 'messageGiveawayCreated'
              ? AppStrings.plural(
                  AppStringKeys.messageGiveawayStars,
                  content.int64('star_count') ?? 0,
                )
              : winners,
        );
      case 'messagePaidMedia':
        final media = content['media'];
        MediaAttachment preview = const MediaAttachment();
        var mediaCount = 0;
        if (media is List) {
          mediaCount = media.length;
          if (media.isNotEmpty && media.first is Map<String, dynamic>) {
            preview = _paidMediaAttachment(media.first as Map<String, dynamic>);
          }
        }
        return MessageSummaryCard(
          kind: MessageSummaryKind.paidMedia,
          title: AppStrings.t(AppStringKeys.messagePaidMediaTitle),
          subtitle: content.obj('caption')?.str('text') ?? '',
          detail: [
            AppStrings.plural(
              AppStringKeys.messageGiveawayStars,
              content.int64('star_count') ?? 0,
            ),
            AppStrings.plural(AppStringKeys.messagePaidMediaItems, mediaCount),
          ].join(' · '),
          image: preview.image,
          video: preview.video,
        );
      case 'messageSuggestedPostApproved':
      case 'messageSuggestedPostApprovalFailed':
      case 'messageSuggestedPostDeclined':
      case 'messageSuggestedPostPaid':
      case 'messageSuggestedPostRefunded':
        final eventLabel = switch (content.type) {
          'messageSuggestedPostApproved' => AppStrings.t(
            AppStringKeys.suggestedPostApproved,
          ),
          'messageSuggestedPostApprovalFailed' => AppStrings.t(
            AppStringKeys.suggestedPostApprovalFailed,
          ),
          'messageSuggestedPostDeclined' => AppStrings.t(
            AppStringKeys.suggestedPostDeclined,
          ),
          'messageSuggestedPostPaid' => AppStrings.t(
            AppStringKeys.suggestedPostPaid,
          ),
          'messageSuggestedPostRefunded' => AppStrings.t(
            AppStringKeys.suggestedPostRefunded,
          ),
          _ => '',
        };
        final price = suggestedPostPrice(content.obj('price'));
        final detail = switch (content.type) {
          'messageSuggestedPostDeclined' => content.str('comment') ?? '',
          'messageSuggestedPostRefunded' =>
            content.obj('reason')?.type ==
                    'suggestedPostRefundReasonPostDeleted'
                ? AppStrings.t(AppStringKeys.suggestedPostRefundDeleted)
                : AppStrings.t(AppStringKeys.suggestedPostRefundPayment),
          'messageSuggestedPostPaid' =>
            (content.obj('star_amount')?.int64('star_count') ?? 0) != 0
                ? '${content.obj('star_amount')?.int64('star_count') ?? 0} Stars'
                : '${(content.int64('gram_amount') ?? 0) / 1000000000} TON',
          _ => price == null ? '' : suggestedPostPriceLabel(price),
        };
        return MessageSummaryCard(
          kind: MessageSummaryKind.suggestedPost,
          title: AppStrings.t(AppStringKeys.tdMessageSubmission),
          subtitle: eventLabel,
          detail: detail,
        );
    }
    return null;
  }

  static String suggestedPostPriceLabel(SuggestedPostPrice price) =>
      switch (price.kind) {
        SuggestedPostPriceKind.stars => '${price.amount} Stars',
        SuggestedPostPriceKind.ton =>
          '${(price.amount / 100).toStringAsFixed(2)} TON',
      };

  static MediaAttachment _stickerMedia(Map<String, dynamic>? sticker) {
    if (sticker == null) return const MediaAttachment();
    final mini = decodeMiniThumb(sticker.obj('minithumbnail'));
    return MediaAttachment(
      image:
          fileRef(sticker.obj('thumbnail')?.obj('file'), miniThumb: mini) ??
          fileRef(sticker.obj('sticker'), miniThumb: mini),
    );
  }

  static MediaAttachment _messageStickerMedia(
    Map<String, dynamic> sticker, {
    bool isAnimatedEmoji = false,
  }) {
    final thumb = fileRef(sticker.obj('thumbnail')?.obj('file'));
    final stickerFile = fileRef(sticker.obj('sticker'));
    final fmt = sticker.obj('format')?.type;
    final isTgs = fmt == 'stickerFormatTgs';
    final isWebm = fmt == 'stickerFormatWebm';
    return MediaAttachment(
      // Static (.webp) stickers are shown directly via `image`, so point at
      // the full sticker file — the thumbnail is low-res and looks blurry
      // scaled up. Animated (.tgs) / video (.webm) keep the thumb only as a
      // placeholder behind the rendered animation.
      image: (isTgs || isWebm) ? thumb : (stickerFile ?? thumb),
      width: sticker.integer('width'),
      height: sticker.integer('height'),
      animated: isTgs ? stickerFile : null,
      videoSticker: isWebm ? stickerFile : null,
      stickerFileId: stickerFile?.id,
      stickerSetId: sticker.int64('set_id'),
      isAnimatedEmoji: isAnimatedEmoji,
    );
  }

  static MediaAttachment _paidMediaAttachment(Map<String, dynamic> media) {
    return switch (media.type) {
      'paidMediaPhoto' => photoAttachment(media.obj('photo')),
      'paidMediaVideo' => videoAttachment(media.obj('video')),
      _ => const MediaAttachment(),
    };
  }

  static MediaAttachment mediaAttachment(Map<String, dynamic>? content) {
    if (content == null) return const MediaAttachment();
    switch (content.type) {
      case 'messagePhoto':
        final photo = content.obj('photo');
        if (photo != null) {
          final mini = decodeMiniThumb(photo.obj('minithumbnail'));
          final sizes = photo.objects('sizes');
          if (sizes != null && sizes.isNotEmpty) {
            final best = bestPhotoSize(sizes);
            final thumbnail = photoThumbnailSize(sizes, best);
            return MediaAttachment(
              image: fileRef(
                best.obj('photo'),
                miniThumb: mini,
                thumbnail: fileRef(thumbnail?.obj('photo'), miniThumb: mini),
              ),
              width: best.integer('width'),
              height: best.integer('height'),
            );
          }
        }
      case 'messageSticker':
        final sticker = content.obj('sticker');
        if (sticker != null) return _messageStickerMedia(sticker);
      case 'messageAnimatedEmoji':
        // A lone emoji → TDLib sends its animated sticker (usually .tgs); render
        // it like a sticker so single emoji animate instead of "[动画表情]" text.
        final sticker = content.obj('animated_emoji')?.obj('sticker');
        if (sticker != null) {
          return _messageStickerMedia(sticker, isAnimatedEmoji: true);
        }
      case 'messageAnimation':
        final anim = content.obj('animation');
        if (anim != null) {
          final mini = decodeMiniThumb(anim.obj('minithumbnail'));
          final thumb =
              fileRef(anim.obj('thumbnail')?.obj('file'), miniThumb: mini) ??
              fileRef(anim.obj('animation'), miniThumb: mini);
          final animation = fileRef(
            anim.obj('animation'),
            fileName: anim.str('file_name'),
            mimeType: anim.str('mime_type'),
            miniThumb: mini,
          );
          return MediaAttachment(
            image: thumb,
            video: animation,
            videoDuration: anim.integer('duration'),
            videoFileSize: _fileSize(anim.obj('animation')),
            width: anim.integer('width'),
            height: anim.integer('height'),
          );
        }
      case 'messageVideo':
        final video = content.obj('video');
        if (video != null) {
          final mini = decodeMiniThumb(video.obj('minithumbnail'));
          return MediaAttachment(
            image: fileRef(
              video.obj('thumbnail')?.obj('file'),
              miniThumb: mini,
            ),
            video: fileRef(
              video.obj('video'),
              fileName: video.str('file_name'),
              mimeType: video.str('mime_type'),
            ),
            videoDuration: video.integer('duration'),
            videoFileSize: _fileSize(video.obj('video')),
            width: video.integer('width'),
            height: video.integer('height'),
          );
        }
      case 'messageVideoNote':
        final note = content.obj('video_note');
        if (note != null) {
          final mini = decodeMiniThumb(note.obj('minithumbnail'));
          final length = note.integer('length') ?? 240;
          return MediaAttachment(
            image: fileRef(note.obj('thumbnail')?.obj('file'), miniThumb: mini),
            video: fileRef(note.obj('video')),
            videoDuration: note.integer('duration'),
            videoFileSize: _fileSize(note.obj('video')),
            width: length,
            height: length,
          );
        }
      case 'messageAudio':
        final music = musicFromAudio(content.obj('audio'));
        if (music != null) return MediaAttachment(music: music);
      case 'messageDocument':
        final doc = content.obj('document');
        if (doc != null) {
          final f = doc.obj('document');
          final name =
              doc.str('file_name') ??
              AppStrings.t(AppStringKeys.topicPostContentFile);
          final dot = name.lastIndexOf('.');
          final ext = dot >= 0 ? name.substring(dot + 1).toUpperCase() : '';
          return MediaAttachment(
            document: MessageDocument(
              fileName: name,
              size: f?.int64('size') ?? 0,
              ext: ext,
              file: fileRef(f),
              mimeType: doc.str('mime_type'),
            ),
          );
        }
    }
    return const MediaAttachment();
  }

  /// Parses a TDLib `audio` object into the player's track description.
  ///
  /// `messageAudio` content and `userFullInfo.first_profile_audio` carry the
  /// same object; the profile's saved music has no message around it. The
  /// title falls back to the file name, then to the generic "Music" label, so
  /// a track with no metadata is still named instead of blank.
  static MessageMusic? musicFromAudio(Map<String, dynamic>? audio) {
    if (audio == null) return null;
    final mini = decodeMiniThumb(audio.obj('album_cover_minithumbnail'));
    final title = _cleanString(audio.str('title'));
    final fileName = _cleanString(audio.str('file_name'));
    final performer = _cleanString(audio.str('performer'));
    return MessageMusic(
      title:
          title ?? fileName ?? AppStrings.t(AppStringKeys.profileDetailMusic),
      performer: performer,
      cover: fileRef(
        audio.obj('album_cover_thumbnail')?.obj('file'),
        miniThumb: mini,
      ),
      file: fileRef(audio.obj('audio')),
      duration: audio.integer('duration') ?? 0,
    );
  }

  static String messageText(
    Map<String, dynamic> content, {
    bool isChannel = false,
  }) {
    if (isServiceContent(content.type)) {
      return serviceText(content, isChannel: isChannel);
    }
    switch (content.type) {
      case 'messageText':
        return content.obj('text')?.str('text') ?? '';
      case 'messageRichMessage':
        return _richMessageText(content.obj('message'))?.text ??
            AppStrings.t(AppStringKeys.chatSearchMessageResultLabel);
      case 'messagePhoto':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? AppStrings.t(AppStringKeys.composerImagePreview)
            : caption;
      case 'messageVideo':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? AppStrings.t(AppStringKeys.chatVideoPlaceholder)
            : caption;
      case 'messageVideoNote':
        return AppStrings.t(AppStringKeys.tdMessageVideoMessage);
      case 'messageVoiceNote':
        return AppStrings.t(AppStringKeys.composerVoicePreview);
      case 'messageAudio':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? AppStrings.t(AppStringKeys.tdMessageMusic)
            : caption;
      case 'messageDocument':
        final caption = content.obj('caption')?.str('text') ?? '';
        if (caption.isNotEmpty) return caption;
        final name = content.obj('document')?.str('file_name');
        return name != null
            ? AppStrings.t(AppStringKeys.tdMessageFileWithName, {
                'value1': name,
              })
            : AppStrings.t(AppStringKeys.channelsFileAttachment);
      case 'messageSticker':
        final emoji = content.obj('sticker')?.str('emoji') ?? '';
        return emoji.isEmpty
            ? AppStrings.t(AppStringKeys.tdMessageStickerPreview)
            : AppStrings.t(AppStringKeys.tdMessageStickerWithEmoji, {
                'value1': emoji,
              });
      case 'messageAnimation':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? AppStrings.t(AppStringKeys.tdMessageGif)
            : caption;
      case 'messageAnimatedEmoji':
        return content.obj('animated_emoji')?.str('emoji') ??
            AppStrings.t(AppStringKeys.composerAnimatedEmojiPreview);
      case 'messageLocation':
        return AppStrings.t(AppStringKeys.composerLocationPreview);
      case 'messageLiveLocation':
        return AppStrings.t(AppStringKeys.liveLocationPreview);
      case 'messageVenue':
        return AppStrings.t(AppStringKeys.composerLocationPreview);
      case 'messageContact':
        return AppStrings.t(AppStringKeys.tdMessageContactCard);
      case 'messagePoll':
        return AppStrings.t(AppStringKeys.tdMessagePoll);
      case 'messageChecklist':
        final title = content.obj('list')?.obj('title')?.str('text') ?? '';
        return title.isEmpty
            ? AppStrings.t(AppStringKeys.tdMessageChecklist)
            : title;
      case 'messageWidget':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? AppStrings.t(AppStringKeys.tdMessageWidget)
            : caption;
      case 'messageCall':
        return (content.boolean('is_video') ?? false)
            ? AppStrings.t(AppStringKeys.tdMessageVideoCall)
            : AppStrings.t(AppStringKeys.tdMessageVoiceCall);
      case 'messageDice':
        return content.str('emoji') ??
            AppStrings.t(AppStringKeys.tdMessageDice);
      case 'messageGame':
        return AppStrings.t(AppStringKeys.tdMessageGame);
      case 'messageInvoice':
        return AppStrings.t(AppStringKeys.tdMessageProduct);
      case 'messageStory':
        return AppStrings.t(AppStringKeys.tdMessageForwardedStory);
      case 'messageGiveaway':
      case 'messageGiveawayWinners':
      case 'messageGiveawayCompleted':
      case 'messageGiveawayCreated':
        return AppStrings.t(AppStringKeys.tdMessageGiveaway);
      case 'messagePaidMedia':
        return AppStrings.t(AppStringKeys.tdMessagePaidContent);
      case 'messagePaidMessagePriceChanged':
      case 'messageDirectMessagePriceChanged':
        return AppStrings.t(AppStringKeys.tdMessagePaidMessageSettingsChanged);
      case 'messageGift':
      case 'messagePremiumGiftCode':
      case 'messageGiftedPremium':
      case 'messageGiftedStars':
      case 'messageGiftedGrams':
      case 'messageGiftedTon':
      case 'messageGiveawayPrizeStars':
      case 'messageUpgradedGift':
      case 'messageRefundedGift':
      case 'messageRefundedUpgradedGift':
      case 'messageUpgradedGiftPurchaseOffer':
      case 'messageUpgradedGiftPurchaseOfferRejected':
      case 'messageUpgradedGiftOnChainPurchaseOffer':
        return AppStrings.t(AppStringKeys.tdMessageGift);
      case MessageGramTransfer.contentType:
        return MessageGramTransfer.previewText(content);
      case 'messageSuggestedPostInfo':
      case 'messageSuggestedPostApproved':
      case 'messageSuggestedPostApprovalFailed':
      case 'messageSuggestedPostDeclined':
      case 'messageSuggestedPostPaid':
      case 'messageSuggestedPostRefunded':
        return AppStrings.t(AppStringKeys.tdMessageSubmission);
      case 'messageExpiredPhoto':
        return AppStrings.t(AppStringKeys.tdMessageExpiredPhoto);
      case 'messageExpiredVideo':
        return AppStrings.t(AppStringKeys.tdMessageExpiredVideo);
      case 'messageExpiredVideoNote':
        return AppStrings.t(AppStringKeys.tdMessageExpiredVideoMessage);
      case 'messageExpiredVoiceNote':
        return AppStrings.t(AppStringKeys.tdMessageExpiredVoice);
      case 'messageStakeDice':
        return AppStrings.t(AppStringKeys.tdMessageDice);
      case 'messageUnsupported':
        return AppStrings.t(AppStringKeys.tdMessageUnsupportedCurrentVersion);
      default:
        final fallback = _nestedFormattedText(content);
        if (fallback.isNotEmpty) return fallback;
        if (kDebugMode) {
          debugPrint('Unsupported TDLib message content: ${content.type}');
        }
        return AppStrings.t(AppStringKeys.tdMessageUnsupportedCurrentVersion);
    }
  }

  /// User-authored text carried by a message, excluding localized preview
  /// labels such as "Video", "Music", "GIF", or a generated file name.
  ///
  /// [messageText] intentionally retains those labels for chat-list/search
  /// previews. Transcript messages must use this value so an absent caption is
  /// represented as an empty string and can never be rendered as real text.
  static String messageContentText(
    Map<String, dynamic> content, {
    bool isChannel = false,
  }) {
    final formatted = formattedTextForContent(content);
    if (formatted != null) return formatted.str('text') ?? '';
    return messageText(content, isChannel: isChannel);
  }

  static String richMessageDisplayText(Map<String, dynamic> content) {
    final text = messageText(content);
    if (content.type == 'messageRichMessage' &&
        richMessageBlocks(content).isNotEmpty &&
        text == AppStrings.t(AppStringKeys.chatSearchMessageResultLabel)) {
      return '';
    }
    return text;
  }

  static String _nestedFormattedText(Object? value) {
    if (value is Map<String, dynamic>) {
      if (value.type == 'formattedText') {
        final text = value.str('text')?.trim() ?? '';
        if (text.isNotEmpty) return text;
      }
      if (_isRichTextType(value.type)) {
        final text = richTextText(value).trim();
        if (text.isNotEmpty) return text;
      }
      if (value.type == 'richMessage') {
        final text = _richMessageText(value)?.text.trim() ?? '';
        if (text.isNotEmpty) return text;
      }
      // A bare string counts only under these keys; any other string field of
      // an unknown type (an id, an address) is not text to show.
      for (final key in const ['text', 'caption', 'title', 'description']) {
        final field = value[key];
        if (field is String) {
          final text = field.trim();
          if (text.isNotEmpty && !text.startsWith('message')) return text;
          continue;
        }
        final nested = _nestedFormattedText(field);
        if (nested.isNotEmpty) return nested;
      }
      for (final entry in value.entries) {
        if (entry.key == '@type') continue;
        final nested = _nestedFormattedText(entry.value);
        if (nested.isNotEmpty) return nested;
      }
    } else if (value is List) {
      for (final item in value) {
        final nested = _nestedFormattedText(item);
        if (nested.isNotEmpty) return nested;
      }
    }
    return '';
  }

  static bool _isRichTextType(String? type) {
    return type == 'textEmpty' ||
        type == 'textPlain' ||
        type == 'textBold' ||
        type == 'textItalic' ||
        type == 'textUnderline' ||
        type == 'textStrike' ||
        type == 'textFixed' ||
        type == 'textUrl' ||
        type == 'textEmail' ||
        type == 'textConcat' ||
        type == 'textSubscript' ||
        type == 'textSuperscript' ||
        type == 'textMarked' ||
        type == 'textPhone' ||
        type == 'textImage' ||
        type == 'textAnchor' ||
        (type?.startsWith('richText') ?? false) ||
        type == 'richTexts';
  }

  static const _serviceTypes = {
    'messageBasicGroupChatCreate',
    'messageSupergroupChatCreate',
    'messageChatChangeTitle',
    'messageChatChangePhoto',
    'messageChatDeletePhoto',
    'messageChatAddMembers',
    'messageChatJoinByLink',
    'messageChatJoinByRequest',
    'messageChatDeleteMember',
    'messageChatUpgradeTo',
    'messageChatUpgradeFrom',
    'messagePinMessage',
    'messagePaidMessagePriceChanged',
    'messageDirectMessagePriceChanged',
    'messageContactRegistered',
    'messageChatSetBackground',
    'messageChatSetTheme',
    'messageChatHasProtectedContentToggled',
    'messageCustomServiceAction',
    'messageChatSetMessageAutoDeleteTime',
    'messageVideoChatStarted',
    'messageVideoChatEnded',
    'messageForumTopicCreated',
    'messageForumTopicEdited',
    'messageForumTopicIsClosedToggled',
    'messageChatBoost',
    'messageChatAddedToCommunity',
    'messageChatRemovedFromCommunity',
    'messageGroupCall',
    'messageVideoChatScheduled',
    'messageInviteVideoChatParticipants',
    'messagePollOptionAdded',
    'messagePollOptionDeleted',
    'messageChatOwnerLeft',
    'messageChatOwnerChanged',
    'messageChatHasProtectedContentDisableRequested',
    'messageChatJoinFromCommunity',
    'messageScreenshotTaken',
    'messageForumTopicIsHiddenToggled',
    'messageSuggestProfilePhoto',
    'messageSuggestBirthdate',
    'messageGameScore',
    'messageManagedBotCreated',
    'messageBotInvite',
    'messagePaymentSuccessful',
    'messagePaymentSuccessfulBot',
    'messagePaymentRefunded',
    'messageTonConnectRequest',
    'messagePaidMessagesRefunded',
    'messageUnpaidMessagesAllowedByLink',
    'messageChecklistTasksDone',
    'messageChecklistTasksAdded',
    'messageUsersShared',
    'messageChatShared',
    'messageBotWriteAccessAllowed',
    'messageWebAppDataSent',
    'messageWebAppDataReceived',
    'messagePassportDataSent',
    'messagePassportDataReceived',
    'messageProximityAlertTriggered',
  };

  static bool isServiceContent(String? type) =>
      type != null && _serviceTypes.contains(type);

  /// The banner label for a service message. Pass `isChannel: true` for a
  /// broadcast channel: TDLib reports channel supergroups through the same
  /// content types as groups, so the chat's type is the only thing that
  /// separates "Group chat created" from "Channel created".
  static String serviceText(
    Map<String, dynamic>? content, {
    bool isChannel = false,
  }) {
    switch (content?.type) {
      case 'messageContactRegistered':
        return AppStrings.t(AppStringKeys.tdMessageUserJoinedTelegram);
      case 'messageChatChangeTitle':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelNameChanged
              : AppStringKeys.tdMessageGroupNameChanged,
          {'value1': content?.str('title') ?? ''},
        );
      case 'messageChatChangePhoto':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelPhotoUpdated
              : AppStringKeys.tdMessageGroupPhotoUpdated,
        );
      case 'messageChatDeletePhoto':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelPhotoDeleted
              : AppStringKeys.tdMessageGroupPhotoDeleted,
        );
      case 'messageChatAddMembers':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageNewMemberJoinedChannel
              : AppStringKeys.tdMessageNewMemberJoinedGroup,
        );
      case 'messageChatJoinByLink':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageJoinedChannelByLink
              : AppStringKeys.tdMessageJoinedGroupByLink,
        );
      case 'messageChatJoinByRequest':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageJoinedChannel
              : AppStringKeys.groupManagementLogJoinedGroup,
        );
      case 'messageChatDeleteMember':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageMemberLeftChannel
              : AppStringKeys.tdMessageMemberLeftGroup,
        );
      case 'messageChatHasProtectedContentToggled':
        return AppStrings.t(
          content?.boolean('new_has_protected_content') == true
              ? AppStringKeys.tdMessageProtectedContentEnabled
              : AppStringKeys.tdMessageProtectedContentDisabled,
        );
      case 'messageChatUpgradeTo':
      case 'messageChatUpgradeFrom':
        return AppStrings.t(AppStringKeys.tdMessageGroupUpgraded);
      case 'messagePinMessage':
        return AppStrings.t(AppStringKeys.tdMessageMessagePinned);
      case 'messageCustomServiceAction':
        return _cleanString(content?.str('text')) ??
            AppStrings.t(AppStringKeys.tdMessageSystemMessage);
      case 'messagePaidMessagePriceChanged':
      case 'messageDirectMessagePriceChanged':
        final stars =
            content?.integer('paid_message_star_count') ??
            content?.integer('star_count') ??
            content?.integer('price') ??
            0;
        return stars > 0
            ? AppStrings.t(AppStringKeys.tdMessagePaidMessagePriceChanged, {
                'value1': stars,
              })
            : AppStrings.t(AppStringKeys.tdMessagePaidMessagesDisabled);
      case 'messageChatSetMessageAutoDeleteTime':
        final seconds =
            content?.obj('message_auto_delete_time')?.integer('time') ??
            content?.integer('message_auto_delete_time') ??
            content?.integer('time') ??
            content?.integer('auto_delete_time') ??
            0;
        return seconds > 0
            ? AppStrings.t(AppStringKeys.tdMessageAutoDeleteTimerChanged, {
                'value1': formatDuration(seconds),
              })
            : AppStrings.t(AppStringKeys.tdMessageAutoDeleteTimerDisabled);
      case 'messageBasicGroupChatCreate':
        return AppStrings.t(AppStringKeys.tdMessageGroupCreated);
      case 'messageSupergroupChatCreate':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelCreated
              : AppStringKeys.tdMessageGroupCreated,
        );
      case 'messageVideoChatStarted':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelVideoChatStarted
              : AppStringKeys.tdMessageGroupVideoChatStarted,
        );
      case 'messageVideoChatEnded':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageChannelVideoChatEnded
              : AppStringKeys.tdMessageGroupVideoChatEnded,
        );
      case 'messageForumTopicCreated':
        return AppStrings.t(AppStringKeys.groupManagementLogCreatedTopic);
      case 'messageForumTopicEdited':
        return AppStrings.t(AppStringKeys.groupManagementLogEditedTopic);
      case 'messageForumTopicIsClosedToggled':
        return content?.boolean('is_closed') == true
            ? AppStrings.t(AppStringKeys.groupManagementLogClosedTopic)
            : AppStrings.t(AppStringKeys.groupManagementLogReopenedTopic);
      case 'messageChatBoost':
        return AppStrings.t(
          isChannel
              ? AppStringKeys.tdMessageBoostedChannel
              : AppStringKeys.tdMessageBoostedGroup,
        );
      case 'messageChatAddedToCommunity':
        return AppStrings.t(AppStringKeys.communityChatAddedService);
      case 'messageChatRemovedFromCommunity':
        return AppStrings.t(AppStringKeys.communityChatRemovedService);
      case 'messageChatSetBackground':
        return AppStrings.t(AppStringKeys.chatWallpaperChanged);
      case 'messageChatSetTheme':
        return AppStrings.t(AppStringKeys.chatThemeChanged);
      case 'messageGroupCall':
        return content?.boolean('was_missed') == true
            ? AppStrings.t(AppStringKeys.tdMessageGroupCallMissed)
            : AppStrings.t(AppStringKeys.tdMessageGroupCall);
      case 'messageVideoChatScheduled':
        return AppStrings.t(AppStringKeys.tdMessageVideoChatScheduled, {
          'value1': DateText.fullLabel(content?.integer('start_date') ?? 0),
        });
      case 'messageInviteVideoChatParticipants':
        return AppStrings.t(AppStringKeys.tdMessageInvitedToVideoChat);
      case 'messagePollOptionAdded':
        return AppStrings.t(AppStringKeys.tdMessagePollOptionAdded, {
          'value1': content?.obj('text')?.str('text') ?? '',
        });
      case 'messagePollOptionDeleted':
        return AppStrings.t(AppStringKeys.tdMessagePollOptionDeleted, {
          'value1': content?.obj('text')?.str('text') ?? '',
        });
      case 'messageChatOwnerLeft':
        return AppStrings.t(AppStringKeys.tdMessageOwnerLeft);
      case 'messageChatOwnerChanged':
        return AppStrings.t(AppStringKeys.tdMessageOwnerChanged);
      case 'messageChatHasProtectedContentDisableRequested':
        return AppStrings.t(AppStringKeys.tdMessageProtectionOffRequested);
      case 'messageChatJoinFromCommunity':
        return AppStrings.t(AppStringKeys.tdMessageJoinedFromCommunity);
      case 'messageScreenshotTaken':
        return AppStrings.t(AppStringKeys.tdMessageScreenshotTaken);
      case 'messageForumTopicIsHiddenToggled':
        return content?.boolean('is_hidden') == true
            ? AppStrings.t(AppStringKeys.tdMessageGeneralTopicHidden)
            : AppStrings.t(AppStringKeys.tdMessageGeneralTopicShown);
      case 'messageSuggestProfilePhoto':
        return AppStrings.t(AppStringKeys.tdMessageSuggestedPhoto);
      case 'messageSuggestBirthdate':
        return AppStrings.t(AppStringKeys.tdMessageSuggestedBirthday);
      case 'messageGameScore':
        return AppStrings.t(AppStringKeys.tdMessageGameScore, {
          'value1': content?.integer('score') ?? 0,
        });
      case 'messageManagedBotCreated':
        return AppStrings.t(AppStringKeys.tdMessageBotCreated);
      case 'messageBotInvite':
        return AppStrings.t(AppStringKeys.tdMessageBotInvited);
      case 'messagePaymentSuccessful':
        return AppStrings.t(AppStringKeys.tdMessagePaid, {
          'value1': _paymentText(content),
        });
      case 'messagePaymentSuccessfulBot':
        return AppStrings.t(AppStringKeys.tdMessagePaymentReceived, {
          'value1': _paymentText(content),
        });
      case 'messagePaymentRefunded':
        return AppStrings.t(AppStringKeys.tdMessagePaymentRefunded, {
          'value1': _paymentText(content),
        });
      case 'messageTonConnectRequest':
        return AppStrings.t(AppStringKeys.tdMessageWalletRequest, {
          'value1': content?.str('dapp_name') ?? '',
        });
      case 'messagePaidMessagesRefunded':
        return AppStrings.plural(
          AppStringKeys.tdMessagePaidMessagesRefunded,
          content?.integer('message_count') ?? 0,
        );
      case 'messageUnpaidMessagesAllowedByLink':
        return AppStrings.t(AppStringKeys.tdMessageFreeByLink);
      case 'messageChecklistTasksDone':
        final done =
            content?.int64Array('marked_as_done_task_ids')?.length ?? 0;
        final undone =
            content?.int64Array('marked_as_not_done_task_ids')?.length ?? 0;
        return done > 0 || undone == 0
            ? AppStrings.plural(AppStringKeys.tdMessageChecklistDone, done)
            : AppStrings.plural(AppStringKeys.tdMessageChecklistUndone, undone);
      case 'messageChecklistTasksAdded':
        return AppStrings.plural(
          AppStringKeys.tdMessageChecklistAdded,
          content?.objects('tasks')?.length ?? 0,
        );
      case 'messageUsersShared':
        return AppStrings.t(AppStringKeys.tdMessageSharedPeople);
      case 'messageChatShared':
        return AppStrings.t(AppStringKeys.tdMessageSharedChat);
      case 'messageBotWriteAccessAllowed':
        return AppStrings.t(AppStringKeys.tdMessageBotMayWrite);
      case 'messageWebAppDataSent':
        return AppStrings.t(AppStringKeys.tdMessageAppDataSent, {
          'value1': content?.str('button_text') ?? '',
        });
      case 'messageWebAppDataReceived':
        return AppStrings.t(AppStringKeys.tdMessageAppDataReceived, {
          'value1': content?.str('button_text') ?? '',
        });
      case 'messagePassportDataSent' || 'messagePassportDataReceived':
        return AppStrings.t(AppStringKeys.tdMessagePassportData);
      case 'messageProximityAlertTriggered':
        return AppStrings.t(AppStringKeys.tdMessageProximity, {
          'value1': content?.integer('distance') ?? 0,
        });
      default:
        return AppStrings.t(AppStringKeys.tdMessageSystemMessage);
    }
  }

  static String _paymentText(Map<String, dynamic>? content) =>
      formatMinorCurrency(
        content?.str('currency') ?? '',
        content?.int64('total_amount') ?? 0,
      );

  /// The channel-wording label for a service message that was parsed before
  /// its chat's supergroup type resolved, or null when the label reads the
  /// same in a channel. Group wording is the parse-time default because the
  /// type is not on the message itself.
  static String? channelServiceText(ChatMessage message) {
    switch (message.contentType) {
      case 'messageChatChangeTitle':
        return AppStrings.t(AppStringKeys.tdMessageChannelNameChanged, {
          'value1': message.serviceTitle ?? '',
        });
      case 'messageChatChangePhoto':
        return AppStrings.t(AppStringKeys.tdMessageChannelPhotoUpdated);
      case 'messageChatDeletePhoto':
        return AppStrings.t(AppStringKeys.tdMessageChannelPhotoDeleted);
      case 'messageChatAddMembers':
        final group = AppStrings.t(AppStringKeys.tdMessageNewMemberJoinedGroup);
        return message.text == group
            ? AppStrings.t(AppStringKeys.tdMessageNewMemberJoinedChannel)
            : null;
      case 'messageChatJoinByLink':
        final group = AppStrings.t(AppStringKeys.tdMessageJoinedGroupByLink);
        return message.text == group
            ? AppStrings.t(AppStringKeys.tdMessageJoinedChannelByLink)
            : null;
      case 'messageChatJoinByRequest':
        final group = AppStrings.t(AppStringKeys.groupManagementLogJoinedGroup);
        return message.text == group
            ? AppStrings.t(AppStringKeys.tdMessageJoinedChannel)
            : null;
      case 'messageChatDeleteMember':
        final group = AppStrings.t(AppStringKeys.tdMessageMemberLeftGroup);
        return message.text == group
            ? AppStrings.t(AppStringKeys.tdMessageMemberLeftChannel)
            : null;
      case 'messageSupergroupChatCreate':
        return AppStrings.t(AppStringKeys.tdMessageChannelCreated);
      case 'messageVideoChatStarted':
        return AppStrings.t(AppStringKeys.tdMessageChannelVideoChatStarted);
      case 'messageVideoChatEnded':
        return AppStrings.t(AppStringKeys.tdMessageChannelVideoChatEnded);
      case 'messageChatBoost':
        final group = AppStrings.t(AppStringKeys.tdMessageBoostedGroup);
        return message.text == group
            ? AppStrings.t(AppStringKeys.tdMessageBoostedChannel)
            : null;
      default:
        return null;
    }
  }

  static List<int> serviceUserIds(
    Map<String, dynamic>? content,
    int? senderId,
  ) {
    switch (content?.type) {
      case 'messageChatAddMembers':
        return content?.int64Array('member_user_ids') ??
            content?.int64Array('user_ids') ??
            const <int>[];
      case 'messageChatJoinByLink':
      case 'messageChatJoinByRequest':
      case 'messageChatBoost':
      case 'messageChatAddedToCommunity':
      case 'messageChatRemovedFromCommunity':
        return senderId != null && senderId > 0 ? [senderId] : const <int>[];
      case 'messageChatDeleteMember':
        final userId = content?.int64('user_id');
        return userId != null && userId > 0 ? [userId] : const <int>[];
      default:
        return actorServiceTypes.contains(content?.type) &&
                senderId != null &&
                senderId > 0
            ? [senderId]
            : const <int>[];
    }
  }

  /// Service messages that say what was done and leave out by whom.
  static const actorServiceTypes = {
    'messageChatChangeTitle',
    'messageChatChangePhoto',
    'messageChatDeletePhoto',
    'messageChatHasProtectedContentToggled',
    'messageChatHasProtectedContentDisableRequested',
    'messagePinMessage',
    'messageChatSetMessageAutoDeleteTime',
    'messageBasicGroupChatCreate',
    'messageSupergroupChatCreate',
    'messageVideoChatStarted',
    'messageVideoChatScheduled',
    'messageInviteVideoChatParticipants',
    'messageForumTopicCreated',
    'messageForumTopicEdited',
    'messageForumTopicIsClosedToggled',
    'messageForumTopicIsHiddenToggled',
    'messageChatSetBackground',
    'messageChatSetTheme',
    'messagePollOptionAdded',
    'messagePollOptionDeleted',
    'messageChatJoinFromCommunity',
    'messageScreenshotTaken',
    'messageSuggestProfilePhoto',
    'messageSuggestBirthdate',
    'messageGameScore',
    'messageChecklistTasksDone',
    'messageChecklistTasksAdded',
  };

  static String formatDuration(int seconds) {
    if (seconds <= 0) {
      return AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff);
    }
    if (seconds % 86400 == 0) {
      final days = seconds ~/ 86400;
      return days == 1
          ? AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneDay)
          : AppStrings.t(AppStringKeys.tdMessageDaysDuration, {'value1': days});
    }
    if (seconds % 3600 == 0) {
      final hours = seconds ~/ 3600;
      return AppStrings.t(AppStringKeys.tdMessageHoursDuration, {
        'value1': hours,
      });
    }
    if (seconds % 60 == 0) {
      final minutes = seconds ~/ 60;
      return AppStrings.t(AppStringKeys.tdMessageMinutesDuration, {
        'value1': minutes,
      });
    }
    return AppStrings.t(AppStringKeys.tdMessageSecondsDuration, {
      'value1': seconds,
    });
  }

  // MARK: Files

  static TdFileRef? smallPhoto(Map<String, dynamic>? photoInfo) {
    if (photoInfo == null) return null;
    final thumb = decodeMiniThumb(photoInfo.obj('minithumbnail'));
    final small = photoInfo.obj('small');
    final id = small?.integer('id');
    if (small == null || id == null) return null;
    final ref = fileRef(small, miniThumb: thumb);
    if (ref == null) return null;
    return TdFileRef(
      id: ref.id,
      localPath: ref.localPath,
      size: ref.size,
      miniThumb: ref.miniThumb,
      thumbnail: ref.thumbnail,
      hasAnimation: photoInfo.boolean('has_animation') ?? false,
      photoId: photoInfo.int64('id'),
    );
  }

  /// The largest stored profile photo for a full-size preview, with the
  /// stripped minithumbnail kept as the initial placeholder. Falls back to the
  /// small file when a photo only carries one size.
  static TdFileRef? previewPhoto(Map<String, dynamic>? photoInfo) {
    if (photoInfo == null) return null;
    final thumb = decodeMiniThumb(photoInfo.obj('minithumbnail'));
    final big = fileRef(photoInfo.obj('big'), miniThumb: thumb);
    if (big == null) return smallPhoto(photoInfo);
    final small = smallPhoto(photoInfo);
    return TdFileRef(
      id: big.id,
      localPath: big.localPath,
      size: big.size,
      miniThumb: big.miniThumb ?? small?.miniThumb,
      thumbnail: big.thumbnail ?? (small?.id == big.id ? null : small),
      hasAnimation: photoInfo.boolean('has_animation') ?? false,
      photoId: photoInfo.int64('id'),
    );
  }

  static TdFileRef? fileRef(
    Map<String, dynamic>? file, {
    String? fileName,
    String? mimeType,
    Uint8List? miniThumb,
    TdFileRef? thumbnail,
  }) {
    final id = file?.integer('id');
    if (file == null || id == null) return null;
    final normalizedThumbnail = thumbnail?.id == id ? null : thumbnail;
    final local = file.obj('local');
    // TDLib exposes `local.path` as soon as any prefix/range exists. That path
    // is not a decodable whole file until the completion bit is set; treating
    // it as an outgoing/local source bypasses TdFileCenter's download waiter
    // and can leave message media displaying a permanently partial image.
    final completedLocalPath =
        local?.boolean('is_downloading_completed') == true
        ? local?.str('path')
        : null;
    return TdFileRef(
      id: id,
      localPath: completedLocalPath,
      fileName: fileName,
      mimeType: mimeType,
      size: _fileSize(file),
      miniThumb: miniThumb,
      thumbnail: normalizedThumbnail,
    );
  }

  /// The byte size TDLib knows for a file: `size` once the real value is known,
  /// otherwise the server's estimate.
  static int? _fileSize(Map<String, dynamic>? file) {
    final size = file?.integer('size') ?? 0;
    if (size > 0) return size;
    final expected = file?.integer('expected_size') ?? 0;
    return expected > 0 ? expected : null;
  }

  static Map<String, dynamic> bestPhotoSize(List<Map<String, dynamic>> sizes) {
    return sizes.reduce((a, b) => _photoArea(a) >= _photoArea(b) ? a : b);
  }

  static Map<String, dynamic>? photoThumbnailSize(
    List<Map<String, dynamic>> sizes,
    Map<String, dynamic> best,
  ) {
    final candidates =
        sizes
            .where((size) => size.obj('photo')?.integer('id') != null)
            .where(
              (size) =>
                  size.obj('photo')?.integer('id') !=
                  best.obj('photo')?.integer('id'),
            )
            .toList()
          ..sort((a, b) => _photoArea(a).compareTo(_photoArea(b)));
    if (candidates.isEmpty) return null;

    Map<String, dynamic>? preferred;
    for (final candidate in candidates) {
      final longestSide = [
        candidate.integer('width') ?? 0,
        candidate.integer('height') ?? 0,
      ].reduce((a, b) => a > b ? a : b);
      if (longestSide <= 640) preferred = candidate;
    }
    return preferred ?? candidates.first;
  }

  static int _photoArea(Map<String, dynamic> size) {
    final width = size.integer('width') ?? 0;
    final height = size.integer('height') ?? 0;
    return width * height;
  }

  /// MemoryImage's cache key is the byte list's identity, so a fresh decode per
  /// parse re-decodes the same thumbnail and burns an ImageCache slot that then
  /// evicts a genuinely expensive photo. Same base64 in, same instance out.
  static final Map<String, Uint8List> _miniThumbs = {};
  static const _maxMiniThumbs = 128;

  static Uint8List? decodeMiniThumb(Map<String, dynamic>? mini) {
    final b64 = mini?.str('data');
    if (b64 == null) return null;
    final interned = _miniThumbs[b64];
    if (interned != null) return interned;
    try {
      final bytes = base64Decode(b64);
      if (_miniThumbs.length >= _maxMiniThumbs) {
        _miniThumbs.remove(_miniThumbs.keys.first);
      }
      _miniThumbs[b64] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  // MARK: Users

  /// A TDLib account whose owner deleted it. It keeps its id and history, but
  /// has no name of its own and can receive nothing.
  static bool isDeletedUser(Map<String, dynamic> user) =>
      user.obj('type')?.type == 'userTypeDeleted';

  static String userName(Map<String, dynamic> user) {
    if (isDeletedUser(user)) {
      return AppStrings.t(AppStringKeys.chatDeletedAccountName);
    }
    final first = user.str('first_name') ?? '';
    final last = user.str('last_name') ?? '';
    final full = [first, last].where((s) => s.isNotEmpty).join(' ');
    if (full.isNotEmpty) return full;
    final usernames = activeUsernames(user);
    if (usernames.isNotEmpty) return '@${usernames.first}';
    return AppStrings.t(AppStringKeys.chatUserFallbackName, {
      'value1': user.int64('id') ?? 0,
    });
  }

  /// Enabled usernames in TDLib's display-priority order.
  ///
  /// `active_usernames` includes enabled collectible usernames and defines the
  /// primary username as its first entry. Older/incomplete payloads may omit
  /// that array, so only then do we fall back to `editable_username`.
  static List<String> activeUsernames(Map<String, dynamic> user) {
    final usernames = user.obj('usernames');
    if (usernames == null) return const [];

    final active = usernames['active_usernames'];
    final candidates = active is List
        ? active.whereType<String>()
        : <String>[
            if ((usernames.str('editable_username') ?? '').isNotEmpty)
              usernames.str('editable_username')!,
          ];
    final result = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      final normalized = candidate.trim().replaceFirst(RegExp(r'^@+'), '');
      if (normalized.isEmpty || !seen.add(normalized.toLowerCase())) continue;
      result.add(normalized);
    }
    return List.unmodifiable(result);
  }

  /// The custom emoji that represents a TDLib `emojiStatus` in compact UI.
  ///
  /// Regular statuses expose `custom_emoji_id`, while upgraded gifts expose
  /// their display model through `model_custom_emoji_id`.
  static int emojiStatusCustomEmojiId(Map<String, dynamic>? emojiStatus) {
    final type = emojiStatus?.obj('type');
    return type?.int64('custom_emoji_id') ??
        type?.int64('model_custom_emoji_id') ??
        emojiStatus?.int64('custom_emoji_id') ??
        emojiStatus?.int64('model_custom_emoji_id') ??
        0;
  }

  static final _nonDigitsRegExp = RegExp(r'\D');

  /// Formats a raw TDLib phone number (digits, no +) to international form via
  /// libphonenumber metadata (e.g. `+61 412 345 678`). Falls back to `+<digits>`.
  static String formatPhone(String? raw) {
    final d = (raw ?? '').replaceAll(_nonDigitsRegExp, '');
    if (d.isEmpty) return '';
    try {
      final util = PhoneNumberUtil.instance;
      final number = util.parse('+$d', null);
      return util.format(number, PhoneNumberFormat.international);
    } catch (_) {
      return '+$d';
    }
  }

  static String userStatus(Map<String, dynamic> user) {
    // A deleted account has no presence to report (the reference client hides
    // the status line for it altogether).
    if (isDeletedUser(user)) return '';
    switch (user.obj('status')?.type) {
      case 'userStatusOnline':
        return AppStrings.t(AppStringKeys.presenceOnline);
      case 'userStatusRecently':
        return AppStrings.t(AppStringKeys.presenceLastSeenRecently);
      case 'userStatusOffline':
        return _lastOnlineText(user.obj('status')?.integer('was_online') ?? 0);
      case 'userStatusLastWeek':
        return AppStrings.t(AppStringKeys.presenceLastSeenWithinWeek);
      case 'userStatusLastMonth':
        return AppStrings.t(AppStringKeys.presenceLastSeenWithinMonth);
      default:
        return '';
    }
  }

  static bool isUserOnline(Map<String, dynamic> user) =>
      user.obj('status')?.type == 'userStatusOnline';

  /// The avatar-dot presence of a TDLib `User.status`, optionally at a given
  /// unix time (tests pin [now]).
  ///
  /// Mirrors the reference client `AndroidUtil.getOnlineColor`: online now, then a
  /// yellow / orange / red dot for a last-seen within 15 / 30 / 60 minutes.
  /// The avatar-dot presence of a TDLib user. Bots never carry one — the
  /// reference client returns no colour for `user.bot` before it even reads the
  /// status, so a bot cannot show up as "online" next to the chat list badge.
  static AvatarPresence userAvatarPresence(
    Map<String, dynamic>? user, {
    int? now,
  }) {
    if (user == null || isBotUser(user) || isDeletedUser(user)) {
      return AvatarPresence.none;
    }
    return avatarPresence(user.obj('status'), now: now);
  }

  static AvatarPresence avatarPresence(
    Map<String, dynamic>? status, {
    int? now,
  }) {
    switch (status?.type) {
      case 'userStatusOnline':
        return AvatarPresence.online;
      case 'userStatusOffline':
        final wasOnline = status?.integer('was_online') ?? 0;
        if (wasOnline <= 0) return AvatarPresence.none;
        final seconds =
            (now ?? DateTime.now().millisecondsSinceEpoch ~/ 1000) - wasOnline;
        if (seconds < 0) return AvatarPresence.online;
        if (seconds < 15 * 60) return AvatarPresence.within15Minutes;
        if (seconds < 30 * 60) return AvatarPresence.within30Minutes;
        if (seconds < 60 * 60) return AvatarPresence.within60Minutes;
        return AvatarPresence.none;
      default:
        return AvatarPresence.none;
    }
  }

  static String _lastOnlineText(int unixSeconds) {
    if (unixSeconds <= 0) {
      return AppStrings.t(AppStringKeys.tdMessageLastSeenUnknown);
    }
    final time = DateTime.fromMillisecondsSinceEpoch(
      unixSeconds * 1000,
    ).toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    if (day == today) {
      return AppStrings.t(AppStringKeys.tdMessageLastSeenTodayTime, {
        'value1': hh,
        'value2': mm,
      });
    }
    if (day == today.subtract(const Duration(days: 1))) {
      return AppStrings.t(AppStringKeys.tdMessageLastSeenYesterdayTime, {
        'value1': hh,
        'value2': mm,
      });
    }
    if (time.year == now.year) {
      return AppStrings.t(AppStringKeys.tdMessageLastSeenMonthDay, {
        'value1': time.month,
        'value2': time.day,
      });
    }
    return AppStrings.t(AppStringKeys.tdMessageLastSeenYearMonthDay, {
      'value1': time.year,
      'value2': time.month,
      'value3': time.day,
    });
  }
}

/// Tuple-equivalent for [TDParse.mediaAttachment].
