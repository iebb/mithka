import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/file_detail_view.dart';
import 'package:mithka/chat/media/file_opener.dart';
import 'package:mithka/chat/media/shared_media_view.dart';
import 'package:mithka/components/app_interactive_surface.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/downloads_storage/data_storage_service.dart';
import 'package:mithka/settings/downloads_storage/desktop_download_folder.dart';
import 'package:mithka/settings/downloads_storage/downloads_view.dart';
import 'package:mithka/settings/downloads_storage/retained_download_store.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _slot = 7;
late ThemeController _theme;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StreamController<Map<String, dynamic>> updates;
  late _Backend backend;

  setUpAll(() {
    updates = StreamController<Map<String, dynamic>>.broadcast(sync: true);
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: _slot,
        query: (request) => backend.query(request),
        send: (request) async => backend.requests.add(request),
        updates: updates.stream,
      ),
    );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(_theme.dispose);
    backend = _Backend();
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  test(
    'explicit downloads register message context on the owning account',
    () async {
      await DataStorageService(
        TdClient.shared,
        _slot,
      ).addDownload(fileId: 501, chatId: 101, messageId: 1);
      expect(backend.requests.single, {
        '@type': 'addFileToDownloads',
        'file_id': 501,
        'chat_id': 101,
        'message_id': 1,
        'priority': 32,
      });
      await expectLater(
        Future.sync(
          () => DataStorageService(
            TdClient.shared,
            _slot + 1,
          ).addDownload(fileId: 501, chatId: 101, messageId: 1),
        ),
        throwsStateError,
      );
      expect(backend.requests, hasLength(1));
    },
  );

  test(
    'pause stops managed and playback owners without deleting cache',
    () async {
      await DataStorageService(TdClient.shared, _slot).pauseDownload(501);
      expect(backend.requests, [
        {'@type': 'toggleDownloadIsPaused', 'file_id': 501, 'is_paused': true},
        {
          '@type': 'cancelDownloadFile',
          'file_id': 501,
          'only_if_pending': false,
        },
      ]);
    },
  );

  testWidgets(
    'estimated bytes and historical complete date do not mean complete',
    (tester) async {
      backend.files[501] = _file(501, bytes: 60, expected: 50);
      backend.downloadSearch = (_) async => _downloads([
        _task(501, backend.files[501]!, completeDate: 1700000000),
      ]);
      await tester.pumpWidget(_app(const DownloadsView()));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('download-row-501'));
      expect(
        find.descendant(of: row, matching: find.text('clip.mp4')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('download-toggle-501')), findsOneWidget);
      expect(find.textContaining('60 B / 100 B'), findsOneWidget);

      updates.add({
        '@type': 'updateFile',
        'file': _file(501, bytes: 100, done: true),
      });
      await tester.pump();
      expect(find.byKey(const ValueKey('download-toggle-501')), findsNothing);
      expect(find.textContaining('Completed'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a delayed old search cannot replace the new query result', (
    tester,
  ) async {
    final old = Completer<Map<String, dynamic>>();
    backend.downloadSearch = (request) async {
      if (request['query'] == 'old') return old.future;
      return _downloads(
        request['query'] == 'new'
            ? [_task(502, _file(502))]
            : [_task(501, _file(501))],
      );
    };
    await tester.pumpWidget(_app(const DownloadsView()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    old.complete(_downloads([_task(501, _file(501))]));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('download-row-502')), findsOneWidget);
    expect(find.byKey(const ValueKey('download-row-501')), findsNothing);
  });

  for (final shared in [false, true]) {
    testWidgets(
      'desktop ${shared ? 'shared file' : 'download task'} remains pausable and reopens after eviction',
      (tester) async {
        final root = Directory.systemTemp.createTempSync('mithka-doc-task-');
        addTearDown(() => root.delete(recursive: true));
        final saved = Directory('${root.path}/Saved')..createSync();
        final cache = File('${root.path}/cache');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          paths,
          (_) async => '${root.path}/app',
        );
        addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
        final picker = _Picker(saved.path);
        FilePicker.platform = picker;
        await tester.runAsync(DesktopDownloadFolder.pick);
        backend.files[501] = _file(501);
        backend.downloadSearch = (_) async => _downloads([
          _task(
            501,
            backend.files[501]!,
            video: false,
            completeDate: 1700000000,
          ),
        ]);
        backend.mediaPages[''] = {
          '@type': 'foundMessages',
          'messages': [_message(501, backend.files[501]!, video: false)],
          'next_offset': '',
        };
        await tester.pumpWidget(
          _app(
            shared
                ? const SharedMediaView(
                    chatId: 0,
                    title: '',
                    initialTab: 1,
                    lockedTab: true,
                  )
                : const DownloadsView(),
          ),
        );
        await tester.pumpAndSettle();
        if (!shared) {
          await tester.tap(find.byKey(const ValueKey('download-save-501')));
          await _drain(tester, () => picker.dialogs.isNotEmpty);
          expect(picker.dialogs, [(saved.path, 'document-501.pdf')]);
        }
        expect(backend.calls('addFileToDownloads'), isEmpty);
        expect(backend.calls('downloadFile'), isEmpty);
        final toggle = find.byKey(
          ValueKey(
            shared ? 'shared-media-download-501' : 'download-toggle-501',
          ),
        );
        await tester.tap(toggle);
        await _drain(
          tester,
          () => backend.calls('addFileToDownloads').isNotEmpty,
        );
        expect(tester.widget<AppInteractiveSurface>(toggle).enabled, isTrue);
        backend.files[501] = _file(501, bytes: 37, active: true);
        updates.add({'@type': 'updateFile', 'file': backend.files[501]});
        await tester.pump();
        expect(find.textContaining('37 B / 100 B'), findsOneWidget);
        updates.add({
          '@type': 'updateSpeedLimitNotification',
          'is_upload': false,
        });
        await tester.pump();
        expect(
          find.text(AppStrings.t(AppStringKeys.downloadSpeedLimited)),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(
          backend.calls('toggleDownloadIsPaused').single['is_paused'],
          isTrue,
        );
        await tester.tap(toggle);
        await _drain(
          tester,
          () => backend.calls('toggleDownloadIsPaused').length == 2,
        );
        expect(
          backend.calls('toggleDownloadIsPaused').last['is_paused'],
          isFalse,
        );

        cache.writeAsBytesSync(List.filled(100, 42));
        backend.files[501] = _file(
          501,
          bytes: 100,
          done: true,
          path: cache.path,
        );
        updates.add({'@type': 'updateFile', 'file': backend.files[501]});
        await _drain(
          tester,
          () => find.text('Saved to Saved').evaluate().isNotEmpty,
        );
        expect(backend.calls('addFileToDownloads'), hasLength(1));
        final document = File('${saved.path}/document-501.pdf');
        expect(document.readAsBytesSync(), cache.readAsBytesSync());
        cache.deleteSync();
        backend.files[501] = _file(501);
        updates.add({'@type': 'updateFile', 'file': backend.files[501]});
        await tester.pump();
        final retain = find.byKey(
          ValueKey(shared ? 'shared-media-retain-501' : 'download-retain-501'),
        );
        await _drain(tester, () => retain.evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expect(find.text('Saved to Saved'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        if (shared) return;

        await tester.pumpWidget(_app(DownloadsView(key: UniqueKey())));
        await _drain(tester, () => retain.evaluate().isNotEmpty);
        final opened = <String>[];
        downloadedFileOpen = (path, {type}) async {
          opened.add(path);
          return OpenResult();
        };
        addTearDown(() => downloadedFileOpen = OpenFilex.open);
        await tester.tap(find.text('document-501.pdf'));
        await _drain(tester, () => opened.isNotEmpty);
        expect(opened.single, document.resolveSymbolicLinksSync());
        await tester.runAsync(() async {
          final kept = await RetainedDownloadStore.keepFile(
            accountSlot: _slot,
            fileId: 501,
            title: 'document-501.pdf',
            isVideo: false,
          );
          expect(
            await File(kept.path).readAsBytes(),
            await document.readAsBytes(),
          );
          final store = await RetainedDownloadStore.forAccount(_slot);
          await store.remove(kept.id);
          expect(await document.exists(), isTrue);
        });
        final doc = TDParse.message(
          _message(501, backend.files[501]!, video: false),
        )!.document!;
        await tester.pumpWidget(
          _app(
            FileDetailView(
              doc: doc,
              chatId: 101,
              messageId: 501,
              accountSlot: _slot,
            ),
          ),
        );
        final open = find.text(AppStrings.t(AppStringKeys.fileDetailOpen));
        await _drain(tester, () => open.evaluate().isNotEmpty);
        await tester.tap(open);
        await _drain(tester, () => opened.length == 2);
        expect(opened.last, document.resolveSymbolicLinksSync());
        expect(saved.listSync(), hasLength(1));
        await tester.pumpWidget(_app(DownloadsView(key: UniqueKey())));
        await _drain(tester, () => retain.evaluate().isNotEmpty);
        document.renameSync('${root.path}/moved.pdf');
        await tester.tap(find.text('document-501.pdf'));
        await _drain(tester, () => toggle.evaluate().isNotEmpty);
        expect(opened, hasLength(2));
        expect(backend.calls('addFileToDownloads'), hasLength(1));
        expect(backend.calls('downloadFile'), isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'file detail cancellation waits for registration then pauses it',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      backend.addResult = pending;
      final doc = TDParse.message(
        _message(501, backend.files[501]!, video: false),
      )!.document!;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => GestureDetector(
              key: const ValueKey('open-file'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => FileDetailView(
                    doc: doc,
                    chatId: 101,
                    messageId: 501,
                    accountSlot: _slot,
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-file')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('file-detail-pause')));
      await tester.pump();
      expect(backend.calls('toggleDownloadIsPaused'), isEmpty);
      pending.complete(_file(501, active: true));
      await tester.pumpAndSettle();
      expect(backend.calls('addFileToDownloads'), hasLength(1));
      expect(backend.calls('toggleDownloadIsPaused').single['is_paused'], true);
      expect(backend.calls('cancelDownloadFile'), hasLength(1));
      expect(find.byType(FileDetailView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'file detail keeps progress through rate limits and resumes only a paused task on tap',
    (tester) async {
      const mb = 1 << 20;
      final pending = Completer<Map<String, dynamic>>();
      backend.addResult = pending;
      final doc = TDParse.message(
        _message(501, _file(501, size: 310 * mb), video: false),
      )!.document!;
      await tester.pumpWidget(
        _app(FileDetailView(doc: doc, chatId: 101, messageId: 501)),
      );
      await tester.pump();
      void progress(int bytes, {bool active = true, bool done = false}) {
        updates.add({
          '@type': 'updateFile',
          'file': _file(
            501,
            bytes: bytes,
            size: 310 * mb,
            active: active,
            done: done,
          ),
        });
      }

      final resume = find.byKey(const ValueKey('file-detail-resume'));
      final notice = find.text(
        AppStrings.t(AppStringKeys.downloadSpeedLimited),
      );
      progress(100 * mb);
      TdClient.shared.routeUpdateForTesting({
        '@type': 'updateSpeedLimitNotification',
        '@client_id': 99,
        'is_upload': false,
      });
      TdClient.shared.routeUpdateForTesting({
        '@type': 'updateFileDownload',
        '@client_id': 99,
        'file_id': 501,
        'is_paused': true,
      });
      updates.add({'@type': 'updateSpeedLimitNotification', 'is_upload': true});
      updates.add({
        '@type': 'updateFileDownload',
        'file_id': 502,
        'is_paused': true,
      });
      await tester.pump();
      expect(notice, findsNothing);
      expect(resume, findsNothing);
      updates.add({
        '@type': 'updateSpeedLimitNotification',
        'is_upload': false,
      });
      await tester.pump();
      expect(notice, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(notice, findsNothing);
      expect(resume, findsNothing);
      progress(200 * mb);
      updates.add({
        '@type': 'updateFileDownload',
        'file_id': 501,
        'is_paused': true,
      });
      await tester.pump();
      expect(resume, findsOneWidget);
      expect(find.textContaining('200.00MB'), findsOneWidget);
      expect(backend.calls('toggleDownloadIsPaused'), isEmpty);
      await tester.tap(resume);
      await tester.pump();
      expect(backend.calls('toggleDownloadIsPaused'), isEmpty);
      // Registration's stale initial state must not erase the pause.
      pending.complete(_file(501, size: 310 * mb, active: true));
      await tester.pump();
      expect(find.textContaining('200.00MB'), findsOneWidget);
      expect(backend.calls('toggleDownloadIsPaused').single, {
        '@type': 'toggleDownloadIsPaused',
        'file_id': 501,
        'is_paused': false,
      });
      updates.add({
        '@type': 'updateFileDownload',
        'file_id': 501,
        'is_paused': false,
      });
      progress(300 * mb);
      await tester.pump();
      expect(resume, findsNothing);
      expect(find.textContaining('300.00MB'), findsOneWidget);
      // File-only updates are all TDLib emits before the task list is opened.
      progress(300 * mb, active: false);
      await tester.pump();
      expect(resume, findsOneWidget);
      expect(backend.calls('toggleDownloadIsPaused'), hasLength(1));
      progress(310 * mb, active: false, done: true);
      await tester.pump();
      expect(
        find.text(AppStrings.t(AppStringKeys.fileDetailOpen)),
        findsOneWidget,
      );
      expect(backend.calls('addFileToDownloads'), hasLength(1));
      expect(backend.calls('cancelDownloadFile'), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('opening a complete document does not restart its task', (
    tester,
  ) async {
    backend.files[501] = _file(501, bytes: 100, done: true);
    final doc = TDParse.message(
      _message(501, backend.files[501]!, video: false),
    )!.document!;
    await tester.pumpWidget(
      _app(FileDetailView(doc: doc, chatId: 101, messageId: 501)),
    );
    await tester.pumpAndSettle();
    expect(backend.calls('addFileToDownloads'), isEmpty);
    expect(backend.calls('downloadFile'), isEmpty);
    expect(find.byKey(const ValueKey('file-detail-pause')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

// Allow real document-store I/O to complete between fake widget frames.
Future<void> _drain(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 150 && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  await tester.pump();
  expect(done(), isTrue);
}

class _Picker extends FilePicker {
  _Picker(this.folder);
  final String folder;
  final dialogs = <(String?, String?)>[];

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => folder;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    dialogs.add((initialDirectory, fileName));
    return null;
  }
}

Widget _app(Widget home) => ChangeNotifierProvider.value(
  value: _theme,
  child: MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [AppLocalizations.delegate],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData(extensions: [AppColors.light]),
    home: home,
  ),
);

Map<String, dynamic> _file(
  int id, {
  int bytes = 0,
  int size = 100,
  int expected = 100,
  bool active = false,
  bool done = false,
  String? path,
}) => {
  '@type': 'file',
  'remote': {'unique_id': 'file-$id'},
  'id': id,
  'size': size,
  'expected_size': expected,
  'local': {
    '@type': 'localFile',
    'path': path ?? (done ? '/synthetic/test.mp4' : ''),
    'downloaded_size': bytes,
    'downloaded_prefix_size': bytes,
    'is_downloading_active': active,
    'is_downloading_completed': done,
  },
};

Map<String, dynamic> _message(
  int id,
  Map<String, dynamic> file, {
  required bool video,
  int chatId = 101,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': chatId,
  'date': 1700000000 + id,
  'is_outgoing': false,
  'content': video
      ? {
          '@type': 'messageVideo',
          'caption': {
            '@type': 'formattedText',
            'text': 'Video $id',
            'entities': [],
          },
          'video': {
            '@type': 'video',
            'file_name': 'clip.mp4',
            'duration': 30,
            'width': 1280,
            'height': 720,
            'video': file,
          },
        }
      : {
          '@type': 'messageDocument',
          'caption': {'@type': 'formattedText', 'text': '', 'entities': []},
          'document': {
            '@type': 'document',
            'file_name': 'document-$id.pdf',
            'mime_type': 'application/pdf',
            'document': file,
          },
        },
};

Map<String, dynamic> _task(
  int id,
  Map<String, dynamic> file, {
  bool paused = false,
  bool video = true,
  int completeDate = 0,
}) => {
  '@type': 'fileDownload',
  'file_id': id,
  'message': _message(id, file, video: video),
  'is_paused': paused,
  'complete_date': completeDate,
};
Map<String, dynamic> _downloads(List<Map<String, dynamic>> tasks) => {
  '@type': 'foundFileDownloads',
  'files': tasks,
  'next_offset': '',
};

class _Backend {
  final requests = <Map<String, dynamic>>[];
  final files = <int, Map<String, dynamic>>{501: _file(501, active: true)};
  final mediaPages = <String, Map<String, dynamic>>{};
  TdError? pauseError;
  Completer<Map<String, dynamic>>? addResult;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? downloadSearch;
  List<Map<String, dynamic>> calls(String type) =>
      requests.where((r) => r['@type'] == type).toList();

  Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
    requests.add(Map.of(request));
    final id = request['file_id'] as int? ?? 501;
    switch (request['@type']) {
      case 'searchFileDownloads':
        return downloadSearch?.call(request) ??
            _downloads([_task(501, files[501]!)]);
      case 'searchMessages':
        return mediaPages[request['offset']] ??
            {'@type': 'foundMessages', 'messages': [], 'next_offset': ''};
      case 'getMe':
        return {'@type': 'user', 'id': 42};
      case 'getMessageProperties':
        return {'@type': 'messageProperties', 'can_be_saved': true};
      case 'getMessage':
        return _message(id, files[id]!, video: false);
      case 'getFile':
        return files[id] ?? _file(id);
      case 'getChat':
        return {
          '@type': 'chat',
          'id': request['chat_id'],
          'title': 'Source chat',
        };
      case 'addFileToDownloads':
        if (addResult != null) return addResult!.future;
        final old = files[id]?['local'] as Map<String, dynamic>?;
        return files[id] = _file(
          id,
          bytes: old?['downloaded_size'] as int? ?? 0,
          active: true,
        );
      case 'toggleDownloadIsPaused':
      case 'cancelDownloadFile':
        if (pauseError != null) throw pauseError!;
        final local = files[id]?['local'] as Map<String, dynamic>?;
        if (local != null) {
          local['is_downloading_active'] = request['is_paused'] == false;
        }
    }
    return {'@type': 'ok'};
  }
}
