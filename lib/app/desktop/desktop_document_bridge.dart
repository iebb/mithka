import 'dart:async';
import 'dart:io';

import 'package:multi_window_manager/multi_window_manager.dart';

import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/downloads_storage/desktop_document_download.dart';
import '../../settings/downloads_storage/download_file_name.dart';
import '../../tdlib/td_client.dart';
import '../app_navigator.dart';

const desktopDocumentMethod = 'mithka.document.save';
const _failure = DesktopDocumentResult(
  error: AppStringKeys.chatSaveToFolderFailed,
);
final _pending = <int, (void Function(), Completer<DesktopDocumentResult>)>{};
int _sequence = 0;

Future<Object?> _request(Map<String, Object?> data) => MultiWindowManager
    .current
    .invokeMethodToWindow(0, desktopDocumentMethod, data);

void bindDocumentChild(
  Map<String, Object?> identity, {
  Future<Object?> Function(Map<String, Object?>) send = _request,
}) {
  DesktopDocumentDownload.childRequest =
      ({
        required accountSlot,
        required chatId,
        required messageId,
        required fileId,
        required name,
        required choose,
        required onStarted,
      }) async {
        if (identity['accountSlot'] != accountSlot) return _failure;
        final id = ++_sequence;
        final done = Completer<DesktopDocumentResult>();
        _pending[id] = (onStarted, done);
        try {
          final leaf = safeDownloadFileName(name);
          final accepted = await send({
            ...identity,
            'document': [id, chatId, messageId, fileId, leaf, choose],
          });
          if (accepted != true) return _failure;
          return await done.future;
        } catch (_) {
          // A lost acknowledgement must never cause a second download.
          return _failure;
        } finally {
          _pending.remove(id);
        }
      };
}

// Only called for messages from window 0.
bool receiveDocumentUpdate(Object? update) {
  if (update is! Map) return false;
  final pending = _pending[update['id']];
  if (pending == null || pending.$2.isCompleted) return false;
  if (update['started'] == true) {
    pending.$1();
  } else {
    pending.$2.complete(
      DesktopDocumentResult(
        path: update['path'] as String?,
        error: update['error'] as String?,
        useCache: update['useCache'] == true,
        cancelled: update['cancelled'] == true,
      ),
    );
  }
  return true;
}

// Both primary window registries check the sender before supplying its lease.
// Acknowledge immediately: don't hold a native reply to a disposable engine
// while the picker is open or a large transfer is paused.
bool acceptDocumentRequest(int windowId, TdAccountLease? lease, Object? args) {
  if (!Platform.isWindows ||
      lease == null ||
      lease.isReleased ||
      TdClient.shared.clientId(lease.accountSlot) != lease.clientId) {
    return false;
  }
  if (args case {
    'document': [
      final int id,
      final int chat,
      final int msg,
      final int file,
      final String name,
      final bool choose,
    ],
  }) {
    if (chat == 0 || msg <= 0 || file <= 0) return false;
    final leaf = safeDownloadFileName(name);
    Future<bool> notify(Map<String, Object?> update) async {
      if (lease.isReleased) return false;
      try {
        final sent = await MultiWindowManager.current.invokeMethodToWindow(
          windowId,
          desktopDocumentMethod,
          {'id': id, ...update},
        );
        return sent == true;
      } catch (_) {
        return false;
      }
    }

    Future<void> run() async {
      final result = choose
          ? await DesktopDocumentDownload.saveAs(
              accountSlot: lease.accountSlot,
              chatId: chat,
              messageId: msg,
              fileId: file,
              name: leaf,
            )
          : await DesktopDocumentDownload.download(
              accountSlot: lease.accountSlot,
              chatId: chat,
              messageId: msg,
              fileId: file,
              name: leaf,
              onStarted: () => unawaited(notify({'started': true})),
            );
      final delivered = await notify({
        'path': result.path,
        'error': result.error,
        'useCache': result.useCache,
        'cancelled': result.cancelled,
      });
      final overlay = appNavigatorKey.currentState?.overlay;
      if (!delivered && result.error != null && overlay != null) {
        showToastOverlay(overlay, DesktopDocumentDownload.feedbackFor(result)!);
      }
    }

    unawaited(run());
    return true;
  }
  return false;
}
