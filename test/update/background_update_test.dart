import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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
