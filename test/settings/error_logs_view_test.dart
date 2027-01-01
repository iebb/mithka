import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/error_log_service.dart';
import 'package:mithka/app/telemetry_config.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/settings/about_view.dart';
import 'package:mithka/settings/error_logs_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

class _FakeErrorLogService extends ErrorLogService {
  _FakeErrorLogService({List<ErrorLogEntry> initial = const []})
    : items = List<ErrorLogEntry>.of(initial);

  List<ErrorLogEntry> items;
  int clearCalls = 0;
  int loadCalls = 0;
  Completer<void>? loadGate;
  bool throwOnLoad = false;

  @override
  Future<List<ErrorLogEntry>> loadEntries() async {
    loadCalls++;
    final gate = loadGate;
    if (gate != null) await gate.future;
    if (throwOnLoad) throw StateError('load failed');
    return List<ErrorLogEntry>.of(items);
  }

  @override
  Future<void> clear() async {
    clearCalls++;
    items = [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => L10nFixtures.load().install());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Mithka',
      packageName: 'ad.neko.mithka',
      version: '1.17.7',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  Future<void> pumpHost(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
  }) async {
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: [AppColors.light],
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> dismissToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  ErrorLogEntry entry({
    required String id,
    required String summary,
    required String details,
    required DateTime timestamp,
    String source = 'flutter',
    String reasonCode = 'flutter_error',
  }) => ErrorLogEntry(
    id: id,
    timestamp: timestamp,
    source: source,
    reasonCode: reasonCode,
    summary: summary,
    details: details,
    version: '1.18.0+9',
  );

  testWidgets(
    'About always shows Error logs row (Sentry off) and pushes page',
    (tester) async {
      expect(sentryEnabled, isFalse);
      final tempDir = Directory.systemTemp.createTempSync('about_error_logs_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      const logChannel = MethodChannel('mithka/error_logs');
      messenger.setMockMethodCallHandler(
        pathChannel,
        (call) async => tempDir.path,
      );
      messenger.setMockMethodCallHandler(logChannel, (call) async {
        if (call.method == 'readNativeLogs' || call.method == 'readExitLogs') {
          return <Object?>[];
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(pathChannel, null);
        messenger.setMockMethodCallHandler(logChannel, null);
      });

      await pumpHost(tester, const AboutView(showBackButton: false));
      final row = find.byKey(const ValueKey('about-error-logs'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.errorLogsTitle)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.errorLogsRowDetail)),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(ErrorLogsView), findsOneWidget);
      Navigator.of(tester.element(find.byType(ErrorLogsView))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ErrorLogsView), findsNothing);
    },
  );

  testWidgets(
    'renders newest-first, exit title localized, opens detail and copies',
    (tester) async {
      final now = DateTime.now();
      final newerExit = entry(
        id: 'exit-1',
        summary: 'native_crash',
        details: 'signal 11\ntombstone native backtrace #00 pc 0x123',
        timestamp: now,
        source: 'android_exit',
        reasonCode: 'native_crash',
      );
      final olderDart = entry(
        id: 'dart-1',
        summary: 'StateError: older boom',
        details: 'StateError: older boom\n#0 main (main.dart:1)',
        timestamp: now.subtract(const Duration(hours: 1)),
      );
      final fake = _FakeErrorLogService(initial: [newerExit, olderDart]);

      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add(
              (call.arguments as Map<Object?, Object?>)['text'] as String,
            );
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpHost(tester, ErrorLogsView(service: fake));
      expect(find.text('Native crash'), findsOneWidget);
      expect(find.text('StateError: older boom'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Native crash')).dy,
        lessThan(tester.getTopLeft(find.text('StateError: older boom')).dy),
      );

      await tapVisible(
        tester,
        find.byKey(const ValueKey('error-log-item-exit-1')),
      );
      expect(find.byType(ErrorLogDetailView), findsOneWidget);
      final selectable = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      expect(
        selectable.data,
        contains('tombstone native backtrace #00 pc 0x123'),
      );

      await tapVisible(
        tester,
        find.byKey(const ValueKey('error-log-detail-copy')),
      );
      expect(copied, isNotEmpty);
      expect(copied.last, fake.formatEntriesForExport([newerExit]));
      expect(
        find.text(AppStrings.t(AppStringKeys.profileDetailCopied)),
        findsOneWidget,
      );
      await dismissToasts(tester);

      Navigator.of(tester.element(find.byType(ErrorLogDetailView))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ErrorLogDetailView), findsNothing);

      // Copy-all on the list page works and shows the same confirmation toast.
      await tapVisible(
        tester,
        find.byKey(const ValueKey('error-logs-copy-all')),
      );
      expect(copied.last, fake.formatEntriesForExport([newerExit, olderDart]));
      await dismissToasts(tester);
    },
  );

