//
//  auto_start_permission_test.dart
//
//  The autostart row is offered while the vendor switch is off (or, on a ROM
//  that cannot report it, until the page has been opened once) and hidden as
//  soon as the state says it is granted.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/notifications/auto_start_permission.dart';
import 'package:mithka/notifications/push_service_settings.dart';
import 'package:mithka/settings/push_service_section.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('mithka/push');

Future<void> _pumpSection(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(child: PushServiceSection()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _mockAutoStart(Map<String, dynamic>? state) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'isIgnoringBatteryOptimizations':
            return true;
          case 'autoStartState':
            return state;
          case 'openAutoStartSettings':
            return true;
          default:
            return null;
        }
      });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    PushServiceSettings.shared.initialize(prefs);
  });

  test('visibility follows the readable state, then the one-shot visit', () {
    // A ROM without the switch never offers it.
    expect(
      shouldOfferAutoStart(canOpen: false, granted: null, requested: false),
      isFalse,
    );
    expect(
      shouldOfferAutoStart(canOpen: true, granted: false, requested: false),
      isTrue,
    );
    expect(
      shouldOfferAutoStart(canOpen: true, granted: true, requested: false),
      isFalse,
    );
    // ROMs without a readable switch state offer one pointer, then retire.
    expect(
      shouldOfferAutoStart(canOpen: true, granted: null, requested: false),
      isTrue,
    );
    expect(
      shouldOfferAutoStart(canOpen: true, granted: null, requested: true),
      isFalse,
    );
  });

  test(
    'platform-channel state transitions update the permission model',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            if (call.method == 'autoStartState') {
              return {'granted': false, 'requested': false, 'canOpen': true};
            }
            return null;
          });
      await AutoStartPermission.shared.refresh();
      expect(AutoStartPermission.shared.granted, isFalse);
      expect(AutoStartPermission.shared.canOpen, isTrue);
      expect(AutoStartPermission.shared.shouldOffer, isTrue);

      var notifications = 0;
      void listener() => notifications++;
      AutoStartPermission.shared.addListener(listener);
      addTearDown(() {
        AutoStartPermission.shared.removeListener(listener);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            if (call.method == 'autoStartState') {
              return {'granted': true, 'requested': false, 'canOpen': true};
            }
            return null;
          });
      await AutoStartPermission.shared.refresh();
      expect(AutoStartPermission.shared.granted, isTrue);
      expect(AutoStartPermission.shared.shouldOffer, isFalse);
      expect(notifications, 1);
    },
  );

  testWidgets('the autostart row appears while the switch is off', (
    tester,
  ) async {
    _mockAutoStart({'granted': false, 'requested': false, 'canOpen': true});
    await AutoStartPermission.shared.refresh();

    await _pumpSection(tester);

    expect(find.byKey(const ValueKey('push-auto-start')), findsOneWidget);
    expect(find.text('Allow auto-start'), findsOneWidget);
    expect(find.text('Not allowed'), findsOneWidget);
  });

  testWidgets('the autostart row goes away once the switch is granted', (
    tester,
  ) async {
    _mockAutoStart({'granted': true, 'requested': false, 'canOpen': true});
    await AutoStartPermission.shared.refresh();

    await _pumpSection(tester);

    expect(find.byKey(const ValueKey('push-auto-start')), findsNothing);
  });

  testWidgets('an unreadable ROM retires the row after the first visit', (
    tester,
  ) async {
    _mockAutoStart({'granted': null, 'requested': true, 'canOpen': true});
    await AutoStartPermission.shared.refresh();

    await _pumpSection(tester);

    expect(find.byKey(const ValueKey('push-auto-start')), findsNothing);
  });
}
