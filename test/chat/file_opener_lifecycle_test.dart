import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/file_opener.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:open_filex/open_filex.dart';

class _Gate implements InstallPackagesGateway {
  _Gate({required this.status, this.permission});
  final Future<bool> status;
  final Future<bool>? permission;
  int checks = 0;
  int requests = 0;
  @override
  Future<bool> isGranted() {
    checks++;
    return status;
  }

  @override
  Future<bool> request() {
    requests++;
    return permission ?? Future.value(false);
  }
}

Widget _app(void Function(BuildContext) open) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: const [AppLocalizations.delegate],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(extensions: [AppColors.light]),
  home: Builder(
    builder: (context) => GestureDetector(
      key: const ValueKey('open'),
      onTap: () => open(context),
      child: const Text('open'),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final opened = <({String path, String? type})>[];
  setUp(() {
    opened.clear();
    downloadedFileOpen = (path, {type}) async {
      opened.add((path: path, type: type));
      return OpenResult();
    };
  });
  tearDown(() {
    installPackagesGateway = const SystemInstallPackagesGateway();
    downloadedFileOpen = OpenFilex.open;
  });

  testWidgets(
    'APK MIME gates an extensionless Android cache path',
    (tester) async {
      final gate = _Gate(status: Future.value(false));
      installPackagesGateway = gate;
      await tester.pumpWidget(
        _app((context) {
          unawaited(
            openDownloadedFile(context, '/tmp/cache/42', mimeType: apkMime),
          );
        }),
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pump();
      final prompted = find.text('Allow app installs?').evaluate().isNotEmpty;
      if (prompted) {
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      expect(prompted, isTrue);
      expect(gate.checks, 1);
      expect(opened, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'disposal during initial status check prevents opening',
    (tester) async {
      final status = Completer<bool>();
      installPackagesGateway = _Gate(status: status.future);
      Object? error;
      await tester.pumpWidget(
        _app((context) {
          unawaited(
            openDownloadedFile(context, '/tmp/cache/review.apk').catchError((
              Object e,
            ) {
              error = e;
              return false;
            }),
          );
        }),
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpWidget(const SizedBox());
      status.complete(true);
      await tester.pump();
      expect(error, isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'disposal while returning from settings prevents opening',
    (tester) async {
      final permission = Completer<bool>();
      final gate = _Gate(
        status: Future.value(false),
        permission: permission.future,
      );
      installPackagesGateway = gate;
      await tester.pumpWidget(
        _app((context) {
          unawaited(openDownloadedFile(context, '/tmp/cache/review.apk'));
        }),
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pump();
      await tester.tap(find.text('Open Settings'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      permission.complete(true);
      await tester.pump(const Duration(milliseconds: 500));
      expect(gate.requests, 1);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('an xml file reaches the OS with its MIME and a chooser', (
    tester,
  ) async {
    // text/xml has no guaranteed handler; the native side opens the system's
    // "open with" sheet instead of letting the tap die. That is a visible
    // result, so the generic "no app" toast must not follow it.
    final calls = <MethodCall>[];
    const channel = MethodChannel('mithka/open_file');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return 'chooser';
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.pumpWidget(
      _app((context) {
        unawaited(
          openDownloadedFile(context, '/data/user/0/app/files/report.xml'),
        );
      }),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'open');
    expect((calls.single.arguments as Map)['type'], 'text/xml');
    expect(opened, isEmpty, reason: 'the native handoff already ran');
  });

  testWidgets('a missing file reports and never reaches the plugin', (
    tester,
  ) async {
    const channel = MethodChannel('mithka/open_file');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => 'missing');
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.pumpWidget(
      _app((context) {
        unawaited(openDownloadedFile(context, '/nope/file.xml'));
      }),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    // Drain the toast's own timer so the test ends clean.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an .apk declared as octet-stream still opens the installer', (
    tester,
  ) async {
    // Real senders hand an APK over with a generic MIME; trusting it left the
    // tap at a viewer that never launches the package installer.
    const channel = MethodChannel('mithka/open_file');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => 'unsupported');
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    installPackagesGateway = _Gate(status: Future.value(true));
    await tester.pumpWidget(
      _app((context) {
        unawaited(
          openDownloadedFile(
            context,
            '/data/user/0/app/cache/review.apk',
            mimeType: 'application/octet-stream',
          ),
        );
      }),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();

    expect(opened, hasLength(1));
    expect(opened.single.type, apkMime);
  });

  testWidgets('a grant that settles late still opens the installer', (
    tester,
  ) async {
    const channel = MethodChannel('mithka/open_file');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => 'unsupported');
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final gate = _LateGrantGate();
    installPackagesGateway = gate;
    await tester.pumpWidget(
      _app((context) {
        unawaited(openDownloadedFile(context, '/tmp/cache/review.apk'));
      }),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pump();
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    // The request future resolved false before the settings activity's result
    // was readable; the short re-read is what finds the grant.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 500));

    expect(gate.requests, 1);
    expect(opened, hasLength(1));
    expect(opened.single.type, apkMime);
  });

  testWidgets('an .apk whose permission stays denied never opens', (
    tester,
  ) async {
    final gate = _Gate(status: Future.value(false));
    installPackagesGateway = gate;
    await tester.pumpWidget(
      _app((context) {
        unawaited(openDownloadedFile(context, '/tmp/cache/review.apk'));
      }),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pump();
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(gate.requests, 1);
    expect(opened, isEmpty);
  });
}

/// Reports the grant only after the request future has already returned
/// false, the way some ROMs deliver the settings result late.
class _LateGrantGate implements InstallPackagesGateway {
  bool granted = false;
  int checks = 0;
  int requests = 0;

  @override
  Future<bool> isGranted() async {
    checks++;
    return granted;
  }

  @override
  Future<bool> request() async {
    requests++;
    granted = true;
    return false;
  }
}
