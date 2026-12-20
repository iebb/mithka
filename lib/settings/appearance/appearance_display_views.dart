part of 'appearance_view.dart';

class ChatViewAppearanceSettingsView extends StatelessWidget {
  const ChatViewAppearanceSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final desktop = isDesktopTargetPlatform(Theme.of(context).platform);
    const appearance = AppearanceView();
    final stickerSize = appearance._navigationRow(
      context,
      AppStrings.t(AppStringKeys.stickerSizeTitle),
      '${(theme.stickerMediaScale * 100).round()}%',
      () => Navigator.of(context).push(
        AppPageRoute<void>(
          pageBuilder: (_, _, _) => const StickerSizeSettingsView(),
        ),
      ),
      icon: HeroAppIcons.faceSmile.data,
    );
    final replyStyle = appearance._toggleRow(
      context,
      HeroAppIcons.reply.data,
      AppStrings.t(AppStringKeys.appearanceReplySenderStyle),
      theme.replyQuoteSenderStyle,
      (value) => theme.replyQuoteSenderStyle = value,
    );
    final mergeImages = appearance._toggleRow(
      context,
      HeroAppIcons.images.data,
      AppStrings.t(AppStringKeys.appearanceMergeConsecutiveImages),
      theme.groupImageMessages,
      (value) => theme.groupImageMessages = value,
    );
    final alwaysTime = appearance._toggleRow(
      context,
      HeroAppIcons.clock.data,
      AppStrings.t(AppStringKeys.appearanceAlwaysShowMessageTime),
      theme.alwaysShowMessageTime,
      (value) => theme.alwaysShowMessageTime = value,
    );
    final memberTitles = appearance._toggleRow(
      context,
      HeroAppIcons.listCheck.data,
      AppStrings.t(AppStringKeys.appearanceShowGroupMemberTitles),
      theme.showMemberTags,
      (value) => theme.showMemberTags = value,
    );
    final roleTags = appearance._toggleRow(
      context,
      HeroAppIcons.idBadge.data,
      AppStrings.t(AppStringKeys.appearanceShowPlainMemberRoleTags),
      theme.showPlainMemberRoleTags,
      (value) => theme.showPlainMemberRoleTags = value,
    );
    final readability = appearance._navigationRow(
      context,
      AppStrings.t(AppStringKeys.appearanceSenderNameReadability),
      AppStrings.t(switch (theme.senderNameReadabilityMode) {
        SenderNameReadabilityMode.background =>
          AppStringKeys.appearanceSenderNameReadabilityBackground,
        SenderNameReadabilityMode.blend =>
          AppStringKeys.appearanceSenderNameReadabilityBlend,
        SenderNameReadabilityMode.none =>
          AppStringKeys.appearanceSenderNameReadabilityNone,
      }),
      () => Navigator.of(context).push(
        AppPageRoute<void>(
          pageBuilder: (_, _, _) => const SenderNameReadabilitySettingsView(),
        ),
      ),
      icon: HeroAppIcons.eye.data,
    );
    final avatarOnline = appearance._toggleRow(
      context,
      HeroAppIcons.circleUser.data,
      AppStrings.t(AppStringKeys.appearanceAvatarOnlineStatus),
      theme.showAvatarOnlineStatus,
      (value) => theme.showAvatarOnlineStatus = value,
    );
    final avatarPreviewMenu = SettingsSwitchRow(
      key: const ValueKey('appearance-avatar-preview-menu'),
      title: AppStrings.t(AppStringKeys.appearanceAvatarPreviewMenu),
      subtitle: AppStrings.t(
        AppStringKeys.appearanceAvatarPreviewMenuDescription,
      ),
      value: theme.avatarPreviewMenuEnabled,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.circleUser),
      onChanged: (value) => theme.avatarPreviewMenuEnabled = value,
    );
    final wideChannelPosts = SettingsSwitchRow(
      key: const ValueKey('appearance-wide-channel-posts'),
      title: AppStrings.t(AppStringKeys.generalWideChannelPosts),
      subtitle: AppStrings.t(AppStringKeys.generalWideChannelPostsHint),
      value: theme.wideChannelPosts,
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.expand),
      onChanged: (value) => theme.wideChannelPosts = value,
    );
    return _DisplaySectionPage(
      title: AppStrings.t(AppStringKeys.appearanceChatView),
      preview: const _ChatViewSettingsPreview(),
      controls: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceChatViewBubbles),
          ),
          appearance._card(context, [
            // Simple mode only reshapes the phone composer; the desktop
            // composer never changes, so the switch would do nothing there.
            if (!desktop)
              SettingsSwitchRow(
                key: const ValueKey('settings-simple-mode'),
                title: AppStringKeys.appearanceSimpleMode,
                subtitle: AppStringKeys.appearanceSimpleModeDescription,
                value: theme.simpleMode,
                leading: const SettingsLeadingIcon(icon: HeroAppIcons.comment),
                onChanged: (value) => theme.simpleMode = value,
              ),
            replyStyle,
            mergeImages,
            alwaysTime,
            stickerSize,
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceChatViewMembers),
          ),
          appearance._card(context, [
            memberTitles,
            roleTags,
            readability,
            const _NameColorAudienceRow(surface: NameColorSettingsSurface.chat),
            const _StatusEmojiRow(surface: NameColorSettingsSurface.chat),
            avatarOnline,
            avatarPreviewMenu,
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceChatViewChannel),
          ),
          appearance._card(context, [
            SettingsSelectionRow<ChannelBottomBarMode>(
              key: const ValueKey('channel-bottom-bar-row'),
              title: AppStrings.t(AppStringKeys.channelBottomBar),
              value: AppStrings.t(theme.channelBottomBarMode.label),
              menuTitle: AppStringKeys.channelBottomBar,
              menuKey: const ValueKey('channel-bottom-bar-menu'),
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.bell),
              options: [
                for (final mode in ChannelBottomBarMode.values)
                  SettingsSelectionOption<ChannelBottomBarMode>(
                    id: 'channel-bottom-bar-${mode.name}',
                    value: mode,
                    label: AppStrings.t(mode.label),
                    icon: mode.icon,
                  ),
              ],
              isSelected: (mode) => mode == theme.channelBottomBarMode,
              onSelected: (mode) => theme.channelBottomBarMode = mode,
            ),
            wideChannelPosts,
          ]),
        ],
      ),
    );
  }
}

