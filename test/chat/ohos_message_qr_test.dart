import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chats/qr_scanner_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/platform/ohos_media_bridge.dart';
import 'package:mithka/platform/ohos_support.dart';
import 'package:mithka/theme/app_theme.dart';

import '../support/l10n_fixtures.dart';

void main() {
  test('QR matches Telegram domains exactly on every platform', () {
    expect(isTelegramQrValue('tg://resolve?domain=mithka'), isTrue);
    expect(isTelegramQrValue('https://t.me/mithka'), isTrue);
    expect(isTelegramQrValue('https://t.me.example.org/other'), isFalse);
  });
  if (!isOhosTarget) return;
  setUpAll(() => L10nFixtures.load().install());
  const channel = MethodChannel(OhosMediaBridge.channelName);

  for (final result in [
    '  https://t.me/mithka  ',
    null,
    '   ',
    'https://t.me.example.org/other',
    'plain text',
    PlatformException(code: 'unavailable'),
  ]) {
    testWidgets('HarmonyOS Messages QR handles $result', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (result is PlatformException) throw result;
        return result;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(extensions: [AppColors.light]),
          home: const SizedBox(key: ValueKey('messages')),
        ),
      );
      await tester.pumpAndSettle();
      final pending = scanMessageQrCode(
        tester.element(find.byKey(const ValueKey('messages'))),
      );
      await tester.pumpAndSettle();
      expect(calls, ['scanQrCode']);
      expect(find.byType(QrScannerView), findsNothing);
      if (result == 'plain text' ||
          result == 'https://t.me.example.org/other') {
        final detail = find.text(result as String);
        expect(detail, findsOneWidget);
        expect(
          find.byTooltip(AppStrings.t(AppStringKeys.qrScannerOpen)),
          result == 'plain text' ? findsNothing : findsOneWidget,
        );
        Navigator.of(tester.element(detail)).pop();
        await tester.pumpAndSettle();
      } else if (result is PlatformException) {
        expect(
          find.text(AppStrings.t(AppStringKeys.qrScannerCameraUnavailable)),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }
      expect(
        await pending,
        result == '  https://t.me/mithka  ' ? 'https://t.me/mithka' : null,
      );
    });
  }
}
