// The profile playlist hands the shared player a queue of id-0 messages with
// distinct file ids. When a track finishes the player must walk to the next
// track in order — the pinned profile player reflects controller.current, so
// auto-advance is what keeps it showing the right track.
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/music_player_controller.dart';
import 'package:mithka/chat/media/voice_audio.dart';
import 'package:mithka/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ChatMessage profileTrack(int fileId) => ChatMessage(
    id: 0, // every profile music message carries id 0
    isOutgoing: false,
    text: '',
    date: 0,
    chatId: 9,
    music: MessageMusic(
      title: 'Track $fileId',
      performer: 'Artist',
      duration: 60,
      file: TdFileRef(id: fileId),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('a profile queue auto-advances in order as tracks finish', () async {
    final voice = _PlayingVoicePlayer();
    final player = MusicPlayerController.forTest(player: voice);
    addTearDown(player.dispose);

    final a = profileTrack(101);
    final b = profileTrack(102);
    final c = profileTrack(103);
    player.play(a, visibleQueue: [a, b, c], toggleIfActive: false);
    await settle();

    expect(player.current?.music?.file?.id, 101);
    expect(player.upcomingTrack()?.music?.file?.id, 102);

    // The native player reports the first track finished.
    voice.onFinished?.call(101);
    await settle();
    expect(player.current?.music?.file?.id, 102);
    expect(player.upcomingTrack()?.music?.file?.id, 103);

    voice.onFinished?.call(102);
    await settle();
    expect(player.current?.music?.file?.id, 103);
    // The last track has no successor in sequence mode.
    expect(player.upcomingTrack(), isNull);
  });

  test('a single-track profile queue does not advance past itself', () async {
    final voice = _PlayingVoicePlayer();
    final player = MusicPlayerController.forTest(player: voice);
    addTearDown(player.dispose);

    final only = profileTrack(201);
    player.play(only, visibleQueue: [only], toggleIfActive: false);
    await settle();
    expect(player.current?.music?.file?.id, 201);
    expect(player.upcomingTrack(), isNull);
  });
}

/// A [VoicePlayer] that starts every track successfully so completion can be
/// delivered through the production [VoicePlayer.onFinished] path.
class _PlayingVoicePlayer extends VoicePlayer {
  int? _activeFile;
  bool _paused = false;

  @override
  bool isActive(TdFileRef? file) => file != null && _activeFile == file.id;

  @override
  bool get isPaused => _paused;

  @override
  Future<void> toggleAudio(TdFileRef? file) async {
    _activeFile = file?.id;
    _paused = false;
    isPlaying = true;
    position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> resume() async {
    _paused = false;
    isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _paused = true;
    isPlaying = false;
    notifyListeners();
  }
}