class ChatListAppearanceSettingsView extends StatelessWidget {
  const ChatListAppearanceSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    const appearance = AppearanceView();
    final platform = Theme.of(context).platform;
    final desktop = isDesktopTargetPlatform(platform);
    final archiveMode = theme.archivedChatsDisplayMode.effectiveForPlatform(
      platform: platform,
    );
    final playlistFolder =
        context.watch<PlaylistFolderVisibility?>() ??
        PlaylistFolderVisibility.shared;
    return _DisplaySectionPage(
      title: AppStrings.t(AppStringKeys.appearanceChatList),
      controls: Column(
        key: const ValueKey('chat-list-merged-controls'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          appearance._card(context, [
            if (!desktop)
              SettingsSelectionRow<ChatListSwipeMode>(
                key: const ValueKey('chat-list-swipe-settings-row'),
                title: AppStrings.t(AppStringKeys.gesturesChatListSwipe),
                value: AppStrings.t(theme.chatListSwipeMode.label),
                menuTitle: AppStringKeys.gesturesChatListSwipe,
                menuKey: const ValueKey('chat-list-swipe-menu'),
                leading: const SettingsLeadingIcon(
                  icon: HeroAppIcons.arrowsRightLeft,
                ),
                options: [
                  for (final mode in ChatListSwipeMode.values)
                    SettingsSelectionOption<ChatListSwipeMode>(
                      id: 'chat-list-swipe-mode-${mode.name}',
                      value: mode,
                      label: AppStrings.t(mode.label),
                      subtitle: AppStrings.t(mode.description),
                      icon: mode.icon,
                    ),
                ],
                isSelected: (mode) => mode == theme.chatListSwipeMode,
                onSelected: (mode) => theme.chatListSwipeMode = mode,
              ),
            SettingsSelectionRow<ArchivedChatsDisplayMode>(
              key: const ValueKey('archived-chats-row'),
              title: AppStrings.t(AppStringKeys.appearanceArchivedChats),
              value: AppStrings.t(archiveMode.label),
              menuTitle: AppStringKeys.appearanceArchivedChats,
              menuKey: const ValueKey('archived-chats-menu'),
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.inbox),
              options: [
                for (final mode in ArchivedChatsDisplayMode.values)
                  if (!desktop || mode != ArchivedChatsDisplayMode.pullDown)
                    SettingsSelectionOption<ArchivedChatsDisplayMode>(
                      id: 'archived-chats-${mode.name}',
                      value: mode,
                      label: AppStrings.t(mode.label),
                      icon: AppIconData(mode.icon),
                    ),
              ],
              isSelected: (mode) => mode == archiveMode,
              onSelected: (mode) => theme.archivedChatsDisplayMode = mode,
            ),
            if (!desktop)
              appearance._toggleRow(
                context,
                HeroAppIcons.magnifyingGlass.data,
                AppStrings.t(AppStringKeys.appearanceShowChatListSearch),
                theme.showChatListSearch,
                (value) => theme.showChatListSearch = value,
              ),
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceChatFolders),
          ),
          appearance._card(context, [
            SettingsSelectionRow<ChatFolderDisplayMode>(
              key: const ValueKey('chat-folder-display-mode-row'),
              title: AppStrings.t(AppStringKeys.chatFolderDisplayModeTitle),
              value: AppStrings.t(theme.chatFolderDisplayMode.label),
              menuTitle: AppStringKeys.chatFolderDisplayModeTitle,
              menuKey: const ValueKey('chat-folder-display-mode-menu'),
              leading: const SettingsLeadingIcon(icon: HeroAppIcons.folder),
              options: [
                for (final mode in ChatFolderDisplayMode.values)
                  SettingsSelectionOption<ChatFolderDisplayMode>(
                    id: 'chat-folder-display-${mode.name}',
                    value: mode,
                    label: AppStrings.t(mode.label),
                    icon: AppIconData(mode.icon),
                  ),
              ],
              isSelected: (mode) => mode == theme.chatFolderDisplayMode,
              onSelected: (mode) => theme.chatFolderDisplayMode = mode,
            ),
            if (theme.chatFolderDisplayMode !=
                ChatFolderDisplayMode.hidden) ...[
              appearance._toggleRow(
                context,
                HeroAppIcons.eyeSlash.data,
                AppStrings.t(AppStringKeys.appearanceHideAllChatsFolder),
                theme.hideAllChatsFolder,
                (value) => theme.hideAllChatsFolder = value,
              ),
              appearance._toggleRow(
                context,
                HeroAppIcons.folder.data,
                AppStrings.t(AppStringKeys.appearanceOpenLastFolder),
                theme.restoreLastFolderOnLaunch,
                (value) => theme.restoreLastFolderOnLaunch = value,
                subtitle: AppStrings.t(
                  AppStringKeys.appearanceOpenLastFolderHint,
                ),
              ),
              appearance._toggleRow(
                context,
                HeroAppIcons.folder.data,
                AppStrings.t(AppStringKeys.featureHidePlaylistFolder),
                playlistFolder.hidden,
                (value) => playlistFolder.hidden = value,
                subtitle: AppStrings.t(
                  AppStringKeys.featureHidePlaylistFolderHint,
                ),
              ),
            ],
            appearance._toggleRow(
              context,
              HeroAppIcons.bell.data,
              AppStrings.t(AppStringKeys.appearanceShowFolderBadges),
              theme.showFolderUnreadBadges,
              (value) => theme.showFolderUnreadBadges = value,
            ),
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceShowNameColors),
          ),
          appearance._card(context, [
            const _NameColorAudienceRow(
              surface: NameColorSettingsSurface.chatList,
            ),
            const _StatusEmojiRow(surface: NameColorSettingsSurface.chatList),
          ]),
          appearance._label(
            context,
            AppStrings.t(AppStringKeys.appearanceUnreadBadge),
          ),
          KeyedSubtree(
            key: const ValueKey('unread-badge-controls'),
            child: appearance._card(context, [
              appearance._toggleRow(
                context,
                HeroAppIcons.message.data,
                AppStrings.t(AppStringKeys.appearanceShowUnreadChatCount),
                theme.unreadBadgeShowsChatCount,
                (value) => theme.unreadBadgeShowsChatCount = value,
              ),
              appearance._toggleRow(
                context,
                HeroAppIcons.bell.data,
                AppStrings.t(AppStringKeys.appearanceCapUnreadCountAt99),
                theme.capUnreadBadgeAt99,
                (value) => theme.capUnreadBadgeAt99 = value,
              ),
              appearance._toggleRow(
                context,
                HeroAppIcons.bell.data,
                AppStrings.t(AppStringKeys.appearanceRoundUnreadCounts),
                theme.roundUnreadCounts,
                (value) => theme.roundUnreadCounts = value,
                subtitle: AppStrings.t(
                  AppStringKeys.appearanceRoundUnreadCountsHint,
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Which surfaces a name colour applies to. A selection row instead of a
/// pushed page: three options do not need their own screen.
class _NameColorAudienceRow extends StatelessWidget {
  const _NameColorAudienceRow({required this.surface});

  final NameColorSettingsSurface surface;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final isChatList = surface == NameColorSettingsSurface.chatList;
    final audience = isChatList
        ? theme.chatListNameColorAudience
        : theme.chatNameColorAudience;
    return SettingsSelectionRow<NameColorAudience>(
      key: ValueKey(
        isChatList
            ? 'chat-list-name-color-audience-row'
            : 'chat-name-color-audience-row',
      ),
      title: AppStrings.t(AppStringKeys.appearanceNameColorAudience),
      value: AppStrings.t(audience.label),
      menuTitle: AppStringKeys.appearanceNameColorAudience,
      menuKey: ValueKey(
        isChatList
            ? 'chat-list-name-color-audience-menu'
            : 'chat-name-color-audience-menu',
      ),
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.wandMagicSparkles),
      options: [
        for (final option in NameColorAudience.values)
          SettingsSelectionOption<NameColorAudience>(
            id: 'name-color-audience-${option.name}',
            value: option,
            label: AppStrings.t(option.label),
            icon: AppIconData(option.icon),
          ),
      ],
      isSelected: (option) => option == audience,
      onSelected: (option) {
        if (isChatList) {
          theme.chatListNameColorAudience = option;
        } else {
          theme.chatNameColorAudience = option;
        }
      },
    );
  }
}

/// How a sender's emoji status is drawn next to the name.
class _StatusEmojiRow extends StatelessWidget {
  const _StatusEmojiRow({required this.surface});

  final NameColorSettingsSurface surface;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final isChatList = surface == NameColorSettingsSurface.chatList;
    final status = isChatList
        ? theme.chatListStatusEmojiMode
        : theme.chatStatusEmojiMode;
    return SettingsSelectionRow<StatusEmojiDisplayMode>(
      key: ValueKey(
        isChatList ? 'chat-list-status-emoji-row' : 'chat-status-emoji-row',
      ),
      title: AppStrings.t(AppStringKeys.appearanceStatusDisplay),
      value: AppStrings.t(status.label),
      menuTitle: AppStringKeys.appearanceStatusDisplay,
      menuKey: ValueKey(
        isChatList ? 'chat-list-status-emoji-menu' : 'chat-status-emoji-menu',
      ),
      leading: const SettingsLeadingIcon(icon: HeroAppIcons.faceSmile),
      options: [
        for (final option in StatusEmojiDisplayMode.values)
          SettingsSelectionOption<StatusEmojiDisplayMode>(
            id: 'status-emoji-${option.name}',
            value: option,
            label: AppStrings.t(option.label),
            icon: AppIconData(option.icon),
          ),
      ],
      isSelected: (option) => option == status,
      onSelected: (option) {
        if (isChatList) {
          theme.chatListStatusEmojiMode = option;
        } else {
          theme.chatStatusEmojiMode = option;
        }
      },
    );
  }
}

class _DisplaySectionPage extends StatelessWidget {
  const _DisplaySectionPage({
    required this.title,
    required this.controls,
    this.preview,
  });

  final String title;
  final Widget? preview;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: title,
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          if (preview != null) ...[
            preview!,
            const SizedBox(height: AppSpacing.xl),
          ],
          controls,
        ],
      ),
    );
  }
}

String _messageBubbleBackgroundLabel(ThemeController theme) {
  if (!theme.messageBubblesEnabled) {
    return AppStrings.t(AppStringKeys.privacyDisabled);
  }
  return AppStrings.t(switch (theme.messageBubbleBackground) {
    MessageBubbleBackground.standard => AppStringKeys.messageBubbleDefault,
    MessageBubbleBackground.midnightAurora =>
      AppStringKeys.messageBubbleMidnightAurora,
    MessageBubbleBackground.solarPorcelain =>
      AppStringKeys.messageBubbleSolarPorcelain,
    MessageBubbleBackground.berryOrbit => AppStringKeys.messageBubbleBerryOrbit,
    MessageBubbleBackground.arcticBlueprint =>
      AppStringKeys.messageBubbleArcticBlueprint,
    MessageBubbleBackground.emberArcade =>
      AppStringKeys.messageBubbleEmberArcade,
    MessageBubbleBackground.lilacConstellation =>
      AppStringKeys.messageBubbleLilacConstellation,
    MessageBubbleBackground.forestFamiliar =>
      AppStringKeys.messageBubbleForestFamiliar,
    MessageBubbleBackground.inkWanderer =>
      AppStringKeys.messageBubbleInkWanderer,
    MessageBubbleBackground.pixelCadet => AppStringKeys.messageBubblePixelCadet,
    MessageBubbleBackground.cosmicMechanic =>
      AppStringKeys.messageBubbleCosmicMechanic,
    MessageBubbleBackground.pastryPal => AppStringKeys.messageBubblePastryPal,
    MessageBubbleBackground.noirDetective =>
      AppStringKeys.messageBubbleNoirDetective,
    MessageBubbleBackground.custom => AppStringKeys.messageBubbleCustom,
  });
}

/// The live preview of the chat-view settings. It shows what the toggles
/// actually change: a reply marker in the current reply style, the sender's
/// online dot, name colours and the album merge — sized to its content, with
/// no gesture handlers of its own (a long press must not open the reaction
/// picker here).
class _ChatViewSettingsPreview extends StatelessWidget {
  const _ChatViewSettingsPreview();

