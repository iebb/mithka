//
//  update_checker.dart
//
//  In-app update check against the project's GitHub Releases, on the platforms
//  Mithka distributes itself on. On launch it asks the latest release for its
//  tag (semver) and assets, compares the tag to the installed version, and
//  offers whatever that platform can act on:
//
//    Android — the verified APK, handed to the system installer.
//    Windows / Linux — the portable package for this architecture, installed
//      in place by DesktopUpdater without leaving the app.
//
//  macOS ZIPs use a signed Sparkle feed. Mac App Store and Google Play builds update
//  through the store, so neither is offered a package from GitHub Releases.
//  The repo is public, so the releases API needs no auth, and the launch check
//  fails silently (offline / rate-limited).
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_version.dart';
import '../tdlib/td_client.dart';
import 'android_apk_installer.dart';
import 'background_update.dart';
import 'desktop_updater.dart';
import 'macos_zip_update.dart';
import 'release_feed.dart';
import 'update_prompt_dialog.dart';

/// What a manual check from About found.
///
/// [maybePrompt] fails silently because it runs unasked on launch. A check the
/// user pressed has to say something either way.
enum UpdateCheckOutcome { upToDate, updateAvailable, unavailable }

enum UpdateChannel {
  off,
  stable,
  nightly;

  static const preferenceKey = 'update.channel.v2';

  static UpdateChannel read(SharedPreferences prefs) {
    final saved = prefs.get(preferenceKey);
    if (saved == null) {
      return prefs.get(UpdateChecker.includePrereleasesKey) == true
          ? nightly
          : stable;
    }
    return values.firstWhere((value) => value.name == saved, orElse: () => off);
  }
}

class UpdateChecker {
  UpdateChecker._();

  static const _isGooglePlayBuild = bool.fromEnvironment('GOOGLE_PLAY_BUILD');

  // Read only for installs that predate the three-way selector.
  static const includePrereleasesKey = 'update.includePrereleases.v1';

  @visibleForTesting
  static bool debugSelfDistributed = false;

  static const _channel = MethodChannel('mithka/app_info');
  static bool _checkedThisLaunch = false;
  static final download = BackgroundUpdate();
  static HttpClient? _client;
  static bool _checking = false;
  static int _channelEpoch = 0;

  static Future<void> channelChanged() async {
    _channelEpoch++;
    _client?.close(force: true);
    _client = null;
    await download.cancel();
  }

  static Future<void> selectChannel(
    SharedPreferences prefs,
    UpdateChannel channel,
  ) async {
    if (channel == UpdateChannel.read(prefs)) return;
    // SharedPreferences updates its cache synchronously. Invalidate the old
    // check and staged package before the next frame can use the new channel.
    final saved = prefs.setString(UpdateChannel.preferenceKey, channel.name);
    await channelChanged();
    await saved;
  }

  static String? get _suffix =>
      Platform.isMacOS ? MacOSZipUpdate.feedSuffix() : desktopPackageSuffix();

  /// Google Play builds update through the store and must not offer APKs from
  /// GitHub Releases. The optional argument keeps the distribution rule easy
  /// to verify without changing compile-time defines in the test process.
  static bool automaticChecksEnabled({
    bool isGooglePlayBuild = _isGooglePlayBuild,
  }) => !isGooglePlayBuild;

  /// Whether this platform ships packages Mithka can offer from GitHub.
  ///
  /// The optional arguments keep the rule testable off the target platform.
  static bool platformSelfDistributes({
    bool isAndroid = false,
    String? packageSuffix,
  }) => isAndroid || packageSuffix != null;

  /// Checks once per launch and prompts when a newer build exists for this
  /// device. Safe to call from any screen's first frame; no-op otherwise.
  static Future<void> maybePrompt(BuildContext context) async {
    if (!supportsManualCheck || _checkedThisLaunch) return;
    _checkedThisLaunch = true;
    try {
      await _check(context, unasked: true);
    } catch (_) {
      // Offline, rate-limited, or no release yet — silently skip.
    }
  }

  /// Whether About shows a manual "check for updates" row.
  ///
  /// Same rule as the automatic check: only where Mithka distributes its own
  /// packages, and never on a Play build, where the store owns updates.
  static bool get supportsManualCheck =>
      automaticChecksEnabled() &&
      ((kDebugMode && debugSelfDistributed) ||
          platformSelfDistributes(
            isAndroid: Platform.isAndroid,
            packageSuffix: _suffix,
          ));

