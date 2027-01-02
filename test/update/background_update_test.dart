import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/update/android_apk_installer.dart';
import 'package:mithka/update/background_update.dart';
import 'package:mithka/update/macos_zip_update.dart';
import 'package:mithka/update/release_feed.dart';
import 'package:mithka/update/update_checker.dart';

import '../support/l10n_fixtures.dart';

void main() {
  setUpAll(() => L10nFixtures.load().install());

  testWidgets(
    'ready prompt waits for verification and Later retains the download',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        WidgetsApp(
          navigatorKey: navigator,
          color: const Color(0xFF000000),
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => const SizedBox(),
          ),
        ),
      );
      final pending = Completer<StagedUpdate>();
      final root = navigator.currentState!.overlay!.context;
      var installs = 0;
      var discarded = 0;
      UpdateChecker.stageUpdate(
        root,
        '1.0.0',
        '1.0.1',
        () {},
        () => pending.future,
      );
      await tester.pump();
      final later = find.byKey(const ValueKey('update-prompt-cancel'));
      expect(later, findsNothing);
      pending.complete(
        StagedUpdate(
          install: (_) async {
            installs++;
          },
          discard: () async {
            discarded++;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(later, findsOneWidget);
      await tester.tap(later);
      await tester.pumpAndSettle();
      expect(installs, 0);
      expect(UpdateChecker.download.phase, UpdatePhase.ready);
      expect(discarded, 0);
      await UpdateChecker.channelChanged();
      expect(discarded, 1);
    },
  );

  testWidgets(
    'background preparation survives navigation and waits for one explicit restart',
    (tester) async {
      final update = BackgroundUpdate();
      final pending = Completer<StagedUpdate>();
      var starts = 0;
      var installs = 0;
      Future<void> start() => update.start(
        version: '2.0.0',
        cancel: () {},
        prepare: () {
          starts++;
          return pending.future;
        },
      );
      await tester.pumpWidget(const SizedBox(key: ValueKey('about')));
      final first = start();
      await start();
      update.progress(UpdatePhase.downloading, received: 12, total: 16);
      expect(update.percent, 75);
      await tester.pumpWidget(const SizedBox(key: ValueKey('chat')));
      final context = tester.element(find.byKey(const ValueKey('chat')));
      await update.install(context);
      expect(installs, 0);
      pending.complete(
        StagedUpdate(
          install: (_) async {
            installs++;
          },
          discard: () async {},
        ),
      );
      await first;
      expect(update.phase, UpdatePhase.ready);
      await start();
      expect(starts, 1);
      expect(installs, 0);
      await Future.wait([update.install(context), update.install(context)]);
      expect(installs, 1);
    },
  );

  testWidgets(
    'a completed install that returns while the app lives restores ready for a retry',
    (tester) async {
      final update = BackgroundUpdate();
      var installs = 0;
      var discarded = 0;
      final seenPhases = <UpdatePhase>[];
      await update.start(
        version: '2.0.0',
        cancel: () {},
        prepare: () async => StagedUpdate(
          install: (_) async {
            installs++;
            seenPhases.add(update.phase);
          },
          discard: () async {
            discarded++;
          },
        ),
      );
      expect(update.phase, UpdatePhase.ready);

      await tester.pumpWidget(
        const SizedBox(key: ValueKey('install-retry-host')),
      );
      final context = tester.element(
        find.byKey(const ValueKey('install-retry-host')),
      );

      await update.install(context);
      expect(installs, 1);
      expect(seenPhases, [UpdatePhase.installing]);
      expect(
        update.phase,
        UpdatePhase.ready,
        reason:
            'cancelling the system installer must allow tapping install again',
      );

      await update.install(context);
      expect(installs, 2);
      expect(discarded, 0);

      final failing = BackgroundUpdate();
      var failingDiscards = 0;
      await failing.start(
        version: '2.0.0',
        cancel: () {},
        prepare: () async => StagedUpdate(
          install: (_) async => throw StateError('launch failed'),
          discard: () async {
            failingDiscards++;
          },
        ),
      );
      await failing.install(context);
      expect(failing.phase, UpdatePhase.failed);
      expect(failingDiscards, 1);
    },
  );

  testWidgets(
    'a handed-off APK survives a channel-change cancel while the process lives',
    (tester) async {
      final scratch = Directory.systemTemp.createTempSync(
        'handed_off_apk_test',
      );
      addTearDown(() {
        if (scratch.existsSync()) scratch.deleteSync(recursive: true);
      });
      final handed = File('${scratch.path}/mithka-update-handed.apk')
        ..writeAsBytesSync(const [1, 2, 3]);
      final stale = File('${scratch.path}/mithka-update-stale.apk')
        ..writeAsBytesSync(const [4, 5, 6]);
      final unrelated = File('${scratch.path}/downloaded-note.txt')
        ..writeAsBytesSync(const [7]);

      await tester.pumpWidget(
        const SizedBox(key: ValueKey('handed-off-install-host')),
      );
      final context = tester.element(
        find.byKey(const ValueKey('handed-off-install-host')),
      );

      await tester.runAsync(() async {
        final download = UpdateChecker.download;
        await UpdateChecker.channelChanged();
        expect(download.phase, UpdatePhase.idle);

        final handedPaths = <String>[];
        await download.start(
          version: '2.0.0',
          cancel: () {},
          prepare: () async => StagedUpdate(
            install: (context) async {
              final ok = await handOffUpdateToInstaller(
                context,
                handed.path,
                open: (_, path, {mimeType}) async {
                  handedPaths.add(path);
                  return true;
                },
              );
              if (!ok) throw StateError('installer unavailable');
            },
            discard: () => pruneDownloadedUpdates(destination: scratch),
          ),
        );
        expect(download.phase, UpdatePhase.ready);

        await download.install(context);
        expect(handedPaths, [handed.path]);
        expect(download.phase, UpdatePhase.ready);

        // Tapping Install again while the system prompt is still open works.
        await download.install(context);
        expect(handedPaths, [handed.path, handed.path]);
        expect(download.phase, UpdatePhase.ready);

        // Changing the update channel cancels the logical ready state and
        // prunes staged files; the APK handed to PackageInstaller must stay.
        await UpdateChecker.channelChanged();
        expect(download.phase, UpdatePhase.idle);
        expect(
          handed.existsSync(),
          isTrue,
          reason:
              'the installer may still read the handed-off APK after cancel',
        );
        expect(stale.existsSync(), isFalse);
        expect(unrelated.existsSync(), isTrue);

        // A later check or fresh download's prune also keeps the handed-off
        // APK, while ordinary stale update files are still swept as before.
        final nextTarget = File('${scratch.path}/mithka-update-next.apk')
          ..writeAsBytesSync(const [8, 9]);
        final nextStale = File('${scratch.path}/mithka-update-next-old.apk')
          ..writeAsBytesSync(const [10]);
        await download.start(
          version: '3.0.0',
          cancel: () {},
          prepare: () async {
            await pruneDownloadedUpdates(
              destination: scratch,
              keep: nextTarget.path,
            );
            return StagedUpdate(
              install: (_) async {},
              discard: () => pruneDownloadedUpdates(destination: scratch),
            );
          },
        );
        expect(download.phase, UpdatePhase.ready);
        expect(handed.existsSync(), isTrue);
        expect(nextStale.existsSync(), isFalse);
        expect(nextTarget.existsSync(), isTrue);

        // Cancelling the later stage that was never handed off prunes it as
        // normal without deleting the earlier handed-off APK.
        await UpdateChecker.channelChanged();
        expect(download.phase, UpdatePhase.idle);
        expect(nextTarget.existsSync(), isFalse);
        expect(handed.existsSync(), isTrue);
        expect(unrelated.existsSync(), isTrue);
      });
    },
  );

  test(
    'a cancelled writer cannot race a second download or leave a ready package',
    () async {
      final update = BackgroundUpdate();
      final pending = Completer<StagedUpdate>();
      var cancels = 0;
      var discarded = 0;
      final result = update.start(
        version: '2',
        cancel: () => cancels++,
        prepare: () => pending.future,
      );
      await update.cancel();
      await update.cancel();
      expect(cancels, 1);
      expect(update.canStart, isFalse);
      pending.complete(
        StagedUpdate(
          install: (_) async => fail('cancelled'),
          discard: () async {
            discarded++;
          },
        ),
      );
      await result;
      expect(discarded, 1);
      expect(update.phase, UpdatePhase.idle);
      await update.start(
        version: '3',
        cancel: () {},
        prepare: () async => throw StateError('bad digest'),
      );
      expect(update.phase, UpdatePhase.failed);
      expect(update.canStart, isTrue);
      await update.start(
        version: '4',
        cancel: () {},
        prepare: () async => StagedUpdate(
          install: (_) async => fail('channel changed'),
          discard: () async {
            discarded++;
          },
        ),
      );
      await update.cancel();
      expect(discarded, 2);
      expect(update.canStart, isTrue);
    },
  );

  test(
    'macOS pairs the architecture, repository and exact release with its signed feed',
    () {
      const version = '1.17.3-nightly.20261222.abcdef1';
      const root =
          'https://github.com/$updateRepository/releases/download/v$version/';
      ReleaseAsset asset(String suffix, {String url = root}) {
        final name = 'mithka-1.17.3-nightly-20261222-abcdef1-macos-$suffix';
        return ReleaseAsset(
          name: name,
          url: '$url$name',
          size: 1024,
          sha256: '0' * 64,
        );
      }

      final feed = asset('arm64.xml');
      final zip = asset('arm64.zip');
      ReleaseAsset? match(ReleaseAsset file) => MacOSZipUpdate.matchingArchive(
        feed,
        ReleaseInfo(version: version, assets: [file]),
        'macos-arm64.xml',
      );
      expect(match(zip), same(zip));
      expect(match(asset('x64.zip')), isNull);
      expect(
        match(asset('arm64.zip', url: 'https://elsewhere.invalid/')),
        isNull,
      );
      expect(MacOSZipUpdate.feedSuffix(), isNull);
    },
  );
}
