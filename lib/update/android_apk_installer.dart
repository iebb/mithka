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
  const AndroidUpdateException(this.message);

  final String message;

  @override
  String toString() => 'AndroidUpdateException: $message';
}

/// Cooperative cancellation for a download the user backed out of.
class AndroidUpdateCancellation {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

/// Downloads [asset] into the app cache and verifies it against [sha256Hex].
///
/// The bytes stream to `<cache>/mithka-update-<asset name>.part`; only a file
/// whose digest matches is renamed to its final name, so a truncated or
/// tampered download can never be handed to the installer. [onProgress]
/// receives the received and total byte counts (total is 0 when the server
/// sends no length).
Future<File> downloadReleaseApk({
  required ReleaseAsset asset,
  required String sha256Hex,
  AndroidUpdateCancellation? cancellation,
  Directory? destination,
  void Function(int received, int total)? onProgress,
}) async {
  final directory = destination ?? await getTemporaryDirectory();
  final target = File('${directory.path}/mithka-update-${asset.name}');
  final part = File('${target.path}.part');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  IOSink? sink;
  try {
    final request = await client.getUrl(Uri.parse(asset.url));
    request.headers.set(HttpHeaders.userAgentHeader, releaseFeedUserAgent);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw AndroidUpdateException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength > 0
        ? response.contentLength
        : asset.size;
    sink = part.openWrite();
    var received = 0;
    await for (final chunk in response) {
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
    final computed = await sha256.bind(part.openRead()).first;
    if (computed.toString() != sha256Hex.toLowerCase()) {
      throw const AndroidUpdateException('SHA-256 mismatch');
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    return target;
  } catch (_) {
    try {
      await sink?.close();
    } catch (_) {}
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
    rethrow;
  } finally {
    client.close(force: true);
  }
}

class AndroidUpdateCancellationException implements Exception {
  const AndroidUpdateCancellationException();
}

/// Runs the download behind a progress sheet, then opens the installer.
///
/// Returns [AndroidUpdateResultKind.cancelled] when the sheet was dismissed
/// before the bytes landed, and [AndroidUpdateResultKind.failed] when the
/// caller should offer the release page instead.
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
    // both live in the shared downloaded-file opener.
    await openDownloadedFile(context, outcome.path!, mimeType: apkMime);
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
  bool _settled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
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
          });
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
            AppStrings.t(AppStringKeys.updateStageDownloading),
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
