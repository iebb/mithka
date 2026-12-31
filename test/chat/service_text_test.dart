import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';

/// Service messages that used to read "unsupported in this version".
const _samples = <String, Map<String, dynamic>>{
  'messageGroupCall': {'was_missed': true},
  'messageVideoChatScheduled': {'start_date': 1798150000},
  'messagePollOptionAdded': {
    'text': {'@type': 'formattedText', 'text': 'Shibuya'},
  },
  'messageChatOwnerChanged': {},
  'messageScreenshotTaken': {},
  'messageSuggestProfilePhoto': {},
  'messageGameScore': {'score': 42},
  'messagePaymentSuccessful': {'currency': 'USD', 'total_amount': 1950},
  'messagePaidMessagesRefunded': {'message_count': 1},
  'messageChecklistTasksDone': {
    'marked_as_done_task_ids': [1, 2],
    'marked_as_not_done_task_ids': <int>[],
  },
  'messageChecklistTasksAdded': {
    'tasks': [
      {'@type': 'checklistTask', 'id': 3},
    ],
  },
  'messageBotWriteAccessAllowed': {},
  'messageWebAppDataSent': {'button_text': 'Order'},
};

void main() {
  test('each service message says what happened', () {
    final fallback = {
      AppStrings.t(AppStringKeys.tdMessageSystemMessage),
      AppStrings.t(AppStringKeys.tdMessageUnsupportedCurrentVersion),
    };
    for (final MapEntry(key: type, value: fields) in _samples.entries) {
      expect(TDParse.isServiceContent(type), isTrue, reason: type);
      final text = TDParse.serviceText({'@type': type, ...fields});
      expect(fallback, isNot(contains(text)), reason: type);
    }
    expect(
      TDParse.serviceText({
        '@type': 'messageChecklistTasksDone',
        ..._samples['messageChecklistTasksDone']!,
      }),
      'Completed 2 tasks',
    );
    expect(
      TDParse.serviceText({
        '@type': 'messagePaymentSuccessful',
        ..._samples['messagePaymentSuccessful']!,
      }),
      r'Paid $19.50',
    );
  });
}
