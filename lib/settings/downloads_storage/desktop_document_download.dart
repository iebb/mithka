import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../chat/media/media_download_service.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_image_loader.dart';
import '../../tdlib/td_models.dart';
import 'desktop_document_store.dart';
import 'desktop_download_folder.dart';
import 'download_file_name.dart';

/// A cache-only result asks the existing viewer to handle the transfer. An
/// error, in contrast, must never silently fall back to the system drive.
final class DesktopDocumentResult {
  const DesktopDocumentResult({
    this.path,
    this.error,
    this.useCache = false,
    this.cancelled = false,
  });
  final String? path;
  final String? error;
  final bool useCache;
  final bool cancelled;
}

/// Only for manually requested message documents. The TDLib queue remains the
/// transfer owner: leaving the details screen doesn't stop the save, and the
/// downloads page can still pause, resume or remove the transfer.
final class DesktopDocumentDownload {
  DesktopDocumentDownload._(
    this.client,
    this.slot,
    this.chatId,
    this.messageId,
    this.fileId,
    this.name,
    this._onStarted,
  );

  final TdClient client;
  final int slot;
  final int chatId;
  final int messageId;
  final int fileId;
  final String name;
  void Function()? _onStarted;
  late final TdAccountLease _lease;
  static const _failure = DesktopDocumentResult(
    error: AppStringKeys.chatSaveToFolderFailed,
  );
  static const _cache = DesktopDocumentResult(useCache: true);
  static const _cancel = DesktopDocumentResult(cancelled: true);
  static final _pending = <(TdClient, int, int), _DocumentTransfer>{};

  // A detached Windows engine can close while TDLib is still running. Its
  // authenticated parent window owns the transfer and picker in that case.
  static Future<DesktopDocumentResult> Function({
    required int accountSlot,
    required int chatId,
    required int messageId,
    required int fileId,
    required String name,
    required bool choose,
    required void Function() onStarted,
  })?
  childRequest;

  // Keep ownership after a failed export only for a bounded set of exact,
  // unchanged temporary files in this client session, never generic cache hits.
  static final _retry = <(TdClient, int, int), _CacheStamp>{};
  static final changes = ValueNotifier<int>(0);

  static ({bool saving, bool retry}) state(int slot, int fileId) {
    final client = TdClient.shared;
    final id = (client, client.clientId(slot) ?? -1, fileId);
    final saving = _pending.containsKey(id);
    return (saving: saving, retry: !saving && _retry.containsKey(id));
  }

  static Future<DesktopDocumentResult> download({
    required int accountSlot,
    required int chatId,
    required int messageId,
    required int fileId,
    required String name,
    void Function()? onStarted,
    TdClient? client,
  }) => DesktopDocumentDownload._(
    client ?? TdClient.shared,
    accountSlot,
    chatId,
    messageId,
    fileId,
    name,
    onStarted,
  )._run(choose: false);

  static Future<DesktopDocumentResult> saveAs({
    required int accountSlot,
    required int chatId,
    required int messageId,
    required int fileId,
    required String name,
    TdClient? client,
  }) => DesktopDocumentDownload._(
    client ?? TdClient.shared,
    accountSlot,
    chatId,
    messageId,
    fileId,
    name,
    null,
  )._run(choose: true);

  static String? feedbackFor(DesktopDocumentResult result) {
    if (result.error case final key?) return AppStrings.t(key);
    final path = result.path;
    if (path == null) return null;
    return AppStrings.t(AppStringKeys.chatSavedToFolder, {
      'value1': MediaDownloadService.folderLabel(path),
    });
  }

  /// A TDLib file number is only meaningful to its originating client.
  /// Never persist it as an identity or look up a path by filename alone.
  static Future<String?> _key(TdAccountLease lease, TdObject file) async {
    final remote = file.obj('remote');
    final unique = remote?.str('unique_id') ?? '';
    final id = unique.isNotEmpty
        ? 'unique:$unique'
        : 'remote:${remote?.str('id') ?? ''}';
    if (id == 'remote:') return null;
    final me = await lease.query({'@type': 'getMe'});
    final owner = me.int64('id');
    return owner == null || owner <= 0 ? null : '$owner:$id';
  }

