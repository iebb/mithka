//
//  update_checker.dart
//
//  In-app update check against the project's GitHub Releases, on the platforms
//  Mithka distributes itself on. On launch it asks the latest release for its
//  tag (semver) and assets, compares the tag to the installed version, and
//  offers whatever that platform can act on:
//
//    Android — the APK for this device's ABI, handed to the browser.
//    Windows / Linux — the portable package for this architecture, installed
//      in place by DesktopUpdater without leaving the app.
//
//  macOS updates through its own signed channel and Google Play builds update
//  through the store, so neither is offered a package from GitHub Releases.
//  The repo is public, so the releases API needs no auth, and the launch check
//  fails silently (offline / rate-limited).
//

import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app/app_version.dart';
import '../tdlib/td_client.dart';
import 'android_apk_installer.dart';
import 'desktop_updater.dart';
import 'release_feed.dart';
import 'update_progress_dialog.dart';
import 'update_prompt_dialog.dart';

/// What a manual check from About found.
///
/// [maybePrompt] fails silently because it runs unasked on launch. A check the
/// user pressed has to say something either way.
enum UpdateCheckOutcome { upToDate, updateAvailable, unavailable }

class UpdateChecker {
  UpdateChecker._();

  static const _isGooglePlayBuild = bool.fromEnvironment('GOOGLE_PLAY_BUILD');

  /// About's "check pre-release builds" switch. Off means the update check
  /// only follows official releases; the reference client ships the same
  /// choice as an opt-in.
  static const includePrereleasesKey = 'update.includePrereleases.v1';
  static const _channel = MethodChannel('mithka/app_info');
  static bool _checkedThisLaunch = false;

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
      platformSelfDistributes(
        isAndroid: Platform.isAndroid,
        packageSuffix: desktopPackageSuffix(),
      );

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
    // A check is the one moment nothing is downloading, so it is also where
    // the previous build's installer package (and any abandoned partial) is
    // cleared out of the cache. Fire and forget: a cache sweep must never
    // delay or fail the check.
    if (Platform.isAndroid) unawaited(pruneDownloadedUpdates());
    final current = await _installedVersion();
    if (current.isEmpty) return UpdateCheckOutcome.unavailable;

    final release = await fetchLatestRelease(
      includePrereleases: await _includePrereleases(),
    );
    if (release == null) return UpdateCheckOutcome.unavailable;
    if (compareReleaseVersions(release.version, current) <= 0) {
      return UpdateCheckOutcome.upToDate;
    }

    if (!context.mounted) return UpdateCheckOutcome.updateAvailable;
    if (Platform.isAndroid) {
      return _offerAndroidApk(context, release, current);
    }
    return _offerDesktopPackage(context, release, current, unasked: unasked);
  }

  static Future<bool> _includePrereleases() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(includePrereleasesKey) ?? false;
    } catch (_) {
      return false;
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
  ) async {
    final abis = await _deviceAbis();
    if (abis.isEmpty) return UpdateCheckOutcome.unavailable;
    final asset = _apkAssetFor(release, abis);
    // A newer release with no APK for this architecture is not something the
    // user can act on, so it is not reported as available.
    if (asset == null) return UpdateCheckOutcome.unavailable;
    // An APK that cannot be verified is never handed to the installer.
    final digest =
        asset.sha256 ?? await fetchPublishedDigest(release, asset.name);
    if (!context.mounted) return UpdateCheckOutcome.updateAvailable;
    if (digest == null) {
      await _offerManualDownload(context, release, current, null);
      return UpdateCheckOutcome.updateAvailable;
    }

    final ok = await showUpdatePromptDialog(
      context,
      title: AppStrings.t(AppStringKeys.updateNewVersionFound),
      current: current,
      latest: release.version,
      confirmText: AppStrings.t(AppStringKeys.updateInstallAction),
      releaseText: AppStrings.t(AppStringKeys.updateOpenReleasePage),
      onReleasePage: _openReleasesPage,
    );
    if (!ok || !context.mounted) return UpdateCheckOutcome.updateAvailable;

    final result = await runAndroidUpdate(
      context,
      asset: asset,
      sha256Hex: digest,
      version: release.version,
    );
    if (result.kind == AndroidUpdateResultKind.failed && context.mounted) {
      // The verified download could not be produced (offline, truncated,
      // unreadable cache): the release page is the actionable fallback.
      await _offerManualDownload(context, release, current, null);
    }
    return UpdateCheckOutcome.updateAvailable;
  }

  /// Offers the desktop package for this architecture, installed in place.
  ///
  /// An install this app does not own — a distro package, Flatpak, Snap,
  /// or a directory it cannot write — is never swapped underneath its
  /// real updater. A check the user pressed says so and points at the releases
  /// page; the launch check stays quiet, because repeating a message nobody can
  /// act on from inside the app is just nagging.
  static Future<UpdateCheckOutcome> _offerDesktopPackage(
    BuildContext context,
    ReleaseInfo release,
    String current, {
    required bool unasked,
  }) async {
    final suffix = desktopPackageSuffix();
    final asset = suffix == null ? null : release.assetEndingWith(suffix);
    if (asset == null) return UpdateCheckOutcome.unavailable;

    final block = DesktopUpdater.inspectInstall();
    // Without a published digest there is nothing to verify the package
    // against, and an unverified archive must never replace the install.
    if (block != null || asset.sha256 == null) {
      if (unasked) return UpdateCheckOutcome.updateAvailable;
      await _offerManualDownload(context, release, current, block);
      return UpdateCheckOutcome.updateAvailable;
    }

    final ok = await showUpdatePromptDialog(
      context,
      title: AppStrings.t(AppStringKeys.updateNewVersionFound),
      current: current,
      latest: release.version,
      confirmText: AppStrings.t(AppStringKeys.updateInstallAction),
      releaseText: AppStrings.t(AppStringKeys.updateOpenReleasePage),
      onReleasePage: _openReleasesPage,
    );
    if (!ok || !context.mounted) return UpdateCheckOutcome.updateAvailable;

    final result = await runDesktopUpdate(
      context,
      asset: asset,
      version: release.version,
    );
    switch (result.kind) {
      case DesktopUpdateResultKind.cancelled:
        return UpdateCheckOutcome.updateAvailable;
      case DesktopUpdateResultKind.failed:
        if (context.mounted) {
          await _offerManualDownload(context, release, current, null);
        }
        return UpdateCheckOutcome.updateAvailable;
      case DesktopUpdateResultKind.ready:
        // Never returns: the process is replaced by the updated build.
        return _restartInto(result.update!);
    }
  }

  /// Hands the swap to the detached helper, drains TDLib, and leaves.
  ///
  /// Nothing after this runs: the helper is waiting on this process to exit
  /// before it can replace the directory the app is running from.
  static Future<Never> _restartInto(PreparedDesktopUpdate update) =>
      update.apply(drain: TdClient.shared.shutdown);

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
    if (ok) {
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
