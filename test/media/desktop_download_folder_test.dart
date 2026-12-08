import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/media_download_service.dart';
import 'package:mithka/settings/downloads_storage/desktop_download_folder.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String> getApplicationSupportPath() async => '$path/settings';
  @override
  Future<String> getDownloadsPath() async => path;
}

class _Picker extends FilePicker {
  String? selection;
  int saveDialogs = 0;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => selection;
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
    saveDialogs++;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mithka/desktop_download_folder');
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ]) {
    test(
      '$platform saves to the chosen folder and restores Save As on reset',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final root = await Directory.systemTemp.createTemp(
          'mithka-download-setting',
        );
        addTearDown(() => root.delete(recursive: true));
        final oldPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Paths(root.path);
        addTearDown(() => PathProviderPlatform.instance = oldPaths);
        final picker = _Picker();
        FilePicker.platform = picker;
        final folder = await Directory('${root.path}/Saved').create();
        String? bookmarkPath;
        var activeGrants = 0;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'pick':
              if (picker.selection != null) bookmarkPath = picker.selection;
              return picker.selection;
            case 'selected':
              return bookmarkPath;
            case 'startAccess':
              if (bookmarkPath != null) activeGrants++;
              return bookmarkPath;
            case 'stopAccess':
              activeGrants--;
              return null;
            case 'reset':
              bookmarkPath = null;
              return null;
            default:
              throw UnsupportedError(call.method);
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final source = await File(
          '${root.path}/cache',
        ).writeAsString('contents');
        expect(await DesktopDownloadFolder.selected(), isNull);
        picker.selection = folder.path;
        expect(await DesktopDownloadFolder.pick(), folder.path);
        picker.selection = null;
        expect(await DesktopDownloadFolder.pick(), isNull);
        expect(await DesktopDownloadFolder.selected(), folder.path);

        final original = await File(
          '${folder.path}/clip.pdf',
        ).writeAsString('original');
        final saves = await Future.wait(
          List.generate(
            2,
            (_) => MediaDownloadService.saveLocalFile(
              source,
              fileName: 'clip.pdf',
            ),
          ),
        );
        expect(
          saves,
          everyElement((result: MediaDownloadResult.saved, folder: 'Saved')),
        );
        expect(await original.readAsString(), 'original');
        for (final n in [2, 3]) {
          expect(
            await File('${folder.path}/clip ($n).pdf').readAsString(),
            'contents',
          );
        }
        await MediaDownloadService.saveLocalFile(
          source,
          fileName: '../outside.pdf',
        );
        expect(await File('${root.path}/outside.pdf').exists(), isFalse);
        expect(
          await File('${folder.path}/_outside.pdf').readAsString(),
          'contents',
        );

        await folder.delete(recursive: true);
        expect(
          (await MediaDownloadService.saveLocalFile(
            source,
            fileName: 'clip.pdf',
          )).result,
          MediaDownloadResult.failed,
        );
        expect(activeGrants, 0);
        expect(picker.saveDialogs, 0);
        await DesktopDownloadFolder.reset();
        expect(await DesktopDownloadFolder.selected(), isNull);
        expect(
          (await MediaDownloadService.saveLocalFile(
            source,
            fileName: 'clip.pdf',
          )).result,
          MediaDownloadResult.cancelled,
        );
        expect(picker.saveDialogs, 1);
      },
    );
  }
}
