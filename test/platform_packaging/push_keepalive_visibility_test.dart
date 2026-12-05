import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The fallback keep-alive is a silent safety net: it may run only because
/// FCM failed, so it must never surface the resident notification — even when
/// the user turned that notification on for a keep-alive they chose.
void main() {
  test('a fallback keep-alive never renders the resident notification', () {
    final service = File(
      'android/app/src/main/kotlin/ad/neko/mithka/PushKeepAliveService.kt',
    ).readAsStringSync();

    expect(service, contains('!PushServiceStore.keepAliveFallback(this)'));
    expect(service, contains('CHANNEL_HIDDEN'));
    expect(service, contains('NotificationManager.IMPORTANCE_NONE'));
  });

  test('the bridge marks the fallback before it starts the service', () {
    final bridge = File(
      'android/app/src/main/kotlin/ad/neko/mithka/PushServiceBridge.kt',
    ).readAsStringSync();

    final handler = bridge.indexOf('"setKeepAlive" ->');
    expect(handler, greaterThanOrEqualTo(0));
    final body = bridge.substring(handler, bridge.indexOf('"getPushStatus"'));
    expect(
      body.indexOf('setKeepAliveFallback(context, enabled)'),
      lessThan(body.indexOf('PushKeepAliveService.start(context)')),
    );
  });
}
