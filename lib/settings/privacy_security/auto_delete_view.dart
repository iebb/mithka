//
//  auto_delete_view.dart
//
//  自动删除消息 — one menu for both deletion timers: the account-wide default
//  for new chats (getDefaultMessageAutoDeleteTime / setDefault...) and the
//  client-side scheduled deletion of this account's messages in groups that
//  have no server timer (GroupScheduledDeletionController).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../chat/group_scheduled_deletion.dart';
import '../../components/app_icons.dart';
import '../../components/empty_state.dart';
import '../../components/error_toast.dart';
import '../../components/ui_components.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';

/// One radio choice: a display title and its auto-delete duration in seconds
/// (0 = off).
class _Option {
  const _Option(this.title, this.seconds);
  final String title;
  final int seconds;
}

const List<_Option> _options = [
  _Option(AppStringKeys.chatInfoAutoDeleteOff, 0),
  _Option(AppStringKeys.autoDeleteAfterOneDay, 86400),
  _Option(AppStringKeys.autoDeleteAfterOneWeek, 604800),
  _Option(AppStringKeys.autoDeleteAfterOneMonth, 2592000),
];

class AutoDeleteView extends StatefulWidget {
  const AutoDeleteView({super.key});

  @override
  State<AutoDeleteView> createState() => _AutoDeleteViewState();
}

class _AutoDeleteViewState extends State<AutoDeleteView> {
  final TdClient _client = TdClient.shared;

  /// Null while the current value is unknown, so a failed load never reads Off.
  int? _selected;
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// getDefaultMessageAutoDeleteTime → messageAutoDeleteTime{ time }. `time` may
  /// sit at the top level or nested under message_auto_delete_time; snap unknown
  /// values to 关闭.
  Future<void> _load() async {
    try {
      final res = await _client.query({
        '@type': 'getDefaultMessageAutoDeleteTime',
      });
      final seconds =
          res.integer('time') ??
          res.obj('message_auto_delete_time')?.integer('time') ??
          0;
      final known = _options.map((o) => o.seconds).contains(seconds);
      if (mounted) setState(() => _selected = known ? seconds : 0);
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() {
            _loadFailed = true;
            _loading = false;
          });
          return;
        }
        showErrorToast(context, error);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _set(int seconds) async {
    if (seconds == _selected) return;
    final previous = _selected;
    setState(() => _selected = seconds);
    try {
      await _client.query({
        '@type': 'setDefaultMessageAutoDeleteTime',
        'message_auto_delete_time': {
          '@type': 'messageAutoDeleteTime',
          'time': seconds,
        },
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _selected = previous);
      showErrorToast(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = GroupScheduledDeletionController.shared;
    return SettingsPageScaffold(
      title: AppStringKeys.chatInfoAutoDeleteMessages,
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : SettingsListView(
              children: [
                // The server-backed default can fail while the local group
                // scheduler below is still usable: show the failed load in
                // place of the server choices only.
                if (_loadFailed)
                  AppEmptyState.failed(onRetry: _retryLoad)
                else ...[
                  SettingsSection(
                    titleKey: AppStringKeys.autoDeleteNewChatsSection,
                    rows: [
                      for (final option in _options)
                        SettingsChoiceRow(
                          title: option.title,
                          selected: _selected == option.seconds,
                          onTap: () => unawaited(_set(option.seconds)),
                        ),
                    ],
                  ),
                  SettingsNote(
                    text: AppStrings.t(AppStringKeys.autoDeleteDescription),
                  ),
                ],
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => SettingsSection(
                    titleKey: AppStringKeys.scheduledDeleteTitle,
                    rows: [
                      SettingsSwitchRow(
                        key: const ValueKey('scheduled-delete-master'),
                        title: AppStringKeys.scheduledDeleteEnable,
                        subtitle: AppStringKeys.scheduledDeleteDescription,
                        value: controller.enabled,
                        leading: const SettingsLeadingIcon(
                          icon: HeroAppIcons.stopwatch,
                        ),
                        onChanged: (value) =>
                            unawaited(controller.setEnabled(value)),
                      ),
                      for (final seconds
                          in GroupScheduledDeletionController
                              .durationOptionsSeconds)
                        SettingsChoiceRow(
                          key: ValueKey('scheduled-delete-$seconds'),
                          title:
                              GroupScheduledDeletionController.durationLabelKey(
                                seconds,
                              ),
                          selected: controller.durationSeconds == seconds,
                          onTap: () =>
                              unawaited(controller.setDurationSeconds(seconds)),
                        ),
                    ],
                  ),
                ),
                SettingsNote(
                  text: AppStrings.t(AppStringKeys.scheduledDeleteNote),
                ),
              ],
            ),
    );
  }
}
