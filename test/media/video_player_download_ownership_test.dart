//
//  video_player_download_ownership_test.dart
//
//  Closing a player page may only cancel a download the page itself started.
//  The gallery builds neighbouring video pages just by showing the picture
//  beside them (allowImplicitScrolling), and a chat video may already be
//  downloading from a manual tap or auto-download — neither download belongs
//  to a page that never loaded, or to one that merely joined a transfer in
//  flight. These tests pin which closes cancel and which must not.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/video_player_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

/// Records every request and answers from a fixed file state.
class _RecordingQuery {
  final List<Map<String, dynamic>> requests = [];

  /// The file state every getFile/downloadFile answer carries.
  Map<String, dynamic> local = {
    '@type': 'localFile',
    'path': '',
    'download_offset': 0,
    'downloaded_prefix_size': 0,
    'downloaded_size': 0,
    'is_downloading_active': false,
    'is_downloading_completed': false,
  };

  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    requests.add(request);
    return {
      '@type': 'file',
      'id': request['file_id'] ?? 78,
      'size': 1024,
      'expected_size': 1024,
      'local': local,
    };
  }

  bool saw(String type) => requests.any((r) => r['@type'] == type);
}

Widget _host({required bool active, required _RecordingQuery query}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [AppLocalizations.delegate],
    supportedLocales: AppLocalizations.supportedLocales,
    home: VideoPlayerView(
      video: TdFileRef(id: 78, mimeType: 'video/mp4'),
      active: active,
      streamQuery: query.call,
    ),
  );
}

/// Lets real IO (the loopback stream server, the query futures) progress.
Future<void> _pumpReal(WidgetTester tester, {int rounds = 40}) async {
  for (var attempt = 0; attempt < rounds; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
}

void main() {
  setUpAll(() {
    L10nFixtures.load().install();
    SharedPreferences.setMockInitialValues(const {});
  });

  testWidgets('a page that never loaded cancels nothing on close', (
    tester,
  ) async {
    // The gallery's neighbour page: built by allowImplicitScrolling, never
    // active, never loaded. Its dispose used to cancelDownloadFile the video
    // the reader was downloading elsewhere.
    final query = _RecordingQuery();
    await tester.pumpWidget(_host(active: false, query: query));
    await tester.pump();
    expect(query.saw('downloadFile'), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpReal(tester, rounds: 10);
    expect(
      query.saw('cancelDownloadFile'),
      isFalse,
      reason: 'a page that never loaded has no download to cancel',
    );
  });

  testWidgets('a page that started its own download cancels it on close', (
    tester,
  ) async {
    final query = _RecordingQuery();
    await tester.pumpWidget(_host(active: true, query: query));
    // The load opens the loopback stream server, which asks TDLib for the
    // opening range — the page's own download.
    for (
      var attempt = 0;
      attempt < 60 && !query.saw('downloadFile');
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(query.saw('downloadFile'), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpReal(tester, rounds: 10);
    expect(
      query.saw('cancelDownloadFile'),
      isTrue,
      reason: 'the download this page started is its to cancel',
    );
  });

  testWidgets('a download already running elsewhere survives the close', (
    tester,
  ) async {
    // The reader tapped download in the chat (or auto-download is fetching
    // the clip); opening the player joins the transfer, it does not own it.
    final query = _RecordingQuery();
    query.local = {
      '@type': 'localFile',
      'path': '',
      'download_offset': 0,
      'downloaded_prefix_size': 0,
      'downloaded_size': 0,
      'is_downloading_active': true,
      'is_downloading_completed': false,
    };
    await tester.pumpWidget(_host(active: true, query: query));
    for (
      var attempt = 0;
      attempt < 60 && !query.saw('downloadFile');
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(query.saw('downloadFile'), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpReal(tester, rounds: 10);
    expect(
      query.saw('cancelDownloadFile'),
      isFalse,
      reason: 'closing the player must not cancel the reader\'s download',
    );
  });
}
