//
//  profile_username_manager.dart
//
//  One sheet for the whole username picture: the editable handle, the active
//  usernames (reorder + turn off), the disabled ones (turn back on) and the
//  collectible handles (read-only). Premium accounts can hold several active
//  usernames; this keeps their management off a chain of separate pages.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/app_interactive_surface.dart';
import '../components/labeled_tap.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

/// Opens the manager. Returns true when anything changed so the caller can
/// refresh its own username readout.
Future<bool> showUsernameManager(
  BuildContext context, {
  required int userId,
}) async {
  // Username writes belong to the account that opened the sheet; keep every
  // read and write pinned to that slot across an account switch.
  final accountSlot = TdClient.shared.activeSlot;
  final changed = await showAppCupertinoModalPopup<bool>(
    context: context,
    builder: (_) =>
        _UsernameManagerSheet(userId: userId, accountSlot: accountSlot),
  );
  return changed ?? false;
}

class _UsernameManagerSheet extends StatefulWidget {
  const _UsernameManagerSheet({
    required this.userId,
    required this.accountSlot,
  });
  final int userId;
  final int accountSlot;

  @override
  State<_UsernameManagerSheet> createState() => _UsernameManagerSheetState();
}

class _UsernameManagerSheetState extends State<_UsernameManagerSheet> {
  final TdClient _client = TdClient.shared;
  late final TextEditingController _editable = TextEditingController();
  final FocusNode _usernameFocus = FocusNode();
  List<String> _active = const [];
  List<String> _disabled = const [];
  List<String> _collectible = const [];
  bool _loading = true;
  bool _busy = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _editable.dispose();
    _usernameFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final user = await _client.queryForSlot({
        '@type': 'getUser',
        'user_id': widget.userId,
      }, widget.accountSlot);
      final usernames = user.obj('usernames');
      if (!mounted) return;
      setState(() {
        _active = _strList(usernames, 'active_usernames');
        _disabled = _strList(usernames, 'disabled_usernames');
        _collectible = _strList(usernames, 'collectible_usernames');
        _editable.text = usernames?.str('editable_username') ?? '';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  static List<String> _strList(Map<String, dynamic>? obj, String key) {
    final v = obj?[key];
    return v is List ? v.whereType<String>().toList() : const [];
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      _changed = true;
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.editProfileSaveFailed));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  void _saveEditable() {
    final value = _editable.text.trim();
    unawaited(
      _run(
        () => _client.queryForSlot({
          '@type': 'setUsername',
          'username': value,
        }, widget.accountSlot),
      ),
    );
  }

  void _toggle(String username, bool isActive) {
    unawaited(
      _run(
        () => _client.queryForSlot({
          '@type': 'toggleUsernameIsActive',
          'username': username,
          'is_active': isActive,
        }, widget.accountSlot),
      ),
    );
  }

  void _move(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _active.length) return;
    final next = [..._active];
    final item = next.removeAt(index);
    next.insert(target, item);
    unawaited(
      _run(
        () => _client.queryForSlot({
          '@type': 'reorderActiveUsernames',
          'usernames': next,
        }, widget.accountSlot),
      ),
    );
  }

  void _close() => Navigator.of(context).pop(_changed);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.75;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SettingsPanel(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            AppStringKeys.profileUsernameManagerTitle,
                          ),
                          style: AppTextStyle.title(
                            c.textPrimary,
                          ).copyWith(fontSize: 17),
                        ),
                      ),
                      LabeledTap(
                        label: AppStrings.t(AppStringKeys.musicPlayerClose),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: _close,
                        child: AppIcon(
                          HeroAppIcons.xmark,
                          size: 20,
                          color: c.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(AppSpacing.xxl),
                    child: AppActivityIndicator(size: 22),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      children: [
                        _editableField(context),
                        if (_active.isNotEmpty) ...[
                          _sectionLabel(
                            context,
                            AppStrings.t(
                              AppStringKeys.profileUsernameActiveSection,
                            ),
                          ),
                          for (var i = 0; i < _active.length; i++)
                            _activeRow(context, i),
                        ],
                        if (_disabled.isNotEmpty) ...[
                          _sectionLabel(
                            context,
                            AppStrings.t(
                              AppStringKeys.profileUsernameDisabledSection,
                            ),
                          ),
                          for (final name in _disabled)
                            _toggleRow(context, name, isActive: false),
                        ],
                        if (_collectible.isNotEmpty) ...[
                          _sectionLabel(
                            context,
                            AppStrings.t(
                              AppStringKeys.profileUsernameCollectibleSection,
                            ),
                          ),
                          for (final name in _collectible)
                            _collectibleRow(context, name),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editableField(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: Row(
        children: [
          Text('@', style: TextStyle(fontSize: 17, color: c.textSecondary)),
          const SizedBox(width: 2),
          Expanded(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _editable,
                  builder: (_, value, _) => value.text.isEmpty
                      ? IgnorePointer(
                          child: Text(
                            AppStrings.t(AppStringKeys.editProfileSetUsername),
                            style: TextStyle(
                              fontSize: 17,
                              color: c.textTertiary,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                EditableText(
                  controller: _editable,
                  focusNode: _usernameFocus,
                  autocorrect: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saveEditable(),
                  style: TextStyle(fontSize: 17, color: c.textPrimary),
                  cursorColor: AppTheme.brand,
                  backgroundCursorColor: c.textTertiary,
                  selectionColor: AppTheme.brand.withValues(alpha: 0.24),
                ),
              ],
            ),
          ),
          AppInteractiveSurface(
            onTap: _saveEditable,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                AppStrings.t(AppStringKeys.accentColorPickerSave),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.brand,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String text) =>
      SettingsSectionHeader.text(text);

  Widget _activeRow(BuildContext context, int index) {
    final c = context.colors;
    final name = _active[index];
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '@$name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textPrimary),
              ),
            ),
            LabeledTap(
              label: AppStrings.t(AppStringKeys.richTextComposerMoveUp),
              onTap: index == 0 ? null : () => _move(index, -1),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.chevronUp,
                  size: 16,
                  color: index == 0 ? c.textTertiary : c.textSecondary,
                ),
              ),
            ),
            LabeledTap(
              label: AppStrings.t(AppStringKeys.richTextComposerMoveDown),
              onTap: index == _active.length - 1 ? null : () => _move(index, 1),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.chevronDown,
                  size: 16,
                  color: index == _active.length - 1
                      ? c.textTertiary
                      : c.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            AppSwitch(value: true, onChanged: (_) => _toggle(name, false)),
          ],
        ),
      ),
    );
  }

  Widget _toggleRow(
    BuildContext context,
    String name, {
    required bool isActive,
  }) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '@$name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textPrimary),
              ),
            ),
            AppSwitch(
              value: isActive,
              onChanged: (_) => _toggle(name, !isActive),
            ),
          ],
        ),
      ),
    );
  }

  Widget _collectibleRow(BuildContext context, String name) {
    final c = context.colors;
    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '@$name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: c.textSecondary),
              ),
            ),
            AppIcon(HeroAppIcons.lock, size: 15, color: c.textTertiary),
          ],
        ),
      ),
    );
  }
}
