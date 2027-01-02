import 'dart:async';
import 'package:flutter/widgets.dart';

enum UpdatePhase {
  idle,
  downloading,
  verifying,
  extracting,
  ready,
  installing,
  failed,
}

class StagedUpdate {
  const StagedUpdate({required this.install, required this.discard});
  final Future<void> Function(BuildContext context) install;
  final Future<void> Function() discard;
}

/// Owned by the application, independent of the current route or account.
/// A cancelled download retains its slot until its writer has closed.
class BackgroundUpdate extends ChangeNotifier {
  UpdatePhase _phase = UpdatePhase.idle;
  UpdatePhase get phase => _phase;
  String version = '';
  int? percent;
  int retry = 0;
  StagedUpdate? _staged;
  VoidCallback? _cancel;
  bool _stopping = false;
  bool get canStart =>
      !_stopping &&
      (_phase == UpdatePhase.idle || _phase == UpdatePhase.failed);
  bool get canCancel => !_stopping && _cancel != null;

  void _set(UpdatePhase value) {
    _phase = value;
    notifyListeners();
  }

  void progress(
    UpdatePhase stage, {
    int received = 0,
    int total = 0,
    int attempt = 0,
  }) {
    if (!canCancel) return;
    final next = total > 0 ? (100 * received ~/ total).clamp(0, 100) : null;
    if (stage == phase && next == percent && attempt == retry) return;
    percent = next;
    retry = attempt;
    _set(stage);
  }

  Future<void> cancel() async {
    if (_stopping || phase == UpdatePhase.installing) return;
    final cancel = _cancel;
    if (cancel != null) {
      _stopping = true;
      cancel();
      notifyListeners();
      return;
    }
    final old = _staged;
    _staged = null;
    _stopping = true;
    try {
      if (old != null) await old.discard();
    } finally {
      _stopping = false;
      _set(UpdatePhase.idle);
    }
  }

  Future<void> start({
    required String version,
    required VoidCallback cancel,
    required Future<StagedUpdate> Function() prepare,
  }) async {
    if (!canStart) return;
    this.version = version;
    _cancel = cancel;
    percent = null;
    retry = 0;
    _set(UpdatePhase.downloading);
    try {
      final result = await prepare();
      if (_stopping) {
        await result.discard();
      } else {
        _staged = result;
      }
    } catch (_) {
      // Surface failure in About without interrupting a conversation.
    } finally {
      _cancel = null;
      final cancelled = _stopping;
      _stopping = false;
      _set(
        cancelled
            ? UpdatePhase.idle
            : _staged == null
            ? UpdatePhase.failed
            : UpdatePhase.ready,
      );
    }
  }

  /// Hands the staged package to the platform installer.
  ///
  /// Platforms whose install future returns while the app stays alive (such
  /// as Android's system installer handoff) restore [UpdatePhase.ready]
  /// afterwards so the user can retry after cancelling the system prompt.
  Future<void> install(BuildContext context) async {
    final staged = _staged;
    if (phase != UpdatePhase.ready || staged == null || !context.mounted) {
      return;
    }
    _set(UpdatePhase.installing);
    try {
      await staged.install(context);
      if (_phase == UpdatePhase.installing && identical(_staged, staged)) {
        _set(UpdatePhase.ready);
      }
    } catch (_) {
      await staged.discard();
      _staged = null;
      _set(UpdatePhase.failed);
    }
  }
}
