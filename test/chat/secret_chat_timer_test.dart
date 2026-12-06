import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/secret_chat_service.dart';

void main() {
  test('secret chats offer the self-destruct presets Telegram accepts', () {
    // the reference client's MessageLifetime picker: seconds through a week. A month is
    // a cloud-chat auto-delete value and is not a valid secret-chat timer.
    expect(
      kSecretChatTtlOptions,
      orderedEquals(<int>[0, 1, 5, 10, 30, 60, 3600, 86400, 604800]),
    );
    expect(kSecretChatTtlOptions, isNot(contains(2592000)));
  });
}
