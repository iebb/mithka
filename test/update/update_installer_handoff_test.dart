//
//  update_installer_handoff_test.dart
//
//  Handing the verified package to the system installer only launches
//  PackageInstaller: the app must stay alive so its FileProvider keeps serving
//  the APK content URI. These tests pin that immediate, non-exiting handoff —
//  and that a refused handoff likewise leaves the app running.
//

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/file_opener.dart';
import 'package:mithka/update/android_apk_installer.dart';

void main() {
  const appIconChannel = MethodChannel('mithka/app_icon');
  final quitCalls = <MethodCall>[];

  setUp(() {
    quitCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appIconChannel, (call) async {
          if (call.method == 'quit') quitCalls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appIconChannel, null);
  });

  testWidgets(
    'the handoff returns as soon as the opener accepts and leaves the process running',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (builderContext) {
            context = builderContext;
            return const SizedBox.shrink();
          },
        ),
      );
      String? openedPath;
      String? openedMime;

      final future = handOffUpdateToInstaller(
        context,
        '/cache/mithka-update-app.apk',
        open: (context, path, {mimeType}) async {
          openedPath = path;
          openedMime = mimeType;
          return true;
        },
      );
      bool? completed;
      unawaited(
        future.then((value) {
          completed = value;
        }),
      );
      await tester.pump();
      await tester.pump();

      expect(openedPath, '/cache/mithka-update-app.apk');
      expect(openedMime, apkMime);
      expect(
        completed,
        isTrue,
        reason:
            'the handoff must resolve immediately after startActivity dispatches — '
            'no 600 ms exit timer',
      );

      await tester.pump(const Duration(seconds: 5));
      expect(
        quitCalls,
        isEmpty,
        reason: 'the app process must never quit here',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a refused handoff leaves the app running', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (builderContext) {
          context = builderContext;
          return const SizedBox.shrink();
        },
      ),
    );
    String? attemptedPath;
    final handedOff = await handOffUpdateToInstaller(
      context,
      '/cache/mithka-update-app.apk',
      open: (context, path, {mimeType}) async {
        attemptedPath = path;
        return false;
      },
    );

    expect(attemptedPath, '/cache/mithka-update-app.apk');
    expect(handedOff, isFalse);
    expect(
      quitCalls,
      isEmpty,
      reason: 'the app is where the update is retried from',
    );
  });
}