  testWidgets('empty state disables clear, export, and copy-all', (
    tester,
  ) async {
    final fake = _FakeErrorLogService();
    var saves = 0;
    await pumpHost(
      tester,
      ErrorLogsView(
        service: fake,
        saveLogFile: (fileName, bytes) async {
          saves++;
          return '/tmp/out.log';
        },
      ),
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsEmpty)),
      findsOneWidget,
    );
    for (final key in [
      'error-logs-copy-all',
      'error-logs-export',
      'error-logs-clear',
    ]) {
      final row = tester.widget<SettingsRow>(find.byKey(ValueKey(key)));
      expect(row.enabled, isFalse);
      await tester.tap(find.byKey(ValueKey(key)), warnIfMissed: false);
    }
    await tester.pumpAndSettle();
    expect(fake.clearCalls, 0);
    expect(saves, 0);
    expect(find.byKey(const ValueKey('app-confirm-dialog')), findsNothing);
  });

  testWidgets(
    'load failure settles into empty state instead of endless spinner',
    (tester) async {
      final fake = _FakeErrorLogService()..throwOnLoad = true;
      await pumpHost(tester, ErrorLogsView(service: fake));
      expect(find.byKey(const ValueKey('error-logs-loading')), findsNothing);
      expect(
        find.text(AppStrings.t(AppStringKeys.errorLogsEmpty)),
        findsOneWidget,
      );
    },
  );

  testWidgets('clear flow confirms in dialog and empties list', (tester) async {
    final now = DateTime.now();
    final fake = _FakeErrorLogService(
      initial: [
        entry(
          id: 'a',
          summary: 'Failure A',
          details: 'details A',
          timestamp: now,
        ),
      ],
    );
    await pumpHost(tester, ErrorLogsView(service: fake));
    await tapVisible(tester, find.byKey(const ValueKey('error-logs-clear')));
    expect(find.byKey(const ValueKey('app-confirm-dialog')), findsOneWidget);
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsClearConfirmTitle)),
      findsOneWidget,
    );

    // Cancel first keeps logs intact.
    await tester.tap(find.byKey(const ValueKey('app-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(fake.clearCalls, 0);
    expect(find.text('Failure A'), findsOneWidget);

    await tapVisible(tester, find.byKey(const ValueKey('error-logs-clear')));
    await tester.tap(find.byKey(const ValueKey('app-confirm-accept')));
    await tester.pumpAndSettle();
    expect(fake.clearCalls, 1);
    expect(fake.items, isEmpty);
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsEmpty)),
      findsOneWidget,
    );
  });

  testWidgets('export passes bytes to seam and handles done/cancel/failure', (
    tester,
  ) async {
    final fake = _FakeErrorLogService(
      initial: [
        entry(
          id: 'x',
          summary: 'Export me summary',
          details: 'export stack trace',
          timestamp: DateTime.now(),
        ),
      ],
    );
    final names = <String>[];
    final payloads = <String>[];
    String? nextResult = '/tmp/fake.log';
    Object? nextError;
    await pumpHost(
      tester,
      ErrorLogsView(
        service: fake,
        saveLogFile: (fileName, bytes) async {
          names.add(fileName);
          payloads.add(utf8.decode(bytes));
          if (nextError != null) throw nextError;
          return nextResult;
        },
      ),
    );

    final exportFinder = find.byKey(const ValueKey('error-logs-export'));
    await tapVisible(tester, exportFinder);
    expect(names, hasLength(1));
    expect(names.single, startsWith('error-logs-'));
    expect(names.single, endsWith('.log'));
    expect(payloads.single, contains('Export me summary'));
    expect(payloads.single, contains('export stack trace'));
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsExportDone)),
      findsOneWidget,
    );
    await dismissToasts(tester);

    nextResult = null;
    await tapVisible(tester, exportFinder);
    expect(names, hasLength(2));
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsExportDone)),
      findsNothing,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsExportFailed)),
      findsNothing,
    );

    nextError = StateError('SAF failed');
    await tapVisible(tester, exportFinder);
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsExportFailed)),
      findsOneWidget,
    );
    await dismissToasts(tester);
  });

  testWidgets('detail export seam exports the single entry', (tester) async {
    final item = entry(
      id: 'd1',
      summary: 'Detail export summary',
      details: 'detail stack',
      timestamp: DateTime.now(),
    );
    final fake = _FakeErrorLogService(initial: [item]);
    final savedTexts = <String>[];
    await pumpHost(
      tester,
      ErrorLogsView(
        service: fake,
        saveLogFile: (fileName, bytes) async {
          savedTexts.add(utf8.decode(bytes));
          return '/tmp/detail.log';
        },
      ),
    );
    await tapVisible(tester, find.byKey(const ValueKey('error-log-item-d1')));
    await tapVisible(
      tester,
      find.byKey(const ValueKey('error-log-detail-export')),
    );
    expect(savedTexts, [
      fake.formatEntriesForExport([item]),
    ]);
    expect(
      find.text(AppStrings.t(AppStringKeys.errorLogsExportDone)),
      findsOneWidget,
    );
    await dismissToasts(tester);
  });
}
