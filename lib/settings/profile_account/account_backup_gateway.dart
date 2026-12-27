import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../app/app_navigator.dart';
import '../../app/desktop/desktop_utility_window.dart';
import '../../auth/account_backup_service.dart';
import '../../auth/account_store.dart';
import '../../auth/auth_manager.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../../security/sensitive_clipboard.dart';
import '../../tdlib/td_client.dart';

/// What the backup page shows: which kinds of backup this build offers, and
/// the sessions already saved.
class AccountBackupStatus {
  const AccountBackupStatus({
    this.synced = false,
    this.local = false,
    this.transfer = false,
    this.consented = false,
    this.backups = const [],
  });

  final bool synced;
  final bool local;
  final bool transfer;
  final bool consented;
  final List<AccountSessionBackup> backups;
}

/// The account work behind the backup page.
///
/// A phone does it on the spot. A desktop settings window may not touch an
/// account's session, so there the page asks the main window to do it.
abstract interface class AccountBackupGateway {
  Future<AccountBackupStatus> status({
    required bool withConsent,
    required bool excludeLoggedIn,
  });
  Future<void> setConsent(bool enabled);

  /// Returns the size of the saved session in bytes.
  Future<int> backUp(AccountSessionBackupStorage storage);
  Future<void> delete(AccountSessionBackup backup);
  Future<void> copySession({required bool gramJs});

  /// Both return the account slot the page still has to finish signing in, or
  /// null when the main window takes it from there.
  Future<int?> restore(AccountSessionBackup backup);
  Future<int?> loadSession(String sessionString);
}

class LocalAccountBackupGateway implements AccountBackupGateway {
  const LocalAccountBackupGateway();

  AccountBackupService get _service => AccountBackupService.shared;

  @override
  Future<AccountBackupStatus> status({
    required bool withConsent,
    required bool excludeLoggedIn,
  }) async {
    final synced = await _service.isSupported;
    return AccountBackupStatus(
      synced: synced,
      local: await _service.isLocalStorageSupported,
      transfer: await _service.canTransferSessions,
      consented:
          withConsent && synced && await _service.activeAccountHasConsent(),
      backups: excludeLoggedIn
          ? await _service.listRestorableBackups()
          : await _service.listBackups(),
    );
  }

  @override
  Future<void> setConsent(bool enabled) =>
      _service.setActiveAccountConsent(enabled);

  @override
  Future<int> backUp(AccountSessionBackupStorage storage) async =>
      (await _service.backupActiveAccount(storage: storage)).sizeBytes;

  @override
  Future<void> delete(AccountSessionBackup backup) => _service.delete(backup);

  @override
  Future<void> copySession({required bool gramJs}) async =>
      SensitiveClipboard.shared.copy(
        gramJs
            ? await _service.exportActiveGramJsSession()
            : (await _service.exportActiveSession()).sessionString,
      );

  @override
  Future<int?> restore(AccountSessionBackup backup) => _service.restore(backup);

  @override
  Future<int?> loadSession(String sessionString) =>
      _service.restoreSessionString(sessionString);
}

/// The settings window's side. A saved session's contents never come back
/// from the main window; the page only needs to name one.
class RemoteAccountBackupGateway implements AccountBackupGateway {
  const RemoteAccountBackupGateway();

  Future<Map<Object?, Object?>> _ask(
    String action, [
    Map<String, Object?> details = const {},
  ]) async {
    final reply = await DesktopUtilityWindowService.instance
        .requestAccountBackup({'action': action, ...details});
    if (reply != null && reply['ok'] == true) return reply;
    final message = reply?['message'] as String? ?? '';
    throw switch (reply?['error']) {
      'session' => TdSessionRestoreException(message),
      'telegram' => TdError({'code': reply?['code'], 'message': message}),
      'connection' => TimeoutException(message),
      _ => StateError('Account backup "$action" failed'),
    };
  }

  Map<String, Object?> _name(AccountSessionBackup backup) => {
    'id': backup.id,
    'storage': backup.storage.name,
  };

  /// The main window now shows the account that was added; this window still
  /// belongs to the previous one.
  Future<int?> _handOver(Map<Object?, Object?> reply) async {
    if (reply['switched'] == true) {
      await DesktopUtilityWindowService.instance.closeCurrentWindow();
    }
    return null;
  }

  @override
  Future<AccountBackupStatus> status({
    required bool withConsent,
    required bool excludeLoggedIn,
  }) async {
    final reply = await _ask('status', {
      'withConsent': withConsent,
      'excludeLoggedIn': excludeLoggedIn,
    });
    return AccountBackupStatus(
      synced: reply['synced'] == true,
      local: reply['local'] == true,
      transfer: reply['transfer'] == true,
      consented: reply['consented'] == true,
      backups: [
        for (final item in reply['backups'] as List<Object?>? ?? const [])
          if (item is Map)
            AccountSessionBackup(
              id: item['id'] as String,
              name: item['name'] as String,
              userId: item['userId'] as int?,
              createdAt: DateTime.fromMillisecondsSinceEpoch(
                item['createdAt'] as int,
              ),
              sizeBytes: item['sizeBytes'] as int,
              sessionString: '',
              storage: _storageNamed(item['storage']),
            ),
      ],
    );
  }

  @override
  Future<void> setConsent(bool enabled) =>
      _ask('consent', {'enabled': enabled});

