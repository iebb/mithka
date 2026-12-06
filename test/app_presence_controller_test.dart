import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/app_presence_controller.dart';
import 'package:mithka/config/build_flags.dart';
import 'package:mithka/settings/privacy_security/ghost_mode_controller.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ordinary presence: the app reports the user online in the foreground and
/// offline in the background. Runs in every define state; the ghost-mode
/// group only runs in an opted-in build
/// (`--dart-define=I_DONT_FUCKING_CARE_ABOUT_TOS=true`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final sends = <Map<String, dynamic>>[];
  late AppPresenceController presence;

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          if (request['@type'] == 'getOption' && request['name'] == 'online') {
            return {'@type': 'optionValueBoolean', 'value': true};
          }
          return {'@type': 'ok'};
        },
        send: (request) async => sends.add(request),
        updates: updates.stream,
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  setUp(sends.clear);

  tearDown(() => presence.stop());

  List<bool> onlineSends() => [
    for (final request in sends)
      if (request['@type'] == 'setOption' && request['name'] == 'online')
        (request['value'] as Map)['value'] as bool,
  ];

  Future<void> deliverReady() async {
    updates.add({
      '@type': 'updateAuthorizationState',
      'authorization_state': {'@type': 'authorizationStateReady'},
    });
    await pumpEventQueue();
  }

  group('phone', () {
    setUp(() => presence = AppPresenceController(desktop: false));

    test('nothing is sent before the lifecycle is known', () async {
      // A phone that starts behind an overlay has not been in the foreground
      // yet, so it must not assume the user is there.
      presence.start(initialState: AppLifecycleState.inactive);
      await deliverReady();
      expect(presence.onlineForTesting, isNull);
      expect(onlineSends(), isEmpty);
    });

    test('foreground is online, background is offline', () async {
      presence.start(initialState: AppLifecycleState.resumed);
      expect(onlineSends(), [true]);

      presence.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(onlineSends(), [true], reason: 'a transient overlay on a phone');

      presence.didChangeAppLifecycleState(AppLifecycleState.paused);
      presence.didChangeAppLifecycleState(AppLifecycleState.detached);
      expect(onlineSends(), [true, false]);

      presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
      presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(onlineSends(), [true, false, true]);
    });

    test('a client that signs in is told the current presence', () async {
      presence.start(initialState: AppLifecycleState.resumed);
      sends.clear();
      await deliverReady();
      expect(onlineSends(), [true]);
    });

    test('a background launch never marks the user online', () async {
      presence.start(initialState: AppLifecycleState.detached);
      await deliverReady();
      expect(onlineSends(), everyElement(isFalse));
    });
  });

  test('desktop goes offline when its window loses focus', () {
    presence = AppPresenceController(desktop: true)
      ..start(initialState: AppLifecycleState.resumed);
    presence.didChangeAppLifecycleState(AppLifecycleState.inactive);
    presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(onlineSends(), [true, false, true]);
  });

  group(
    'ghost mode (opted-in self-build only)',
    skip: !allowTelegramTosViolations,
    () {
      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        GhostModeController.shared.initialize(
          await SharedPreferences.getInstance(),
        );
        presence = AppPresenceController(desktop: false);
      });

      tearDown(() => GhostModeController.shared.setGlobalEnabled(false));

      test('a held presence is never overridden', () async {
        await GhostModeController.shared.setGlobalEnabled(true);
        sends.clear();
        presence.start(initialState: AppLifecycleState.resumed);
        presence.didChangeAppLifecycleState(AppLifecycleState.paused);
        presence.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await deliverReady();
        expect(onlineSends(), everyElement(isFalse));
      });

      test('release reports the real state, not the captured one', () async {
        presence.start(initialState: AppLifecycleState.resumed);
        await GhostModeController.shared.setGlobalEnabled(true);
        await pumpEventQueue();
        // Captured online while in the foreground, then backgrounded.
        presence.didChangeAppLifecycleState(AppLifecycleState.paused);
        sends.clear();
        await GhostModeController.shared.setGlobalEnabled(false);
        expect(onlineSends().last, isFalse);
      });
    },
  );
}
