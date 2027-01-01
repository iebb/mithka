import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/app_version.dart';
import 'package:mithka/app/error_log_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _GatedWatermarkPrefsStore extends InMemorySharedPreferencesStore {
  _GatedWatermarkPrefsStore() : super.empty();

  final Completer<void> setIntStarted = Completer<void>();
  final Completer<void> releaseSetInt = Completer<void>();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key.endsWith(ErrorLogService.clearedAtPreferenceKey)) {
      if (!setIntStarted.isCompleted) setIntStarted.complete();
      await releaseSetInt.future;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('mithka/error_logs');
  const version = AppVersion(
    version: '1.18.0',
    buildNumber: '9',
    commit: 'abc1234',
  );

  late Directory tempDir;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockChannel(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  ErrorLogService makeService({
    MethodChannel? serviceChannel,
    Future<Directory> Function()? directoryProvider,
    bool Function()? isAndroidPlatform,
    int maxEntries = 200,
    int maxDetailChars = 32768,
    int maxSummaryChars = 300,
    Future<SharedPreferences> Function()? preferencesLoader,
    Future<AppVersion> Function()? versionLoader,
    DateTime Function()? now,
  }) {
    return ErrorLogService(
      channel: serviceChannel ?? channel,
      directoryProvider: directoryProvider ?? () async => tempDir,
      preferencesLoader: preferencesLoader,
      versionLoader: versionLoader ?? () async => version,
      isAndroidPlatform: isAndroidPlatform ?? () => false,
      now: now,
      maxEntries: maxEntries,
      maxDetailChars: maxDetailChars,
      maxSummaryChars: maxSummaryChars,
    );
  }

  File dartFile() => File('${tempDir.path}/error_logs/dart_errors.jsonl');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('error_log_service_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('ErrorLogEntry json round-trip and malformed fields never throw', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1730000000123);
    final entry = ErrorLogEntry(
      id: 'e1',
      timestamp: now,
      source: 'flutter',
      reasonCode: 'flutter_error',
      summary: 'summary',
      details: 'details',
      version: '1.2.3',
    );
    final decoded = ErrorLogEntry.fromJson(entry.toJson());
    expect(decoded.id, entry.id);
    expect(decoded.timestamp, now);
    expect(decoded.source, entry.source);
    expect(decoded.reasonCode, entry.reasonCode);
    expect(decoded.summary, entry.summary);
    expect(decoded.details, entry.details);
    expect(decoded.version, entry.version);

    expect(() => ErrorLogEntry.fromJson(const {}), returnsNormally);
    final malformed = ErrorLogEntry.fromJson(const {
      'id': 42,
      'timestamp': 'not-a-date',
      'source': 7,
      'reasonCode': null,
      'summary': 1.5,
      'details': true,
      'version': null,
    });
    expect(malformed.id, isEmpty);
    expect(malformed.summary, isEmpty);
    expect(malformed.timestamp.millisecondsSinceEpoch, 0);
    expect(malformed.reasonCode, isNotEmpty);
  });

  test(
    'records Flutter and platform errors synchronously, persists across instances, sorts newest first',
    () async {
      final service = makeService();
      await service.initialize();
      service.recordFlutterError(
        FlutterErrorDetails(
          exception: StateError('boom'),
          context: ErrorDescription('during a test'),
          stack: StackTrace.fromString('frameA\nframeB'),
        ),
      );
      service.recordPlatformError(
        Exception('platform exploded'),
        StackTrace.fromString('platformFrame1'),
      );

      final entries = await service.loadEntries();
      expect(entries, hasLength(2));
      expect(entries.first.source, 'platform');
      expect(entries.first.summary, contains('platform exploded'));
      expect(entries.first.details, contains('platformFrame1'));
      expect(entries.first.reasonCode, 'uncaught');
      expect(entries.first.version, '1.18.0+9+abc1234');

      expect(entries.last.source, 'flutter');
      expect(entries.last.reasonCode, 'flutter_error');
      expect(entries.last.summary, contains('boom'));
      expect(entries.last.details, contains('during a test'));
      expect(entries.last.details, contains('frameA\nframeB'));

      final restarted = makeService();
      final loadedAgain = await restarted.loadEntries();
      expect(loadedAgain.map((e) => e.id), entries.map((e) => e.id));
    },
  );

  test('pre-initialize records buffer and flush on initialize', () async {
    final service = makeService();
    service.recordPlatformError(
      Exception('early error'),
      StackTrace.fromString('earlyFrame'),
    );
    expect(dartFile().existsSync(), isFalse);
    await service.initialize();
    final entries = await service.loadEntries();
    expect(entries, hasLength(1));
    expect(entries.single.summary, contains('early error'));
    expect(dartFile().existsSync(), isTrue);
  });

  test('loadEntries tolerates truncated tail and garbage lines', () async {
    final service = makeService();
    for (var i = 0; i < 3; i++) {
      service.recordPlatformError(Exception('ok-$i'), StackTrace.empty);
    }
    await service.initialize();
    final file = dartFile();
    file.writeAsStringSync(
      '{"id":"truncated","timestamp":12345,"summ\nnot json at all\n[1,2,3]\n',
      mode: FileMode.append,
      flush: true,
    );

    final entries = await service.loadEntries();
    expect(entries, hasLength(3));
    expect(entries.every((e) => e.summary.contains('ok-')), isTrue);
  });

  test(
    'maxEntries compacts on-disk file and slices newest, maxDetailChars caps',
    () async {
      final service = makeService(maxEntries: 5, maxDetailChars: 512);
      final hugeStack = List.generate(20000, (i) => 'frame $i').join('\n');
      service.recordPlatformError(
        Exception('huge'),
        StackTrace.fromString(hugeStack),
      );
      for (var i = 0; i < 20; i++) {
        service.recordPlatformError(Exception('error-$i'), StackTrace.empty);
      }

      final entries = await service.loadEntries();
      expect(entries, hasLength(5));
      expect(entries.map((e) => e.summary).join(' '), contains('error-19'));
      expect(
        entries.map((e) => e.summary).join(' '),
        isNot(contains('error-14')),
      );

      final diskLines = dartFile()
          .readAsLinesSync()
          .where((line) => line.trim().isNotEmpty)
          .toList();
      expect(diskLines.length, lessThanOrEqualTo(5));

      final cappedService = makeService(maxEntries: 10, maxDetailChars: 512);
      cappedService.recordPlatformError(
        Exception('cap'),
        StackTrace.fromString(hugeStack),
      );
      final capped = await cappedService.loadEntries();
      final cappedDetails = capped
          .firstWhere((e) => e.summary.contains('cap'))
          .details;
      expect(cappedDetails.length, lessThanOrEqualTo(512));
    },
  );

  test(
    'Android native uncaught and exit records merge, dedupe, and isolate channel errors',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      var readExitCalls = 0;
      var failExit = false;
      mockChannel((call) async {
        switch (call.method) {
          case 'readNativeLogs':
            return <Map<String, Object?>>[
              {
                'id': 'dup-id',
                'timestamp': now - 30000,
                'summary': 'IllegalStateException: jvm',
                'details': 'java stack trace',
                'source': 'android_uncaught',
              },
            ];
          case 'readExitLogs':
            readExitCalls++;
            if (failExit) {
              throw PlatformException(code: 'exit_unavailable');
            }
            return <Map<String, Object?>>[
              {
                'id': 'dup-id',
                'timestamp': now - 20000,
                'reason': 'anr',
                'description': 'should dedupe away',
                'trace': '',
              },
              {
                'id': 'android-exit-1-42',
                'timestamp': now - 10000,
                'reason': 'native_crash',
                'description': 'signal 11 SIGSEGV',
                'trace': 'tombstone native backtrace #00',
              },
              {
                'id': 'android-exit-2-43',
                'timestamp': now - 5000,
                'reason': 'anr',
                'description': 'main thread blocked',
                'trace': '',
              },
            ];
          default:
            return null;
        }
      });

      final service = makeService(isAndroidPlatform: () => true);
      service.recordPlatformError(Exception('dart side'), StackTrace.empty);
      final entries = await service.loadEntries();
      expect(entries, hasLength(4));
      expect(entries.where((e) => e.id == 'dup-id'), hasLength(1));
      final nativeExit = entries.firstWhere((e) => e.id == 'android-exit-1-42');
      expect(nativeExit.source, 'android_exit');
      expect(nativeExit.reasonCode, 'native_crash');
      expect(nativeExit.details, contains('signal 11 SIGSEGV'));
      expect(nativeExit.details, contains('tombstone native backtrace #00'));
      expect(nativeExit.version, '1.18.0+9+abc1234');
      final nativeUncaught = entries.firstWhere((e) => e.id == 'dup-id');
      expect(nativeUncaught.source, 'android_uncaught');
      expect(nativeUncaught.reasonCode, 'jvm_uncaught');

      failExit = true;
      final partial = await service.loadEntries();
      expect(partial.length, 2);
      expect(partial.any((e) => e.source == 'android_uncaught'), isTrue);
      expect(partial.any((e) => e.source == 'platform'), isTrue);
      expect(partial.any((e) => e.source == 'android_exit'), isFalse);

      readExitCalls = 0;
      var nativeCalls = 0;
      mockChannel((call) async {
        nativeCalls++;
        return const <Object?>[];
      });
      final iosLike = makeService(isAndroidPlatform: () => false);
      await iosLike.loadEntries();
      expect(nativeCalls, 0);
      expect(readExitCalls, 0);
    },
  );

  test(
    'clear removes local logs, calls native clear, and watermark hides OS history but not newer exits',
    () async {
      final clearedMethods = <String>[];
      final oldExitTs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      late List<Map<String, Object?>> exitItems;
      exitItems = [
        {
          'id': 'old-exit',
          'timestamp': oldExitTs,
          'reason': 'anr',
          'description': 'old ANR',
          'trace': '',
        },
      ];
      mockChannel((call) async {
        clearedMethods.add(call.method);
        if (call.method == 'readExitLogs') return exitItems;
        if (call.method == 'readNativeLogs') return const <Object?>[];
        return null;
      });

      final service = makeService(isAndroidPlatform: () => true);
      service.recordPlatformError(Exception('before clear'), StackTrace.empty);
      expect(await service.loadEntries(), hasLength(2));

      await service.clear();
      expect(dartFile().existsSync(), isFalse);
      expect(clearedMethods, contains('clearNativeLogs'));
      final prefs = await SharedPreferences.getInstance();
      final watermark = prefs.getInt('errorLogs.clearedAtMs.v1');
      expect(watermark, isNotNull);
      expect(await service.loadEntries(), isEmpty);

      exitItems = [
        ...exitItems,
        {
          'id': 'exact-watermark',
          'timestamp': watermark!,
          'reason': 'java_crash',
          'description': 'at watermark boundary',
          'trace': '',
        },
        {
          'id': 'new-exit',
          'timestamp': DateTime.now()
              .add(const Duration(seconds: 5))
              .millisecondsSinceEpoch,
          'reason': 'java_crash',
          'description': 'after clear',
          'trace': '',
        },
      ];
      final after = await service.loadEntries();
      expect(after.map((e) => e.id).toList(), ['new-exit']);

      // A fresh instance reads the persisted watermark from preferences.
      final fresh = makeService(isAndroidPlatform: () => true);
      final freshLoaded = await fresh.loadEntries();
      expect(freshLoaded.map((e) => e.id).toList(), ['new-exit']);
    },
  );

  test(
    'clear still succeeds when native channel is unimplemented and prefs fail',
    () async {
      final service = ErrorLogService(
        channel: const MethodChannel('mithka/error_logs_test_no_handler'),
        directoryProvider: () async => tempDir,
        preferencesLoader: () async => throw StateError('no prefs'),
        versionLoader: () async => throw StateError('no version'),
        isAndroidPlatform: () => true,
      );
      await service.initialize();
      service.recordPlatformError(
        Exception('kept in memory'),
        StackTrace.empty,
      );
      expect(await service.loadEntries(), hasLength(1));
      await service.clear();
      expect(await service.loadEntries(), isEmpty);
    },
  );

  test(
    'formatEntriesForExport contains timestamp, source, version, summary, details',
    () {
      final service = ErrorLogService();
      final ts = DateTime(2026, 1, 2, 3, 4, 5);
      final text = service.formatEntriesForExport([
        ErrorLogEntry(
          id: 'a',
          timestamp: ts,
          source: 'flutter',
          reasonCode: 'flutter_error',
          summary: 'Boom summary',
          details: 'Full details\nline two stack',
          version: '1.18.0+9',
        ),
        ErrorLogEntry(
          id: 'b',
          timestamp: ts,
          source: 'platform',
          reasonCode: 'uncaught',
          summary: 'Second summary',
          details: 'Other details',
          version: '',
        ),
      ]);
      expect(text, contains('2026-01-02 03:04:05'));
      expect(text, contains('source=flutter reason=flutter_error'));
      expect(text, contains('version=1.18.0+9'));
      expect(text, contains('summary=Boom summary'));
      expect(text, contains('Full details\nline two stack'));
      expect(
        text.indexOf('Boom summary'),
        lessThan(text.indexOf('Second summary')),
      );
      expect(text, contains('----------------------------------------'));
      expect(ErrorLogService.formatTimestamp(ts), '2026-01-02 03:04:05');
    },
  );

  test('main.dart error-handler wiring order and semantics stay intact', () {
    final source = File('lib/main.dart').readAsStringSync();
    expect(source, contains('unawaited(ErrorLogService.shared.initialize())'));
    final start = source.indexOf('void _runAppWithNonFatalGoogleFonts(');
    final end = source.indexOf('bool _isGoogleFontLoadFailureText(');
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final body = source.substring(start, end);

    final flutterFilter = body.indexOf(
      '_isGoogleFontLoadFailureText(details.exceptionAsString())',
    );
    final flutterRecord = body.indexOf('recordFlutterError(details)');
    final flutterChain = body.indexOf('previousFlutterOnError?.call(details)');
    expect(flutterFilter, greaterThanOrEqualTo(0));
    expect(flutterRecord, greaterThan(flutterFilter));
    expect(flutterChain, greaterThan(flutterRecord));

    final platformFilter = body.indexOf(
      '_isGoogleFontLoadFailureText(error.toString())',
    );
    final platformRecord = body.indexOf('recordPlatformError(error, stack)');
    final platformChain = body.indexOf(
      'return previousPlatformOnError?.call(error, stack) ?? false;',
    );
    expect(platformFilter, greaterThanOrEqualTo(0));
    expect(platformRecord, greaterThan(platformFilter));
    expect(platformChain, greaterThan(platformRecord));
    expect(source, isNot(contains('runZonedGuarded')));
  });

  test(
    'ErrorLogBridge and CachedEngine Kotlin contracts are wired before entrypoint',
    () {
      final bridge = File(
        'android/app/src/main/kotlin/ad/neko/mithka/ErrorLogBridge.kt',
      ).readAsStringSync();
      expect(bridge, contains('package ad.neko.mithka'));
      expect(bridge, contains('"mithka/error_logs"'));
      expect(bridge, contains('Thread.setDefaultUncaughtExceptionHandler'));
      expect(bridge, contains('.uncaughtException('));
      expect(bridge, contains('getHistoricalProcessExitReasons'));
      expect(bridge, contains('traceInputStream'));
      expect(bridge, contains('64 * 1024'));
      expect(bridge, contains('Process.killProcess(Process.myPid())'));
      for (final constant in [
        'ApplicationExitInfo.REASON_CRASH',
        'ApplicationExitInfo.REASON_CRASH_NATIVE',
        'ApplicationExitInfo.REASON_ANR',
        'ApplicationExitInfo.REASON_LOW_MEMORY',
      ]) {
        expect(bridge, contains(constant));
      }
      for (final code in [
        '"native_crash"',
        '"java_crash"',
        '"anr"',
        '"low_memory"',
      ]) {
        expect(bridge, contains(code));
      }

      final cached = File(
        'android/app/src/main/kotlin/ad/neko/mithka/CachedEngine.kt',
      ).readAsStringSync();
      final attachOffset = cached.indexOf('ErrorLogBridge.attach(');
      final entryOffset = cached.indexOf('executeDartEntrypoint(');
      expect(attachOffset, greaterThanOrEqualTo(0));
      expect(entryOffset, greaterThan(attachOffset));
      expect(
        cached.substring(attachOffset, entryOffset),
        contains('engine.dartExecutor.binaryMessenger'),
      );
    },
  );

  test(
    'errors recorded before and during pending clear setInt survive on disk and in loadEntries',
    () async {
      final store = _GatedWatermarkPrefsStore();
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      final service = makeService(
        preferencesLoader: SharedPreferences.getInstance,
      );
      await service.initialize();
      service.recordPlatformError(Exception('before-clear'), StackTrace.empty);
      expect(
        (await service.loadEntries()).map((e) => e.summary).join(' '),
        contains('before-clear'),
      );

      final clearFuture = service.clear();
      // Recorded synchronously in the microtask gap before _clearInternal runs.
      service.recordPlatformError(
        Exception('during-clear-microtask'),
        StackTrace.empty,
      );
      await store.setIntStarted.future;
      // Recorded while prefs.setInt is still pending and old file not yet deleted.
      service.recordPlatformError(
        Exception('during-clear-await'),
        StackTrace.empty,
      );
      store.releaseSetInt.complete();
      await clearFuture;

      final entries = await service.loadEntries();
      final summaries = entries.map((e) => e.summary).join('\n');
      expect(summaries, contains('during-clear-microtask'));
      expect(summaries, contains('during-clear-await'));
      expect(summaries, isNot(contains('before-clear')));

      final onDisk = dartFile().readAsStringSync();
      expect(onDisk, contains('during-clear-microtask'));
      expect(onDisk, contains('during-clear-await'));
      expect(onDisk, isNot(contains('before-clear')));
    },
  );

  test(
    'local entry recorded in the exact clear millisecond is not hidden by watermark',
    () async {
      final fixedNow = DateTime.fromMillisecondsSinceEpoch(1800000000123);
      final service = makeService(now: () => fixedNow);
      await service.initialize();
      service.recordPlatformError(
        Exception('local-before-clear'),
        StackTrace.empty,
      );

      await service.clear();
      service.recordPlatformError(
        Exception('local-at-clear-ms'),
        StackTrace.empty,
      );

      final entries = await service.loadEntries();
      expect(entries.map((e) => e.summary), [contains('local-at-clear-ms')]);
      expect(dartFile().readAsStringSync(), contains('local-at-clear-ms'));
    },
  );
}
