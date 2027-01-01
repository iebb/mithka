//
//  profile_detail_view.dart
//
//  A user's profile page (个人资料), reached by tapping a contact: a profile
//  color cover with the avatar overlapping the bottom-left, name beside
//  it, compact detail rows, and a fixed bottom bar (音视频通话 / 发消息).
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/app_haptics.dart';
import 'package:provider/provider.dart';

import '../app/desktop/desktop_image_preview_window.dart';
import '../app/desktop/desktop_window_controls.dart';
import '../app/ipad_window_chrome.dart';
import '../app/primary_chat_launcher.dart';
import '../call/call_availability.dart';
import '../call/call_manager.dart';
import '../chat/appearance/chat_wallpaper.dart';
import '../chat/chat_first_contact_info.dart';
import '../chat/chat_picker_view.dart';
import '../chat/links_search/chat_search_view.dart';
import '../chat/links_search/link_handler.dart';
import '../chat/media/full_image_viewer.dart';
import '../chat/media/music_player_controller.dart';
import '../chat/messages/telegram_rich_text.dart';
import '../chat/mini_apps/telegram_mini_app_view.dart';
import '../chat/secret_chat_service.dart';
import '../chat/stickers/custom_emoji.dart';
import '../chat/stickers/sticker_item.dart';
import '../chat/stickers/sticker_preview.dart';
import '../components/app_anchored_menu.dart';
import '../components/app_confirm_dialog.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/confirm_dialog.dart';
import '../components/labeled_tap.dart';
import '../components/peer_trust_badge.dart';
import '../components/photo_avatar.dart';
import '../components/settings_window_chrome.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/vip_badge.dart';
import '../moments/story_management_view.dart';
import '../moments/story_viewer_view.dart';
import '../platform/adaptive_platform.dart';
import '../platform/ohos_support.dart';
import '../settings/local_premium.dart';
import '../settings/privacy_security/blocked_user_service.dart';
import '../settings/profile_account/edit_field_view.dart';
import '../settings/profile_account/edit_profile_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/peer_trust.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'bot_info_edit_view.dart';
import 'profile_common_groups_view.dart';
import 'profile_contact_management_view.dart';
import 'profile_contact_service.dart';
import 'profile_gifts.dart';
import 'profile_header_background.dart';
import 'profile_identity_summary.dart';
import 'profile_link.dart';
import 'profile_username_pill.dart';
import 'registration_date_estimate.dart';

@visibleForTesting
bool profileFeaturedPhotosUseDesktopWindow(
  TargetPlatform platform, {
  bool isWeb = kIsWeb,
  bool hasProfileActions = false,
  bool hasAnimation = false,
}) =>
    !isWeb &&
    !hasProfileActions &&
    // The preview window renders still files only, so a gallery that carries a
    // motion variant opens in the in-app viewer instead, where it can play.
    !hasAnimation &&
    isDesktopTargetPlatform(platform);

class ProfileDetailView extends StatefulWidget {
  const ProfileDetailView({
    super.key,
    required this.userId,
    this.name = '',
    this.showBackButton = true,
  });
  final int userId;
  final String name;
  final bool showBackButton;

  @override
  State<ProfileDetailView> createState() => _ProfileDetailViewState();
}

class _ProfileDetailViewState extends State<ProfileDetailView> {
  String _name = '';
  List<String> _usernames = const [];
  String _phone = '';
  String _bio = '';
  List<MessageTextEntity> _bioEntities = const [];
  TdFileRef? _photo;
  int _dc = 0;
  Offset? _idMenuTapPos;
  bool _isOnline = false;
  bool _isPremium = false;
  int _emojiStatusId = 0;
  int _accentColorId = -1;
  int _profileAccentColorId = -1;
  int _profileIconId = 0;
  StreamSubscription<Map<String, dynamic>>? _appearanceSubscription;
  String _statusText = '';
  int? _chatId;
  List<_FeaturedProfilePhoto> _photos = []; // 精选照片 — profile-photo history
  String _birthday = '';
  String _location = '';
  String _businessHours = '';
  int _commonGroupCount = 0;
  Map<String, dynamic>? _formattedNote;
  String get _note => _formattedNote?.str('text') ?? '';
  int _personalChatId = 0;
  String _personalChatTitle = '';
  TdFileRef? _personalChatPhoto;
  int _personalChatMemberCount = 0;
  String _personalChatLastMessage = '';
  List<MessageTextEntity> _personalChatLastEntities = const [];
  int _personalChatLastDate = 0;
  int _communityId = 0;
  String _communityTitle = '';
  PeerTrust _trust = PeerTrust.none;
  bool _canBeCalled = true;
  bool _canBeVideoCalled = true;
  bool _botHasMainWebApp = false;
  bool _botCanJoinGroups = false;
  bool _botCanBeEdited = false;
  int _giftCount = 0;
  List<StickerItem> _gifts = const [];
  List<int> _postStoryIds = const [];
  List<int> _archivedStoryIds = const [];

  /// The profile's saved track (`userFullInfo.first_profile_audio`).
  MessageMusic? _music;

  /// Every saved track on the profile, in order. The bar shows the first;
  /// playing it walks the whole list, not just the top track.
  List<MessageMusic> _profileAudios = const [];
  bool _musicPressed = false;
  bool _hideIdentity = false;
  bool _isMe = false;
  bool _isContact = true;
  bool _isBlocked = false;
  String _firstName = '';
  String _lastName = '';
  String _rawPhone = '';
  bool _isBot = false;
  bool _isDeleted = false;
  bool _isRegularUser = false;
  bool _hasLoadedUser = false;
  bool _isCreatingSecretChat = false;
  ChatFirstContactInfo? _accountInfo; // Telegram's own registration month
  final ChatWallpaperController _wallpaperController =
      ChatWallpaperController.shared;

  @override
  void initState() {
    super.initState();
    _wallpaperController.addListener(_onWallpaperChanged);
    _name = widget.name;
    _appearanceSubscription = TdClient.shared
        .updatesOfAny(const [
          'updateUser',
          'updateAccentColors',
          'updateProfileAccentColors',
        ])
        .listen((update) {
          if (!mounted) return;
          if (update.type == 'updateUser') {
            final user = update.obj('user');
            if (user == null || user.int64('id') != widget.userId) return;
            setState(() => _applyAppearance(user));
          } else {
            setState(() {});
          }
        });
    _load();
  }

  @override
  void dispose() {
    _wallpaperController.removeListener(_onWallpaperChanged);
    _appearanceSubscription?.cancel();
    super.dispose();
  }

  void _onWallpaperChanged() {
    if (mounted) setState(() {});
  }

  void _applyAppearance(Map<String, dynamic> user) {
    _accentColorId = user.integer('accent_color_id') ?? -1;
    _profileAccentColorId = user.integer('profile_accent_color_id') ?? -1;
    _profileIconId = user.int64('profile_background_custom_emoji_id') ?? 0;
    _emojiStatusId = TDParse.emojiStatusCustomEmojiId(user.obj('emoji_status'));
    _isPremium = user.boolean('is_premium') ?? false;
  }

