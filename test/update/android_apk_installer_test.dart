//
//  android_apk_installer_test.dart
//
//  The in-app Android update: a release APK is streamed into the app's cache,
//  verified against the published SHA-256, and only then renamed into the file
//  the package installer receives. A truncated or tampered download leaves no
//  .apk behind, and backing out mid-stream deletes the partial file.
//

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/update/android_apk_installer.dart';
import 'package:mithka/update/release_feed.dart';

void main() {
  late Directory scratch;
  late HttpServer server;
  late List<int> payload;

  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('apk_installer_test');
    payload = List<int>.generate(256 * 1024, (i) => i % 251);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(() async {
      await for (final request in server) {
        if (request.uri.path == '/release.apk') {
          request.response.headers.contentLength = payload.length;
          // Two chunks so the progress callback is exercised twice.
          final half = payload.length ~/ 2;
          request.response.add(payload.sublist(0, half));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
          request.response.add(payload.sublist(half));
        } else if (request.uri.path == '/short.apk') {
          // No declared length: the body simply ends early, which is what a
          // dropped connection delivers to the client.
          request.response.add(payload.sublist(0, 1000));
        } else if (request.uri.path == '/SHA256SUMS') {
          final digest = sha256.convert(payload);
          request.response.write(
            '${'0' * 64}  other.apk\n$digest  app-arm64-v8a-release.apk\n',
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      }
    }());
  });

  tearDown(() async {
    await server.close(force: true);
    scratch.deleteSync(recursive: true);
  });

  ReleaseAsset asset(
    String path, {
    String name = 'app-arm64-v8a-release.apk',
  }) => ReleaseAsset(
    name: name,
    url: 'http://${server.address.host}:${server.port}$path',
    size: payload.length,
    sha256: null,
  );

  test(
    'streams the APK, reports progress and keeps the verified file',
    () async {
      final progress = <int>[];
      final file = await downloadReleaseApk(
        asset: asset('/release.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        onProgress: (received, total) {
          expect(total, payload.length);
          progress.add(received);
        },
      );

      expect(file.path, endsWith('app-arm64-v8a-release.apk'));
      expect(await file.readAsBytes(), payload);
      expect(progress, isNotEmpty);
      expect(progress.last, payload.length);
      expect(
        await File('${file.path}.part').exists(),
        isFalse,
        reason: 'the partial file is renamed, never left behind',
      );
    },
  );

  test(
    'a digest mismatch deletes the download instead of installing it',
    () async {
      await expectLater(
        downloadReleaseApk(
          asset: asset('/release.apk'),
          sha256Hex: 'f' * 64,
          destination: scratch,
        ),
        throwsA(isA<AndroidUpdateException>()),
      );
      expect(
        scratch.listSync().whereType<File>().where(
          (f) => f.path.contains('mithka-update-'),
        ),
        isEmpty,
      );
    },
  );

  test('cancelling mid-download removes the partial file', () async {
    final cancellation = AndroidUpdateCancellation();
    await expectLater(
      downloadReleaseApk(
        asset: asset('/release.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        cancellation: cancellation,
        onProgress: (received, total) => cancellation.cancel(),
      ),
      throwsA(isA<AndroidUpdateCancellationException>()),
    );
    expect(
      scratch.listSync().whereType<File>().where(
        (f) => f.path.contains('mithka-update-'),
      ),
      isEmpty,
    );
  });

  test('a truncated body fails the download and leaves no APK', () async {
    await expectLater(
      downloadReleaseApk(
        asset: asset('/short.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
      ),
      throwsA(anyOf(isA<AndroidUpdateException>(), isA<HttpException>())),
    );
    expect(
      scratch.listSync().whereType<File>().where(
        (f) => f.path.contains('mithka-update-'),
      ),
      isEmpty,
    );
  });

  test('SHA256SUMS resolves the asset by name', () {
    final body =
        '''
${'a' * 64}  app-armeabi-v7a-release.apk
${'b' * 64} *app-arm64-v8a-release.apk
''';
    expect(parseSha256Sums(body, 'app-arm64-v8a-release.apk'), 'b' * 64);
    expect(parseSha256Sums(body, 'missing.apk'), isNull);
    expect(parseSha256Sums('garbage', 'app-arm64-v8a-release.apk'), isNull);
  });
}
