//
//  update_installer_handoff_test.dart
//
//  Handing the verified package to the system installer is also where the app
//  ends: the OLD build's window is what makes the installer's 打开 flash, quit
//  and reopen. These tests pin when that exit happens — and that a refused
//  handoff leaves the app running.
//

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/file_opener.dart';
import 'package:mithka/update/android_apk_installer.dart';

void main() {
  testWidgets('the process ends only after the installer took the file', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (builderContext) {
          context = builderContext;
          return const SizedBox.shrink();
        },
      ),
    );
    var quit = 0;
    String? openedPath;
    String? openedMime;

    final handedOff = handOffUpdateToInstaller(
      context,
      '/cache/mithka-update-app.apk',
      open: (context, path, {mimeType}) async {
        openedPath = path;
        openedMime = mimeType;
        return true;
      },
      quit: () async {
        quit++;
        return true;
      },
    );
    await tester.pump();
    await tester.pump();

    expect(openedPath, '/cache/mithka-update-app.apk');
    expect(openedMime, apkMime);
    expect(
      quit,
      0,
      reason:
          'startActivity only dispatches the launch; killing the process in '
          'the same breath is how the installer never appears',
    );

    await tester.pump(updateInstallerHandoffGrace);
    await tester.pump();
    expect(await handedOff, isTrue);
    expect(quit, 1);
  });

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
    var quit = 0;
    final handedOff = await handOffUpdateToInstaller(
      context,
      '/cache/mithka-update-app.apk',
      open: (context, path, {mimeType}) async => false,
      quit: () async {
        quit++;
        return true;
      },
    );

    expect(handedOff, isFalse);
    expect(quit, 0, reason: 'the app is where the update is retried from');
  });
}
