//
//  android_apk_installer.dart
//
//  In-app APK update for the Android GitHub-release updater.
//
//  The launch check used to hand the APK's URL to the browser, which meant the
//  update happened outside the app (and often stalled in a WebView). This
//  downloads the release asset into the app's own cache with a determinate
//  progress sheet, verifies the published SHA-256 while the bytes are on disk,
//  then hands the file to Android's package installer through the same
//  FileProvider + "install unknown apps" gate every other APK in the app uses.
//
//  The package installer always asks for a confirmation — Android does not
//  allow a silent self-update outside the Play Store — so "install" here means
//  the system prompt is the last step, not a browser tab.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../chat/media/file_opener.dart';
import '../components/app_dialog.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../platform/app_exit.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'release_feed.dart';

/// Why an in-app APK update did not reach the installer.
enum AndroidUpdateResultKind {
  /// The system package installer was handed a verified APK.
  installerOpened,

  /// The user backed out while the APK was downloading.
  cancelled,

  /// The download, the integrity check, or the installer hand-off failed.
  failed,
}

class AndroidUpdateResult {
  const AndroidUpdateResult(this.kind, {this.path});

  final AndroidUpdateResultKind kind;

  /// The verified APK handed to the installer, present only for
  /// [AndroidUpdateResultKind.installerOpened].
  final String? path;
}

class AndroidUpdateException implements Exception {
  const AndroidUpdateException(this.message, {this.retryable = false});

  final String message;

  /// Whether a later attempt can plausibly succeed. Dropped connections and
  /// 5xx answers retry; a missing asset or an unreadable cache does not.
  final bool retryable;

  @override
  String toString() => 'AndroidUpdateException: $message';
}

/// Cooperative cancellation for a download the user backed out of.
class AndroidUpdateCancellation {
  bool _cancelled = false;
  final Completer<void> _signal = Completer<void>();

  bool get isCancelled => _cancelled;

  /// Resolves as soon as [cancel] is called, so a retry wait can stop
  /// immediately instead of sleeping out its backoff.
  Future<void> get whenCancelled => _signal.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_signal.isCompleted) _signal.complete();
  }
}

/// Prefix every downloaded update package (and its `.part`) shares.
const String updateFilePrefix = 'mithka-update-';

/// Deletes update packages left behind by earlier versions.
///
/// Every build downloaded its APK as `mithka-update-<asset name>` and nothing
/// ever removed the previous one, so the cache grew by one full APK per update
/// plus a `.part` for every download the user backed out of. The check runs
/// before anything is downloaded, so nothing in flight can be swept away;
/// [keep] names the file the caller is about to write, for the prune that runs
/// at the start of a download.
Future<void> pruneDownloadedUpdates({
  Directory? destination,
  String? keep,
}) async {
  final Directory directory;
  try {
    directory = destination ?? await getTemporaryDirectory();
  } catch (_) {
    return;
  }
  final protected = keep == null ? const <String>{} : {keep, '$keep.part'};
  try {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      if (!name.startsWith(updateFilePrefix)) continue;
      if (protected.contains(entity.path)) continue;
      await _deleteQuietly(entity);
    }
  } catch (_) {
    // An unreadable cache is not an update failure; the download reports it.
  }
}