  static Future<String?> savedPath({
    required int accountSlot,
    required int fileId,
    TdClient? client,
  }) async {
    if (!MediaDownloadService.isSupported) return null;
    final lease = (client ?? TdClient.shared).retainAccountSlot(accountSlot);
    if (lease == null) return null;
    try {
      final file = await lease.query({'@type': 'getFile', 'file_id': fileId});
      final key = await _key(lease, file);
      if (key == null) return null;
      final store = await DesktopDocumentStore.open();
      return await DesktopDownloadFolder.withAccess(
        (_) async => (await store.lookup(key))?.path,
      );
    } catch (_) {
      return null;
    } finally {
      await lease.release();
    }
  }

  void _started() {
    final callback = _onStarted;
    _onStarted = null;
    callback?.call();
  }

  Future<DesktopDocumentResult> _run({required bool choose}) async {
    final lease = client.retainAccountSlot(slot);
    if (lease == null) return _failure;
    _lease = lease;
    try {
      if (!MediaDownloadService.isSupported ||
          client.isBotApiSlot(slot) ||
          chatId == 0 ||
          messageId <= 0 ||
          fileId <= 0) {
        return choose ? _failure : _cache;
      }
      final forward = childRequest;
      if (forward != null && identical(client, TdClient.shared)) {
        return await forward(
          accountSlot: slot,
          chatId: chatId,
          messageId: messageId,
          fileId: fileId,
          name: name,
          choose: choose,
          onStarted: _started,
        );
      }
      return await DesktopDownloadFolder.withAccess((folder) async {
        final file = await _file();
        final key = await _key(lease, file);
        if (!_current) return _cancel;
        if (key == null) return !choose && folder == null ? _cache : _failure;
        final store = await DesktopDocumentStore.open();
        final saved = await store.lookup(key);
        if (!_current) return _cancel;
        if (!choose && folder == null && saved == null) return _cache;
        if (!await _canSave()) {
          if (!_current) return _cancel;
          return choose ? _failure : _cache;
        }
        if (!choose && saved != null) {
          return DesktopDocumentResult(path: saved.path);
        }

        DesktopSaveTarget? target;
        if (choose) {
          // The native Save panel handles overwrite confirmation. Capture the
          // chosen entry now so a later change during the transfer is safe.
          final initial = folder != null && await folder.exists()
              ? folder
              : await getDownloadsDirectory();
          final selected = await FilePicker.platform.saveFile(
            dialogTitle: AppStrings.t(AppStringKeys.messageActionSaveAs),
            fileName: safeDownloadFileName(name),
            initialDirectory: initial?.path,
          );
          if (selected == null || selected.trim().isEmpty) return _cancel;
          target = await DesktopSaveTarget.capture(selected);
          if (!await _canSave()) return _failure;
        } else if (folder == null || !await folder.exists()) {
          return const DesktopDocumentResult(
            error: AppStringKeys.chatSaveFolderAccessFailed,
          );
        }
        return _save(store, key, folder, target);
      });
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      final full = Platform.isWindows ? code == 39 || code == 112 : code == 28;
      return DesktopDocumentResult(
        error: full
            ? AppStringKeys.chatSaveNotEnoughDiskSpace
            : AppStringKeys.chatSaveFolderAccessFailed,
      );
    } on PlatformException {
      return const DesktopDocumentResult(
        error: AppStringKeys.chatSaveFolderAccessFailed,
      );
    } on TdError catch (e) {
      if (e.message.contains('ENOSPC') ||
          e.message.toLowerCase().contains('no space left')) {
        return const DesktopDocumentResult(
          error: AppStringKeys.chatSaveNotEnoughDiskSpace,
        );
      }
      return _failure;
    } catch (_) {
      return _failure;
    } finally {
      await lease.release();
    }
  }

  Future<TdObject> _file() =>
      _lease.query({'@type': 'getFile', 'file_id': fileId});

  bool get _current =>
      !client.isShuttingDown &&
      client.configuredSlots.contains(slot) &&
      client.clientId(slot) == _lease.clientId;

  Future<bool> _canSave() async {
    if (!_current) return false;
    final ids = {'chat_id': chatId, 'message_id': messageId};
    final props = await _lease.query({'@type': 'getMessageProperties', ...ids});
    if (props.boolean('can_be_saved') != true) return false;
    final message = await _lease.query({'@type': 'getMessage', ...ids});
    final content = message.obj('content');
    return _current &&
        message.int64('id') == messageId &&
        message.int64('chat_id') == chatId &&
        message['sending_state'] == null &&
        !TDParse.isBlockingRestriction(message) &&
        message['self_destruct_type'] == null &&
        (message.dbl('self_destruct_in') ?? 0) <= 0 &&
        content?.type == 'messageDocument' &&
        content?.obj('document')?.obj('document')?.integer('id') == fileId;
  }

