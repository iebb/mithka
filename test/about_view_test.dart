//
//  about_view_test.dart
//
//  关于 draws the mark as ink, not as a square canvas: the painter hugs the
//  glyph, so the app name sits one gap token under the logo instead of under a
//  band of empty pixels.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/brand_mark.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/about_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:mithka/update/release_feed.dart';
import 'package:mithka/update/update_checker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_fixtures.dart';

void main() {
  setUpAll(() => L10nFixtures.load().install());

  Future<void> pumpAbout(
    WidgetTester tester,
    Brightness brightness, {
    TargetPlatform? platform,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(
            brightness: brightness,
            platform: platform,
            extensions: [
              brightness == Brightness.dark ? AppColors.dark : AppColors.light,
            ],
          ),
          home: const AboutView(showBackButton: false),
        ),
      ),
    );
    // A ThemeData change animates through AnimatedTheme; settle so the mark
    // reads the appearance it was pumped with.
    await tester.pumpAndSettle();
  }

  testWidgets('store builds only show the update controls when supported', (
    tester,
  ) async {
    await pumpAbout(tester, Brightness.light);
    final visible = UpdateChecker.supportsManualCheck
        ? findsOneWidget
        : findsNothing;
    expect(find.byKey(const ValueKey('about-update-channel')), visible);
    expect(
      find.text(AppStrings.t(AppStringKeys.aboutCheckForUpdates)),
      visible,
    );
  });

  test(
    'old prerelease selections survive until an explicit channel is saved',
    () async {
      for (final optedIn in [false, true]) {
        SharedPreferences.setMockInitialValues({
          UpdateChecker.includePrereleasesKey: optedIn,
        });
        final prefs = await SharedPreferences.getInstance();
        expect(
          UpdateChannel.read(prefs),
          optedIn ? UpdateChannel.nightly : UpdateChannel.stable,
        );
        await UpdateChecker.selectChannel(prefs, UpdateChannel.off);
        await prefs.reload();
        expect(UpdateChannel.read(prefs), UpdateChannel.off);
      }
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('About selects Stable, Nightly or Off on ${platform.name}', (
      tester,
    ) async {
      UpdateChecker.debugSelfDistributed = true;
      addTearDown(() => UpdateChecker.debugSelfDistributed = false);
      await pumpAbout(tester, Brightness.light, platform: platform);
      final row = find.byKey(const ValueKey('about-update-channel'));
      final check = find.text(AppStrings.t(AppStringKeys.aboutCheckForUpdates));
      if (const bool.fromEnvironment('GOOGLE_PLAY_BUILD')) {
        expect(row, findsNothing);
        expect(check, findsNothing);
        return;
      }
      expect(
        find.text(AppStrings.t(AppStringKeys.aboutUpdateStable)),
        findsOneWidget,
      );
      expect(
        tester.getRect(row).bottom,
        lessThanOrEqualTo(tester.getRect(check).top + 1),
      );
      final prefs = await SharedPreferences.getInstance();
      for (final channel in [
        UpdateChannel.nightly,
        UpdateChannel.off,
        UpdateChannel.stable,
      ]) {
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('update-channel-${channel.name}')),
        );
        await tester.pumpAndSettle();
        expect(prefs.getString(UpdateChannel.preferenceKey), channel.name);
        expect(
          check,
          channel == UpdateChannel.off ? findsNothing : findsOneWidget,
        );
        expect(row, findsOneWidget);
      }
    });
  }

  testWidgets(
    'Off skips launch and manual requests and aborts an active check',
    (tester) async {
      UpdateChecker.debugSelfDistributed = true;
      addTearDown(() => UpdateChecker.debugSelfDistributed = false);
      PackageInfo.setMockInitialValues(
        appName: 'Mithka',
        packageName: 'ad.neko.mithka',
        version: '1.17.7',
        buildNumber: '1',
        buildSignature: '',
      );
      await pumpAbout(tester, Brightness.light);
      final context = tester.element(find.byType(AboutView));
      final prefs = await SharedPreferences.getInstance();
      final client = _PendingFeed();
      var clients = 0;
      await HttpOverrides.runZoned(
        () async {
          await UpdateChecker.selectChannel(prefs, UpdateChannel.off);
          await UpdateChecker.maybePrompt(context);
          expect(
            await UpdateChecker.checkNow(context),
            UpdateCheckOutcome.unavailable,
          );
          expect(clients, 0);
          await UpdateChecker.selectChannel(prefs, UpdateChannel.stable);
          final check = UpdateChecker.checkNow(context);
          await tester.pump();
          if (const bool.fromEnvironment('GOOGLE_PLAY_BUILD')) {
            expect(clients, 0);
          } else {
            expect(clients, 1);
            expect(client.requested, Uri.parse(stableReleaseApiUrl));
            await UpdateChecker.selectChannel(prefs, UpdateChannel.off);
            expect(client.aborted, isTrue);
          }
          expect(await check, UpdateCheckOutcome.unavailable);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('update-prompt-cancel')),
            findsNothing,
          );
        },
        createHttpClient: (_) {
          clients++;
          return client;
        },
      );
    },
  );

  testWidgets('the app name sits one gap under the mark', (tester) async {
    await pumpAbout(tester, Brightness.light);

    final mark = find.byType(BrandMark);
    final name = find.text('Mithka');
    final gap = tester.getTopLeft(name).dy - tester.getBottomLeft(mark).dy;
    expect(gap, AppSpacing.md);
    expect(tester.getSize(mark).height, closeTo(84, 0.01));
  });

  testWidgets('the mark is the bundled penguin', (tester) async {
    await pumpAbout(tester, Brightness.light);
    expect(find.byType(BrandMark), findsOneWidget);
    final image = tester.widget<Image>(
      find.descendant(of: find.byType(BrandMark), matching: find.byType(Image)),
    );
    expect((image.image as AssetImage).assetName, 'assets/penguin.png');
  });

  testWidgets('rows name their destination without printing the address', (
    tester,
  ) async {
    await pumpAbout(tester, Brightness.light);
    // The trailing value slot used to repeat the raw URL on every row; the
    // row title is the destination, the address belongs in the tap.
    expect(find.textContaining('t.me/'), findsNothing);
    expect(find.textContaining('github.com/'), findsNothing);
    expect(find.text('GitHub'), findsOneWidget);
  });

  testWidgets('the button card sits one lane gap under the version line', (
    tester,
  ) async {
    await pumpAbout(tester, Brightness.light);
    final version = find.byKey(const ValueKey('about-version'));
    final card = find.byType(SettingsCard).first;
    final gap = tester.getTopLeft(card).dy - tester.getBottomLeft(version).dy;
    // The version text keeps a 4px touch pad, then the card follows at lg.
    expect(gap, AppSpacing.xs + AppSpacing.lg);
  });
}

class _PendingFeed implements HttpClient {
  final _pending = Completer<HttpClientRequest>();
  @override
  Duration? connectionTimeout;
  Uri? requested;
  bool aborted = false;

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    requested = url;
    return _pending.future;
  }

  @override
  void close({bool force = false}) {
    aborted = force;
    if (!_pending.isCompleted) {
      _pending.completeError(const SocketException('cancelled'));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
