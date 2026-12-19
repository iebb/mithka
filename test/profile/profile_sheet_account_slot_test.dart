// Profile music and username writes are account-scoped: a sheet opened on one
// account keeps loading, reordering, removing and username writes on that
// account's client even after the app's active account switches. File ids
// collide across the two fake clients to prove the slot, not the id, decides
// the route.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/profile/profile_music_sheet.dart';
import 'package:mithka/profile/profile_username_manager.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final routed = <(int, Map<String, dynamic>)>[];
  late Future<Map<String, dynamic>> Function(
    Map<String, dynamic> request,
    int slot,
  )
  handler;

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
        query: (request) => handler(request, 0),
        queryForSlot: (request, slot) async {
          routed.add((slot, Map<String, dynamic>.from(request)));
          return handler(request, slot);
        },
        send: (_) async {},
        updates: const Stream.empty(),
      ),
    );
  });

  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    TdClient.shared.debugSetActiveAccountForTesting(0, 1);
  });

  setUp(() {
    routed.clear();
    TdClient.shared.debugSetActiveAccountForTesting(0, 1);
    handler = (request, slot) async => switch (request['@type']) {
      'getUserProfileAudios' => {
        '@type': 'audios',
        'total_count': 3,
        'audios': [
          audio(9001, 'Track One'),
          audio(9002, 'Track Two'),
          audio(9003, 'Track Three'),
        ],
      },
      'getUser' => {
        '@type': 'user',
        'id': 33,
        'usernames': {
          '@type': 'usernames',
          'active_usernames': ['alpha', 'beta'],
          'disabled_usernames': ['old_handle'],
          'editable_username': 'alpha',
        },
      },
      _ => {'@type': 'ok'},
    };
  });

  Future<void> openSheet(
    WidgetTester tester,
    Future<void> Function(BuildContext context) launch,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.light,
          platform: TargetPlatform.iOS,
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
                onTap: () => launch(context),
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
  }

  testWidgets(
    'reordering and removing profile music stay on the opening account',
    (tester) async {
      await openSheet(
        tester,
        (context) => showProfileMusicSheet(context, userId: 33),
      );
      expect(find.text('Track Three'), findsOneWidget);

      // The second account has the same file ids; the sheet belongs to the
      // first one.
      TdClient.shared.debugSetActiveAccountForTesting(1, 2);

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
      final move = routed.lastWhere(
        (r) => r.$2['@type'] == 'setProfileAudioPosition',
      );
      expect(move.$1, 0);
      expect(move.$2['file_id'], 9003);
      expect(move.$2['after_file_id'], 0);

      await tester.tap(find.byIcon(HeroAppIcons.trash.data).first);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      final remove = routed.lastWhere(
        (r) => r.$2['@type'] == 'removeProfileAudio',
      );
      expect(remove.$1, 0);
      expect(remove.$2['file_id'], 9001);
      expect(routed.where((r) => r.$1 == 1), isEmpty);
      while (tester.takeException() != null) {}
    },
  );

  testWidgets(
    'username manager writes stay on the opening account and use no Material wrapper',
    (tester) async {
      await openSheet(
        tester,
        (context) => showUsernameManager(context, userId: 33),
      );
      expect(find.text('@alpha'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SettingsPanel),
          matching: find.byType(Material),
        ),
        findsNothing,
        reason: 'the sheet uses the project surface, not a Material wrapper',
      );
      expect(find.byType(TextField), findsNothing);

      TdClient.shared.debugSetActiveAccountForTesting(1, 2);

      await tester.enterText(find.byType(EditableText), 'renamed');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final setUsername = routed.lastWhere(
        (r) => r.$2['@type'] == 'setUsername',
      );
      expect(setUsername.$1, 0);
      expect(setUsername.$2['username'], 'renamed');

      await tester.tap(find.byType(AppSwitch).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final toggle = routed.lastWhere(
        (r) => r.$2['@type'] == 'toggleUsernameIsActive',
      );
      expect(toggle.$1, 0);
      expect(toggle.$2['username'], 'alpha');
      expect(toggle.$2['is_active'], isFalse);

      await tester.tap(find.byIcon(HeroAppIcons.chevronDown.data).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final reorder = routed.lastWhere(
        (r) => r.$2['@type'] == 'reorderActiveUsernames',
      );
      expect(reorder.$1, 0);
      expect(reorder.$2['usernames'], ['beta', 'alpha']);
      expect(routed.where((r) => r.$1 == 1), isEmpty);
      while (tester.takeException() != null) {}
    },
  );
}