  Future<DesktopDocumentResult> _save(
    DesktopDocumentStore store,
    String key,
    Directory? folder,
    DesktopSaveTarget? target,
  ) async {
    // Serialize exports for the same file. An additional Save As can copy
    // from the first published file, not race eviction or transfer it again.
    final id = (client, _lease.clientId, fileId);
    while (true) {
      final active = _pending[id];
      if (active == null) break;
      await active.registered.future;
      if (active.waiting) {
        final local = (await _file()).obj('local');
        if (local?.boolean('is_downloading_active') != true &&
            local?.boolean('is_downloading_completed') != true &&
            active.waiting) {
          await _lease.query({
            '@type': 'toggleDownloadIsPaused',
            'file_id': fileId,
            'is_paused': false,
          });
        }
      }
      _started();
      await active.finished.future;
      if (active.removed) return _cancel;
      if (!await _canSave()) return _failure;
    }
    final transfer = _DocumentTransfer();
    _pending[id] = transfer;
    changes.value++;
    try {
      final saved = await store.lookup(key);
      if (!_current) return _cancel;
      if (saved != null && (target == null || target.path == saved.path)) {
        return DesktopDocumentResult(path: saved.path);
      }
      var file = await _file();
      final local = file.obj('local');
      // Never claim ownership of a completed cache hit, a user original, or
      // bytes that another transfer was downloading before the request.
      final needsDownload =
          saved == null && local?.boolean('is_downloading_completed') != true;
      final newCache =
          needsDownload && local?.boolean('is_downloading_active') != true;
      if (needsDownload) {
        if (!await _waitForFile(transfer)) return _cancel;
        file = await _file();
      }
      if (await _key(_lease, file) != key || !await _canSave()) return _failure;
      final sourcePath = file.obj('local')?.str('path') ?? '';
      if (saved == null &&
          (sourcePath.isEmpty ||
              file.obj('local')?.boolean('is_downloading_completed') != true)) {
        return _failure;
      }
      final source = saved ?? File(sourcePath);
      final previous = _retry.remove(id);
      var ownsCache = false;
      if (saved == null && (newCache || previous != null)) {
        final stat = await source.stat();
        final stamp = (
          key: key,
          path: source.path,
          size: stat.size,
          modified: stat.modified,
          changed: stat.changed,
        );
        ownsCache = newCache || previous == stamp;
        if (ownsCache) {
          if (_retry.length >= 64) _retry.remove(_retry.keys.first);
          _retry[id] = stamp;
        }
      }
      final size = file.int64('size') ?? 0;
      final destination = await store.publish(
        key: key,
        source: source,
        size: size > 0 ? size : await source.length(),
        name: name,
        folder: target == null ? folder : null,
        target: target,
        canPublish: () async =>
            await _canSave() &&
            await _key(_lease, await _file()) == key &&
            _current &&
            !transfer.removed,
        stillCurrent: () => _current && !transfer.removed,
      );
      _retry.remove(id);
      // deleteFile also removes the completed TDLib downloads row. The
      // publish has committed: this is not a cancellation of other waiters.
      await transfer.stopListening();
      if (ownsCache && !transfer.removed) {
        await _releaseCache(key, source, destination);
      }
      return DesktopDocumentResult(path: destination.path);
    } catch (_) {
      if (!_current || transfer.removed) {
        _retry.remove(id);
        return _cancel;
      }
      rethrow;
    } finally {
      _pending.remove(id);
      changes.value++;
      await transfer.dispose();
    }
  }