  /// Runs a check the user asked for and reports what happened.
  ///
  /// Prompts exactly as the launch check does when a newer build exists, but a
  /// missing package or a failed request is an answer here rather than
  /// something to swallow.
  static Future<UpdateCheckOutcome> checkNow(BuildContext context) async {
    if (!supportsManualCheck) return UpdateCheckOutcome.unavailable;
    try {
      return await _check(context, unasked: false);
    } catch (_) {
      return UpdateCheckOutcome.unavailable;
    }
  }

  static Future<UpdateCheckOutcome> _check(
    BuildContext context, {
    required bool unasked,
  }) async {
    if (_checking || !download.canStart) {
      return UpdateCheckOutcome.updateAvailable;
    }
    _checking = true;
    final epoch = _channelEpoch;
    try {
      // The root overlay survives closing About or switching chats.
      final root = Navigator.of(context, rootNavigator: true).overlay!;
      final prefs = await SharedPreferences.getInstance();
      final channel = UpdateChannel.read(prefs);
      if (channel == UpdateChannel.off || epoch != _channelEpoch) {
        return UpdateCheckOutcome.unavailable;
      }
      if (Platform.isAndroid) await pruneDownloadedUpdates();
      final current = await _installedVersion();
      if (current.isEmpty || epoch != _channelEpoch || !root.mounted) {
        return UpdateCheckOutcome.unavailable;
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      _client = client;
      final release = await fetchLatestRelease(
        client,
        includePrereleases: channel == UpdateChannel.nightly,
      );
      if (release == null || epoch != _channelEpoch) {
        return UpdateCheckOutcome.unavailable;
      }
      if (compareReleaseVersions(release.version, current) <= 0) {
        return UpdateCheckOutcome.upToDate;
      }
      if (!root.mounted) return UpdateCheckOutcome.unavailable;
      if (Platform.isAndroid) {
        return await _offerAndroidApk(
          root.context,
          release,
          current,
          epoch,
          client,
        );
      }
      return await _offerDesktopPackage(
        root.context,
        release,
        current,
        unasked: unasked,
      );
    } finally {
      _client?.close(force: true);
      _client = null;
      _checking = false;
    }
  }

  /// The running build's version, from the Android host or package metadata.
  static Future<String> _installedVersion() async {
    if (Platform.isAndroid) {
      final info = await _channel.invokeMethod<Map<dynamic, dynamic>>('info');
      return (info?['version'] as String?) ?? '';
    }
    return (await AppVersion.load()).version;
  }

  static Future<List<String>> _deviceAbis() async {
    final info = await _channel.invokeMethod<Map<dynamic, dynamic>>('info');
    return ((info?['abis'] as List?) ?? const []).whereType<String>().toList();
  }

  static Future<UpdateCheckOutcome> _offerAndroidApk(
    BuildContext context,
    ReleaseInfo release,
    String current,
    int epoch,
    HttpClient client,
  ) async {
    final abis = await _deviceAbis();
    if (abis.isEmpty || epoch != _channelEpoch) {
      return UpdateCheckOutcome.unavailable;
    }
    final asset = _apkAssetFor(release, abis);
    // A newer release with no APK for this architecture is not something the
    // user can act on, so it is not reported as available.
    if (asset == null) return UpdateCheckOutcome.unavailable;
    // An APK that cannot be verified is never handed to the installer.
    final digest =
        asset.sha256 ?? await fetchPublishedDigest(client, release, asset.name);
    if (!context.mounted || epoch != _channelEpoch) {
      return UpdateCheckOutcome.unavailable;
    }
    if (digest == null) {
      await _offerManualDownload(context, release, current, null);
      return UpdateCheckOutcome.updateAvailable;
    }

    // APKs can be large and the connection may be metered.
    final ok = await showUpdatePromptDialog(
      context,
      title: AppStrings.t(AppStringKeys.updateNewVersionFound),
      current: current,
      latest: release.version,
      confirmText: AppStrings.t(AppStringKeys.aboutDownloadUpdate),
      releaseText: AppStrings.t(AppStringKeys.updateOpenReleasePage),
      onReleasePage: _openReleasesPage,
    );
    if (!ok || !context.mounted || epoch != _channelEpoch) {
      return UpdateCheckOutcome.updateAvailable;
    }
    final token = AndroidUpdateCancellation();
    stageUpdate(context, current, release.version, token.cancel, () async {
      final file = await downloadReleaseApk(
        asset: asset,
        sha256Hex: digest,
        cancellation: token,
        onProgress: (received, total) => download.progress(
          UpdatePhase.downloading,
          received: received,
          total: total,
        ),
        onRetry: (event) =>
            download.progress(UpdatePhase.downloading, attempt: event.attempt),
      );
      return StagedUpdate(
        discard: pruneDownloadedUpdates,
        install: (context) async {
          if (!await handOffUpdateToInstaller(context, file.path)) {
            throw const AndroidUpdateException('Installer unavailable');
          }
        },
      );
    });
    return UpdateCheckOutcome.updateAvailable;
  }

  static Future<UpdateCheckOutcome> _offerDesktopPackage(
    BuildContext context,
    ReleaseInfo release,
    String current, {
    required bool unasked,
  }) async {
    final suffix = _suffix;
    final asset = suffix == null ? null : release.assetEndingWith(suffix);
    final block = Platform.isMacOS ? null : DesktopUpdater.inspectInstall();
    if (asset == null || asset.sha256 == null || block != null) {
      if (!unasked) {
        await _offerManualDownload(context, release, current, block);
      }
      return UpdateCheckOutcome.updateAvailable;
    }
    if (Platform.isMacOS) {
      final mac = MacOSZipUpdate();
      stageUpdate(
        context,
        current,
        release.version,
        mac.cancel,
        () => mac.prepare(asset, release, download.progress),
      );
    } else {
      final token = DesktopUpdateCancellation();
      stageUpdate(context, current, release.version, token.cancel, () async {
        final prepared = await DesktopUpdater.prepare(
          asset,
          version: release.version,
          cancellation: token,
          onProgress: (event) => download.progress(
            switch (event.stage) {
              DesktopUpdateStage.downloading => UpdatePhase.downloading,
              DesktopUpdateStage.verifying => UpdatePhase.verifying,
              DesktopUpdateStage.extracting ||
              DesktopUpdateStage.staging => UpdatePhase.extracting,
            },
            received: event.receivedBytes,
            total: event.totalBytes,
          ),
        );
        return StagedUpdate(
          discard: prepared.discard,
          install: (_) => prepared.apply(drain: TdClient.shared.shutdown),
        );
      });
    }
    return UpdateCheckOutcome.updateAvailable;
  }

  @visibleForTesting
  static void stageUpdate(
    BuildContext context,
    String current,
    String version,
    VoidCallback cancel,
    Future<StagedUpdate> Function() prepare,
  ) {
    final epoch = _channelEpoch;
    if (!download.canStart) return;
    Future<void> run() async {
      await download.start(version: version, cancel: cancel, prepare: prepare);
      if (!context.mounted ||
          epoch != _channelEpoch ||
          download.phase != UpdatePhase.ready) {
        return;
      }
      final ok = await showUpdatePromptDialog(
        context,
        title: AppStrings.t(AppStringKeys.updateReady),
        current: current,
        latest: version,
        confirmText: installLabel,
        releaseText: AppStrings.t(AppStringKeys.updateOpenReleasePage),
        onReleasePage: _openReleasesPage,
      );
      if (ok && context.mounted && epoch == _channelEpoch) {
        await download.install(context);
      }
    }

    unawaited(run());
  }

  static String get installLabel => AppStrings.t(
    Platform.isAndroid
        ? AppStringKeys.updateAction
        : AppStringKeys.updateInstallAction,
  );

  static void _openReleasesPage() {
    unawaited(
      launchUrl(
        Uri.parse(releasesPageUrl),
        mode: LaunchMode.externalApplication,
      ),
    );
  }

  static Future<void> _offerManualDownload(
    BuildContext context,
    ReleaseInfo release,
    String current,
    DesktopUpdateBlock? block,
  ) async {
    final epoch = _channelEpoch;
    final ok = await showUpdatePromptDialog(
      context,
      title: AppStrings.t(AppStringKeys.updateNewVersionFound),
      current: current,
      latest: release.version,
      note: block == DesktopUpdateBlock.managedInstall
          ? AppStrings.t(AppStringKeys.updateManagedInstall)
          : null,
      confirmText: AppStrings.t(AppStringKeys.updateOpenReleasePage),
    );
    if (ok && epoch == _channelEpoch) {
      await launchUrl(
        Uri.parse(releasesPageUrl),
        mode: LaunchMode.externalApplication,
      );
    }
  }

  /// The release's APK for the device's preferred ABI, first match wins.
  static ReleaseAsset? _apkAssetFor(ReleaseInfo release, List<String> abis) {
    for (final abi in abis) {
      for (final asset in release.assets) {
        if (asset.name.endsWith('.apk') && asset.name.contains(abi)) {
          return asset;
        }
      }
    }
    return null;
  }
}
