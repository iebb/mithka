//
//  remote_assist_actions.dart
//
//  Starting a session from anywhere in the app, in whichever window.
//

import 'package:flutter/widgets.dart';
import 'package:mithka_call/mithka_call.dart';
import 'package:provider/provider.dart';

import '../../app/desktop/desktop_call_bridge.dart';
import '../../components/app_confirm_dialog.dart';
import '../../components/toast.dart';
import '../../l10n/app_localizations.dart';
import '../call_manager.dart';
import 'remote_assist_controller.dart';
import 'remote_assist_protocol.dart';

/// Whether this computer can take part. Every window answers the same way.
bool remoteAssistAvailable(CallManager calls) =>
    CallManager.isDesktopCallPlatform &&
    calls.supportsMediaCalls &&
    (calls.desktop?.supportsDataMessages ??
        MithkaCallEngine.supportsDataMessages);

/// The same, for a page that may be shown where calls do not exist.
bool remoteAssistAvailableIn(BuildContext context) {
  final calls = context.read<CallManager?>();
  return calls != null && remoteAssistAvailable(calls);
}

/// Asks for a session, calling the contact first when needed.
CallStartResult beginRemoteAssist(
  CallManager calls,
  RemoteAssistController assist,
  int userId,
  RemoteAssistMode mode, {
  int? accountSlot,
}) {
  if (!(calls.desktop?.supportsDataMessages ?? false)) {
    return CallStartResult.unsupported;
  }
  if (assist.session != null) return CallStartResult.busy;
  final call = calls.call;
  if (call != null) {
    if (call.peerUserId != userId || call.phase == CallPhase.ringingIncoming) {
      return CallStartResult.busy;
    }
    assist.plan(userId, mode);
    return CallStartResult.started;
  }
  final result = calls.startCall(userId, false, accountSlot: accountSlot);
  if (result == CallStartResult.started) assist.plan(userId, mode);
  return result;
}

Future<void> startRemoteAssist(
  BuildContext context, {
  required int userId,
  required String name,
  required RemoteAssistMode mode,
}) async {
  final calls = context.read<CallManager>();
  final assist = context.read<RemoteAssistController?>();
  if (mode == RemoteAssistMode.invite) {
    // Inviting is itself the permission to look, so it is spelled out first.
    final confirmed = await showAppConfirmDialog(
      context,
      title: AppStringKeys.remoteAssistInvite,
      message: [
        AppStrings.t(AppStringKeys.remoteAssistInviteConfirm, {'value1': name}),
        if (MithkaCallEngine.systemPicksScreen)
          AppStrings.t(AppStringKeys.remoteAssistSystemAsks),
      ].join('\n\n'),
      confirmText: AppStringKeys.remoteAssistInviteAction,
    );
    if (!confirmed || !context.mounted) return;
  }
  final CallStartResult result;
  if (assist != null) {
    result = beginRemoteAssist(calls, assist, userId, mode);
  } else {
    final reply = await DesktopCallBridge.requestCall({
      'kind': 'assist',
      'userId': userId,
      'mode': mode.name,
    });
    result =
        CallStartResult.values.asNameMap()[reply?['result']] ??
        CallStartResult.unsupported;
    if (!context.mounted) return;
  }
  if (result == CallStartResult.started) return;
  showToast(
    context,
    result == CallStartResult.busy
        ? AppStringKeys.callAlreadyInProgress
        : AppStringKeys.remoteAssistUnavailable,
  );
}