  Future<bool> _waitForFile(_DocumentTransfer transfer) async {
    final done = Completer<bool>();
    void check(TdObject? file) {
      if (!done.isCompleted &&
          !transfer.removed &&
          file?.integer('id') == fileId &&
          file?.obj('local')?.boolean('is_downloading_completed') == true) {
        done.complete(true);
      }
    }

    var paused = false;
    var inactive = 0;
    transfer.events = client.subscribeAll().listen((update) {
      if (update.integer('@client_id') != _lease.clientId) return;
      if (update.type == 'updateFile') {
        final file = update.obj('file');
        if (file?.integer('id') == fileId &&
            file?.obj('local')?.boolean('is_downloading_active') == true) {
          inactive = 0;
          paused = false;
        }
        check(file);
      }
      if (update.type == 'updateFileDownload' &&
          update.integer('file_id') == fileId) {
        paused = update.boolean('is_paused') ?? paused;
      }
      // TDLib re-prioritizes an existing row by emitting removed + added
      // for the same file. Keep the save attached across that replacement.
      if (update.type == 'updateFileRemovedFromDownloads' &&
          update.integer('file_id') == fileId) {
        transfer.removed = true;
        transfer.removal?.cancel();
        transfer.removal = Timer(const Duration(milliseconds: 300), () {
          if (!done.isCompleted) done.complete(false);
        });
      }
      if (update.type == 'updateFileAddedToDownloads' &&
          update.obj('file_download')?.integer('file_id') == fileId) {
        transfer.removal?.cancel();
        transfer.removed = false;
        paused = update.obj('file_download')?.boolean('is_paused') == true;
      }
      if (update.type == 'updateAuthorizationState' &&
          const {
            'authorizationStateClosing',
            'authorizationStateClosed',
            'authorizationStateLoggingOut',
          }.contains(update.obj('authorization_state')?.type)) {
        transfer.removed = true;
        if (!done.isCompleted) done.complete(false);
      }
    });
    // A failed queue entry need not send a final completion event. Recheck
    // inactive transfers, not intentionally paused ones. Never impose a time
    // limit on a large file that is still being downloaded.
    var checking = false;
    final watch = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (done.isCompleted || checking) return;
      if (!_current) {
        transfer.removed = true;
        done.complete(false);
        return;
      }
      if (paused || !transfer.waiting) return;
      checking = true;
      try {
        final status = await _file();
        check(status);
        if (status.obj('local')?.boolean('is_downloading_active') == true) {
          inactive = 0;
        } else if (!done.isCompleted && !paused && ++inactive >= 2) {
          done.completeError(StateError('Download stopped'));
        }
      } catch (error) {
        if (!done.isCompleted) done.completeError(error);
      } finally {
        checking = false;
      }
    });
    try {
      check(
        await _lease.query({
          '@type': 'addFileToDownloads',
          'file_id': fileId,
          'chat_id': chatId,
          'message_id': messageId,
          'priority': 32,
        }),
      );
      transfer.waiting = true;
      transfer.registered.complete();
      _started();
      return await done.future;
    } finally {
      transfer.waiting = false;
      watch.cancel();
    }
  }

  /// Ask TDLib to evict this entry only. Neither the user destination nor an
  /// arbitrary local path (e.g. an outgoing original) is ever deleted here.
  Future<void> _releaseCache(String key, File source, File destination) async {
    try {
      if (!_current || client.isBotApiSlot(slot)) return;
      final file = await _file();
      final local = file.obj('local');
      if (local?.boolean('can_be_deleted') != true ||
          local?.boolean('is_downloading_completed') != true ||
          local?.boolean('is_downloading_active') == true ||
          file.obj('remote')?.boolean('is_uploading_active') == true ||
          local?.str('path') != source.path ||
          file.integer('id') != fileId ||
          await _key(_lease, file) != key) {
        return;
      }
      final support = await getApplicationSupportDirectory();
      final root = Directory(
        '${support.path}/tdlib${slot == 0 ? '' : '/account-$slot'}/files',
      );
      final canonical = await source.resolveSymbolicLinks();
      if (!canonical.startsWith(
            '${await root.resolveSymbolicLinks()}${Platform.pathSeparator}',
          ) ||
          await FileSystemEntity.identical(source.path, destination.path) ||
          await source.length() != await destination.length()) {
        return;
      }
      if (!_current) return;
      await _lease.query({'@type': 'deleteFile', 'file_id': fileId});
      TdFileCenter.shared.forget(fileId, accountSlot: slot);
    } catch (_) {
      // A busy cache entry can be reclaimed by normal storage cleanup later.
      // A completed external save must not be reported as failed or repeated.
    }
  }
}

typedef _CacheStamp = ({
  String key,
  String path,
  int size,
  DateTime modified,
  DateTime changed,
});

class _DocumentTransfer {
  bool waiting = false;
  bool removed = false;
  StreamSubscription<TdObject>? events;
  Timer? removal;
  final registered = Completer<void>();
  final finished = Completer<void>();

  Future<void> stopListening() async {
    removal?.cancel();
    await events?.cancel();
    events = null;
  }

  Future<void> dispose() async {
    if (!registered.isCompleted) registered.complete();
    finished.complete();
    await stopListening();
  }
}
