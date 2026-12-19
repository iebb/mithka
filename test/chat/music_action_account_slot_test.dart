// Profile-music writes use the message's file id, which belongs to the account
// the chat was opened under; the request must stay pinned to that slot even
// after the active account switches.
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/chat_view.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'adding a track to profile music is pinned to the chat account',
    () async {
      final routed = <(int, Map<String, dynamic>)>[];
      TdClient.shared.configureProxy(
        TdClientProxyTransport(
          accountSlot: 0,
          query: (request) async => {'@type': 'ok'},
          queryForSlot: (request, slot) async {
            routed.add((slot, request));
            return {'@type': 'ok'};
          },
          send: (_) async {},
          updates: const Stream.empty(),
        ),
      );
      addTearDown(TdClient.shared.closeProxy);
      TdClient.shared.debugSetActiveAccountForTesting(1, 2);
      addTearDown(() => TdClient.shared.debugSetActiveAccountForTesting(0, 1));

      await addMusicTrackToProfileMusic(
        music: MessageMusic(
          title: 'Track',
          performer: 'Artist',
          file: TdFileRef(id: 9001),
          duration: 200,
        ),
        fileId: 9001,
        accountSlot: 0,
      );

      expect(routed, hasLength(1));
      expect(routed.single.$1, 0);
      expect(routed.single.$2['@type'], 'addProfileAudio');
    },
  );
}
