import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/call/call_availability.dart';
import 'package:mithka/call/call_manager.dart';
import 'package:mithka/call/remote_assist/remote_assist_contacts.dart';
import 'package:mithka/call/remote_assist/remote_assist_trust.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/privacy_security/remote_assist_contacts_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_call_manager_test.dart' show FakeDesktopEngine;
import 'remote_assist_fakes.dart';

void main() {
  late RemoteAssistTrustStore trust;

  /// The store's futures belong to the real clock, the page to the test's.
  Future<void> settleUi(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => settle(10));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> pump(WidgetTester tester, Widget home) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: home,
        ),
      ),
    );
    await settleUi(tester);
  }

  setUp(
    () => trust = RemoteAssistTrustStore(vault: FakeVault(), iterations: 2),
  );
  tearDown(() => trust.dispose());

  testWidgets('says how to add someone while nobody is trusted', (
    tester,
  ) async {
    await pump(
      tester,
      RemoteAssistContactsView(contacts: LocalRemoteAssistContacts(trust, 2)),
    );
    expect(find.textContaining('No one can connect'), findsOneWidget);
  });

  testWidgets('answering when away is off until it is turned on here', (
    tester,
  ) async {
    await tester.runAsync(
      () => trust.setPassword(
        accountUserId: 2,
        peerUserId: 1,
        peerName: 'Ann',
        password: 'long enough',
      ),
    );
    await pump(
      tester,
      RemoteAssistContactsView(contacts: LocalRemoteAssistContacts(trust, 2)),
    );
    expect(find.text('Ann'), findsOneWidget);
    expect(trust.find(2, 1)!.answersWhenAway, isFalse);
    await tester.tap(find.byType(AppSwitch));
    await settleUi(tester);
    expect(trust.find(2, 1)!.answersWhenAway, isTrue);

    // Someone in control cannot turn anything on, but can still be cut off.
    trust.isFrozen = true;
    await tester.tap(find.byType(AppSwitch));
    await settleUi(tester);
    expect(trust.find(2, 1)!.answersWhenAway, isTrue);
    await tester.pump(const Duration(seconds: 3));

    await tester.tap(find.text('Stop trusting'));
    await settleUi(tester);
    expect(find.text('Ann will have to ask you every time.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await settleUi(tester);
    expect(trust.find(2, 1), isNull);
    expect(find.text('Ann'), findsNothing);
  });

  testWidgets('desktop offers calls only with an engine; phones always do', (
    tester,
  ) async {
    late BuildContext context;
    Future<void> build(TargetPlatform platform, CallManager? calls) async {
      final probe = Theme(
        data: ThemeData(platform: platform),
        child: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      );
      await tester.pumpWidget(
        calls == null
            ? probe
            : ChangeNotifierProvider.value(value: calls, child: probe),
      );
    }

    await build(TargetPlatform.iOS, null);
    expect(callsAvailableIn(context), isTrue);
    await build(TargetPlatform.macOS, null);
    expect(callsAvailableIn(context), isFalse);

    final engine = FakeDesktopEngine();
    final calls = CallManager(engine: engine);
    addTearDown(calls.dispose);
    await build(TargetPlatform.macOS, calls);
    expect(callsAvailableIn(context), isTrue);
    engine.isAvailable = false;
    expect(callsAvailableIn(context), isFalse);
  });
}
