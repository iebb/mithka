import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/settings/downloads_storage/desktop_document_store.dart';

void main() {
  const key = 'telegram:123456789/../../remote+identity=';
  const contents = 'document';
  late Directory root;
  late Directory support;
  late Directory downloads;
  late File source;
  late DesktopDocumentStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mithka-document-');
    support = Directory('${root.path}/app');
    final cache = await Directory(
      '${support.path}/tdlib/files',
    ).create(recursive: true);
    source = await File('${cache.path}/cached').writeAsString(contents);
    downloads = await Directory('${root.path}/app downloads').create();
    store = DesktopDocumentStore(support);
  });

  tearDown(() => root.delete(recursive: true));

  Future<File> save({
    String identity = key,
    String name = 'report.pdf',
    File? from,
    Directory? folder,
    DesktopSaveTarget? target,
    Future<bool> Function()? check,
    bool Function()? stillCurrent,
  }) => DesktopDocumentStore(support).publish(
    key: identity,
    source: from ?? source,
    size: contents.length,
    name: name,
    folder: target == null ? folder ?? downloads : null,
    target: target,
    canPublish: check ?? () async => true,
    stillCurrent: stillCurrent,
  );

  Future<File> record() async =>
      (await support
              .list(recursive: true)
              .where((item) => item.path.endsWith('.json'))
              .single)
          as File;

  test(
    'index survives restart and cache removal, isolated by hashed key',
    () async {
      final saved = await save(name: '../report.pdf');
      expect(saved.uri.pathSegments.last, '_report.pdf');
      expect(saved.parent.path, await downloads.resolveSymbolicLinks());
      expect(await saved.readAsString(), contents);
      final index = await record();
      expect(index.uri.pathSegments.last, matches(r'^[a-f0-9]{64}\.json$'));
      expect(await index.readAsString(), isNot(contains('remote+identity')));
      await source.parent.delete(recursive: true);
      expect((await store.lookup(key))?.path, saved.path);
      expect(await store.lookup('other-owner/$key'), isNull);
      expect(await store.lookup('$key-other-document'), isNull);
      await expectLater(save(identity: ''), throwsArgumentError);
    },
  );

  test(
    'concurrent windows reuse a key and reserve distinct free names',
    () async {
      final original = await File(
        '${downloads.path}/report.pdf',
      ).writeAsString('mine');
      final results = await Future.wait([
        save(),
        save(),
        save(identity: 'another'),
        save(),
      ]);
      expect(results[1].path, results.first.path);
      expect(results.last.path, results.first.path);
      expect(results[2].path, isNot(results.first.path));
      expect(await original.readAsString(), 'mine');
      for (final number in [2, 3]) {
        expect(
          await File('${downloads.path}/report ($number).pdf').readAsString(),
          contents,
        );
      }
      expect(await downloads.list().length, 3);
      expect((await store.lookup(key))?.path, results.first.path);
    },
  );

  test('concurrent retries recover a stale claim left by a crash', () async {
    final first = await save();
    await first.delete();
    final stale = await File('${(await record()).path}.pending').create();
    await stale.setLastModified(DateTime.utc(2001));
    final files = await Future.wait([save(), save()]);
    expect(files.first.path, files.last.path);
    expect((await store.lookup(key))?.path, files.first.path);
    expect(await downloads.list().length, 1);
  });

  test(
    'edited, truncated or deleted downloads invalidate only the record',
    () async {
      final saved = await save();
      await saved.setLastModified(DateTime.utc(2001));
      expect(await store.lookup(key), isNull);
      final next = await save();
      expect(next.path, isNot(saved.path));
      expect(await saved.readAsString(), contents);
      final modified = await next.lastModified();
      await next.writeAsString('mine');
      await next.setLastModified(modified);
      expect(await store.lookup(key), isNull);
      final third = await save();
      await third.delete();
      expect(await store.lookup(key), isNull);
      expect(await next.readAsString(), 'mine');
    },
  );

  test(
    'malformed or app-private records are ignored without deleting files',
    () async {
      final saved = await save();
      final index = await record();
      for (final bad in [
        '{',
        'null',
        '{"path":1}',
        'x' * 65537,
        jsonEncode({
          'path': await source.resolveSymbolicLinks(),
          'size': contents.length,
          'modified': (await source.lastModified()).microsecondsSinceEpoch,
        }),
      ]) {
        await index.writeAsString(bad);
        expect(await store.lookup(key), isNull);
      }
      expect(await source.readAsString(), contents);
      expect(await saved.readAsString(), contents);
    },
  );

  test(
    'revocation after staging rolls back without exposing a final file',
    () async {
      await expectLater(
        save(
          check: () async {
            final staged = await downloads
                .list(recursive: true)
                .where((e) => e is File)
                .single;
            expect(await File(staged.path).readAsString(), contents);
            expect(
              await File('${downloads.path}/report.pdf').exists(),
              isFalse,
            );
            return false;
          },
        ),
        throwsStateError,
      );
      expect(await downloads.list().isEmpty, isTrue);
      expect(await store.lookup(key), isNull);
      expect(await source.readAsString(), contents);
      final retry = await save(
        check: () async {
          // A nonempty staging directory cannot be removed. Cleanup must not
          // delete unrelated files or cause an already committed save to fail.
          final directory = await downloads.list().single;
          await File('${directory.path}/other').writeAsString('mine');
          return true;
        },
      );
      expect(await retry.readAsString(), contents);
      expect((await store.lookup(key))?.path, retry.path);
    },
  );

  test(
    'a stale account at final commit cannot replace the selected file',
    () async {
      final file = await File(
        '${downloads.path}/mine',
      ).writeAsString('original');
      final target = await DesktopSaveTarget.capture(file.path);
      await expectLater(
        save(target: target, stillCurrent: () => false),
        throwsStateError,
      );
      expect(await file.readAsString(), 'original');
      expect(await downloads.list().length, 1);
      expect(await store.lookup(key), isNull);
    },
  );

  test('a short or changed source cannot replace a confirmed file', () async {
    final file = await File('${downloads.path}/mine').writeAsString('keep');
    final target = await DesktopSaveTarget.capture(file.path);
    await source.writeAsString('short');
    await expectLater(save(target: target), throwsStateError);
    await source.writeAsString(contents);
    await expectLater(
      save(
        target: target,
        check: () async {
          await source.setLastModified(DateTime.utc(2001));
          return true;
        },
      ),
      throwsStateError,
    );
    expect(await file.readAsString(), 'keep');
    expect(await downloads.list().length, 1);
    expect(await store.lookup(key), isNull);
  });

  test(
    'an unwritable index prevents replacing the confirmed original',
    () async {
      final original = await save();
      final index = await record();
      await index.delete();
      await Directory(index.path).create();
      await original.writeAsString('mine');
      final target = await DesktopSaveTarget.capture(original.path);
      await expectLater(
        save(target: target),
        throwsA(isA<FileSystemException>()),
      );
      expect(await original.readAsString(), 'mine');
      expect(await downloads.list().length, 1);
    },
  );

  test(
    'Save As refuses a new arrival or a change since confirmation',
    () async {
      final file = File('${downloads.path}/mine');
      final vacant = await DesktopSaveTarget.capture(file.path);
      await expectLater(
        save(
          target: vacant,
          check: () async {
            await file.writeAsString('mine');
            return true;
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      final confirmed = await DesktopSaveTarget.capture(file.path);
      await expectLater(
        save(
          target: confirmed,
          check: () async {
            await file.setLastModified(DateTime.utc(2001));
            return true;
          },
        ),
        throwsStateError,
      );
      expect(await file.readAsString(), 'mine');
      expect(await downloads.list().length, 1);
      expect(await store.lookup(key), isNull);
      await save(target: await DesktopSaveTarget.capture(file.path));
      expect(await file.readAsString(), contents);
    },
  );

  test(
    'Save As from a local copy preserves the original Open location',
    () async {
      final first = await save();
      await source.delete();
      await first.setLastModified(DateTime.utc(2001));
      final same = await DesktopSaveTarget.capture(first.path);
      await save(from: first, target: same);
      expect(await first.lastModified(), DateTime.utc(2001).toLocal());
      final other = await DesktopSaveTarget.capture(
        '${downloads.path}/copy.pdf',
      );
      final copy = await save(from: first, target: other);
      expect(copy.path, isNot(first.path));
      expect(await copy.readAsString(), contents);
      expect((await store.lookup(key))?.path, first.path);
    },
  );

  test(
    'neither automatic nor explicit targets can land in app storage',
    () async {
      final nested = Directory('${downloads.path}/../app/tdlib/files');
      await expectLater(
        save(folder: nested),
        throwsA(isA<FileSystemException>()),
      );
      final target = await DesktopSaveTarget.capture('${nested.path}/copy');
      await expectLater(
        save(target: target),
        throwsA(isA<FileSystemException>()),
      );
      expect(await source.parent.list().length, 1);
      expect(await source.readAsString(), contents);
    },
  );

  test(
    'directory links cannot bypass storage exclusions; aliases are no-ops',
    () async {
      final link = await Link('${root.path}/alias').create(source.parent.path);
      await expectLater(
        save(folder: Directory(link.path)),
        throwsA(isA<FileSystemException>()),
      );
      final cacheLink = await Link(
        '${downloads.path}/cache-link',
      ).create(source.path);
      final target = await DesktopSaveTarget.capture(cacheLink.path);
      await expectLater(
        save(target: target),
        throwsA(isA<FileSystemException>()),
      );
      final saved = await save();
      final alias = await Link('${downloads.path}/same').create(saved.path);
      final choice = await DesktopSaveTarget.capture(alias.path);
      await expectLater(save(target: choice), throwsStateError);
      await save(from: saved, target: choice);
      expect(await alias.target(), saved.path);
      expect((await store.lookup(key))?.path, saved.path);
    },
    skip: Platform.isWindows,
  );
}
