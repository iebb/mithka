//
//  auto_delete_view.dart
//
//  自动删除消息 — the default message auto-delete timer. A pushed screen with one
//  white card of radio rows (关闭 / 1 天 / 1 周 / 1 个月); the row matching the
//  current default carries a brand checkmark. Reads via
//  getDefaultMessageAutoDeleteTime and writes via setDefaultMessageAutoDeleteTime.
//  Port of the Swift `AutoDeleteView`.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mithka/l10n/app_localizations.dart';

import '../../components/empty_state.dart';
import '../../components/error_toast.dart';
import '../../components/ui_components.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../theme/app_theme.dart';

/// The timer in words; other apps offer lengths that are not in the list here.
String autoDeleteLabel(int seconds) {
  for (final option in _options) {
    if (option.seconds == seconds) return AppStrings.t(option.title);
  }
  return AppStrings.t(AppStringKeys.accountSecurityInactivityDaysValue1, {
    'value1': (seconds / 86400).ceil(),
  });
}

/// getDefaultMessageAutoDeleteTime answers with the time at the top level or
/// nested under message_auto_delete_time.
int autoDeleteSecondsFrom(Map<String, dynamic> answer) =>
    answer.integer('time') ??
    answer.obj('message_auto_delete_time')?.integer('time') ??
    0;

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

  /// A length set in another app. It gets a row of its own: under "Off" the
  /// page would hide that messages are being deleted.
  int? _custom;
  bool _loading = true;
  bool _loadFailed = false;
  bool _everLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await _client.query({
        '@type': 'getDefaultMessageAutoDeleteTime',
      });
      final seconds = autoDeleteSecondsFrom(res);
      if (mounted) {
        setState(() {
          _selected = seconds;
          if (!_options.any((o) => o.seconds == seconds)) _custom = seconds;
        });
      }
      _everLoaded = true;
    } catch (error) {
      if (mounted) {
        if (!_everLoaded) {
          setState(() {
            _loading = false;
            _loadFailed = true;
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
    return SettingsPageScaffold(
      title: AppStringKeys.chatInfoAutoDeleteMessages,
      onBack: () => Navigator.of(context).pop(),
      child: _loading
          ? const Center(child: AppActivityIndicator(size: 24))
          : _loadFailed
          ? AppEmptyState.failed(onRetry: _retryLoad)
          : SettingsListView(
              children: [
                _card(),
                SettingsNote(
                  text: AppStrings.t(AppStringKeys.autoDeleteDescription),
                ),
              ],
            ),
    );
  }

  Widget _card() {
    return SettingsCard.rows(
      dividerInset: AppMetric.settingsTextDividerInset,
      rows: [
        for (final option in _options)
          SettingsChoiceRow(
            title: option.title,
            selected: _selected == option.seconds,
            onTap: () => unawaited(_set(option.seconds)),
          ),
        if (_custom case final seconds?)
          SettingsChoiceRow(
            title: autoDeleteLabel(seconds),
            selected: _selected == seconds,
            onTap: () => unawaited(_set(seconds)),
          ),
      ],
    );
  }
}