  static final List<ChatMessage> _albumMessages = [
    ChatMessage(
        id: -9101,
        isOutgoing: false,
        text: '',
        date: 1785862260,
        senderId: 42,
        senderName: AppStrings.t(
          AppStringKeys.appearancePreviewAlbumSenderName,
        ),
        senderRole: MemberRole.member,
        senderTitle: AppStrings.t(
          AppStringKeys.appearancePreviewAlbumSenderTitle,
        ),
        senderAccentColorId: 3,
        senderPresence: AvatarPresence.online,
        contentType: 'messagePhoto',
        mediaAlbumId: 91,
        imageWidth: 1600,
        imageHeight: 1200,
        replyToMessageId: -9100,
        replyToSenderAccentColorId: 2,
        image: TdFileRef(
          id: -9101,
          miniThumb: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAADAAAAAkCAYAAADPRbkKAAABoElEQVR42tXPDWsMABzH8f/LQ0Ye8pCHPOQhjzNmbYZ7vt3D7mH3uNt2u+127nbNJIkkkkjakkQSSSStSSKJ9PV/G7938PkYiwH+XQ3ydyHIn26I3/MhfnXC/GyH+dGK8H0uwrdmlK+zUVYbMVamY3ypx/k8FefTxAgfayN8GE/wvprgXTnJ21KSN8UUrwspXuXTvMyleZEd5XlmlGfpDMupDEvJLE8TWZ7EczyO5XgUzfMwkudBaIz7wTHuBQrcvVzgzsUit4eL3LpQ4uZQmRuDZa4PVLh2vsJif5WFc1VMGd/tG8eU8Z0zHlDGt3trmDK+ddoDyvjmyQlMGT9zwgPK+MbxSUwZXz/mAWX85NEpTBlfO+IBZXz1cB1TxlcOeUAZXzo4jSnjCwc8oIzP729gyvjcPg8o4zN7ZzBlfHqPB5Txyd2zmDI+scsDyvj4ziamjI/u8IAyPrx9DlPGB7d5QBkf2NrClPGXtnhAGT+8+QqmjB/a5AFl/ODGNqaMH9jgAWV8f08HU8afXe8BZXzfunlMGd+71gPK+FNruvwHhyS2QTVTO4sAAAAASUVORK5CYII=',
          ),
        ),
      )
      ..replyToSender = AppStrings.t(
        AppStringKeys.appearancePreviewReplySenderName,
      )
      ..replyToPreview = AppStrings.t(
        AppStringKeys.appearancePreviewReplyQuote,
      ),
    ChatMessage(
      id: -9102,
      isOutgoing: false,
      text: AppStrings.t(AppStringKeys.appearancePreviewAlbumCaption),
      date: 1785862260,
      senderId: 42,
      senderName: AppStrings.t(AppStringKeys.appearancePreviewAlbumSenderName),
      senderRole: MemberRole.member,
      senderTitle: AppStrings.t(
        AppStringKeys.appearancePreviewAlbumSenderTitle,
      ),
      senderAccentColorId: 3,
      senderPresence: AvatarPresence.online,
      contentType: 'messagePhoto',
      mediaAlbumId: 91,
      imageWidth: 1200,
      imageHeight: 1600,
      image: TdFileRef(
        id: -9102,
        miniThumb: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAADAAAAAkCAYAAADPRbkKAAABh0lEQVR42tXP5y7DYQCF8f/V0Gq1WrP26l0QI0aMIEaMIEaMGEGMUKu0qCpapaUown0d572M8+H5/nss/18W/t8sGn8+0fj9iYavDzRk2cc76t9ZJoP6twzq0iz1htoX9vyK2qdX1CTSqImzhzSq71OojqVQdfeCqlsWeUblDbtOojKcREWIXT6hPMjOEyg/S8B3GofvmAXiKDt6RNnhI0oPHlC6z/buUbLLdmIo2Y6heItt3qFog61HUbQWReHqLSxlfOEKB5Tx3uUIB4Tx3iUOKOO9i2ZAGO9ZuOGAMN4zzwFlvGfumgPC+IJZMyCML5i5gqWMd0+bAWG8e4oDynj3ZJgDwnjXhBkQxrvGQ7CU8a4xMyCMzx+95IAwPn+EA8p45/AFB4TxziEOKOOdg2ZAGO8YCHJAGO/o54Ay3tF3zgFhfF6vGRDG5/WcwVLG27vNgDDe3sUBZby985QDwnhbhxkQxtvaT2Ap421tZkAYn9t6zAFhfG4LB5TxOc0BDgjjc5oC+Acf2nhjj5N6ogAAAABJRU5ErkJggg==',
        ),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    return Container(
      key: const ValueKey('chat-view-preview'),
      decoration: BoxDecoration(
        color: c.chatBackground,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(color: c.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: RepaintBoundary(
        child: ExcludeSemantics(
          child: TickerMode(
            enabled: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: theme.groupImageMessages
                  ? ImageMediaAlbumBubble(
                      key: const ValueKey('chat-view-preview-album'),
                      messages: _albumMessages,
                      peerTitle: AppStrings.t(
                        AppStringKeys.appearancePreviewGroupTitle,
                      ),
                      isGroup: true,
                      meName: 'You',
                      imageBuilder: _previewAlbumImage,
                    )
                  : Column(
                      children: [
                        for (final message in _albumMessages)
                          MessageBubble(
                            key: ValueKey(
                              'chat-view-preview-message-${message.id}',
                            ),
                            message: message,
                            peerTitle: AppStrings.t(
                              AppStringKeys.appearancePreviewGroupTitle,
                            ),
                            isGroup: true,
                            meName: 'You',
                            showAvatarOnlineStatus:
                                theme.showAvatarOnlineStatus,
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _previewAlbumImage(
    BuildContext context,
    ChatMessage message,
    double width,
    double height,
  ) => Image.memory(
    message.image!.miniThumb!,
    fit: BoxFit.cover,
    gaplessPlayback: true,
  );
}

enum NameColorSettingsSurface { chat, chatList }

extension _DisplayAppearanceHelpers on AppearanceView {
  /// What a single conversation looks like.
  Widget _chatViewNavigationRow(BuildContext context) => KeyedSubtree(
    key: const ValueKey('chat-view-settings-row'),
    child: _navigationRow(
      context,
      AppStrings.t(AppStringKeys.appearanceChatView),
      null,
      () => Navigator.of(context).push(
        AppPageRoute<void>(
          pageBuilder: (_, _, _) => const ChatViewAppearanceSettingsView(),
        ),
      ),
      icon: HeroAppIcons.message.data,
    ),
  );

  List<Widget> _chatListNavigationRows(BuildContext context) => [
    KeyedSubtree(
      key: const ValueKey('chat-list-settings-row'),
      child: _navigationRow(
        context,
        AppStrings.t(AppStringKeys.appearanceChatList),
        null,
        () => Navigator.of(context).push(
          AppPageRoute<void>(
            pageBuilder: (_, _, _) => const ChatListAppearanceSettingsView(),
          ),
        ),
        icon: HeroAppIcons.listCheck.data,
      ),
    ),
  ];

  Widget _avatarsAndSidebarControls(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return KeyedSubtree(
      key: const ValueKey('avatars-sidebar-controls'),
      child: _card(context, [
        _toggleRow(
          context,
          HeroAppIcons.users.data,
          AppStrings.t(AppStringKeys.appearanceRoundGroupAvatars),
          theme.circularGroupAvatars,
          (value) => theme.circularGroupAvatars = value,
        ),
        _toggleRow(
          context,
          HeroAppIcons.play.data,
          AppStrings.t(AppStringKeys.appearanceAnimateAvatars),
          theme.animateAvatars,
          (value) => theme.animateAvatars = value,
        ),
        KeyedSubtree(
          key: const ValueKey('appearance-saved-messages-identity'),
          child: _toggleRow(
            context,
            HeroAppIcons.bookmark.data,
            AppStrings.t(AppStringKeys.generalShowSavedMessagesIdentity),
            theme.showSavedMessagesIdentity,
            (value) => theme.showSavedMessagesIdentity = value,
          ),
        ),
      ]),
    );
  }

  Widget _interfaceSizeCard(BuildContext context, ThemeController theme) {
    return SettingsPanel(
      clipBehavior: Clip.antiAlias,
      child: InterfaceScaleControl(
        value: theme.interfaceScale,
        renderedScale: theme.renderedInterfaceScale,
        onChanged: (value) => theme.interfaceScale = value,
      ),
    );
  }

  Widget _interfaceSizePreview(BuildContext context, ThemeController theme) {
    final c = context.colors;
    return _previewCard(
      context,
      title: AppStrings.t(AppStringKeys.appearanceInterfaceSize),
      value: theme.interfaceScale,
      valueLabel: InterfaceScaleSteps.percent(theme.interfaceScale),
      child: Container(
        decoration: BoxDecoration(
          color: c.groupedBackground,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(color: c.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    AppIcon(
                      HeroAppIcons.chevronLeft,
                      size: AppIconSize.lg,
                      color: c.textPrimary,
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(
                      child: Text(
                        AppStrings.t(AppStringKeys.appearanceTitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSize.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const InsetDivider(leadingInset: 0),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppTheme.brand.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(
                      HeroAppIcons.message,
                      size: AppIconSize.xl,
                      color: AppTheme.brand,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(AppStringKeys.savedMessages),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          AppStrings.t(AppStringKeys.appearanceChatView),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.footnote,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Text(
                    '10:42',
                    style: TextStyle(
                      fontSize: AppTextSize.caption,
                      color: c.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewCard(
    BuildContext context, {
    required String title,
    required double value,
    String? valueLabel,
    required Widget child,
  }) {
    final c = context.colors;
    return SettingsPanel(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTextSize.footnote,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Text(
                valueLabel ?? '${(value * 100).round()}%',
                style: TextStyle(
                  fontSize: AppTextSize.footnote,
                  color: AppTheme.brand,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          child,
        ],
      ),
    );
  }

  Widget _label(BuildContext _, String t) => SettingsSectionHeader.text(t);

  Widget _card(BuildContext _, List<Widget> rows) {
    // A card that follows another card without a section header between them
    // (app icon → theme toggles, theme/wallpaper → mode) still needs a gap;
    // the header's own top padding only separates labelled sections.
    return SettingsCard.rows(
      rows: rows,
      margin: const EdgeInsets.only(bottom: AppSpacing.lg),
    );
  }

  Widget _choiceRow(
    BuildContext _,
    IconData icon,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return SettingsRow(
      title: label,
      leading: SettingsLeadingIcon(icon: AppIconData(icon)),
      onTap: onTap,
      showChevron: false,
      trailing: selected
          ? AppIcon(
              HeroAppIcons.check,
              size: AppIconSize.lg,
              color: AppTheme.brand,
            )
          : null,
    );
  }

  Widget _toggleRow(
    BuildContext context,
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool>? onChanged, {
    String? subtitle,
  }) {
    final enabled = onChanged != null;
    return SettingsSwitchRow(
      title: label,
      subtitle: subtitle,
      value: value,
      leading: SettingsLeadingIcon(
        icon: AppIconData(icon),
        color: enabled ? AppTheme.brand : context.colors.textTertiary,
      ),
      enabled: enabled,
      onChanged: onChanged ?? (_) {},
    );
  }

  Widget _navigationRow(
    BuildContext _,
    String label,
    String? value,
    VoidCallback onTap, {
    IconData? icon,
    Widget? preview,
    double? minimumTapExtent,
  }) {
    Widget? leading;
    if (icon != null) {
      leading = SettingsLeadingIcon(icon: AppIconData(icon));
    } else if (preview != null) {
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: preview,
      );
    }
    final row = SettingsRow(
      title: label,
      value: value ?? '',
      leading: leading,
      onTap: minimumTapExtent == null ? onTap : null,
    );
    if (minimumTapExtent == null) return row;
    return AppInteractiveSurface(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minimumTapExtent),
        child: IgnorePointer(child: row),
      ),
    );
  }
}

class ChatFolderSettingsView extends StatelessWidget {
  const ChatFolderSettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final playlistFolder =
        context.watch<PlaylistFolderVisibility?>() ??
        PlaylistFolderVisibility.shared;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.appearanceChatFolders),
      onBack: () => Navigator.of(context).pop(),
      child: SettingsListView(
        children: [
          const AppearanceView()._card(context, [
            for (final mode in ChatFolderDisplayMode.values)
              const AppearanceView()._choiceRow(
                context,
                mode.icon,
                mode.label,
                theme.chatFolderDisplayMode == mode,
                () => theme.chatFolderDisplayMode = mode,
              ),
          ]),
          if (theme.chatFolderDisplayMode != ChatFolderDisplayMode.hidden)
            const AppearanceView()._card(context, [
              const AppearanceView()._toggleRow(
                context,
                HeroAppIcons.eyeSlash.data,
                AppStrings.t(AppStringKeys.appearanceHideAllChatsFolder),
                theme.hideAllChatsFolder,
                (value) => theme.hideAllChatsFolder = value,
              ),
              const AppearanceView()._toggleRow(
                context,
                HeroAppIcons.folder.data,
                AppStrings.t(AppStringKeys.appearanceOpenLastFolder),
                theme.restoreLastFolderOnLaunch,
                (value) => theme.restoreLastFolderOnLaunch = value,
                subtitle: AppStrings.t(
                  AppStringKeys.appearanceOpenLastFolderHint,
                ),
              ),
              const AppearanceView()._toggleRow(
                context,
                HeroAppIcons.folder.data,
                AppStrings.t(AppStringKeys.featureHidePlaylistFolder),
                playlistFolder.hidden,
                (value) => playlistFolder.hidden = value,
                subtitle: AppStrings.t(
                  AppStringKeys.featureHidePlaylistFolderHint,
                ),
              ),
            ]),
          const AppearanceView()._label(
            context,
            AppStrings.t(AppStringKeys.appearanceUnreadBadge),
          ),
          // Only the folder-specific toggle lives here. The shared unread
          // cap/round switches are global, so they have a single home in the
          // chat-list unread-badge card rather than being repeated per surface.
          const AppearanceView()._card(context, [
            const AppearanceView()._toggleRow(
              context,
              HeroAppIcons.bell.data,
              AppStrings.t(AppStringKeys.appearanceShowFolderBadges),
              theme.showFolderUnreadBadges,
              (value) => theme.showFolderUnreadBadges = value,
            ),
          ]),
        ],
      ),
    );
  }
}