/// Downloads [asset] into the app cache and verifies it against [sha256Hex].
///
/// The bytes stream to `<cache>/mithka-update-<asset name>.part`; only a file
/// whose digest matches is renamed to its final name, so a truncated or
/// tampered download can never be handed to the installer. [onProgress]
/// receives the received and total byte counts (total is 0 when the server
/// sends no length).
///
/// A lost connection is not the end of the download: the partial file is kept
/// and the next attempt resumes it with an HTTP Range request. Transient
/// failures (dropped sockets, timeouts, 5xx responses) retry with a backoff
/// until [cancellation] fires, because a user who did not press cancel is
/// still waiting for the update. Only an error that cannot recover on its own
/// (a missing asset, an unreadable cache) is reported as a failure — and a
/// checksum mismatch restarts the download a bounded number of times.
Future<File> downloadReleaseApk({
  required ReleaseAsset asset,
  required String sha256Hex,
  AndroidUpdateCancellation? cancellation,
  Directory? destination,
  void Function(int received, int total)? onProgress,
  void Function(AndroidUpdateRetryEvent event)? onRetry,
  Duration Function(int retry)? retryDelay = _defaultRetryDelay,
  int integrityAttempts = 3,
  Duration stallTimeout = const Duration(seconds: 45),
  @visibleForTesting int maxAttempts = 0,
}) async {
  final directory = destination ?? await getTemporaryDirectory();
  final target = File('${directory.path}/$updateFilePrefix${asset.name}');
  final part = File('${target.path}.part');
  // A previous build's package has no use here and would be swept anyway on
  // the next check; clear it as this download starts so the cache never holds
  // two installers at once.
  await pruneDownloadedUpdates(destination: directory, keep: target.path);
  final normalizedDigest = sha256Hex.toLowerCase();
  var attempt = 0;
  var integrityFailures = 0;

  while (true) {
    attempt++;
    if (cancellation?.isCancelled ?? false) {
      await _deleteQuietly(part);
      throw const AndroidUpdateCancellationException();
    }
    var offset = await _fileLength(part);
    if (asset.size > 0 && offset > asset.size) {
      // A stale or corrupt partial file is not a range the server can answer.
      await _deleteQuietly(part);
      offset = 0;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    IOSink? sink;
    try {
      final request = await client.getUrl(Uri.parse(asset.url));
      request.headers.set(HttpHeaders.userAgentHeader, releaseFeedUserAgent);
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final status = response.statusCode;
      if (status == HttpStatus.requestedRangeNotSatisfiable && offset > 0) {
        // The server no longer has the range we kept — start over.
        await _deleteQuietly(part);
        continue;
      }
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        throw AndroidUpdateException(
          'HTTP $status',
          retryable: _retryableStatus(status),
        );
      }
      final resumed = status == HttpStatus.partialContent && offset > 0;
      if (!resumed && offset > 0) {
        // The server ignored the Range header, so the bytes already on disk
        // belong to a different response and cannot be appended to.
        await _deleteQuietly(part);
        offset = 0;
      }
      var received = offset;
      final length = response.contentLength;
      final total = length > 0
          ? received + length
          : (asset.size > 0 ? asset.size : 0);
      onProgress?.call(received, total);
      sink = part.openWrite(mode: resumed ? FileMode.append : FileMode.write);
      await for (final chunk in response.timeout(stallTimeout)) {
        if (cancellation?.isCancelled ?? false) {
          throw const AndroidUpdateCancellationException();
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (cancellation?.isCancelled ?? false) {
        throw const AndroidUpdateCancellationException();
      }
      if (length > 0 && received != offset + length) {
        throw const HttpException('Download ended before its content length');
      }
      final actualLength = await part.length();
      if (asset.size > 0 && actualLength < asset.size) {
        throw HttpException('Downloaded $actualLength of ${asset.size} bytes');
      }
      final computed = await sha256.bind(part.openRead()).first;
      if (computed.toString() != normalizedDigest) {
        await _deleteQuietly(part);
        integrityFailures++;
        if (integrityFailures >= integrityAttempts) {
          throw const AndroidUpdateException('SHA-256 mismatch');
        }
        onRetry?.call(
          AndroidUpdateRetryEvent(
            attempt: attempt,
            delay: Duration.zero,
            reason: 'checksum',
          ),
        );
        continue;
      }
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      return target;
    } on AndroidUpdateCancellationException {
      await _closeQuietly(sink);
      await _deleteQuietly(part);
      rethrow;
    } on AndroidUpdateException catch (error) {
      await _closeQuietly(sink);
      if (!error.retryable) {
        await _deleteQuietly(part);
        rethrow;
      }
      if (maxAttempts > 0 && attempt >= maxAttempts) {
        await _deleteQuietly(part);
        throw AndroidUpdateException(
          'Gave up after $attempt attempts: ${error.message}',
          retryable: true,
        );
      }
      final delay = retryDelay?.call(attempt) ?? Duration.zero;
      onRetry?.call(
        AndroidUpdateRetryEvent(
          attempt: attempt,
          delay: delay,
          reason: error.message,
        ),
      );
      if (await _waitBeforeRetry(delay, cancellation)) {
        await _deleteQuietly(part);
        throw const AndroidUpdateCancellationException();
      }
    } on FileSystemException catch (error) {
      // A full or unreadable cache will not heal by waiting.
      await _closeQuietly(sink);
      await _deleteQuietly(part);
      throw AndroidUpdateException(error.message);
    } on IOException catch (error) {
      // A dropped connection, a reset socket, a TLS hiccup: the partial file
      // is good, so the next attempt continues from where this one stopped.
      await _closeQuietly(sink);
      if (maxAttempts > 0 && attempt >= maxAttempts) {
        await _deleteQuietly(part);
        throw AndroidUpdateException('Gave up after $attempt attempts: $error');
      }
      final delay = retryDelay?.call(attempt) ?? Duration.zero;
      onRetry?.call(
        AndroidUpdateRetryEvent(
          attempt: attempt,
          delay: delay,
          reason: '$error',
        ),
      );
      if (await _waitBeforeRetry(delay, cancellation)) {
        await _deleteQuietly(part);
        throw const AndroidUpdateCancellationException();
      }
    } on TimeoutException catch (error) {
      await _closeQuietly(sink);
      if (maxAttempts > 0 && attempt >= maxAttempts) {
        await _deleteQuietly(part);
        throw AndroidUpdateException('Gave up after $attempt attempts: $error');
      }
      final delay = retryDelay?.call(attempt) ?? Duration.zero;
      onRetry?.call(
        AndroidUpdateRetryEvent(
          attempt: attempt,
          delay: delay,
          reason: '$error',
        ),
      );
      if (await _waitBeforeRetry(delay, cancellation)) {
        await _deleteQuietly(part);
        throw const AndroidUpdateCancellationException();
      }
    } finally {
      client.close(force: true);
    }
  }
}

/// Why a download attempt is about to be retried.
class AndroidUpdateRetryEvent {
  const AndroidUpdateRetryEvent({
    required this.attempt,
    required this.delay,
    required this.reason,
  });

  /// The attempt that just failed, 1-based.
  final int attempt;
  final Duration delay;
  final String reason;
}

/// Backoff between attempts: quick enough that a transient drop recovers
/// before the user notices, capped so a long outage settles into one retry
/// per minute instead of hammering the server.
Duration _defaultRetryDelay(int retry) {
  const seconds = [1, 2, 4, 8, 15, 30, 60];
  return Duration(seconds: seconds[(retry - 1).clamp(0, seconds.length - 1)]);
}

/// HTTP statuses that a later attempt can plausibly satisfy.
bool _retryableStatus(int status) =>
    status == HttpStatus.requestTimeout ||
    status == 425 || // Too Early
    status == HttpStatus.tooManyRequests ||
    (status >= 500 && status <= 599);

Future<int> _fileLength(File file) async {
  try {
    return await file.exists() ? await file.length() : 0;
  } catch (_) {
    return 0;
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

Future<void> _closeQuietly(IOSink? sink) async {
  try {
    await sink?.close();
  } catch (_) {}
}

/// Sleeps out a backoff, waking immediately when the user cancels.
/// Returns whether the download was cancelled during the wait.
Future<bool> _waitBeforeRetry(
  Duration delay,
  AndroidUpdateCancellation? cancellation,
) async {
  if (cancellation == null) {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return false;
  }
  if (cancellation.isCancelled) return true;
  if (delay > Duration.zero) {
    await Future.any<void>([
      Future<void>.delayed(delay),
      cancellation.whenCancelled,
    ]);
  }
  return cancellation.isCancelled;
}

class AndroidUpdateCancellationException implements Exception {
  const AndroidUpdateCancellationException();
}

/// Opens the verified package in the system installer, then leaves the process.
///
/// A window of the OLD build stays in the task while the installer works; when
/// the system replaces the package it kills that process, and the installer's
/// 「打开」 then lands in a task whose activity has just died — the app flashes,
/// quits, and starts again. Ending this process first makes that launch a plain
/// cold start of the new build. Nothing is ended when the handoff failed (no
/// handler, or the user declined the install permission): the app is still the
/// only place the update can be retried from.
typedef UpdateInstallerHandoff =
    Future<bool> Function(
      BuildContext context,
      String path, {
      String? mimeType,
    });

/// How long the handoff waits after the installer took the file before ending
/// this process.
///
/// `startActivity` returns once the launch is dispatched, not once the
/// installer's window exists. Killing the source process in the same breath
/// can still abort that dispatch on some ROMs, so the exit gives the installer
/// a moment to actually come up.
const updateInstallerHandoffGrace = Duration(milliseconds: 600);

@visibleForTesting
Future<bool> handOffUpdateToInstaller(
  BuildContext context,
  String path, {
  UpdateInstallerHandoff open = openDownloadedFile,
  Future<bool> Function() quit = quitAppProcess,
}) async {
  final handedOff = await open(context, path, mimeType: apkMime);
  if (!handedOff) return false;
  await Future<void>.delayed(updateInstallerHandoffGrace);
  await quit();
  return true;
}

/// Runs the download behind a progress sheet, then opens the installer.
///
/// Returns [AndroidUpdateResultKind.cancelled] when the user backed out, and
/// [AndroidUpdateResultKind.failed] only when the download cannot recover on
/// its own (a missing asset, an unreadable cache) — the caller then offers the
/// release page. A network interruption keeps the sheet open and retries.
Future<AndroidUpdateResult> runAndroidUpdate(
  BuildContext context, {
  required ReleaseAsset asset,
  required String sha256Hex,
  required String version,
}) async {
  final result = await showGeneralDialog<AndroidUpdateResult>(
    context: context,
    barrierLabel: AppStrings.t(AppStringKeys.updateDownloadingTitle),
    barrierColor: Colors.black.withValues(alpha: 0.52),
    transitionDuration: AppMotion.duration(context, AppMotion.responsive),
    transitionBuilder: AppMotion.dialogTransition,
    pageBuilder: (_, _, _) => _AndroidUpdateSheet(
      asset: asset,
      sha256Hex: sha256Hex,
      version: version,
    ),
  );
  final outcome =
      result ?? const AndroidUpdateResult(AndroidUpdateResultKind.cancelled);
  if (outcome.kind == AndroidUpdateResultKind.installerOpened &&
      context.mounted) {
    // The permission gate ("install unknown apps") and the package installer
    // both live in the shared downloaded-file opener; the handoff also ends
    // the process so the new build is not launched into this one's dying task.
    await handOffUpdateToInstaller(context, outcome.path!);
  }
  return outcome;
}

class _AndroidUpdateSheet extends StatefulWidget {
  const _AndroidUpdateSheet({
    required this.asset,
    required this.sha256Hex,
    required this.version,
  });

  final ReleaseAsset asset;
  final String sha256Hex;
  final String version;

  @override
  State<_AndroidUpdateSheet> createState() => _AndroidUpdateSheetState();
}

class _AndroidUpdateSheetState extends State<_AndroidUpdateSheet> {
  final _cancellation = AndroidUpdateCancellation();
  int _received = 0;
  int _total = 0;
  int _retryAttempt = 0;
  bool _settled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    // A route popped without the cancel button (system back) must stop the
    // retry loop too, otherwise the download keeps running with no UI.
    _cancellation.cancel();
    super.dispose();
  }

  void _settle(AndroidUpdateResultKind kind, {String? path}) {
    if (_settled || !mounted) return;
    _settled = true;
    Navigator.of(context).pop(AndroidUpdateResult(kind, path: path));
  }

  Future<void> _run() async {
    try {
      final file = await downloadReleaseApk(
        asset: widget.asset,
        sha256Hex: widget.sha256Hex,
        cancellation: _cancellation,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
            // Bytes are flowing again: the retry note has done its job.
            _retryAttempt = 0;
          });
        },
        onRetry: (event) {
          if (!mounted) return;
          setState(() => _retryAttempt = event.attempt);
        },
      );
      if (_settled || !mounted) return;
      _settle(AndroidUpdateResultKind.installerOpened, path: file.path);
    } on AndroidUpdateCancellationException {
      _settle(AndroidUpdateResultKind.cancelled);
    } catch (_) {
      _settle(AndroidUpdateResultKind.failed);
    }
  }

  void _cancel() {
    _cancellation.cancel();
    _settle(AndroidUpdateResultKind.cancelled);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fraction = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return AppDialogSurface(
      title: AppStrings.t(AppStringKeys.updateDownloadingTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _retryAttempt > 0
                ? AppStrings.t(AppStringKeys.updateDownloadRetrying, {
                    'value1': '$_retryAttempt',
                  })
                : AppStrings.t(AppStringKeys.updateStageDownloading),
            textAlign: TextAlign.center,
            style: AppTextStyle.body(c.dialogText),
          ),
          const SizedBox(height: 16),
          AppProgressBar(value: fraction ?? 0, height: 4),
          const SizedBox(height: 10),
          Text(
            _total > 0
                ? AppStrings.t(AppStringKeys.updateProgressOfTotal, {
                    'value1': _formatBytes(_received),
                    'value2': _formatBytes(_total),
                  })
                : widget.version,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
        ],
      ),
      actions: [
        AppDialogAction(
          label: AppStrings.t(AppStringKeys.confirmCancel),
          onTap: _cancel,
        ),
      ],
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

/// Fetches the release's `SHA256SUMS` and returns the digest for [name].
///
/// GitHub's asset `digest` field is empty on releases uploaded through some
/// tools, so the release recipe also publishes a `SHA256SUMS` file. An
/// installable package must verify against one of the two.
Future<String?> fetchPublishedDigest(ReleaseInfo release, String name) async {
  final sums = release.assetEndingWith('SHA256SUMS');
  if (sums == null) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(Uri.parse(sums.url));
    request.headers.set(HttpHeaders.userAgentHeader, releaseFeedUserAgent);
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != HttpStatus.ok) return null;
    final body = await response.transform(utf8.decoder).join();
    return parseSha256Sums(body, name);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Reads `SHA256SUMS` (`<64 hex><spaces><optional *><name>` per line) and
/// returns the digest published for [name].
String? parseSha256Sums(String body, String name) {
  for (final line in const LineSplitter().convert(body)) {
    final match = RegExp(
      r'^([0-9a-fA-F]{64})\s+\*?(.+)$',
    ).firstMatch(line.trim());
    if (match == null) continue;
    if (match.group(2) == name) return match.group(1)!.toLowerCase();
  }
  return null;
}
