// Behavioral safety tests for scripts/enable-ohos-plugins.sh (PR #272 review).
//
// The overlay helper must never discard unrelated work. These cases run the
// real script offline (no network, no `flutter pub get`) against a scratch
// copy of the repository's own pubspec files, covering the states the review
// enumerated: a dirty pubspec, repeated apply, revert without a backup, and
// apply/resolve/revert where the lockfile is rewritten in between.
//
// The merge itself is byte-checked against a hand-computed expectation, and
// every destructive refusal is asserted to leave both files untouched.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

class RunResult {
  final int code;
  final String out;
  final String err;
  RunResult({required this.code, required this.out, required this.err});
}

void main() {
  late Directory repo;
  late Directory scratch;
  late String script;
  final pristinePubspec = File('pubspec.yaml').readAsStringSync();
  final pristineLock = File('pubspec.lock').readAsStringSync();

  setUpAll(() {
    repo = Directory.current;
    script = '${repo.path}/scripts/enable-ohos-plugins.sh';
  });

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('ohos_overlay_test');
    for (final name in [
      'pubspec.yaml',
      'pubspec.lock',
      'pubspec_overrides.ohos.yaml',
    ]) {
      File('${repo.path}/$name').copySync('${scratch.path}/$name');
    }
    Directory('${scratch.path}/scripts').createSync();
    File(script).copySync('${scratch.path}/scripts/enable-ohos-plugins.sh');
  });

  tearDown(() => scratch.deleteSync(recursive: true));

  RunResult run(List<String> args) {
    final result = Process.runSync('bash', [
      'scripts/enable-ohos-plugins.sh',
      ...args,
    ], workingDirectory: scratch.path);
    return RunResult(
      code: result.exitCode,
      out: result.stdout.toString(),
      err: result.stderr.toString(),
    );
  }

  test('apply merges the overlay and keeps a pristine backup of both files', () {
    final r = run(['apply']);
    expect(r.code, 0, reason: 'clean apply must succeed\n${r.err}');
    expect(r.out, contains('merged 6 overrides and 3 dependencies'));

    final merged = File('${scratch.path}/pubspec.yaml').readAsStringSync();
    expect(merged, isNot(pristinePubspec));
    // Core and PiP share a pub.dev release. Only the two unpublished
    // backends must resolve to the same Git revision.
    final release = RegExp(
      r'^  cineplay: (\d+\.\d+\.\d+)$',
      multiLine: true,
    ).firstMatch(pristinePubspec)!.group(1)!;
    final revision = RegExp(
      r'ref: ([0-9a-f]{40})\s+path: packages/cineplay_codecs\s',
    ).firstMatch(pristinePubspec)!.group(1)!;
    String locked(String name) =>
        pristineLock.split('\n  $name:\n').last.split(RegExp(r'\n  \S')).first;

    for (final name in ['cineplay', 'cineplay_pip']) {
      final entry = locked(name);
      expect(entry, contains('source: hosted'));
      expect(entry, contains('name: $name\n'));
      expect(entry, contains('url: "https://pub.dev"'));
      expect(entry, contains('version: "$release"'));
      for (final spec in [pristinePubspec, merged]) {
        expect(spec, contains('  $name: $release\n'));
      }
    }
    for (final name in ['cineplay_linux', 'cineplay_codecs']) {
      final entry = locked(name);
      expect(entry, contains('source: git'));
      expect(entry, contains('path: "packages/$name"'));
      expect(entry, matches(RegExp('resolved-ref: "?$revision"?\\s')));
      for (final spec in [pristinePubspec, merged]) {
        expect(
          spec,
          contains('''
  $name:
    git:
      url: https://github.com/iebb/cineplay.git
      ref: $revision
      path: packages/$name
'''),
        );
      }
    }
    for (final spec in [pristinePubspec, merged]) {
      expect(spec, isNot(contains('fc_native_video_thumbnail')));
    }
    // Keep the Apple range-loader override alongside HarmonyOS dependencies.
    expect(
      merged,
      contains(
        'video_player_avfoundation:\n    path: third_party/video_player_avfoundation',
      ),
    );
    // The overlay's scalar overrides are appended under the block.
    expect(merged, contains('package_info_plus_ohos: 0.0.7'));
    expect(merged, contains('file_picker_ohos: 1.0.1'));
    expect(
      merged,
      contains('video_player_ohos: {path: .ohos-packages/video_player_ohos}'),
    );
    // The blocked ports also become direct dependencies; an override alone
    // never puts a package in the graph, so its native plugin would never
    // be registered.
    final deps = RegExp(
      r'^dependencies:\n((?:[ \t].*\n|\n)*)',
      multiLine: true,
    ).firstMatch(merged)!.group(1)!;
    for (final port in [
      'package_info_plus_ohos',
      'permission_handler_ohos',
      'file_picker_ohos',
    ]) {
      expect(deps, contains('  $port: any\n'), reason: port);
    }
    // Its Dart code does not compile against the current geolocator
    // platform interface, and the fork's registrant imports any resolved
    // implementation, so it must stay out of the overlay altogether.
    expect(deps, isNot(contains('geolocator_ohos')));
    expect(merged, isNot(contains('geolocator_ohos')));
    // Backups hold the exact pre-apply bytes, uncommitted edits included.
    expect(
      File('${scratch.path}/pubspec.yaml.ohos-backup').readAsStringSync(),
      pristinePubspec,
    );
    expect(
      File('${scratch.path}/pubspec.lock.ohos-backup').readAsStringSync(),
      pristineLock,
    );
  });

  test('a second apply refuses instead of overwriting the only backup', () {
    expect(run(['apply']).code, 0);
    final afterFirstApply = File(
      '${scratch.path}/pubspec.yaml',
    ).readAsStringSync();

    final r = run(['apply']);
    expect(r.code, isNot(0), reason: 'repeated apply must refuse');
    expect(r.err, contains('already active'));

    // Nothing moved: the backup still holds the original, the target still
    // holds the overlaid content (not a backup-of-the-overlay).
    expect(
      File('${scratch.path}/pubspec.yaml.ohos-backup').readAsStringSync(),
      pristinePubspec,
    );
    expect(
      File('${scratch.path}/pubspec.yaml').readAsStringSync(),
      afterFirstApply,
    );
  });

  test(
    'apply preserves a dirty pubspec and revert restores its exact bytes',
    () {
      final dirty = '$pristinePubspec# uncommitted local edit\n';
      File('${scratch.path}/pubspec.yaml').writeAsStringSync(dirty);

      expect(run(['apply']).code, 0);
      expect(
        File('${scratch.path}/pubspec.yaml.ohos-backup').readAsStringSync(),
        dirty,
        reason: 'the backup must capture pre-existing uncommitted edits',
      );

      // A `flutter pub get` in between rewrites the lock for OHOS.
      File(
        '${scratch.path}/pubspec.lock',
      ).writeAsStringSync('# rewritten for ohos\n');
      expect(run(['revert']).code, 0);

      expect(File('${scratch.path}/pubspec.yaml').readAsStringSync(), dirty);
      expect(
        File('${scratch.path}/pubspec.lock').readAsStringSync(),
        pristineLock,
      );
      expect(
        File('${scratch.path}/pubspec.yaml.ohos-backup').existsSync(),
        isFalse,
      );
      expect(
        File('${scratch.path}/pubspec.lock.ohos-backup').existsSync(),
        isFalse,
      );
    },
  );

  test('revert without a backup refuses and never checks out user files', () {
    File(
      '${scratch.path}/pubspec.yaml',
    ).writeAsStringSync('# work in progress\n');

    final r = run(['revert']);
    expect(
      r.code,
      isNot(0),
      reason: 'revert without an active overlay must refuse',
    );
    expect(r.err, contains('no active overlay'));

    expect(
      File('${scratch.path}/pubspec.yaml').readAsStringSync(),
      '# work in progress\n',
      reason: 'a refused revert must leave the file byte-identical',
    );
  });

  test('apply/resolve/revert restores the original lock after a rewrite', () {
    expect(run(['apply']).code, 0);

    // `flutter pub get` resolves OHOS deps and rewrites pubspec.lock.
    File(
      '${scratch.path}/pubspec.lock',
    ).writeAsStringSync('# resolved for ohos\n');
    expect(run(['revert']).code, 0);

    expect(
      File('${scratch.path}/pubspec.yaml').readAsStringSync(),
      pristinePubspec,
    );
    expect(
      File('${scratch.path}/pubspec.lock').readAsStringSync(),
      pristineLock,
    );
  });

  test('apply/resolve/revert from a lockless tree restores lock absence', () {
    // The original tree had no lockfile: revert must remove the lock the
    // overlay's pub get created, not leave it behind as if it predated the
    // overlay.
    File('${scratch.path}/pubspec.lock').deleteSync();
    expect(run(['apply']).code, 0, reason: 'lockless apply must succeed');
    expect(
      File('${scratch.path}/pubspec.lock.ohos-backup').existsSync(),
      isFalse,
      reason: 'no lock existed, so no lock backup may exist',
    );
    // pub get creates a lock during the overlay.
    File(
      '${scratch.path}/pubspec.lock',
    ).writeAsStringSync('# created by OHOS pub get\n');

    final r = run(['revert']);
    expect(r.code, 0, reason: 'revert must succeed\n${r.err}');
    expect(
      File('${scratch.path}/pubspec.lock').existsSync(),
      isFalse,
      reason: 'a lock born during the overlay must not survive the revert',
    );
    expect(
      File('${scratch.path}/pubspec.yaml').readAsStringSync(),
      pristinePubspec,
    );
  });

  test('a dirty CRLF pubspec restores byte-identically', () {
    // The backup must preserve the exact bytes — newline style included —
    // rather than re-encoding the file through text mode. Byte comparisons
    // throughout: Dart's readAsStringSync folds CRLF to LF.
    final crlf = pristinePubspec.replaceAll('\n', '\r\n');
    final crlfBytes = utf8.encode(crlf);
    File('${scratch.path}/pubspec.yaml').writeAsBytesSync(crlfBytes);

    expect(run(['apply']).code, 0, reason: 'apply on a dirty file');
    expect(
      File('${scratch.path}/pubspec.yaml.ohos-backup').readAsBytesSync(),
      crlfBytes,
      reason: 'the backup itself must keep CRLF bytes',
    );

    expect(run(['revert']).code, 0, reason: 'revert must succeed');
    expect(
      File('${scratch.path}/pubspec.yaml').readAsBytesSync(),
      crlfBytes,
      reason: 'the restored file is byte-identical to the dirty original',
    );
  });

  test('apply with a stale lock backup refuses instead of guessing', () {
    File(
      '${scratch.path}/pubspec.lock.ohos-backup',
    ).writeAsStringSync('stale\n');

    final r = run(['apply']);
    expect(r.code, isNot(0));
    expect(r.err, contains('stale'));
    expect(
      File('${scratch.path}/pubspec.yaml.ohos-backup').existsSync(),
      isFalse,
    );
  });

  test('neither command edits tracked .gitignore at runtime', () {
    final gitignore = File('${scratch.path}/.gitignore');
    gitignore.writeAsStringSync('# marker\n');

    expect(run(['apply']).code, 0);
    expect(run(['revert']).code, 0);

    expect(gitignore.readAsStringSync(), '# marker\n');
  });

  test('the script has no runtime edit of .gitignore left in it', () {
    // The 2026-10-24 review also flagged the runtime `.gitignore` append;
    // the fix removed it, so the script must no longer write to .gitignore.
    final text = File(script).readAsStringSync();
    expect(
      text.contains('.gitignore'),
      isFalse,
      reason:
          'the helper must not reference .gitignore at all; entries are committed',
    );
  });
}
