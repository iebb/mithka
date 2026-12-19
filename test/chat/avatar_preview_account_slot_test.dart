//
//  avatar_preview_account_slot_test.dart
//
//  File ids are per-account. A preview opened from one account must resolve its
//  photo from that account's slot, even while another slot is active.
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/avatar_preview_overlay.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:mithka/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (_) async => {'@type': 'ok'},
        send: (_) async {},
        updates: const Stream<Map<String, dynamic>>.empty(),
      ),
    );
  });

  tearDownAll(TdClient.shared.closeProxy);

  testWidgets(
    'the preview resolves its photo from the originating account slot',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('mithka-avatar-slot');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bytes = File('assets/app_icon.png').readAsBytesSync();
      final slot0File = File('${dir.path}/slot0.png')..writeAsBytesSync(bytes);
      final slot1File = File('${dir.path}/slot1.png')..writeAsBytesSync(bytes);
      const fileId = 771001;
      TdFileCenter.shared.rememberForTest(0, fileId, slot0File.path);
      TdFileCenter.shared.rememberForTest(1, fileId, slot1File.path);
      addTearDown(() {
        TdFileCenter.shared.forget(fileId, accountSlot: 0);
        TdFileCenter.shared.forget(fileId, accountSlot: 1);
      });
      TdClient.shared.debugSetActiveAccountForTesting(1, 0);
      addTearDown(() => TdClient.shared.debugSetActiveAccountForTesting(0, 0));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  unawaited(
                    showAvatarPreviewOverlay(
                      context,
                      data: AvatarPreviewData(
                        title: 'Ann',
                        photo: TdFileRef(id: fileId),
                        accountSlot: 0,
                        actions: [
                          AvatarPreviewMenuAction(
                            id: 'profile',
                            label: 'Open profile',
                            icon: HeroAppIcons.circleUser,
                            onSelected: () {},
                          ),
                        ],
                      ),
                    ),
                  );
                },
                child: const Text('open preview'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open preview'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      final image = tester.widget<Image>(
        find.descendant(
          of: find.byKey(const ValueKey('avatarPreviewAvatar')),
          matching: find.byType(Image),
        ),
      );
      final provider = image.image;
      final inner = provider is ResizeImage ? provider.imageProvider : provider;
      expect(inner, isA<FileImage>());
      expect(
        (inner as FileImage).file.path,
        slot0File.path,
        reason: 'slot 0 owns this photo even while slot 1 is active',
      );

      // Switching TO the owning account keeps the preview mounted: the
      // dismiss comparison is against the pinned owner, not the slot that
      // happened to be active when the preview opened.
      TdClient.shared.debugSetActiveAccountForTesting(0, 0);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('avatarPreviewOverlay')),
        findsOneWidget,
        reason: 'switching to the owner slot must not dismiss the preview',
      );

      // Switching AWAY from the owner dismisses the preview instead of
      // leaving it actionable against another account.
      TdClient.shared.debugSetActiveAccountForTesting(1, 0);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatarPreviewOverlay')), findsNothing);
    },
  );
}
