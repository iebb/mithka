import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cineplay/cineplay.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/video_poster_fallback.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  testWidgets('only completed local videos supply frames to their own row', (
    tester,
  ) async {
    final updates = StreamController<Map<String, dynamic>>.broadcast();
    final queries = <(String, int)>[];
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 2,
        query: (_) async => throw StateError('unscoped request'),
        queryForSlot: (request, slot) async {
          queries.add((request['@type'] as String, slot));
          return {
            '@type': 'file',
            'id': 51,
            'local': {
              'path': '/partial.mp4',
              'is_downloading_completed': false,
            },
          };
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
    final requests = <String>[];
    final delayed = Completer<Uint8List?>();
    final previous = CineplayThumbnail.platformProvider;
    final mini = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
    );
    final frame = Uint8List.fromList(mini);
    CineplayThumbnail.platformProvider = (request) async {
      requests.add(request.source.location);
      return requests.length == 1 ? delayed.future : frame;
    };
    addTearDown(() async {
      CineplayThumbnail.platformProvider = previous;
      await TdClient.shared.closeProxy();
      await updates.close();
    });

    Future<void> show(int slot, {String? path}) async {
      await tester.pumpWidget(
        VideoPosterFallback(
          file: TdFileRef(id: 51, localPath: path, miniThumb: mini),
          accountSlot: slot,
        ),
      );
      await tester.pump();
    }

    Uint8List painted() =>
        (tester.widget<Image>(find.byType(Image)).image as MemoryImage).bytes;

    await show(2);
    expect(queries, [('getFile', 2)]);
    expect(requests, isEmpty);
    expect(painted(), same(mini));
    updates.add({
      '@type': 'updateFile',
      'file': {
        '@type': 'file',
        'id': 51,
        'local': {'is_downloading_completed': true, 'path': '/first.mp4'},
      },
    });
    await tester.pump();
    expect(requests, ['/first.mp4']);
    await show(3, path: '/second.mp4');
    expect(requests, ['/first.mp4', '/second.mp4']);
    expect(painted(), same(frame));
    delayed.complete(mini);
    await tester.pump();
    expect(painted(), same(frame));
    expect(queries, [('getFile', 2)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
