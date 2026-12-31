//
//  report_flow.dart
//
//  Reporting to Telegram's moderators. Telegram asks back: which reason, often
//  a narrower one, sometimes a few words. A report is only sent once it has
//  all of its answers.
//

import 'package:flutter/material.dart';

import '../components/app_dialog.dart';
import '../components/app_icons.dart';
import '../components/labeled_tap.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';

/// Sends a report through [send], putting Telegram's questions to the user.
///
/// True when Telegram has taken the report, false when the user backed out.
Future<bool> runReportFlow(
  BuildContext context,
  Future<Map<String, dynamic>> Function(String optionId, String text) send,
) async {
  var option = '';
  var text = '';
  while (true) {
    final answer = await send(option, text);
    if (!context.mounted) return false;
    switch (answer.type) {
      case 'reportChatResultOk' || 'reportStoryResultOk':
        return true;
      case 'reportChatResultOptionRequired' ||
          'reportStoryResultOptionRequired':
        final chosen = await showAppModalSheet<String>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => _ReportReasons(
            title: answer.str('title') ?? '',
            options: answer.objects('options') ?? const [],
          ),
        );
        if (chosen == null || !context.mounted) return false;
        option = chosen;
        text = '';
      case 'reportChatResultTextRequired' || 'reportStoryResultTextRequired':
        final details = await showAppTextEntryDialog(
          context,
          title: AppStrings.t(AppStringKeys.storyReportDetails),
          actionLabel: AppStrings.t(AppStringKeys.chatReportConfirm),
          allowEmpty: answer.boolean('is_optional') ?? false,
          maxLength: 1024,
          minLines: 2,
          maxLines: 5,
        );
        if (details == null || !context.mounted) return false;
        option = answer.str('option_id') ?? option;
        text = details.trim();
      case 'reportChatResultMessagesRequired':
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatReportPickMessage, {
            'value1': AppStrings.t(AppStringKeys.messageActionReport),
          }),
          visibleFor: const Duration(milliseconds: 4000),
        );
        return false;
      default:
        throw StateError('Unexpected report answer ${answer.type}');
    }
  }
}

class _ReportReasons extends StatelessWidget {
  const _ReportReasons({required this.title, required this.options});

  final String title;
  final List<Map<String, dynamic>> options;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        decoration: BoxDecoration(
          color: c.groupedBackground,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title.isEmpty
                        ? AppStrings.t(AppStringKeys.chatReportTitle)
                        : title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                LabeledTap(
                  label: AppStrings.t(AppStringKeys.musicPlayerClose),
                  onTap: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AppIcon(
                      HeroAppIcons.xmark,
                      size: 18,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: SettingsCard.rows(
                  rows: [
                    for (final option in options)
                      SettingsRow(
                        title: option.str('text') ?? '',
                        onTap: () =>
                            Navigator.of(context).pop(option.str('id') ?? ''),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