  @override
  Future<int> backUp(AccountSessionBackupStorage storage) async =>
      (await _ask('backUp', {'storage': storage.name}))['sizeBytes'] as int;

  @override
  Future<void> delete(AccountSessionBackup backup) =>
      _ask('delete', _name(backup));

  @override
  Future<void> copySession({required bool gramJs}) =>
      _ask('copy', {'gramJs': gramJs});

  @override
  Future<int?> restore(AccountSessionBackup backup) async =>
      _handOver(await _ask('restore', _name(backup)));

  @override
  Future<int?> loadSession(String sessionString) async =>
      _handOver(await _ask('load', {'session': sessionString}));
}

AccountSessionBackupStorage _storageNamed(Object? name) =>
    AccountSessionBackupStorage.values.firstWhere(
      (storage) => storage.name == name,
      orElse: () => AccountSessionBackupStorage.synced,
    );

/// The main window's side of [RemoteAccountBackupGateway].
Future<Map<String, Object?>> answerAccountBackupRequest(
  Map<Object?, Object?> request,
) async {
  const gateway = LocalAccountBackupGateway();

  Future<AccountSessionBackup> named() async {
    final storage = _storageNamed(request['storage']);
    return (await AccountBackupService.shared.listBackups()).firstWhere(
      (backup) => backup.id == request['id'] && backup.storage == storage,
    );
  }

  Future<Map<String, Object?>> added(
    Future<int?> Function() add,
    String toastKey,
  ) async {
    final before = TdClient.shared.activeSlot;
    final slot = await add();
    final context = appNavigatorKey.currentState?.overlay?.context;
    if (slot != null && context != null && context.mounted) {
      // Asks a question of its own, so the settings window must not wait.
      unawaited(finishAccountRestore(context, slot, toastKey: toastKey));
    }
    return {'switched': slot != before};
  }

  try {
    final Map<String, Object?> reply;
    switch (request['action']) {
      case 'status':
        final status = await gateway.status(
          withConsent: request['withConsent'] == true,
          excludeLoggedIn: request['excludeLoggedIn'] == true,
        );
        reply = {
          'synced': status.synced,
          'local': status.local,
          'transfer': status.transfer,
          'consented': status.consented,
          'backups': [
            for (final backup in status.backups)
              {
                'id': backup.id,
                'name': backup.name,
                'userId': backup.userId,
                'createdAt': backup.createdAt.millisecondsSinceEpoch,
                'sizeBytes': backup.sizeBytes,
                'storage': backup.storage.name,
              },
          ],
        };
      case 'consent':
        await gateway.setConsent(request['enabled'] == true);
        reply = const {};
      case 'backUp':
        final storage = _storageNamed(request['storage']);
        reply = {'sizeBytes': await gateway.backUp(storage)};
      case 'delete':
        await gateway.delete(await named());
        reply = const {};
      case 'copy':
        await gateway.copySession(gramJs: request['gramJs'] == true);
        reply = const {};
      case 'restore':
        final backup = await named();
        reply = await added(
          () => gateway.restore(backup),
          AppStringKeys.accountBackupRestored,
        );
      case 'load':
        final session = request['session'] as String;
        reply = await added(
          () => gateway.loadSession(session),
          AppStringKeys.accountBackupImported,
        );
      default:
        return const {'ok': false};
    }
    return {'ok': true, ...reply};
  } catch (error) {
    // The session itself is never part of these messages.
    debugPrint('Account backup request failed: ${error.runtimeType}');
    return {
      'ok': false,
      if (isInvalidSessionError(error)) ...{
        'error': 'session',
        'message': '$error',
      } else if (error is TdError) ...{
        'error': 'telegram',
        'code': error.code,
        'message': error.message,
      } else if (error is TimeoutException || error is SocketException)
        'error': 'connection',
    };
  }
}

bool isInvalidSessionError(Object error) {
  if (error is TdSessionRestoreException) return true;
  final text = error.toString().toLowerCase();
  return text.contains('session is invalid') ||
      text.contains('has been revoked') ||
      text.contains('requires reauthorization') ||
      text.contains('not authorized') ||
      text.contains('request aborted') ||
      text.contains('authorizationstatewaitphonenumber');
}

/// Signs the app in to a restored [slot], then offers to replace the restored
/// session with one of this device's own.
Future<void> finishAccountRestore(
  BuildContext context,
  int slot, {
  required String toastKey,
}) async {
  final auth = context.read<AuthManager>();
  final accounts = context.read<AccountStore>();
  auth.reloadAuthState();
  await accounts.refresh();
  if (!context.mounted) return;

  showToast(context, AppStrings.t(toastKey, {'value1': '$slot'}));
  final createFreshSession = await showAppConfirmDialog(
    context,
    title: AppStringKeys.accountBackupFreshSessionTitle,
    message: AppStringKeys.accountBackupFreshSessionMessage,
    confirmText: AppStringKeys.accountBackupFreshSessionCreate,
    cancelText: AppStringKeys.accountBackupFreshSessionUseRestored,
  );
  if (!context.mounted || !createFreshSession) return;

  final result = await accounts.createFreshSessionFromRestoredSlot(slot, auth);
  if (!context.mounted) return;
  showToast(
    context,
    AppStrings.t(
      result.needsInteractiveLogin
          ? AppStringKeys.accountBackupFreshSessionInteractive
          : AppStringKeys.accountBackupFreshSessionReady,
      {'value1': '${result.slot}'},
    ),
  );
}
