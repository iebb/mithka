// The profile music manager reorders by drag: dropping a track tells TDLib
// which track it should follow (setProfileAudioPosition after_file_id).
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_music_sheet.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <Map<String, dynamic>>[];

  Map<String, dynamic> audio(int id, String title) => {
    '@type': 'audio',
    'duration': 200,
    'title': title,
    'performer': 'Artist',
    'audio': {'@type': 'file', 'id': id},
  };

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          requests.add(Map<String, dynamic>.from(request));
          switch (request['@type']) {
            case 'getUserProfileAudios':
              return {
                '@type': 'audios',
                'total_count': 3,
                'audios': [
                  audio(9001, 'Track One'),
                  audio(9002, 'Track Two'),
                  audio(9003, 'Track Three'),
                ],
              };
            default:
              return {'@type': 'ok'};
          }
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });
  tearDownAll(() async => TdClient.shared.closeProxy());
  setUp(() => requests.clear());

  testWidgets('dragging a track to the top sets its position after 0', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.light,
          extensions: [AppColors.light],
        ),
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                onTap: () => showProfileMusicSheet(context, userId: 33),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('Track Three'), findsOneWidget);
    // Every row carries a drag handle.
    expect(find.byIcon(HeroAppIcons.bars.data), findsNWidgets(3));
    // Drag the last track's handle up past the other two.
    final handle = find.byIcon(HeroAppIcons.bars.data).last;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, -28));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    final move = requests.lastWhere(
      (r) => r['@type'] == 'setProfileAudioPosition',
    );
    expect(move['file_id'], 9003);
    expect(move['after_file_id'], 0);
    while (tester.takeException() != null) {}
  });
}
