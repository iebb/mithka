import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/downloads_storage/desktop_document_download.dart';
import 'package:mithka/settings/downloads_storage/desktop_download_folder.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _slot = 1;
const _fileId = 3003;
const _name = 'report.pdf';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String> getDownloadsPath() async => '$root/Downloads';
}

class _Picker extends FilePicker {
  _Picker(this.folder);
  final String folder;
  final dialogs = <(String?, String?)>[];
  String? selection;
  FileSystemException? failure;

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
    if (failure case final error?) throw error;
    return selection;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory cache;
  late Directory saved;
  late _Picker picker;
  late _Transfer td;
  late TdClient client;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('desktop-doc-');
    root = Directory(await temp.resolveSymbolicLinks());
    addTearDown(() => root.delete(recursive: true));
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    saved = await Directory('${root.path}/Saved').create();
    picker = _Picker(saved.path);
    FilePicker.platform = picker;
    expect(await DesktopDownloadFolder.pick(), saved.path);
    cache = Directory('${root.path}/support/tdlib/account-$_slot/files');
    td = _Transfer(File('${cache.path}/documents/opaque'));
    await td.source.parent.create(recursive: true);
    client = td.connect();
    addTearDown(() async {
      await client.closeProxy();
      await td.updates.close();
    });
  });

  Future<DesktopDocumentResult> request({bool saveAs = false}) {
    final action = saveAs
        ? DesktopDocumentDownload.saveAs
        : DesktopDocumentDownload.download;
    return action(
      accountSlot: _slot,
      chatId: 1001,
      messageId: 2002,
      fileId: _fileId,
      name: _name,
      client: client,
    );
  }

  Future<String?> savedPath() => DesktopDocumentDownload.savedPath(
    accountSlot: _slot,
    fileId: _fileId,
    client: client,
  );

  test('Save As opens in the selected folder; cancel starts nothing', () async {
    final result = await request(saveAs: true);
    expect(picker.dialogs, [(saved.path, _name)]);
    expect(result.cancelled, isTrue);
    expect(result.error, isNull);
    expect(result.useCache, isFalse);
    expect(td.transfers, isEmpty);
    expect(saved.listSync(), isEmpty);
    expect(_bytes(cache), 0);
  });

  test(
    'unset folder defers to the caller; restricted documents never export',
    () async {
      await DesktopDownloadFolder.reset();
      expect((await request()).useCache, isTrue);
      expect(await DesktopDownloadFolder.pick(), saved.path);
      td.canSave = false;
      expect((await request()).useCache, isTrue);
      expect((await request(saveAs: true)).error, isNotEmpty);
      td.canSave = true;
      td.selfDestruct = true;
      expect((await request()).useCache, isTrue);
      expect((await request(saveAs: true)).error, isNotEmpty);
      expect(picker.dialogs, isEmpty);
      expect(td.transfers, isEmpty);
      expect(saved.listSync(), isEmpty);
    },
  );

  test(
    '8 MiB download publishes before cleanup, survives reopening and cache clear, and recovers after a move',
    () async {
      const size = 8 * 1024 * 1024;
      td.size = size;
      final target = File('${saved.path}/$_name');
      (int, int) occupancy(String stage) {
        final bytes = (_bytes(cache), _bytes(saved));
        debugPrintSynchronously(
          'desktop document $stage: cache=${bytes.$1} B, destination=${bytes.$2} B',
        );
        return bytes;
      }

      (int, int)? peak;
      var verified = false;
      td.beforeDelete = () {
        peak = occupancy('peak (before deleteFile)');
        verified =
            saved.listSync().single.path == target.path &&
            listEquals(target.readAsBytesSync(), td.source.readAsBytesSync());
      };
      expect(occupancy('before'), (0, 0));
      final pending = request();
      await td.started;
      await td.append(Uint8List(size ~/ 2)..fillRange(0, size ~/ 2, 0x41));
      expect(occupancy('half'), (size ~/ 2, 0));
      await td.append(Uint8List(size ~/ 2)..fillRange(0, size ~/ 2, 0x42));
      final result = await pending;
      expect(result.error, isNull);
      expect(result.path, target.path);
      expect(peak, (size, size));
      expect(verified, isTrue);
      expect(occupancy('final (after deleteFile)'), (0, size));

      await client.closeProxy();
      client = td.connect();
      expect(await savedPath(), target.path);
      expect((await request()).path, target.path);
      expect(occupancy('fresh client'), (0, size));
      await cache.delete(recursive: true);
      expect(await savedPath(), target.path);
      expect((await request()).path, target.path);
      expect(occupancy('cache cleared'), (0, size));
      expect(td.transfers, ['addFileToDownloads', 'deleteFile']);
      expect(picker.dialogs, isEmpty);

      final moved = await target.rename('${root.path}/moved.pdf');
      expect(await savedPath(), isNull);
      td.beforeDelete = null;
      final retry = request();
      await td.started;
      await td.append(Uint8List(size));
      expect((await retry).path, target.path);
      expect(await moved.length(), size);
      expect(await target.length(), size);
      expect(td.transfers, [
        'addFileToDownloads',
        'deleteFile',
        'addFileToDownloads',
        'deleteFile',
      ]);
    },
  );

  test(
    'a second Save As resumes the same paused transfer without changing the folder',
    () async {
      final once = File('${root.path}/one-off.pdf');
      picker.selection = once.path;
      final first = request(saveAs: true);
      await td.started;
      expect(picker.dialogs, [(saved.path, _name)]);
      await td.append([1, 2], paused: true);
      final another = File('${root.path}/another.pdf');
      picker.selection = another.path;
      final repeated = request(saveAs: true);
      await td.resumed.future.timeout(const Duration(seconds: 5));
      expect(await once.exists(), isFalse);
      expect(await another.exists(), isFalse);
      await td.append([3, 4]);
      expect((await first).path, once.path);
      expect((await repeated).path, another.path);
      expect(await once.readAsBytes(), [1, 2, 3, 4]);
      expect(await another.readAsBytes(), [1, 2, 3, 4]);
      expect((await request()).path, once.path);
      expect(td.transfers, [
        'addFileToDownloads',
        'toggleDownloadIsPaused',
        'deleteFile',
      ]);
      expect(await DesktopDownloadFolder.selected(), saved.path);
      expect(saved.listSync(), isEmpty);
    },
  );

  test(
    're-registering or prioritizing the same TDLib task is not a cancellation',
    () async {
      final pending = request();
      await td.started;
      await td.append([1, 2]);
      td.updates.add({
        '@type': 'updateFileRemovedFromDownloads',
        'file_id': _fileId,
      });
      td.updates.add({
        '@type': 'updateFileAddedToDownloads',
        'file_download': {'file_id': _fileId, 'is_paused': false},
      });
      await td.append([3, 4]);
      expect((await pending).path, '${saved.path}/$_name');
      expect(td.transfers, ['addFileToDownloads', 'deleteFile']);
    },
  );

  test(
    'removing a running task cancels publication and leaves partial bytes alone',
    () async {
      final pending = request();
      await td.started;
      await td.append([1, 2]);
      td.updates.add({
        '@type': 'updateFileRemovedFromDownloads',
        'file_id': _fileId,
      });
      expect((await pending).cancelled, isTrue);
      expect(await savedPath(), isNull);
      expect(saved.listSync(), isEmpty);
      expect(td.transfers, ['addFileToDownloads']);
      expect(await td.source.readAsBytes(), [1, 2]);
    },
  );

  test(
    'permission revoked in flight blocks publication and cache deletion',
    () async {
      final pending = request();
      await td.started;
      td.canSave = false;
      await td.append([1, 2, 3, 4]);
      final result = await pending;
      expect(result.path, isNull);
      expect(result.error, isNotEmpty);
      expect(await savedPath(), isNull);
      expect(saved.listSync(), isEmpty);
      expect(td.transfers, ['addFileToDownloads']);
      expect(await td.source.length(), 4);
    },
  );

  for (final replaced in [false, true]) {
    test(
      'retry after drive disconnect only evicts the original temporary file (replaced: $replaced)',
      () async {
        final pending = request();
        await td.started;
        await saved.delete();
        await td.append([1, 2, 3, 4]);
        expect((await pending).error, AppStringKeys.chatSaveFolderAccessFailed);
        expect(await td.source.length(), 4);
        await saved.create();
        if (replaced) {
          await td.source.setLastModified(DateTime.utc(2001));
        }
        final retry = await request();
        expect(retry.path, '${saved.path}/$_name');
        expect(await File(retry.path!).readAsBytes(), [1, 2, 3, 4]);
        expect(await td.source.exists(), replaced);
        expect(td.transfers, [
          'addFileToDownloads',
          if (!replaced) 'deleteFile',
        ]);
      },
    );
  }

  test(
    'a new but busy cache is not evicted when TDLib refuses deletion',
    () async {
      td.canDelete = false;
      final pending = request();
      await td.started;
      await td.append([1, 2, 3, 4]);
      expect((await pending).path, '${saved.path}/$_name');
      expect(await td.source.length(), 4);
      expect(td.transfers, ['addFileToDownloads']);
    },
  );

  test(
    'existing cache and namesake survive; records use owner and remote ID',
    () async {
      final original = await File(
        '${saved.path}/$_name',
      ).writeAsString('original');
      await td.source.writeAsString('data');
      final result = await request();
      expect(result.path, '${saved.path}/report (2).pdf');
      expect(await File(result.path!).readAsString(), 'data');
      expect(await original.readAsString(), 'original');
      expect(await td.source.readAsString(), 'data');
      expect(await savedPath(), result.path);
      td.userId++;
      expect(await savedPath(), isNull);
      td.userId--;
      td.uniqueId = 'different-file';
      expect(await savedPath(), isNull);
      expect(td.transfers, isEmpty);
    },
  );

  test('a local user file outside TDLib is never deleted', () async {
    td.source = await File('${root.path}/original.pdf').writeAsString('data');
    expect((await request()).path, '${saved.path}/$_name');
    expect(await td.source.readAsString(), 'data');
    expect(td.transfers, isEmpty);
  });

  test('Save As does not overwrite a file changed after the dialog', () async {
    final target = await File('${saved.path}/$_name').writeAsString('old');
    picker.selection = target.path;
    final pending = request(saveAs: true);
    await td.started;
    await target.writeAsString('new user data');
    await td.append([1, 2, 3, 4]);
    final result = await pending;
    expect(result.error, isNotEmpty);
    expect(result.useCache, isFalse);
    expect(await target.readAsString(), 'new user data');
    expect(await savedPath(), isNull);
    expect(td.transfers, ['addFileToDownloads']);
  });

  test(
    'insufficient space and permission failures have distinct path-free errors',
    () async {
      for (final (code, expected) in [
        (
          Platform.isWindows ? 112 : 28,
          AppStringKeys.chatSaveNotEnoughDiskSpace,
        ),
        (Platform.isWindows ? 5 : 13, AppStringKeys.chatSaveFolderAccessFailed),
      ]) {
        picker.failure = FileSystemException(
          'write',
          saved.path,
          OSError('write', code),
        );
        final result = await request(saveAs: true);
        expect(result.error, expected);
        expect(result.useCache, isFalse);
        expect(td.transfers, isEmpty);
      }
    },
  );

  test(
    'unavailable destination reports an error instead of falling back',
    () async {
      await saved.delete();
      final result = await request();
      expect(result.error, AppStringKeys.chatSaveFolderAccessFailed);
      expect(result.path, isNull);
      expect(result.useCache, isFalse);
      expect(picker.dialogs, isEmpty);
      expect(td.transfers, isEmpty);
      expect(_bytes(cache), 0);
    },
  );
}

