//
//  image_viewer_chrome_test.dart
//
//  The picture viewer behaves like the video player: one tap hides every
//  control and leaves only the picture, the next brings them back.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/full_image_viewer.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';

import '../support/l10n_fixtures.dart';

final _photo = TdFileRef(id: 41);

Future<void> _openViewer(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                PageRouteBuilder<void>(
                  opaque: false,
                  pageBuilder: (_, _, _) =>
                      FullImageViewer(items: [_photo, TdFileRef(id: 42)]),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  // The viewer asks TDLib for the files; let those futures settle so no
  // timer outlives the tree.
  await tester.pump(const Duration(seconds: 6));
  await tester.pump();
}

double _opacityOf(WidgetTester tester, Key key) {
  final opacity = find.ancestor(
    of: find.byKey(key),
    matching: find.byType(Opacity),
  );
  return tester.widget<Opacity>(opacity.first).opacity;
}

void main() {
  setUpAll(() => L10nFixtures.load().install());

  setUp(() {
    // A viewer page asks TDLib for every file it mounts; without a transport
    // those waits outlive the test. A short timeout keeps them bounded.
    TdFileCenter.pathWaitTimeout = const Duration(milliseconds: 1);
  });
  tearDown(() {
    TdFileCenter.pathWaitTimeout = const Duration(seconds: 180);
  });

  testWidgets('a tap hides the chrome, another brings it back', (tester) async {
    await _openViewer(tester);
    expect(_opacityOf(tester, const ValueKey('image-viewer-close')), 1);
    expect(find.byKey(const ValueKey('image-viewer-counter')), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byType(FullImageViewer)));
    await tester.pump();
    expect(_opacityOf(tester, const ValueKey('image-viewer-close')), 0);

    // Two taps inside the double-tap window would be a zoom; a reader who
    // wants the chrome back taps again after it.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.byType(FullImageViewer)));
    await tester.pump();
    expect(_opacityOf(tester, const ValueKey('image-viewer-close')), 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  });
}
