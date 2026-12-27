import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/profile_account/account_backup_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a settings window learns of a backup but never its session', () async {
    SharedPreferences.setMockInitialValues({
      'mithka.accountBackup.explicitConsentMigration.v1': true,
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    const channel = MethodChannel('mithka/account_backup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        // A Mac build without a development team: this device only.
        'isSupported' => false,
        'isLocalStorageSupported' => true,
        'getAllSessions' => [
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'format': 'mithka.tdlib.session_string.v2.explicit_consent',
                'id': '7',
                'accountId': '7',
                'userId': 7,
                'name': 'Alex',
                'phone': '+100000',
                'createdAt': '2026-12-24T00:00:00.000Z',
                'sessionString': 'the-secret',
              }),
            ),
          ),
        ],
        _ => null,
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final reply = await answerAccountBackupRequest({'action': 'status'});

    expect(reply['ok'], isTrue);
    expect(reply['synced'], isFalse);
    expect(reply['local'], isTrue);
    expect(reply['transfer'], isTrue);
    expect((reply['backups'] as List).single, containsPair('name', 'Alex'));
    expect(jsonEncode(reply), isNot(contains('the-secret')));
    expect(await answerAccountBackupRequest({'action': 'unknown'}), {
      'ok': false,
    });
  });
}