int _bytes(Directory folder) => folder.existsSync()
    ? folder
          .listSync(recursive: true)
          .whereType<File>()
          .fold<int>(0, (total, file) => total + file.lengthSync())
    : 0;

class _Transfer {
  _Transfer(this.source);
  File source;
  int size = 4;
  int userId = 100;
  String uniqueId = 'remote-document';
  bool canSave = true;
  bool canDelete = true;
  bool selfDestruct = false;
  bool _paused = false;
  final resumed = Completer<void>();
  void Function()? beforeDelete;
  final transfers = <String>[];
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  var _registered = Completer<void>();
  Future<void> get started =>
      _registered.future.timeout(const Duration(seconds: 5));

  TdClient connect() => TdClient.forTesting()
    ..configureProxy(
      TdClientProxyTransport(
        accountSlot: _slot,
        query: query,
        send: (request) async {
          await query(request);
        },
        updates: updates.stream,
      ),
    );

  Map<String, dynamic> get file {
    final bytes = source.existsSync() ? source.lengthSync() : 0;
    return {
      '@type': 'file',
      'id': _fileId,
      'size': size,
      'remote': {'unique_id': uniqueId, 'is_uploading_active': false},
      'local': {
        'path': bytes == 0 ? '' : source.path,
        'can_be_deleted': canDelete,
        'downloaded_size': bytes,
        'is_downloading_active':
            _registered.isCompleted && !_paused && bytes < size,
        'is_downloading_completed': bytes == size,
      },
    };
  }

