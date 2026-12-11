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
  late List<String?> ranges;
  late Map<String, int> hits;

  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('apk_installer_test');
    payload = List<int>.generate(256 * 1024, (i) => i % 251);
    ranges = <String?>[];
    hits = <String, int>{};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(() async {
      await for (final request in server) {
        hits.update(request.uri.path, (n) => n + 1, ifAbsent: () => 1);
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
        } else if (request.uri.path == '/resume.apk') {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          ranges.add(range);
          if (range == null) {
            // A dropped connection: half the bytes, then EOF. No declared
            // length, so the client only knows the body ended early.
            request.response.add(payload.sublist(0, payload.length ~/ 2));
          } else {
            final start = int.parse(
              RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!,
            );
            final rest = payload.sublist(start);
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.contentLength = rest.length;
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${payload.length - 1}/${payload.length}',
            );
            request.response.add(rest);
          }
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

  test('a truncated body retries, then fails and leaves no APK', () async {
    await expectLater(
      downloadReleaseApk(
        asset: asset('/short.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        retryDelay: (_) => Duration.zero,
        maxAttempts: 2,
      ),
      throwsA(isA<AndroidUpdateException>()),
    );
    expect(hits['/short.apk'], 2);
    expect(
      scratch.listSync().whereType<File>().where(
        (f) => f.path.contains('mithka-update-'),
      ),
      isEmpty,
    );
  });

  test(
    'a dropped connection resumes from the partial file with a Range request',
    () async {
      final file = await downloadReleaseApk(
        asset: asset('/resume.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        retryDelay: (_) => Duration.zero,
      );

      expect(await file.readAsBytes(), payload);
      expect(ranges, [
        null,
        'bytes=${payload.length ~/ 2}-',
      ], reason: 'the second attempt must continue, not restart');
    },
  );

  test('a missing asset is permanent and is not retried', () async {
    await expectLater(
      downloadReleaseApk(
        asset: asset('/missing.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        retryDelay: (_) => Duration.zero,
      ),
      throwsA(isA<AndroidUpdateException>()),
    );
    expect(hits['/missing.apk'], 1);
  });

  test('cancelling while a retry waits deletes the partial file', () async {
    final cancellation = AndroidUpdateCancellation();
    await expectLater(
      downloadReleaseApk(
        asset: asset('/short.apk'),
        sha256Hex: sha256.convert(payload).toString(),
        destination: scratch,
        cancellation: cancellation,
        retryDelay: (_) {
          cancellation.cancel();
          return const Duration(seconds: 30);
        },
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

  test('a check sweeps the previous build out of the cache', () async {
    final staleBuild = File(
      '${scratch.path}/mithka-update-app-arm64-v8a-release.apk',
    )..writeAsBytesSync(const [1, 2, 3]);
    final stalePart = File(
      '${scratch.path}/mithka-update-app-arm64-v8a-release.apk.part',
    )..writeAsBytesSync(const [4, 5]);
    // Anything the updater did not write must be left alone.
    final unrelated = File('${scratch.path}/downloaded-photo.jpg')
      ..writeAsBytesSync(const [6]);

    await pruneDownloadedUpdates(destination: scratch);

    expect(staleBuild.existsSync(), isFalse);
    expect(stalePart.existsSync(), isFalse);
    expect(unrelated.existsSync(), isTrue);
  });

  test('the file about to be downloaded survives its own prune', () async {
    final keep = File('${scratch.path}/mithka-update-app-arm64-v8a-release.apk')
      ..writeAsBytesSync(const [1, 2, 3]);
    final keepPart = File('${keep.path}.part')..writeAsBytesSync(const [4, 5]);
    final oldBuild = File(
      '${scratch.path}/mithka-update-app-armeabi-v7a-release.apk',
    )..writeAsBytesSync(const [7]);

    await pruneDownloadedUpdates(destination: scratch, keep: keep.path);

    expect(keep.existsSync(), isTrue);
    expect(keepPart.existsSync(), isTrue);
    expect(oldBuild.existsSync(), isFalse);
  });

  test('starting a download clears the previous package', () async {
    final previous = File(
      '${scratch.path}/mithka-update-app-armeabi-v7a-release.apk',
    )..writeAsBytesSync(const [7, 8, 9]);
    final file = await downloadReleaseApk(
      asset: asset('/release.apk'),
      sha256Hex: sha256.convert(payload).toString(),
      destination: scratch,
      retryDelay: (_) => Duration.zero,
    );
    expect(previous.existsSync(), isFalse);
    expect(await file.readAsBytes(), payload);
    final leftovers = scratch
        .listSync()
        .whereType<File>()
        .where((f) => f.path.contains('mithka-update-'))
        .toList();
    expect(leftovers, hasLength(1), reason: 'one installer at a time');
  });
}
