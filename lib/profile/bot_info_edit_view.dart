//
//  bot_info_edit_view.dart
//
//  Edit the info of a bot you own (`userTypeBot.can_be_edited`). Telegram
//  exposes the owner-only setters setBotName / setBotInfoShortDescription /
//  setBotInfoDescription / setBotProfilePhoto; this page wires them to the
//  same field editor and avatar flow the personal profile uses. Commands,
//  the menu button and deeper settings stay with @BotFather.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../chat/media/image_edit_view.dart';
import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/empty_state.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../media/app_asset_picker.dart';
import '../settings/profile_account/edit_field_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

class BotInfoEditView extends StatefulWidget {
  const BotInfoEditView({
    super.key,
    required this.botUserId,
    this.name = '',
    this.showBackButton = true,
  });

  final int botUserId;
  final String name;
  final bool showBackButton;

  @override
  State<BotInfoEditView> createState() => _BotInfoEditViewState();
}

class _BotInfoEditViewState extends State<BotInfoEditView> {
  final TdClient _client = TdClient.shared;
  String _name = '';
  String _shortDescription = '';
  String _description = '';
  TdFileRef? _photo;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _name = widget.name;
    _load();
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  Future<void> _load() async {
    // A text that did not load must not look empty: saving over it would lose
    // the real one.
    var failed = false;
    try {
      final user = await _client.query({
        '@type': 'getUser',
        'user_id': widget.botUserId,
      });
      _photo = TDParse.smallPhoto(user.obj('profile_photo'));
      _name = TDParse.userName(user);
    } catch (_) {}
    // The owner-only getters return the bot's localized texts; the empty
    // language code is the default language.
    try {
      final name = await _client.query({
        '@type': 'getBotName',
        'bot_user_id': widget.botUserId,
        'language_code': '',
      });
      _name = name.str('text') ?? _name;
    } catch (_) {}
    try {
      final short = await _client.query({
        '@type': 'getBotInfoShortDescription',
        'bot_user_id': widget.botUserId,
        'language_code': '',
      });
      _shortDescription = short.str('text') ?? '';
    } catch (_) {
      failed = true;
    }
    try {
      final description = await _client.query({
        '@type': 'getBotInfoDescription',
        'bot_user_id': widget.botUserId,
        'language_code': '',
      });
      _description = description.str('text') ?? '';
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = failed;
    });
  }

  void _toast(String m) => showToast(context, m);

  Future<String?> _edit(
    String title,
    String initial, {
    String hint = '',
    bool multiline = false,
    int? maxLength,
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => EditFieldView(
          title: title,
          initial: initial,
          hint: hint,
          multiline: multiline,
          maxLength: maxLength,
        ),
      ),
    );
  }

  Future<void> _editName() async {
    final value = await _edit(
      AppStrings.t(AppStringKeys.editProfileName),
      _name,
      hint: AppStrings.t(AppStringKeys.editProfileName),
      maxLength: 64,
    );
    if (value == null || value.trim().isEmpty) return;
    try {
      await _client.query({
        '@type': 'setBotName',
        'bot_user_id': widget.botUserId,
        'language_code': '',
        'name': value.trim(),
      });
      if (!mounted) return;
      setState(() => _name = value.trim());
    } catch (_) {
      if (!mounted) return;
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  Future<void> _editShortDescription() async {
    final value = await _edit(
      AppStrings.t(AppStringKeys.botInfoShortDescription),
      _shortDescription,
      hint: AppStrings.t(AppStringKeys.botInfoShortDescriptionHint),
      multiline: true,
      maxLength: 120,
    );
    if (value == null) return;
    try {
      await _client.query({
        '@type': 'setBotInfoShortDescription',
        'bot_user_id': widget.botUserId,
        'language_code': '',
        'short_description': value.trim(),
      });
      if (!mounted) return;
      setState(() => _shortDescription = value.trim());
    } catch (_) {
      if (!mounted) return;
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  Future<void> _editDescription() async {
    final value = await _edit(
      AppStrings.t(AppStringKeys.botInfoDescription),
      _description,
      hint: AppStrings.t(AppStringKeys.botInfoDescriptionHint),
      multiline: true,
    );
    if (value == null) return;
    try {
      await _client.query({
        '@type': 'setBotInfoDescription',
        'bot_user_id': widget.botUserId,
        'language_code': '',
        'description': value.trim(),
      });
      if (!mounted) return;
      setState(() => _description = value.trim());
    } catch (_) {
      if (!mounted) return;
      _toast(AppStrings.t(AppStringKeys.editProfileSaveFailed));
    }
  }

  Future<void> _changePhoto() async {
    try {
      final selection = await AppAssetPicker.pickDetailed(
        context,
        type: AppAssetPickerType.image,
        maxAssets: 1,
      );
      if (selection.assets.isEmpty) return;
      final img = selection.assets.first.file;
      if (!mounted) return;
      final edited = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ImageEditView(sourcePath: img.path, avatar: true),
        ),
      );
      if (edited == null) return;
      final file = File(edited);
      if (!await file.exists() || await file.length() == 0) {
        _toast(AppStrings.t(AppStringKeys.editProfileInvalidAvatarFile));
        return;
      }
      await _client.query({
        '@type': 'setBotProfilePhoto',
        'bot_user_id': widget.botUserId,
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': edited},
        },
      });
      if (!mounted) return;
      // Re-read so the new photo (and its file ref) is the live one.
      final user = await _client.query({
        '@type': 'getUser',
        'user_id': widget.botUserId,
      });
      if (!mounted) return;
      setState(() => _photo = TDParse.smallPhoto(user.obj('profile_photo')));
    } catch (e) {
      _toast(
        AppStrings.t(AppStringKeys.editProfileAvatarUpdateFailed, {
          'value1': e,
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: AppStrings.t(AppStringKeys.botInfoEditTitle),
      onBack: () => Navigator.of(context).pop(),
      showBackButton: widget.showBackButton,
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _failed
          ? AppEmptyState.failed(onRetry: _retry)
          : SettingsListView(
              children: [
                SettingsPanel(
                  child: Column(
                    children: [
                      const SizedBox(height: AppSpacing.section),
                      // The camera disc hangs over the avatar rim as a sibling
                      // of the press surface (the circular clip would slice it
                      // into a crescent), matching the personal edit page.
                      SizedBox(
                        width: 92,
                        height: 92,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            AppInteractiveSurface(
                              onTap: _changePhoto,
                              semanticLabel: AppStrings.t(
                                AppStringKeys.editProfileChangeAvatar,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              child: SizedBox(
                                width: 92,
                                height: 92,
                                child: PhotoAvatar(
                                  title: _name.isEmpty ? '?' : _name,
                                  photo: _photo,
                                  size: 92,
                                ),
                              ),
                            ),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: ExcludeSemantics(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _changePhoto,
                                  child: Container(
                                    width: 28,
                                    height: 28,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: AppTheme.brand,
                                      shape: BoxShape.circle,
                                    ),
                                    child: AppIcon(
                                      HeroAppIcons.camera,
                                      size: AppIconSize.xs,
                                      color: AppTheme.onBrand,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Padding(
                        padding: AppInsets.row,
                        child: Text(
                          _name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: AppTextStyle.display(c.textPrimary),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.section),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.section),
                SettingsCard(
                  children: [
                    SettingsRow(
                      title: AppStrings.t(AppStringKeys.editProfileName),
                      value: _name.isEmpty
                          ? AppStrings.t(AppStringKeys.editProfileTapToSet)
                          : _name,
                      onTap: _editName,
                    ),
                    const InsetDivider(
                      leadingInset: AppMetric.settingsLeadingInset,
                    ),
                    SettingsRow(
                      title: AppStrings.t(
                        AppStringKeys.botInfoShortDescription,
                      ),
                      value: _shortDescription.isEmpty
                          ? AppStrings.t(AppStringKeys.editProfileTapToSet)
                          : _shortDescription,
                      onTap: _editShortDescription,
                    ),
                    const InsetDivider(
                      leadingInset: AppMetric.settingsLeadingInset,
                    ),
                    SettingsRow(
                      title: AppStrings.t(AppStringKeys.botInfoDescription),
                      value: _description.isEmpty
                          ? AppStrings.t(AppStringKeys.editProfileTapToSet)
                          : _description,
                      onTap: _editDescription,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    AppSpacing.md,
                    AppSpacing.xxl,
                    0,
                  ),
                  child: Text(
                    AppStrings.t(AppStringKeys.botInfoBotFatherNote),
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                ),
              ],
            ),
    );
  }
}