  Future<void> append(List<int> chunk, {bool paused = false}) async {
    _paused = paused;
    await source.parent.create(recursive: true);
    await source.writeAsBytes(chunk, mode: FileMode.append);
    updates.add({'@type': 'updateFile', 'file': file});
  }

  Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
    final type = request['@type'] as String;
    switch (type) {
      case 'getMe':
        return {'@type': 'user', 'id': userId};
      case 'getMessageProperties':
        return {'@type': 'messageProperties', 'can_be_saved': canSave};
      case 'getMessage':
        return {
          '@type': 'message',
          'id': 2002,
          'chat_id': 1001,
          'self_destruct_in': selfDestruct ? 30.0 : 0.0,
          'content': {
            '@type': 'messageDocument',
            'document': {
              '@type': 'document',
              'file_name': _name,
              'document': file,
            },
          },
        };
      case 'getFile':
        return file;
      case 'addFileToDownloads':
        transfers.add(type);
        if (!_registered.isCompleted) _registered.complete();
        return file;
      case 'toggleDownloadIsPaused':
        transfers.add(type);
        if (_paused &&
            request['file_id'] == _fileId &&
            request['is_paused'] == false) {
          _paused = false;
          resumed.complete();
          updates.add({'@type': 'updateFile', 'file': file});
        }
        return {'@type': 'ok'};
      case 'deleteFile':
        transfers.add(type);
        if (request['file_id'] != _fileId) throw StateError('Wrong file');
        beforeDelete?.call();
        updates.add({
          '@type': 'updateFileRemovedFromDownloads',
          'file_id': _fileId,
        });
        await source.delete();
        _registered = Completer<void>();
        return {'@type': 'ok'};
      default:
        transfers.add(type);
        throw StateError('Unexpected request: $request');
    }
  }
}