  Future<void> _load() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      if (mounted) {
        setState(() => _isMe = me.int64('id') == widget.userId);
      }
    } catch (_) {}
    try {
      final user = await TdClient.shared.query({
        '@type': 'getUser',
        'user_id': widget.userId,
      });
      if (mounted) {
        setState(() {
          _name = TDParse.userName(user);
          _firstName = user.str('first_name') ?? '';
          _lastName = user.str('last_name') ?? '';
          _usernames = TDParse.activeUsernames(user);
          _rawPhone = user.str('phone_number') ?? '';
          _phone = TDParse.formatPhone(_rawPhone);
          _photo = TDParse.smallPhoto(user.obj('profile_photo'));
          _dc =
              dcIdFromRemoteFileId(
                user
                    .obj('profile_photo')
                    ?.obj('small')
                    ?.obj('remote')
                    ?.str('id'),
              ) ??
              0;
          _isOnline = TDParse.isUserOnline(user);
          // Our own profile overlays the self-build local-premium switch;
          // other users keep the raw server value.
          _isPremium = _isMe
              ? LocalPremium.shared.premiumForMe(
                  user.boolean('is_premium') ?? false,
                )
              : user.boolean('is_premium') ?? false;
          _isContact = _isMe || (user.boolean('is_contact') ?? false);
          _isBot = TDParse.isBotUser(user);
          _isDeleted = TDParse.isDeletedUser(user);
          _isRegularUser = user.obj('type')?.type == 'userTypeRegular';
          _trust = PeerTrust.of(user);
          _botHasMainWebApp =
              user.obj('type')?.boolean('has_main_web_app') ?? false;
          _botCanJoinGroups =
              user.obj('type')?.boolean('can_join_groups') ?? false;
          _botCanBeEdited = user.obj('type')?.boolean('can_be_edited') ?? false;
          _hasLoadedUser = true;
          _statusText = TDParse.userStatus(user);
        });
      }
    } catch (_) {}
    try {
      final full = await TdClient.shared.query({
        '@type': 'getUserFullInfo',
        'user_id': widget.userId,
      });
      if (mounted) {
        final business = full.obj('business_info');
        final giftCount = full.integer('gift_count') ?? 0;
        setState(() {
          _bio = full.obj('bio')?.str('text') ?? '';
          _bioEntities = TDParse.textEntities(full.obj('bio'));
          _birthday = _formatBirthday(full.obj('birthdate'));
          _location = business?.obj('location')?.str('address') ?? '';
          _businessHours = _formatBusinessHours(
            business?.obj('local_opening_hours') ??
                business?.obj('opening_hours'),
          );
          _giftCount = giftCount;
          _commonGroupCount = full.integer('group_in_common_count') ?? 0;
          _formattedNote = full.obj('note');
          _personalChatId = full.int64('personal_chat_id') ?? 0;
          _communityId = full.int64('community_id') ?? 0;
          // TDLib reports the block state on the full info itself; the
          // service snapshot is only a fallback for the action's own result.
          _isBlocked = full.obj('block_list')?.type == 'blockListMain';
          _canBeCalled = full.boolean('can_be_called') ?? true;
          _canBeVideoCalled = full.boolean('supports_video_calls') ?? true;
          // Telegram keeps the saved track here for every account, our own
          // included: `music` / `business_info.music` are free-text fields,
          // not the track, and carry nothing playable.
          _music = TDParse.musicFromAudio(full.obj('first_profile_audio'));
        });
        if (_personalChatId != 0) {
          unawaited(_resolveChatTitle(_personalChatId, isPersonal: true));
        }
        if (_communityId != 0) {
          unawaited(_resolveChatTitle(_communityId, isPersonal: false));
        }
        if (giftCount > 0) unawaited(_loadGifts());
        if (_music != null) unawaited(_loadProfileAudios());
      }
    } catch (_) {}
    try {
      final res = await TdClient.shared.query({
        '@type': 'getUserProfilePhotos',
        'user_id': widget.userId,
        'offset': 0,
        'limit': 12,
      });
      final raw = res.objects('photos') ?? const <Map<String, dynamic>>[];
      final photos = <_FeaturedProfilePhoto>[];
      for (final p in raw) {
        final id = p.int64('id') ?? 0;
        final sizes = p.objects('sizes') ?? const <Map<String, dynamic>>[];
        if (id == 0 || sizes.isEmpty) continue;
        final best = sizes.reduce(
          (a, b) =>
              (a.integer('width') ?? 0) >= (b.integer('width') ?? 0) ? a : b,
        );
        final ref = TDParse.fileRef(best.obj('photo'));
        if (ref != null) {
          photos.add(
            _FeaturedProfilePhoto(
              id: id,
              file: ref,
              animation: _featuredPhotoAnimationFile(p),
            ),
          );
        }
      }
      if (mounted) setState(() => _photos = photos);
    } catch (_) {}
    try {
      final chat = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': widget.userId,
        'force': false,
      });
      final chatId = chat.int64('id');
      // Telegram only attaches account_info to the action bar of a private chat
      // it considers worth a second look, so this is a bonus: the registration
      // row falls back to the user-ID estimate when it is absent. A month
      // Telegram did report stays true after the bar goes away — becoming a
      // contact removes it — so the last known value is kept.
      final accountInfo = ChatFirstContactInfo.fromActionBar(
        chat.obj('action_bar'),
      );
      if (!mounted) return;
      setState(() {
        _accountInfo = accountInfo ?? _accountInfo;
        if (chatId != null) _chatId = chatId;
      });
      if (chatId == null) return;
      unawaited(_wallpaperController.load(chatId));
      unawaited(_loadStoryCollections(chatId));
    } catch (_) {}
  }

  Future<void> _resolveChatTitle(int chatId, {required bool isPersonal}) async {
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      if (!mounted) return;
      final title = chat.str('title') ?? '';
      final photo = TDParse.smallPhoto(chat.obj('photo'));
      setState(() {
        if (isPersonal) {
          if (_personalChatId == chatId) {
            _personalChatTitle = title;
            _personalChatPhoto = photo;
          }
        } else {
          if (_communityId == chatId) _communityTitle = title;
        }
      });
      // The personal-channel card shows the subscriber count. There is no
      // `getChatFullInfo` in TDLib's scheme — `member_count` lives on
      // supergroupFullInfo, so the chat's supergroup id feeds
      // getSupergroupFullInfo.
      if (isPersonal) {
        final supergroupId = chat.obj('type')?.int64('supergroup_id');
        if (supergroupId != null && supergroupId > 0) {
          try {
            final full = await TdClient.shared.query({
              '@type': 'getSupergroupFullInfo',
              'supergroup_id': supergroupId,
            });
            if (!mounted) return;
            setState(() {
              if (_personalChatId == chatId) {
                _personalChatMemberCount = full.integer('member_count') ?? 0;
              }
            });
          } catch (_) {}
        }
        unawaited(_loadPersonalChannelLastMessage(chatId));
      }
    } catch (_) {}
  }

  /// The personal-channel card previews the channel's latest message like the
  /// reference client's profile channel cell. Only a text message carries a
  /// preview here; other content leaves the title row uncluttered.
  Future<void> _loadPersonalChannelLastMessage(int chatId) async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': 0,
        'offset': 0,
        'limit': 1,
        'only_local': false,
      });
      if (!mounted) return;
      final messages =
          res.objects('messages') ?? const <Map<String, dynamic>>[];
      if (messages.isEmpty) return;
      final msg = messages.first;
      final content = msg.obj('content') ?? const <String, dynamic>{};
      final parsed = TDParse.message(msg, isChannel: true);
      final date = msg.integer('date') ?? 0;
      // Read the content directly: a messageRichMessage keeps its text in
      // blocks (message.text is empty), so messagePreviewText would lose it to
      // the generic "[消息]" label. TDParse.messageText / messageTextEntities
      // flatten rich messages and keep their formatting.
      final isAlbum = parsed != null && parsed.mediaAlbumId != 0;
      final String preview;
      if (parsed == null) {
        preview = '';
      } else if (isAlbum) {
        final caption =
            TDParse.formattedTextForContent(content)?.str('text')?.trim() ?? '';
        preview = caption.isEmpty
            ? AppStrings.t(AppStringKeys.chatInfoAlbum)
            : '${AppStrings.t(AppStringKeys.chatInfoAlbum)} · $caption';
      } else {
        preview = TDParse.messageText(content, isChannel: true).trim();
      }
      setState(() {
        if (_personalChatId == chatId) {
          _personalChatLastEntities = isAlbum
              ? const []
              : TDParse.messageTextEntities(content);
          _personalChatLastMessage = preview;
          _personalChatLastDate = date;
        }
      });
    } catch (_) {}
  }

  /// Loads every saved track so the music bar can play the whole list, not
  /// just the first track shown on the profile.
  Future<void> _loadProfileAudios() async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getUserProfileAudios',
        'user_id': widget.userId,
        'offset': 0,
        'limit': 100,
      });
      final audios = <MessageMusic>[];
      for (final a in res.objects('audios') ?? const <Map<String, dynamic>>[]) {
        final music = TDParse.musicFromAudio(a);
        if (music != null) audios.add(music);
      }
      if (!mounted) return;
      setState(() => _profileAudios = audios);
    } catch (_) {}
  }

  Future<void> _loadGifts() async {
    try {
      final response = await TdClient.shared.query({
        '@type': 'getReceivedGifts',
        'business_connection_id': '',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': widget.userId},
        'collection_id': 0,
        'exclude_unsaved': true,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'exclude_without_colors': false,
        'exclude_hosted': false,
        'sort_by_price': false,
        'offset': '',
        'limit': 12,
      });
      final gifts = parseReceivedGiftStickers(response);
      if (!mounted) return;
      setState(() {
        _giftCount = response.integer('total_count') ?? _giftCount;
        _gifts = gifts;
      });
    } catch (_) {}
  }

  // MARK: - Actions

  void _call(bool isVideo) {
    if (isOhosTarget) return;
    final started = context.read<CallManager>().startCall(
      widget.userId,
      isVideo,
    );
    if (started == CallStartResult.unsupported) {
      showToast(context, AppStringKeys.callsUnavailableOnDesktop);
    } else if (started == CallStartResult.busy) {
      showToast(context, AppStringKeys.callAlreadyInProgress);
    }
  }

  Future<void> _addToContacts() async {
    final fallbackName = _name.trim().isNotEmpty ? _name.trim() : widget.name;
    final firstName = _firstName.trim().isNotEmpty
        ? _firstName.trim()
        : fallbackName.trim();
    try {
      await TdClient.shared.query(
        addOrEditContactRequest(
          userId: widget.userId,
          phoneNumber: _rawPhone,
          firstName: firstName.isEmpty ? widget.userId.toString() : firstName,
          lastName: _lastName.trim(),
        ),
      );
      if (!mounted) return;
      setState(() => _isContact = true);
      showToast(context, AppStringKeys.profileDetailAddFriendDone);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStringKeys.profileDetailAddFriendFailed);
    }
  }

  void _callMenu(BuildContext button) {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    unawaited(
      showAppAnchoredMenu(
        context: context,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        actions: [
          AppMenuAction(
            key: 'call',
            label: AppStrings.t(AppStringKeys.composerVoiceCall),
            icon: HeroAppIcons.phone,
            onSelected: () => _call(false),
          ),
          if (_canBeVideoCalled)
            AppMenuAction(
              key: 'video-call',
              label: AppStrings.t(AppStringKeys.composerVideoCall),
              icon: HeroAppIcons.video,
              onSelected: () => _call(true),
            ),
        ],
      ),
    );
  }

  /// The Telegram ID menu, modelled on the reference client: copy the bare ID
  /// or one of three link forms — the universal `tg://user` link, the Android
  /// `openmessage` deep link and the iOS `t.me/@id` link. The title carries the
  /// bare ID.
  void _showIdMenu() {
    final id = widget.userId;
    if (id <= 0) return;
    final pos = _idMenuTapPos;
    showAppAnchoredMenu(
      context: context,
      anchor: pos == null ? Rect.zero : Rect.fromLTWH(pos.dx, pos.dy, 1, 1),
      header: '$id',
      actions: [
        AppMenuAction(
          key: 'copy-id',
          label: AppStrings.t(AppStringKeys.profileDetailCopyId),
          icon: HeroAppIcons.clipboard,
          onSelected: () => unawaited(_copyValue('$id')),
        ),
        AppMenuAction(
          key: 'copy-link',
          label: AppStrings.t(AppStringKeys.profileDetailCopyLink),
          icon: HeroAppIcons.link,
          onSelected: () => unawaited(_copyValue('tg://user?id=$id')),
        ),
        AppMenuAction(
          key: 'copy-link-android',
          label: AppStrings.t(AppStringKeys.profileDetailCopyLinkAndroid),
          icon: HeroAppIcons.link,
          onSelected: () =>
              unawaited(_copyValue('tg://openmessage?user_id=$id')),
        ),
        AppMenuAction(
          key: 'copy-link-ios',
          label: AppStrings.t(AppStringKeys.profileDetailCopyLinkIos),
          icon: HeroAppIcons.link,
          onSelected: () => unawaited(_copyValue('https://t.me/@id$id')),
        ),
      ],
    );
  }

  /// The username menu, mirroring the ID menu: the title is the @username and
  /// the actions copy the bare name or the public link.
  void _showUsernameMenu(String username) {
    final name = username.trim().replaceFirst(RegExp(r'^@+'), '');
    if (name.isEmpty) return;
    final pos = _idMenuTapPos;
    showAppAnchoredMenu(
      context: context,
      anchor: pos == null ? Rect.zero : Rect.fromLTWH(pos.dx, pos.dy, 1, 1),
      header: '@$name',
      actions: [
        AppMenuAction(
          key: 'copy-username',
          label: AppStrings.t(AppStringKeys.profileDetailCopyUsername),
          icon: HeroAppIcons.clipboard,
          onSelected: () => unawaited(_copyValue('@$name')),
        ),
        AppMenuAction(
          key: 'copy-link',
          label: AppStrings.t(AppStringKeys.profileDetailCopyLink),
          icon: HeroAppIcons.link,
          onSelected: () => unawaited(_copyValue('https://t.me/$name')),
        ),
      ],
    );
  }

  void _openChat() {
    final cid = _chatId;
    if (cid == null) return;
    unawaited(openChatFromCurrentWindow(context, chatId: cid, title: _name));
  }

  /// Resolves a typed `@username` from the bio to its person and opens that
  /// profile. The entity carries no user id, so a public-chat lookup supplies
  /// it; anything that is not a private chat keeps the public-link behavior.
  Future<void> _openUsernameProfile(String username) async {
    final Map<String, dynamic> chat;
    try {
      chat = await TdClient.shared.query({
        '@type': 'searchPublicChat',
        'username': username,
      });
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.linkHandlerOpenTelegramLinkFailed);
      }
      return;
    }
    if (!mounted) return;
    final type = chat.obj('type');
    final userId = type?.int64('user_id');
    if (type?.str('@type') == 'chatTypePrivate' && userId != null) {
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProfileDetailView(userId: userId, name: username),
          ),
        ),
      );
      return;
    }
    await openLink(context, 'https://t.me/$username');
  }

  Future<void> _startSecretChat() async {
    if (_isMe || _isBot || _isDeleted || _isCreatingSecretChat) return;
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.secretChatStartTitle,
      message: AppStringKeys.secretChatStartMessage,
      confirmText: AppStringKeys.secretChatStart,
    );
    if (!mounted || !confirmed || _isCreatingSecretChat) return;

    setState(() => _isCreatingSecretChat = true);
    try {
      final secretChat = await SecretChatService.create(widget.userId);
      if (!mounted) return;
      final title = secretChat.title.isNotEmpty ? secretChat.title : _name;
      await openChatFromCurrentWindow(
        context,
        chatId: secretChat.id,
        title: title,
      );
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.secretChatStartFailed, {'value1': error}),
        );
      }
    } finally {
      if (mounted) setState(() => _isCreatingSecretChat = false);
    }
  }

  void _changeAvatar() {
    if (!_isMe) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const SettingsCloudSyncScope.outsideMenu(
          child: EditProfileView(openAvatarPicker: true),
        ),
      ),
    );
  }

  Future<void> _openEditProfile() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            const SettingsCloudSyncScope.outsideMenu(child: EditProfileView()),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _openSearch() async {
    final cid = _chatId;
    if (cid == null) return;
    final messageId = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ChatSearchView(chatId: cid, title: _name),
      ),
    );
    if (!mounted || messageId == null) return;
    await openChatFromCurrentWindow(
      context,
      chatId: cid,
      title: _name,
      initialMessageId: messageId,
    );
  }

  void _copyProfileLink() {
    final link =
        profileLinkForIdentity(usernames: _usernames, userId: widget.userId) ??
        'tg://user?id=${widget.userId}';
    Clipboard.setData(ClipboardData(text: link));
    showToast(context, AppStrings.t(AppStringKeys.profileDetailCardLinkCopied));
  }

  /// Copies a single profile field on a long press. Everything here is a value
  /// people want somewhere else — an ID for a bot, a username for a mention, a
  /// number for a dialer — and none of it has another use for a long press.
  /// Copying on a plain tap would fire while the page is only being read, so
  /// the gesture is deliberate.
  /// Puts [value] on the clipboard and says whether that worked. The toast
  /// waits for the platform call: a clipboard that refused the write must not
  /// be reported as a copy that happened.
  Future<void> _copyValue(String value) async {
    final text = value.trim();
    if (text.isEmpty) return;
    unawaited(AppHaptics.tap());
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      copied = false;
    }
    if (!mounted) return;
    showToast(
      context,
      AppStrings.t(
        copied
            ? AppStringKeys.profileDetailCopied
            : AppStringKeys.profileDetailCopyFailed,
      ),
    );
  }

  Future<void> _showProfileContextMenu() async {
    final action = await showAppModalSheet<_ProfileContextAction>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProfileContextMenu(
        showManage: !_isDeleted,
        showBlock: !_isMe && !_isDeleted,
        blocked: _isBlocked,
        manageLabel: _isMe
            ? context.l10n.t(AppStringKeys.profileToolsTitle)
            : context.l10n.t(AppStringKeys.profileContactManagementTitle),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _ProfileContextAction.manage:
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProfileContactManagementView(
              userId: widget.userId,
              initialName: _name,
            ),
          ),
        );
        if (mounted) await _load();
      case _ProfileContextAction.copyLink:
        _copyProfileLink();
      case _ProfileContextAction.blockUser:
        await _blockUser();
      case _ProfileContextAction.unblockUser:
        await _unblockUser();
    }
  }

  Future<void> _blockUser() async {
    final confirmed = await confirmDialog(
      context,
      title: AppStringKeys.chatBlockUserConfirm,
      confirmText: AppStringKeys.chatBlockUserConfirm,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    try {
      await BlockedUserService.shared.blockUser(widget.userId);
      if (mounted) setState(() => _isBlocked = true);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatBlockUserFailed, {'value1': e}),
      );
    }
  }

  Future<void> _unblockUser() async {
    try {
      await BlockedUserService.shared.unblockUser(widget.userId);
      if (mounted) setState(() => _isBlocked = false);
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.profileDetailUnblockFailed, {'value1': e}),
      );
    }
  }

  /// The contact note is editable right here — no trip through the contact
  /// management page. TDLib only accepts notes for contacts, never for self.
  Future<void> _editNote() async {
    const service = ProfileContactService();
    final limit = await service.noteLengthLimit();
    if (!mounted) return;
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => EditFieldView(
          title: AppStrings.t(AppStringKeys.profileDetailNote),
          initial: _note,
          hint: AppStrings.t(
            AppStringKeys.profileContactManagementOnlyYouCanSeeIt,
          ),
          multiline: true,
          maxLength: limit,
        ),
      ),
    );
    if (value == null || !mounted) return;
    try {
      final note = await service.setNote(
        widget.userId,
        value,
        current: _formattedNote,
      );
      if (mounted) setState(() => _formattedNote = note);
    } catch (_) {
      if (!mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  void _openCommonGroups() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ProfileCommonGroupsView(userId: widget.userId, name: _name),
      ),
    );
  }

  void _openPersonalChat() {
    final id = _personalChatId;
    if (id == 0) return;
    unawaited(
      openChatFromCurrentWindow(context, chatId: id, title: _personalChatTitle),
    );
  }

  void _openCommunity() {
    final id = _communityId;
    if (id == 0) return;
    unawaited(
      openChatFromCurrentWindow(context, chatId: id, title: _communityTitle),
    );
  }

  Future<void> _openBotApp() async {
    final opened = await openTelegramMiniApp(
      context,
      chatId: _chatId ?? 0,
      botUserId: widget.userId,
      url: '',
      title: _name,
      mainWebApp: true,
    );
    if (!opened && mounted) {
      showToast(context, AppStrings.t(AppStringKeys.miniAppCannotStart));
    }
  }

  /// The owner of a bot (`userTypeBot.can_be_edited`) edits its info here;
  /// the profile re-reads afterwards so the new name / about show at once.
  Future<void> _openBotEdit() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BotInfoEditView(botUserId: widget.userId, name: _name),
      ),
    );
    if (mounted) await _load();
  }

  /// A bot that can join groups (`can_join_groups` true) is added through the
  /// ordinary chat picker, then the group opens so the result is visible.
  Future<void> _addBotToGroup() async {
    final chat = await Navigator.of(context).push<ChatSummary>(
      MaterialPageRoute(
        builder: (_) => const ChatPickerView(
          title: AppStringKeys.profileDetailAddToGroup,
          allowedKinds: {ChatKind.group},
          allowChannels: false,
          allowContacts: false,
        ),
      ),
    );
    if (chat == null || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'addChatMember',
        'chat_id': chat.id,
        'user_id': widget.userId,
      });
      if (!mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.profileDetailAddedToGroup));
      await openChatFromCurrentWindow(
        context,
        chatId: chat.id,
        title: chat.title,
      );
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.profileDetailAddToGroupFailed, {
          'value1': e,
        }),
      );
    }
  }

  Future<void> _loadStoryCollections(int chatId) async {
    final results = await Future.wait([
      _loadStoryIds('getChatPostedToChatPageStories', chatId),
      _loadStoryIds('getChatArchivedStories', chatId),
    ]);
    if (!mounted || _chatId != chatId) return;
    setState(() {
      _postStoryIds = results[0];
      _archivedStoryIds = results[1];
    });
  }

  Future<List<int>> _loadStoryIds(String type, int chatId) async {
    try {
      final response = await TdClient.shared.query({
        '@type': type,
        'chat_id': chatId,
        'from_story_id': 0,
        'limit': 20,
      });
      return (response.objects('stories') ?? const <Map<String, dynamic>>[])
          .map((story) => story.int64('id') ?? story.integer('id'))
          .whereType<int>()
          .where((id) => id > 0)
          .toList(growable: false);
    } catch (_) {
      // Stories are privacy-scoped. Archived posts are shown only when TDLib
      // returns posts the active account is allowed to see.
      return const [];
    }
  }

  void _openStories(List<int> storyIds) {
    final chatId = _chatId;
    if (chatId == null || storyIds.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StoryViewerView(chatId: chatId, storyIds: storyIds),
      ),
    );
  }

  void _manageStories() {
    final chatId = _chatId;
    if (chatId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryManagementView(
          chatId: chatId,
          title: AppStrings.t(AppStringKeys.momentsStories),
        ),
      ),
    );
  }

  String _durationString(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '${two(h)}:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }

  // MARK: - Build

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final themingEnabled = context.watch<ThemeController>().themingEnabled;
    final wallpaper = !themingEnabled || _chatId == null
        ? null
        : _wallpaperController.wallpaperFor(
            _chatId!,
            dark: Theme.of(context).brightness == Brightness.dark,
          );
    return Scaffold(
      backgroundColor: c.card,
      body: ChatWallpaperBackground(
        wallpaper: wallpaper,
        fallbackColor: c.card,
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      _header(),
                      // A lone profile photo is already the avatar; the featured
                      // strip only earns its card once there is a second photo.
                      if (_photos.length > 1) ...[
                        _profileGap(wallpaper != null),
                        _photosCard(),
                      ],
                      // The saved-track strip plays the whole profile playlist.
                      if (_music != null) ...[
                        _profileGap(wallpaper != null),
                        _profileMusicBar(),
                      ],
                      // The personal channel: avatar, title, subscriber count.
                      if (_personalChatId != 0) ...[
                        _profileGap(wallpaper != null),
                        _personalChannelCard(),
                      ],
                      if (_hasProfileCollections) ...[
                        _profileGap(wallpaper != null),
                        _profileCollectionsCard(),
                      ],
                      _profileGap(wallpaper != null),
                      if (!_isDeleted) _profileToolsCard(),
                      if (_infoRows.isNotEmpty) ...[
                        _profileGap(wallpaper != null),
                        _infoCard(),
                      ],
                      if (_gifts.isNotEmpty) ...[
                        _profileGap(wallpaper != null),
                        _giftsCard(),
                      ],
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
                // The profile playlist pins a player above the action bar so it
                // stays on screen while the list scrolls, showing the current
                // track (cover, progress, controls) as the queue auto-advances.
                AnimatedBuilder(
                  animation: MusicPlayerController.shared,
                  builder: (context, _) {
                    if (!_profileMusicActive) return const SizedBox.shrink();
                    return const GlobalMusicPlayerBar();
                  },
                ),
                if (!_isDeleted) _bottomBar(),
              ],
            ),
            // The window has no title bar, so the top of the page takes over
            // the drag. It stays put while the list scrolls, and it covers
            // only the strip a caption would have occupied, so the page still
            // scrolls from anywhere else. The header's own buttons sit under
            // it, so the drag leaves their clicks alone.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 40,
              child: settingsWindowDragRegion(
                context,
                const SizedBox.expand(),
                answersClicks: true,
              ),
            ),
            // The corner actions stay with the caption buttons they share a
            // row with, so scrolling the list never leaves those buttons over
            // the bare cover.
            if (SettingsWindowChrome.maybeOf(context) != null)
              ..._windowCaptionCluster(c),
          ],
        ),
      ),
    );
  }

  Widget _profileGap(bool transparent) => ColoredBox(
    color: transparent
        ? const Color(0x00000000)
        : context.colors.groupedBackground,
    child: const SizedBox(height: 12),
  );

  List<_ProfileInfoRow> get _infoRows {
    final registration = _registrationText;
    return [
      // Identity leads: Telegram ID, phone, registration, birthday. The bio
      // lives in the header only, so it never needs a second home here.
      if (widget.userId > 0)
        (
          label: AppStrings.t(AppStringKeys.profileDetailTelegramId),
          value: '${widget.userId}',
          copyValue: '${widget.userId}',
          onTap: _showIdMenu,
          copyable: true,
        ),
      // The eye toggle hides the number: the row (with its long-press copy
      // affordance) goes absent, the same semantics the header's hidePhone
      // uses in fullProfileIdentityLines.
      if (_phone.isNotEmpty && !_hideIdentity)
        (
          label: AppStrings.t(AppStringKeys.editProfilePhone),
          value: _phone,
          copyValue: null,
          onTap: null,
          copyable: true,
        ),
      if (registration.isNotEmpty)
        (
          label: AppStrings.t(AppStringKeys.chatFirstContactRegistration),
          value: registration,
          copyValue: null,
          onTap: null,
          copyable: false,
        ),
      if (_birthday.isNotEmpty)
        (
          label: AppStrings.t(AppStringKeys.profileDetailBirthday),
          value: _birthday,
          copyValue: null,
          onTap: null,
          copyable: false,
        ),
      if (_commonGroupCount > 0 && !_isMe)
        (
          label: AppStrings.t(AppStringKeys.profileCommonGroupsTitle),
          value: _commonGroupCount.toString(),
          copyValue: null,
          onTap: _openCommonGroups,
          copyable: false,
        ),
      if (_communityId != 0)
        (
          label: AppStrings.t(AppStringKeys.communityTitle),
          value: _communityTitle.isEmpty
              ? _communityId.toString()
              : _communityTitle,
          copyValue: null,
          onTap: _openCommunity,
          copyable: false,
        ),
      if (_note.isNotEmpty)
        (
          label: AppStrings.t(AppStringKeys.profileDetailNote),
          value: _note,
          copyValue: null,
          onTap: _isContact && !_isMe ? _editNote : null,
          copyable: true,
        ),
      if (_location.isNotEmpty)
        (
          label: AppStrings.t(AppStringKeys.profileDetailLocation),
          value: _location,
          copyValue: null,
          onTap: null,
          copyable: true,
        ),
      if (_businessHours.isNotEmpty)
        (
          label: AppStrings.t(AppStringKeys.profileDetailBusinessHours),
          value: _businessHours,
          copyValue: null,
          onTap: null,
          copyable: true,
        ),
    ];
  }

  /// Registration month: Telegram's own value when the chat's action bar
  /// carries one, otherwise where this user ID sits in the ID sequence. Empty
  /// — and the row left out entirely — unless the profile is a verified regular
  /// user with an ID inside the anchor table's fitted range.
  String get _registrationText {
    final locale = AppLocalizations.intlLocaleFor(
      Localizations.localeOf(context),
    );
    final accountInfo = _accountInfo;
    if (accountInfo != null && accountInfo.hasRegistrationDate) {
      return _yearMonth(
        DateTime(accountInfo.registrationYear, accountInfo.registrationMonth),
        locale,
      );
    }
    // The table is fitted on private user accounts and excludes bots. Unknown
    // and deleted profiles do not establish which population their ID belongs
    // to, so only a regular user can receive an estimate.
    if (!_hasLoadedUser || !_isRegularUser) return '';
    final estimate = estimateRegistrationDate(widget.userId);
    if (estimate == null) return '';
    return AppStrings.t(AppStringKeys.profileDetailRegistrationAroundValue1, {
      'value1': _yearMonth(estimate, locale),
    });
  }

  String _yearMonth(DateTime value, String locale) {
    try {
      return DateFormat.yMMMM(locale).format(value);
    } catch (_) {
      // An unknown locale must not cost the row its value.
      return '${value.year}-${value.month.toString().padLeft(2, '0')}';
    }
  }

  bool get _hasProfileCollections =>
      _postStoryIds.isNotEmpty || _archivedStoryIds.isNotEmpty;

  String _formatBirthday(Map<String, dynamic>? bd) {
    if (bd == null) return '';
    final d = bd.integer('day') ?? 0;
    final m = bd.integer('month') ?? 0;
    final y = bd.integer('year') ?? 0;
    if (d == 0 || m == 0) return '';
    final md = AppStrings.t(AppStringKeys.profileDetailMonthDayDate, {
      'value1': m,
      'value2': d,
    });
    return y > 0
        ? AppStrings.t(AppStringKeys.profileDetailYearMonthDate, {
            'value1': y,
            'value2': md,
          })
        : md;
  }

  String _formatBusinessHours(Map<String, dynamic>? openingHours) {
    final intervals =
        openingHours?.objects('opening_hours') ??
        const <Map<String, dynamic>>[];
    if (intervals.isEmpty) return '';
    const minutesPerDay = 24 * 60;
    const minutesPerWeek = 7 * minutesPerDay;
    if (intervals.length == 1 &&
        intervals.first.integer('start_minute') == 0 &&
        intervals.first.integer('end_minute') == minutesPerWeek) {
      return '24/7';
    }
    final perDay = List.generate(7, (_) => <String>[]);
    for (final interval in intervals) {
      final start = interval.integer('start_minute');
      final end = interval.integer('end_minute');
      if (start == null || end == null || start < 0 || end <= start) continue;
      final day = math.min(6, math.max(0, start ~/ minutesPerDay));
      final startTime = _formatBusinessTime(start % minutesPerDay);
      final endTime = _formatBusinessTime(end % minutesPerDay);
      perDay[day].add('$startTime-$endTime');
    }
    final locale = AppLocalizations.intlLocaleFor(
      Localizations.localeOf(context),
    );
    final weekday = DateFormat.E(locale);
    final monday = DateTime.utc(2024);
    final lines = <String>[];
    for (var day = 0; day < perDay.length; day++) {
      if (perDay[day].isEmpty) continue;
      final label = weekday.format(monday.add(Duration(days: day)));
      lines.add('$label ${perDay[day].join(', ')}');
    }
    return lines.join('\n');
  }

  String _formatBusinessTime(int minutes) {
    final normalized = minutes % (24 * 60);
    final hour = normalized ~/ 60;
    final minute = normalized % 60;
    return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  /// Wraps the saved track in a message for the shared player: profile music
  /// has no message of its own, so id/date stay zero and the chat id is the
  /// page's own conversation when it is known.
  ChatMessage _profileMusicMessage(MessageMusic music) => ChatMessage(
    id: 0,
    isOutgoing: false,
    text: '',
    date: 0,
    chatId: _chatId ?? 0,
    music: music,
  );

  /// Cover in Telegram's profile colors + overlapping avatar +
  /// name/username/status.
  Widget _header() {
    final top = topChromeInsetOf(context);
    // The cover band hugs the bio instead of jumping to a fixed tall band:
    // measure the bio at the width it actually renders, so a one-line bio adds
    // only its own line and no bio leaves just the base band — no blank stretch
    // above the avatar either way.
    double bioBand = 0;
    if (_bio.isNotEmpty) {
      final bioWidth =
          MediaQuery.of(context).size.width - 40 - (_isMe ? 25 : 0);
      final painter = TextPainter(
        text: TextSpan(
          text: _bio,
          style: const TextStyle(fontSize: 15, height: 1.3),
        ),
        textDirection: Directionality.of(context),
      )..layout(maxWidth: bioWidth > 0 ? bioWidth : 100);
      bioBand = painter.height + 20;
      painter.dispose();
    }
    // The identity panel used to overlap the cover by 34px via a transform,
    // which still reserved those 34px of layout height below the cover — a
    // blank stripe on every profile, bio or not. Paint the overlap with the
    // Stack instead: the cover sits behind at its full height, the panel is
    // laid out where the overlap ends, and nothing reserves dead space.
    final bannerH = top + 100 + bioBand;
    // Bots carry no presence: never paint them "online" (or last-seen) here,
    // matching the chat header subtitle which also drops a bot's status.
    final status = _isBot
        ? ''
        : (_isOnline
              ? AppStrings.t(AppStringKeys.presenceOnline)
              : _statusText);
    // A window that draws its own caption buttons floats them over this
    // cover, where a bare glyph disappears; the page's own corner actions then
    // move to the bar that keeps those buttons readable.
    final windowChrome = SettingsWindowChrome.maybeOf(context) != null;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: bannerH.toDouble(),
          child: _cover(bannerH.toDouble()),
        ),
        Padding(
          padding: EdgeInsets.only(top: (bannerH - 34).toDouble()),
          child: _identityPanel(status),
        ),
        if (widget.showBackButton)
          Positioned(
            top: top + 4,
            left: 18,
            child: LabeledTap(
              label: AppStrings.t(AppStringKeys.navigationBack),
              borderRadius: BorderRadius.circular(999),
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(
                  HeroAppIcons.chevronLeft,
                  size: 20,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (!windowChrome) ...[
          if (_isMe)
            Positioned(
              top: top + 4,
              right: 18 + settingsWindowChromeInset(context),
              child: LabeledTap(
                label: AppStrings.t(AppStringKeys.editProfileTitle),
                borderRadius: BorderRadius.circular(999),
                onTap: _openEditProfile,
                child: Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    shape: BoxShape.circle,
                  ),
                  child: const AppIcon(
                    HeroAppIcons.pen,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          Positioned(
            top: top + 4,
            right: (_isMe ? 70 : 18) + settingsWindowChromeInset(context),
            child: LabeledTap(
              label: AppStrings.t(AppStringKeys.momentsMore),
              borderRadius: BorderRadius.circular(999),
              onTap: _showProfileContextMenu,
              child: Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(
                  HeroAppIcons.ellipsis,
                  size: 21,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// The page's own corner actions lined up with the window's caption
  /// buttons, on one bar that keeps every glyph readable over the cover. The
  /// bar is drawn over the page, so it stays with the caption buttons while
  /// the page scrolls under it.
  List<Widget> _windowCaptionCluster(AppColors c) {
    const inset = DesktopWindowControls.totalWidth;
    final cells = <Widget>[
      if (_isMe)
        _captionCell(
          c,
          HeroAppIcons.pen,
          19,
          _openEditProfile,
          label: AppStrings.t(AppStringKeys.editProfileTitle),
          key: const ValueKey('profile-window-edit'),
        ),
      _captionCell(
        c,
        HeroAppIcons.ellipsis,
        21,
        _showProfileContextMenu,
        label: AppStrings.t(AppStringKeys.momentsMore),
        key: const ValueKey('profile-window-more'),
      ),
    ];
    return [
      Positioned(
        top: 0,
        right: 0,
        width: inset + AppMetric.windowCaptionButtonWidth * cells.length,
        height: AppMetric.windowCaptionButtonHeight,
        child: DecoratedBox(
          key: const ValueKey('profile-window-caption-bar'),
          decoration: BoxDecoration(
            color: c.navBar.withValues(alpha: 0.9),
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(AppRadius.card),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
        ),
      ),
      for (var i = 0; i < cells.length; i++)
        Positioned(
          top: 0,
          right: inset + AppMetric.windowCaptionButtonWidth * i,
          child: cells[i],
        ),
    ];
  }

  Widget _captionCell(
    AppColors c,
    AppIconData icon,
    double size,
    VoidCallback onTap, {
    required String label,
    Key? key,
  }) => LabeledTap(
    label: label,
    key: key,
    onTap: onTap,
    child: SizedBox(
      width: AppMetric.windowCaptionButtonWidth,
      height: AppMetric.windowCaptionButtonHeight,
      // The same ink the caption buttons draw their glyphs in, so the row
      // reads as one set of controls.
      child: Center(
        child: AppIcon(icon, size: size, color: c.textSecondary),
      ),
    ),
  );

  Widget _identityPanel(String status) {
    final c = context.colors;
    final identityLines = fullProfileIdentityLines(
      formattedPhone: _phone,
      rawPhone: _rawPhone,
      usernames: _usernames,
      userId: widget.userId,
      hidePhone: _hideIdentity,
      // The phone number lives in the info card, not beside the avatar.
      showPhone: false,
      dc: _dc,
    );
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 30, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AppInteractiveSurface(
                onTap: _isMe
                    ? _changeAvatar
                    : (_isBot && _botCanBeEdited
                          ? () => unawaited(_openBotEdit())
                          : null),
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c.card, width: 4),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: PhotoAvatar(
                    title: _name.isEmpty ? '?' : _name,
                    photo: _photo,
                    size: 80,
                    isDeleted: _isDeleted,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _nameLine(),
                      if (identityLines.isNotEmpty) ...[
                        const SizedBox(height: 7),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final line in identityLines)
                                    _identityLine(line),
                                ],
                              ),
                            ),
                            if (_phone.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              LabeledTap(
                                label: AppStrings.t(
                                  AppStringKeys.privacyPhoneNumber,
                                ),
                                selected: !_hideIdentity,
                                onTap: () => setState(
                                  () => _hideIdentity = !_hideIdentity,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    _hideIdentity
                                        ? HeroAppIcons.eye.data
                                        : HeroAppIcons.eyeSlash.data,
                                    size: 17,
                                    color: c.textTertiary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                if (_isOnline) ...[
                  SizedBox.square(
                    dimension: AppMetric.onlineDot,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppTheme.onlineDot,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    status,
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
          if (_trust.isWarning) ...[
            const SizedBox(height: 16),
            PeerTrustWarning(_trust),
          ],
          if (_bio.isNotEmpty) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // The text reads by itself; copying it is a shortcut.
                    excludeFromSemantics: true,
                    onLongPress: () => _copyValue(_bio),
                    onSecondaryTap: () => _copyValue(_bio),
                    child: TelegramRichText(
                      key: const ValueKey('profileBio'),
                      text: _bio,
                      entities: _bioEntities,
                      style: TextStyle(fontSize: 15, color: c.textPrimary),
                      onMentionTap: (userId, name) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                ProfileDetailView(userId: userId, name: name),
                          ),
                        );
                      },
                      onUsernameTap: (username) =>
                          unawaited(_openUsernameProfile(username)),
                    ),
                  ),
                ),
                // Only your own bio is editable, so the pen must not promise
                // an edit on someone else's profile.
                if (_isMe) ...[
                  const SizedBox(width: 8),
                  LabeledTap(
                    label: AppStrings.t(AppStringKeys.editProfileTitle),
                    onTap: _openEditProfile,
                    child: AppIcon(
                      HeroAppIcons.pen,
                      key: const ValueKey('profileBioEditIcon'),
                      size: 17,
                      color: c.textTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// One identity row (phone / Telegram ID / username). A long press copies it:
  /// the row shows [ProfileIdentityLine.text] while the clipboard gets the
  /// undecorated [ProfileIdentityLine.copyText].
  Widget _identityLine(ProfileIdentityLine line) {
    final c = context.colors;
    final isUsername = line.kind == ProfileIdentityKind.username;
    return Padding(
      padding: EdgeInsets.only(top: isUsername ? 3 : 0),
      child: MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _idMenuTapPos = d.globalPosition,
          onLongPress: () => _copyValue(line.copyText),
          onSecondaryTap: () => _copyValue(line.copyText),
          onTap: line.kind == ProfileIdentityKind.telegramId
              ? _showIdMenu
              : line.kind == ProfileIdentityKind.username
              ? () => _showUsernameMenu(line.text)
              : null,
          child: isUsername
              ? ProfileUsernamePill(
                  username: line.text,
                  // The pill carries no tap of its own: the enclosing row's
                  // tap opens the @username copy menu.
                )
              : Text(
                  line.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.28,
                    color: c.textSecondary,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _nameLine() {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () => _copyValue(_name),
            onSecondaryTap: () => _copyValue(_name),
            child: Text(
              _name.isEmpty ? '?' : _name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 24,
                height: 1.08,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
        ),
        if (_trust != PeerTrust.none) ...[
          const SizedBox(width: 5),
          PeerTrustBadge(
            _trust,
            key: const ValueKey('profileVerifiedBadge'),
            size: 19,
          ),
        ],
        if (_emojiStatusId != 0) ...[
          const SizedBox(width: 6),
          StatusEmojiView(id: _emojiStatusId, size: 24),
        ],
        if (_isPremium) ...[const SizedBox(width: 6), const VipBadge()],
      ],
    );
  }

  Widget _cover(double h) {
    final chatId = _chatId;
    final wallpaper =
        !context.read<ThemeController>().themingEnabled || chatId == null
        ? null
        : _wallpaperController.wallpaperFor(
            chatId,
            dark: Theme.of(context).brightness == Brightness.dark,
          );
    if (wallpaper != null) {
      return SizedBox(
        height: h,
        width: double.infinity,
        child: ChatWallpaperBackground(
          wallpaper: wallpaper,
          fallbackColor: context.colors.chatBackground,
          imageScrim: const Color(0x26000000),
          child: const ColoredBox(color: Color(0x10000000)),
        ),
      );
    }
    final client = TdClient.shared;
    final colors =
        profileHeaderColors(
          profileAccentColorId: _profileAccentColorId,
          accentColorId: _accentColorId >= 0
              ? _accentColorId
              : widget.userId % 7,
          dark: Theme.of(context).brightness == Brightness.dark,
          profileAccentColors: client.latestProfileAccentColorsUpdate,
          accentColors: client.latestAccentColorsUpdate,
        ) ??
        [AppTheme.brand];
    return SizedBox(
      height: h,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) => ProfileHeaderBackground(
          colors: colors,
          photoCenter: Offset(constraints.maxWidth / 2, h * 0.58),
          photoRadius: 40,
          patternEmojiId: _profileIconId,
        ),
      ),
    );
  }

  Widget _profileToolsCard() {
    final rows = <Widget>[];
    void addRow(Widget row) {
      if (rows.isNotEmpty) rows.add(const InsetDivider(leadingInset: 56));
      rows.add(row);
    }

    // The saved-track bar lives under the bio and the personal channel under
    // the featured photos, so neither is repeated among the tool rows.
    addRow(
      _profileRow(
        HeroAppIcons.magnifyingGlass.data,
        AppStrings.t(AppStringKeys.chatInfoSearchHistory),
        trailing: AppStrings.t(AppStringKeys.profileDetailMediaFiles),
        onTap: _openSearch,
      ),
    );
    // It could only be started by holding "Send message".
    if (_hasLoadedUser && !_isMe && !_isBot && !_isDeleted) {
      addRow(
        _profileRow(
          HeroAppIcons.lock.data,
          AppStrings.t(AppStringKeys.profileDetailStartSecretChat),
          showChevron: false,
          onTap: _isCreatingSecretChat
              ? null
              : () => unawaited(_startSecretChat()),
        ),
      );
    }
    if (_isBot && _botCanBeEdited) {
      addRow(
        _profileRow(
          HeroAppIcons.penToSquare.data,
          AppStrings.t(AppStringKeys.botInfoEditTitle),
          onTap: () => unawaited(_openBotEdit()),
        ),
      );
    }
    if (_isBot && _botHasMainWebApp) {
      addRow(
        _profileRow(
          HeroAppIcons.rocketLaunch.data,
          AppStrings.t(AppStringKeys.profileDetailOpenApp),
          onTap: () => unawaited(_openBotApp()),
        ),
      );
    }
    if (_isBot && _botCanJoinGroups) {
      addRow(
        _profileRow(
          HeroAppIcons.userPlus.data,
          AppStrings.t(AppStringKeys.profileDetailAddToGroup),
          onTap: () => unawaited(_addBotToGroup()),
        ),
      );
    }
    if (_isBlocked && !_isMe) {
      addRow(
        _profileRow(
          HeroAppIcons.shieldHalved.data,
          AppStrings.t(AppStringKeys.privacyUnblock),
          onTap: () => unawaited(_unblockUser()),
        ),
      );
    }
    return Container(
      color: context.colors.card,
      child: Column(children: rows),
    );
  }

  Widget _profileCollectionsCard() {
    final rows = <Widget>[];
    void addRow(Widget row) {
      if (rows.isNotEmpty) rows.add(const InsetDivider(leadingInset: 56));
      rows.add(row);
    }

    if (_isMe) {
      addRow(
        _profileRow(
          HeroAppIcons.penToSquare.data,
          AppStrings.t(AppStringKeys.businessToolsRightManageStories),
          onTap: _manageStories,
        ),
      );
    }

    if (_postStoryIds.isNotEmpty) {
      addRow(
        _profileRow(
          HeroAppIcons.towerBroadcast.data,
          AppStrings.t(AppStringKeys.profileDetailPosts),
          trailing: _postStoryIds.length.toString(),
          onTap: () => _openStories(_postStoryIds),
        ),
      );
    }
    if (_archivedStoryIds.isNotEmpty) {
      addRow(
        _profileRow(
          HeroAppIcons.inbox.data,
          AppStrings.t(AppStringKeys.profileDetailArchivedPosts),
          trailing: _archivedStoryIds.length.toString(),
          onTap: () => _openStories(_archivedStoryIds),
        ),
      );
    }
    return Container(
      color: context.colors.card,
      child: Column(children: rows),
    );
  }

  /// Whether the shared player is currently playing one of this profile's
  /// saved tracks — the gate for the pinned player above the action bar.
  bool get _profileMusicActive {
    final controller = MusicPlayerController.shared;
    final currentFile = controller.current?.music?.file;
    if (currentFile == null || controller.hidden || controller.collapsed) {
      return false;
    }
    final ids = <int>{
      if (_music?.file != null) _music!.file!.id,
      for (final m in _profileAudios)
        if (m.file != null) m.file!.id,
    };
    return ids.contains(currentFile.id);
  }

  /// The saved-track strip under the bio: a full-width bar that shows the
  /// track name in full and plays the whole profile playlist, not just the
  /// top track. The reference client presents the saved music the same way.
  Widget _profileMusicBar() {
    final c = context.colors;
    final controller = MusicPlayerController.shared;
    final music = _music;
    final title = (music?.title ?? '').trim();
    final performer = (music?.performer ?? '').trim();
    final musicFile = music?.file;
    final canPlay = musicFile != null;
    void toggle() {
      // Route through the shared player so the track joins the global queue,
      // the mini bar and the system media controls. The whole saved list is
      // handed over as the queue so playback walks every track.
      if (controller.isActive(musicFile)) {
        controller.toggleCurrent();
      } else if (music != null) {
        final tracks = _profileAudios.isNotEmpty ? _profileAudios : [music];
        controller.play(
          _profileMusicMessage(music),
          visibleQueue: tracks.map(_profileMusicMessage).toList(),
        );
      }
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final active = controller.isActive(music?.file);
        final playing = active && controller.isPlaying;
        final loading = active && controller.isLoading;
        final total = active && controller.total.inMilliseconds > 0
            ? controller.total
            : Duration(seconds: music?.duration ?? 0);
        final position = active ? controller.position : Duration.zero;
        final totalMs = math.max(1, total.inMilliseconds);
        final value = (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: canPlay ? toggle : null,
          onTapDown: (_) => setState(() => _musicPressed = true),
          onTapCancel: () => setState(() => _musicPressed = false),
          onTapUp: (_) => setState(() => _musicPressed = false),
          child: Container(
            color: c.card,
            padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOut,
              color: _musicPressed
                  ? c.textPrimary.withValues(alpha: 0.06)
                  : Colors.transparent,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: music?.cover != null
                          ? TDImage(photo: music!.cover)
                          : Container(
                              alignment: Alignment.center,
                              color: AppTheme.brand.withValues(alpha: 0.12),
                              child: AppIcon(
                                HeroAppIcons.music,
                                size: 20,
                                color: AppTheme.brand,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.isEmpty
                              ? AppStrings.t(AppStringKeys.profileDetailMusic)
                              : title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: c.textPrimary,
                          ),
                        ),
                        if (active || loading) ...[
                          const SizedBox(height: 4),
                          _musicProgressLine(
                            value: value.toDouble(),
                            position: position,
                            total: total,
                            onChanged: controller.seekFraction,
                            onChangeEnd: controller.seekFraction,
                          ),
                        ] else if (performer.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            performer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.textTertiary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: loading
                          ? const AppActivityIndicator(size: 20)
                          : canPlay
                          ? LabeledTap(
                              label: playing
                                  ? AppStrings.t(AppStringKeys.musicPlayerPause)
                                  : AppStrings.t(AppStringKeys.musicPlayerPlay),
                              onTap: toggle,
                              child: AppIcon(
                                playing
                                    ? HeroAppIcons.pause
                                    : HeroAppIcons.play,
                                size: 22,
                                color: AppTheme.brand,
                              ),
                            )
                          : AppIcon(
                              HeroAppIcons.chevronRight,
                              size: 16,
                              color: c.textTertiary,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The personal channel as a reference-client-style card under the featured photos:
  /// the channel avatar, its title and subscriber count, opening the channel.
  Widget _personalChannelCard() {
    final c = context.colors;
    final title = _personalChatTitle.isEmpty
        ? _personalChatId.toString()
        : _personalChatTitle;
    final members = _personalChatMemberCount;
    final preview = _personalChatLastMessage;
    final locale = AppLocalizations.intlLocaleFor(
      Localizations.localeOf(context),
    );
    String? dateText;
    if (_personalChatLastDate > 0) {
      try {
        dateText = DateFormat.MMMd(locale).format(
          DateTime.fromMillisecondsSinceEpoch(_personalChatLastDate * 1000),
        );
      } catch (_) {
        dateText = null;
      }
    }
    return AppInteractiveSurface(
      onTap: _openPersonalChat,
      child: Container(
        color: c.card,
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The reference client's profile channel cell: a "Channel" header with the
            // subscriber count in a pill beside it, then the channel as a
            // chat-list row previewing its latest message. The header reads
            // like every other section title (primary ink, no brand accent).
            Row(
              children: [
                Flexible(
                  child: Text(
                    AppStrings.t(AppStringKeys.profileDetailChannel),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (members > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.groupedBackground,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      AppStrings.t(
                        AppStringKeys.profileDetailChannelSubscribers,
                        {'value1': _compactCount(members)},
                      ),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                PhotoAvatar(title: title, photo: _personalChatPhoto, size: 46),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: c.textPrimary,
                        ),
                      ),
                      if (preview.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        // Rich-text messages keep their formatting; media and
                        // album messages fall back to the one-line summary.
                        _personalChatLastEntities.isNotEmpty
                            ? TelegramRichText(
                                text: preview,
                                entities: _personalChatLastEntities,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: c.textSecondary,
                                ),
                              )
                            : Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: c.textSecondary,
                                ),
                              ),
                      ],
                    ],
                  ),
                ),
                if (dateText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    dateText,
                    style: TextStyle(fontSize: 12, color: c.textTertiary),
                  ),
                ],
                const SizedBox(width: 6),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: 16,
                  color: c.textTertiary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// A subscriber count abbreviated the way the reference client's pill shows
  /// it: 1200 → 1.2K, 1000 → 1K.
  String _compactCount(int n) {
    if (n >= 1000000) {
      return '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)}M';
    }
    if (n >= 1000) {
      return '${(n / 1000).toStringAsFixed(n % 1000 == 0 ? 0 : 1)}K';
    }
    return '$n';
  }

  Widget _musicProgressLine({
    required double value,
    required Duration position,
    required Duration total,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: AppValueScrubber(
            value: value,
            min: 0,
            max: 1,
            compact: true,
            trackColor: c.divider,
            semanticLabel: AppStrings.t(AppStringKeys.composerAudio),
            semanticValueFormatter: (value) =>
                _durationString((total.inSeconds * value).round()),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 70,
          child: Text(
            '${_durationString(position.inSeconds)}/'
            '${total.inSeconds > 0 ? _durationString(total.inSeconds) : '--:--'}',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11, color: c.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _profileRow(
    IconData icon,
    String title, {
    String? trailing,
    required VoidCallback? onTap,
    bool showChevron = true,
  }) {
    final c = context.colors;
    return AppInteractiveSurface(
      onTap: onTap,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
          child: Row(
            children: [
              Icon(icon, size: 22, color: c.textPrimary),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, color: c.textPrimary),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.min(
                      MediaQuery.sizeOf(context).width * 0.42,
                      190,
                    ),
                  ),
                  child: Text(
                    trailing,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 13, color: c.textTertiary),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              SizedBox(
                width: 24,
                height: 24,
                child: Center(
                  child: showChevron
                      ? AppIcon(
                          HeroAppIcons.chevronRight,
                          size: 16,
                          color: c.textTertiary,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final c = context.colors;
    // Bots can't be added as contacts and nobody calls themselves, so neither
    // gets the leading action. A contact who cannot be called (privacy
    // settings, no calls support) gets no call button either — the reference
    // client gates it on can_be_called.
    final showLeadingAction =
        !_isMe &&
        !_isBot &&
        (!_isContact || (_canBeCalled && callsAvailableIn(context)));
    return Container(
      decoration: BoxDecoration(
        color: c.navBar,
        border: Border(top: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              if (showLeadingAction) ...[
                Expanded(
                  child: Builder(
                    builder: (button) => _barButton(
                      AppStrings.t(
                        _isContact
                            ? AppStringKeys.profileDetailAudioVideoCall
                            : AppStringKeys.profileDetailAddFriend,
                      ),
                      primary: false,
                      onTap: _isContact
                          ? () => _callMenu(button)
                          : () => unawaited(_addToContacts()),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: _barButton(
                  AppStrings.t(AppStringKeys.profileDetailSendMessage),
                  primary: true,
                  onTap: _openChat,
                  onLongPress: _hasLoadedUser && !_isMe && !_isBot
                      ? _startSecretChat
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _barButton(
    String label, {
    required bool primary,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return AppInteractiveSurface(
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        height: SettingsMetrics.buttonHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: primary
              ? AppTheme.brand
              : AppTheme.brand.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: SettingsMetrics.title(
                primary ? AppTheme.onBrand : AppTheme.brand,
              ).copyWith(fontWeight: AppTextWeight.medium),
            ),
          ],
        ),
      ),
    );
  }

  /// 精选照片 — a horizontal strip of the user's profile-photo history.
  Widget _photosCard() {
    final c = context.colors;
    final count = _photos.length;
    return Container(
      // Square like the sections above and below it.
      color: c.card,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppInteractiveSurface(
            key: const ValueKey('featured-photos-header'),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => unawaited(_openFeaturedPhoto(0)),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.profileDetailFeaturedPhotos),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '$count',
                  style: TextStyle(fontSize: 13, color: c.textSecondary),
                ),
                const SizedBox(width: 4),
                AppIcon(
                  HeroAppIcons.chevronRight,
                  size: 14,
                  color: c.textTertiary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: count,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _photoTile(i),
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoTile(int i) {
    const s = 78.0;
    final photo = _photos[i];
    return LabeledTap(
      key: ValueKey('featured-photo-tile-$i'),
      label: '${AppStrings.t(AppStringKeys.historyKindPhoto)} ${i + 1}',
      explainOnHover: false,
      onTap: () => unawaited(_openFeaturedPhoto(i)),
      child: SizedBox(
        width: s,
        height: s,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TDImage(photo: photo.file, cornerRadius: 10),
            // Tiles keep the still frame — a strip of looping decoders would
            // be a real cost — so a corner badge advertises that the full
            // viewer will play this photo.
            if (photo.animation != null)
              Positioned(
                right: 5,
                bottom: 5,
                child: Semantics(
                  label: AppStrings.t(AppStringKeys.appearanceStatusAnimated),
                  child: Container(
                    key: const ValueKey('featured-photo-animation-badge'),
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0x99000000),
                      shape: BoxShape.circle,
                    ),
                    child: const AppIcon(
                      HeroAppIcons.play,
                      size: 10,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFeaturedPhoto(int startIndex) async {
    if (_photos.isEmpty || startIndex < 0 || startIndex >= _photos.length) {
      return;
    }
    final photos = List<_FeaturedProfilePhoto>.unmodifiable(_photos);
    final items = photos.map((photo) => photo.file).toList(growable: false);
    if (profileFeaturedPhotosUseDesktopWindow(
      Theme.of(context).platform,
      hasProfileActions: _isMe,
      hasAnimation: photos.any((photo) => photo.animation != null),
    )) {
      final opened = await DesktopImagePreviewWindowService.instance.open(
        items,
        startIndex: startIndex,
        dark: Theme.of(context).brightness == Brightness.dark,
      );
      if (opened) return;
      if (!mounted) return;
    }
    await Navigator.of(context).push<void>(
      AppPageRoute<void>(
        pageBuilder: (previewContext, _, _) => FullImageViewer(
          items: items,
          animations: photos
              .map((photo) => photo.animation)
              .toList(growable: false),
          startIndex: startIndex,
          primaryActionLabel: _isMe
              ? AppStrings.t(AppStringKeys.profilePhotoSetAsAvatar)
              : null,
          onPrimaryAction: _isMe
              ? (index) =>
                    _setFeaturedPhotoAsAvatar(previewContext, photos[index])
              : null,
          onMore: _isMe
              ? (index) => _showFeaturedPhotoMenu(previewContext, photos[index])
              : null,
        ),
      ),
    );
  }

  Future<void> _setFeaturedPhotoAsAvatar(
    BuildContext previewContext,
    _FeaturedProfilePhoto photo,
  ) async {
    try {
      await TdClient.shared.query(
        setOwnProfilePhotoRequest(
          photo: previousChatPhoto(photo.id),
          isPublic: false,
        ),
      );
      if (previewContext.mounted) {
        showToast(previewContext, AppStringKeys.editProfileAvatarUpdated);
      }
      unawaited(_load());
    } catch (error) {
      if (previewContext.mounted) {
        showToast(
          previewContext,
          AppStrings.t(AppStringKeys.editProfileAvatarUpdateFailed, {
            'value1': error,
          }),
        );
      }
    }
  }

  Future<void> _showFeaturedPhotoMenu(
    BuildContext previewContext,
    _FeaturedProfilePhoto photo,
  ) async {
    final action = await showGeneralDialog<_FeaturedPhotoAction>(
      context: previewContext,
      barrierDismissible: true,
      barrierLabel: AppStrings.t(AppStringKeys.countryPickerCancel),
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (menuContext, _, _) => _FeaturedPhotoMenu(
        onSave: () => Navigator.of(menuContext).pop(_FeaturedPhotoAction.save),
        onDelete: () =>
            Navigator.of(menuContext).pop(_FeaturedPhotoAction.delete),
        onCancel: () => Navigator.of(menuContext).pop(),
      ),
      transitionBuilder: (context, animation, _, child) => AppMotion.fadeWith(
        context,
        animation,
        move: (child) => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
        child: child,
      ),
    );
    if (!previewContext.mounted) return;
    // Save mirrors the chat gallery's `…` menu: the sheet closes, the image
    // stays on screen and the save pipeline reports its own progress.
    if (action == _FeaturedPhotoAction.save) {
      await saveViewerImage(previewContext, photo.file);
      return;
    }
    if (action != _FeaturedPhotoAction.delete) return;
    final confirmed = await showAppConfirmDialog(
      previewContext,
      title: AppStringKeys.profilePhotoDeleteTitle,
      message: AppStringKeys.profilePhotoDeleteMessage,
      confirmText: AppStringKeys.chatDelete,
      destructive: true,
    );
    if (!confirmed || !previewContext.mounted) return;
    try {
      await TdClient.shared.query(deleteOwnProfilePhotoRequest(photo.id));
      if (mounted) {
        setState(
          () => _photos = _photos
              .where((candidate) => candidate.id != photo.id)
              .toList(growable: false),
        );
      }
      if (previewContext.mounted) {
        showToast(previewContext, AppStringKeys.profilePhotoDeleted);
        Navigator.of(previewContext).pop();
      }
      unawaited(_load());
    } catch (error) {
      if (previewContext.mounted) {
        showToast(
          previewContext,
          AppStrings.t(AppStringKeys.profilePhotoDeleteFailed, {
            'value1': error,
          }),
        );
      }
    }
  }

  Widget _giftsCard() {
    final c = context.colors;
    final count = _giftCount > 0 ? _giftCount : _gifts.length;
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.profileDetailGifts),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '$count',
                style: TextStyle(fontSize: 13, color: c.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: _gifts.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) => Container(
                width: 78,
                height: 78,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: c.groupedBackground,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: StickerPreview(item: _gifts[index], cornerRadius: 8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    final c = context.colors;
    final rows = _infoRows;
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _idMenuTapPos = d.globalPosition,
              onTap: rows[i].onTap,
              onLongPress: rows[i].copyable
                  ? () => _copyValue(rows[i].copyValue ?? rows[i].value)
                  : null,
              onSecondaryTap: rows[i].copyable
                  ? () => _copyValue(rows[i].copyValue ?? rows[i].value)
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rows[i].label,
                      style: TextStyle(fontSize: 16, color: c.textPrimary),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        rows[i].value,
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 15, color: c.textSecondary),
                      ),
                    ),
                    if (rows[i].onTap != null) ...[
                      const SizedBox(width: 6),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: AppIcon(
                          HeroAppIcons.chevronRight,
                          size: 14,
                          color: c.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (i < rows.length - 1) const InsetDivider(leadingInset: 16),
          ],
        ],
      ),
    );
  }
}

/// One detail row: a label and its value. [onTap] non-null makes the row a
/// door (common groups, a linked chat, the editable note); a chevron closes
/// the row. The value stays secondary ink either way — the tools area carries
/// no brand accent.
typedef _ProfileInfoRow = ({
  String label,
  String value,
  String? copyValue,
  VoidCallback? onTap,
  bool copyable,
});

class _FeaturedProfilePhoto {
  const _FeaturedProfilePhoto({
    required this.id,
    required this.file,
    this.animation,
  });

  final int id;

  /// The still frame: the tile image, the poster while [animation] plays, and
  /// the file the save action writes to the photo library.
  final TdFileRef file;

  /// Muted motion variant of this photo, when TDLib reports one.
  final TdFileRef? animation;
}

/// The best motion variant TDLib offers for a `chatPhoto`: the full-size
/// animation, falling back to the small one. Null when neither has a file.
TdFileRef? _featuredPhotoAnimationFile(Map<String, dynamic> photo) {
  for (final key in const ['animation', 'small_animation']) {
    final ref = TDParse.fileRef(photo.obj(key)?.obj('file'));
    // `fileRef` accepts any object carrying an id, including an id TDLib has
    // not assigned yet; a player fed that id can never fetch anything.
    if (ref != null && ref.id > 0) return ref;
  }
  return null;
}

enum _FeaturedPhotoAction { save, delete }

class _FeaturedPhotoMenu extends StatelessWidget {
  const _FeaturedPhotoMenu({
    required this.onSave,
    required this.onDelete,
    required this.onCancel,
  });

  final VoidCallback onSave;
  final VoidCallback onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      blurRadius: 22,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _action(
                      context,
                      key: const ValueKey('featured-photo-save'),
                      icon: HeroAppIcons.download,
                      label: AppStrings.t(
                        AppStringKeys.messageActionSaveToPhotos,
                      ),
                      color: c.textPrimary,
                      onTap: onSave,
                    ),
                    const InsetDivider(leadingInset: 56),
                    _action(
                      context,
                      key: const ValueKey('featured-photo-delete'),
                      icon: HeroAppIcons.trash,
                      label: AppStrings.t(AppStringKeys.chatDelete),
                      color: AppTheme.tagRed,
                      onTap: onDelete,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                clipBehavior: Clip.antiAlias,
                child: _action(
                  context,
                  key: const ValueKey('featured-photo-cancel'),
                  label: AppStrings.t(AppStringKeys.countryPickerCancel),
                  color: c.textPrimary,
                  onTap: onCancel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required Key key,
    AppIconData? icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) => AppInteractiveSurface(
    semanticLabel: label,

    key: key,
    onTap: onTap,
    child: SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          mainAxisAlignment: icon == null
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: [
            if (icon != null) ...[
              AppIcon(icon, size: 21, color: color),
              const SizedBox(width: 16),
            ],
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

enum _ProfileContextAction { manage, copyLink, blockUser, unblockUser }

class _ProfileContextMenu extends StatelessWidget {
  const _ProfileContextMenu({
    required this.showManage,
    required this.showBlock,
    required this.manageLabel,
    this.blocked = false,
  });

  final bool showManage;
  final bool showBlock;
  final String manageLabel;
  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showManage) ...[
              _item(
                context,
                key: const ValueKey('profile-context-manage'),
                icon: HeroAppIcons.penToSquare,
                label: manageLabel,
                onTap: () =>
                    Navigator.of(context).pop(_ProfileContextAction.manage),
              ),
              const InsetDivider(leadingInset: 56),
            ],
            _item(
              context,
              key: const ValueKey('profile-context-copy-link'),
              icon: HeroAppIcons.link,
              label: AppStrings.t(AppStringKeys.profileDetailCopyLink),
              onTap: () =>
                  Navigator.of(context).pop(_ProfileContextAction.copyLink),
            ),
            if (showBlock) ...[
              const InsetDivider(leadingInset: 56),
              _item(
                context,
                key: const ValueKey('profile-context-block-user'),
                icon: HeroAppIcons.shieldHalved,
                label: AppStrings.t(
                  blocked
                      ? AppStringKeys.privacyUnblock
                      : AppStringKeys.chatBlockUserConfirm,
                ),
                destructive: !blocked,
                onTap: () => Navigator.of(context).pop(
                  blocked
                      ? _ProfileContextAction.unblockUser
                      : _ProfileContextAction.blockUser,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _item(
    BuildContext context, {
    required Key key,
    required AppIconData icon,
    required String label,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    final c = context.colors;
    final color = destructive ? const Color(0xFFFF4D4F) : c.textPrimary;
    return AppInteractiveSurface(
      key: key,
      onTap: onTap,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              AppIcon(icon, size: 21, color: color),
              const SizedBox(width: 16),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: context.appFontWeight(AppTextWeight.medium),
                    color: color,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
