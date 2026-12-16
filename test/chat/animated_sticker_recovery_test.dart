import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/stickers/animated_sticker_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_image_loader.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  testWidgets('TGS recovers when the same file gains a completed local path', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('mithka_tgs_test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final missing = File('${temp.path}/missing.tgs');
    final valid = File('${temp.path}/downloaded.tgs');
    valid.writeAsBytesSync(
      gzip.encode(
        utf8.encode(
          '{"v":"5.7.4","fr":30,"ip":0,"op":30,"w":64,"h":64,"layers":[]}',
        ),
      ),
    );
    const id = 9519;
    // The sticker finder can be pinned to a different account.
    final slot = TdClient.shared.activeSlot + 1;
    TdFileCenter.shared.rememberForTest(slot, id, missing.path);
    addTearDown(() => TdFileCenter.shared.forget(id, accountSlot: slot));
    var ready = 0;
    Widget sticker(String path) => AnimatedStickerView(
      file: TdFileRef(id: id, localPath: path),
      accountSlot: slot,
      animate: false,
      onReady: () => ready++,
    );

    await tester.pumpWidget(sticker(missing.path));
    await tester.pumpWidget(sticker(valid.path));
    for (var i = 0; i < 100 && ready == 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready, 1);
    expect(
      TdFileCenter.shared.cachedPath(TdFileRef(id: id), accountSlot: slot),
      valid.path,
    );
    expect(
      tester
          .state<AnimatedStickerViewState>(find.byType(AnimatedStickerView))
          .playback,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
