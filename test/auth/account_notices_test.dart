import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_notices.dart';

void main() {
  late List<(Map<String, dynamic>, int)> sent;
  late AccountNotices notices;

  setUp(() {
    sent = [];
    notices = AccountNotices(
      query: (request, slot) async {
        sent.add((request, slot));
        return {'@type': 'ok'};
      },
      slotForClient: (clientId) => clientId - 10,
    );
  });

  Map<String, dynamic> login(int clientId, Map<String, dynamic>? session) => {
    '@type': 'updateUnconfirmedSession',
    '@client_id': clientId,
    'session': session,
  };
  const session = {
    '@type': 'unconfirmedSession',
    'type': {'@type': 'sessionTypeDevice', 'session_id': '77'},
    'date': 1,
    'device_model': 'Phone',
    'location': 'Osaka',
  };

  test('a denied login ends on the account it belongs to', () async {
    notices.handle(login(12, session));
    expect(notices.loginFor(0), isNull);
    await notices.answer(2, notices.loginFor(2)!, isMine: false);
    expect(sent.single.$1, {'@type': 'terminateSession', 'session_id': 77});
    expect(sent.single.$2, 2);
    expect(notices.loginFor(2), isNull);
  });

  test('a login answered elsewhere goes away', () {
    notices.handle(login(12, session));
    notices.handle(login(12, null));
    expect(notices.loginFor(2), isNull);
  });

  test('a web login request is offered once and only for a minute', () {
    notices.handle({
      '@type': 'updateNewOauthRequest',
      '@client_id': 11,
      'domain': 'example.com',
      'url': 'tg://oauth?token=x',
    });
    final request = notices.takePopup()! as WebLoginNotice;
    expect(request.slot, 1);
    expect(request.isExpired, isFalse);
    expect(
      WebLoginNotice(
        1,
        'x',
        receivedAt: DateTime.now().subtract(const Duration(seconds: 61)),
      ).isExpired,
      isTrue,
    );
    expect(notices.takePopup(), isNull);
  });

  test('a story that failed to upload is reported with its reason', () {
    notices.handle({
      '@type': 'updateStoryPostFailed',
      '@client_id': 10,
      'error': {'@type': 'error', 'code': 400, 'message': 'STORY_TOO_BIG'},
    });
    final failed = notices.takePopup()! as StoryUploadNotice;
    expect(failed.error?.message, 'STORY_TOO_BIG');
  });

  test('a dropped key offers to log out, other messages only to read', () {
    for (final type in ['AUTH_KEY_DROP_DUPLICATE', 'NEWS']) {
      notices.handle({
        '@type': 'updateServiceNotification',
        '@client_id': 10,
        'type': type,
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': type},
        },
      });
    }
    expect((notices.takePopup()! as ServiceNotice).offersLogOut, isTrue);
    expect((notices.takePopup()! as ServiceNotice).offersLogOut, isFalse);
    expect(notices.takePopup(), isNull);
  });

  test('a security reminder shows until it is dealt with', () {
    notices.handle({
      '@type': 'updateSuggestedActions',
      '@client_id': 10,
      'added_actions': [
        {'@type': 'suggestedActionEnableArchiveAndMuteNewChats'},
        {'@type': 'suggestedActionCheckPhoneNumber'},
      ],
      'removed_actions': <dynamic>[],
    });
    expect(notices.reminderFor(0), SecurityReminder.phoneNumber);
    notices.finish(0, SecurityReminder.phoneNumber);
    expect(sent.single.$1['@type'], 'hideSuggestedAction');
    expect(notices.reminderFor(0), isNull);
  });
}
