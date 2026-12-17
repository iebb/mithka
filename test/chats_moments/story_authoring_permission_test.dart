import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/media/app_camera_view.dart';
import 'package:mithka/moments/story_authoring_view.dart';
import 'package:mithka/moments/story_media_preparer.dart';
import 'package:mithka/moments/story_service.dart';
import 'package:mithka/platform/ohos_media_bridge.dart';
import 'package:mithka/platform/ohos_support.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'HarmonyOS photo Story prepares a portrait JPEG and submits the local file',
    () async {
      final temp = Directory.systemTemp.createTempSync('mithka_story');
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _StoryPaths(temp.path);
      addTearDown(() {
        PathProviderPlatform.instance = paths;
        temp.deleteSync(recursive: true);
      });
      final source = File('${temp.path}/input.png');
      await source.writeAsBytes(
        img.encodePng(img.Image(width: 120, height: 80)),
      );
      final media = await const StoryMediaPreparer().preparePhoto(source.path);
      final photo = img.decodeJpg(await File(media.path).readAsBytes())!;
      expect([photo.width, photo.height], [1080, 1920]);
      final requests = <Map<String, dynamic>>[];
      final service = StoryService(
        query: (request) async {
          requests.add(request);
          return {'@type': 'story'};
        },
      );
      await service.post(StoryPostDraft(chatId: 123, media: media));
      expect(requests.single['@type'], 'postStory');
      expect(requests.single['chat_id'], 123);
      expect(requests.single['content'], {
        '@type': 'inputStoryContentPhoto',
        'photo': {'@type': 'inputFileLocal', 'path': media.path},
        'added_sticker_file_ids': <int>[],
      });
    },
  );

  if (isOhosTarget) {
    testWidgets(
      'HarmonyOS Story uses only system photos and respects cancellation',
      (tester) async {
        const channel = MethodChannel(OhosMediaBridge.channelName);
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'pickMedia' ? <String>[] : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await _pumpAuthoring(tester, canPost: true, initialMediaPath: null);
        expect(calls, isEmpty);
        await tester.tap(find.text('相册'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('相机'));
        await tester.pumpAndSettle();
        expect(calls.map((call) => call.method), ['pickMedia', 'capture']);
        expect(calls.first.arguments, {'kind': 'image', 'maxCount': 20});
        expect(calls.last.arguments, {'allowPhoto': true, 'allowVideo': false});
        expect(find.byType(AppCameraView), findsNothing);
        expect(find.byKey(const ValueKey('story-publish-dock')), findsNothing);
      },
    );

    test(
      'HarmonyOS Story eligibility follows the account permission',
      () async {
        for (final allowed in [false, true]) {
          final service = _PermissionStoryService(allowed: allowed);
          expect(await service.canPostAnyStory(), allowed);
        }
      },
    );
  }

  testWidgets('publish controls stay hidden when stories are not permitted', (
    tester,
  ) async {
    await _pumpAuthoring(tester, canPost: false);

    expect(find.byKey(const ValueKey('story-publish-dock')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('eligible accounts can advance to story publishing', (
    tester,
  ) async {
    await _pumpAuthoring(tester, canPost: true);

    expect(find.byKey(const ValueKey('story-publish-dock')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera opens only after the user selects it', (tester) async {
    await _pumpAuthoring(tester, canPost: true, initialMediaPath: null);

    expect(find.byType(AppCameraView), findsNothing);

    if (Platform.isMacOS) {
      expect(find.text('相机'), findsNothing);
      expect(find.text('相册'), findsOneWidget);
      return;
    }

    await tester.tap(find.text('相机'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(AppCameraView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpAuthoring(
  WidgetTester tester, {
  required bool canPost,
  String? initialMediaPath = '/tmp/story-permission-test.mp4',
}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(1170, 2532);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  addTearDown(theme.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        locale: const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
        ),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(
          brightness: Brightness.light,
          extensions: [AppColors.light],
        ),
        home: StoryAuthoringView(
          initialMediaPath: initialMediaPath,
          service: _PermissionStoryService(allowed: canPost),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _PermissionStoryService extends StoryService {
  _PermissionStoryService({required this.allowed})
    : super(query: (_) async => {'@type': 'ok'});

  final bool allowed;

  @override
  Future<bool> isPremium() async => false;

  @override
  Future<int> savedMessagesChatId() async => 10;

  @override
  Future<List<int>> chatsToPost() async => const [];

  @override
  Future<Map<String, dynamic>> canPost(int chatId) async => {
    '@type': allowed
        ? 'canPostStoryResultOk'
        : 'canPostStoryResultPremiumNeeded',
  };

  @override
  Future<Map<String, dynamic>> albums(int chatId) async => {
    '@type': 'storyAlbums',
    'albums': const [],
  };
}

class _StoryPaths extends PathProviderPlatform {
  _StoryPaths(this.path);
  final String path;
  @override
  Future<String> getTemporaryPath() async => path;
}
