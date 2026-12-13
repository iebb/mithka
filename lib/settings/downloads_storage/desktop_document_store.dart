import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'desktop_download_folder.dart';
import 'download_file_name.dart';

typedef _Stamp = ({String path, int size, int modified, int changed});

Future<_Stamp?> _stamp(File file) async {
  final stat = await file.stat();
  if (stat.type == FileSystemEntityType.notFound) return null;
  if (stat.type != FileSystemEntityType.file) {
    throw FileSystemException('Not a regular file', file.path);
  }
  return (
    path: await file.resolveSymbolicLinks(),
    size: stat.size,
    modified: stat.modified.microsecondsSinceEpoch,
    changed: stat.changed.microsecondsSinceEpoch,
  );
}

/// The file (or free name) for which the user confirmed Save As. A picker
/// confirmation must not authorize replacing a later arrival at that path.
final class DesktopSaveTarget {
  const DesktopSaveTarget._(this.path, this._parent, this._before);

  final String path;
  final String _parent;
  final _Stamp? _before;

  static Future<DesktopSaveTarget> capture(String path) async {
    final file = File(path);
    if (!file.isAbsolute || path.contains('\x00')) {
      throw FileSystemException('Invalid save path', path);
    }
    return DesktopSaveTarget._(
      path,
      await file.parent.resolveSymbolicLinks(),
      await _stamp(file),
    );
  }
}

/// Only the index belongs to the app. Documents belong to the user and are
/// never removed when a record becomes invalid or a TDLib cache is cleared.
final class DesktopDocumentStore {
  DesktopDocumentStore(this._support);

  final Directory _support;
  late final _index = Directory('${_support.path}/desktop-documents-v1');

  static Future<DesktopDocumentStore> open() async =>
      DesktopDocumentStore(await getApplicationSupportDirectory());

  File _record(String key) {
    if (key.isEmpty) throw ArgumentError('Missing document identity');
    final id = sha256.convert(utf8.encode(key));
    return File('${_index.path}/$id.json');
  }

  Future<File?> lookup(String key) async {
    final record = _record(key);
    try {
      if (await FileSystemEntity.type(_index.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await FileSystemEntity.type(record.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await record.length() > 65536) {
        return null;
      }
      final data = jsonDecode(await record.readAsString());
      if (data case {
        'path': final String path,
        'size': final int size,
        'modified': final int modified,
      }) {
        if (path.contains('\x00')) return null;
        final file = File(path);
        if (!file.isAbsolute) return null;
        await _external(file.parent);
        final stamp = await _stamp(file);
        if (stamp != null &&
            stamp.path == path &&
            stamp.size == size &&
            stamp.modified == modified) {
          return file;
        }
      }
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
    return null;
  }

  // Check both the selected path and its physical location (junctions/links).
  Future<Directory> _external(Directory directory) async {
    String prefix(Directory dir) {
      final separator = Platform.pathSeparator;
      var path = dir.absolute.path.replaceAll('/', separator);
      if (!Platform.isLinux) path = path.toLowerCase();
      return path.endsWith(separator) ? path : '$path$separator';
    }

    final actual = Directory(await directory.resolveSymbolicLinks());
    final support = Directory(await _support.resolveSymbolicLinks());
    if (prefix(directory).startsWith(prefix(_support)) ||
        prefix(actual).startsWith(prefix(support))) {
      throw FileSystemException('Cannot save in app storage', directory.path);
    }
    return actual;
  }

  Future<File> publish({
    required String key,
    required File source,
    required int size,
    required String name,
    Directory? folder,
    DesktopSaveTarget? target,
    required Future<bool> Function() canPublish,
    bool Function()? stillCurrent,
  }) async {
    if ((folder == null) == (target == null)) {
      throw ArgumentError('Choose either a folder or a Save As target');
    }
    final record = _record(key);
    await _index.create(recursive: true);
    if (await FileSystemEntity.type(_index.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid document index');
    }
    final selected = target == null ? null : File(target.path);
    final directory = folder ?? selected!.parent;
    final destination = await _external(directory);
    if (target != null && target._parent != destination.path) {
      throw StateError('Save folder changed');
    }
    final before = await _stamp(source);
    if (before == null || before.size != size) {
      throw StateError('Complete document unavailable');
    }
    final old = target?._before;
    if (old != null) await _external(File(old.path).parent);
    final same =
        old != null && await FileSystemEntity.identical(before.path, old.path);

    // The staging directory must be on the destination volume. Close the
    // handle before renaming on Windows. Never stream into the final name.
    final staging = same
        ? null
        : await DesktopDownloadFolder.stagingDirectory(destination, selected);
    File? copy = staging == null ? null : File('${staging.path}/document');
    File? claim;
    File? pending;
    File? uncommitted;
    ({File file, _Stamp empty})? reservation;
    try {
      if (copy != null) await _copy(source, copy);
      final staged = copy == null ? before : await _stamp(copy);
      if (staged == null || staged.size != size) {
        throw StateError('Incomplete document copy');
      }
      claim = await _claim(record);
      if (!await canPublish()) throw StateError('Save no longer permitted');
      final previous = await lookup(key);
      if (target == null && previous != null) return previous;
      if (await directory.resolveSymbolicLinks() != destination.path) {
        throw StateError('Save folder changed');
      }

      final File output;
      final _Stamp expected;
      if (old == null) {
        output = selected == null
            ? await reserveDownloadFile(destination, safeDownloadFileName(name))
            : await selected.create(exclusive: true);
        final empty = await _stamp(output);
        if (empty == null || empty.size != 0) {
          throw StateError('Reserved name changed');
        }
        expected = empty;
        reservation = (file: output, empty: empty);
      } else {
        output = selected!;
        expected = old;
      }

      // Preserve the first Open location. Flush the new index data on the
      // app volume *before* replacing anything on the user's volume. A rename
      // preserves the closed copy's modification time, not its change time.
      final update = previous == null || previous.path == expected.path;
      if (update) {
        final type = await FileSystemEntity.type(
          record.path,
          followLinks: false,
        );
        if (type != FileSystemEntityType.file &&
            type != FileSystemEntityType.notFound) {
          throw FileSystemException('Invalid document record', record.path);
        }
        pending = await File('${claim.path}.record').create(exclusive: true);
        await pending.writeAsString(
          jsonEncode({
            'path': expected.path,
            'size': staged.size,
            'modified': staged.modified,
          }),
          flush: true,
        );
      }
      if (await _stamp(source) != before ||
          (copy != null && !await _unchanged(copy, staged))) {
        throw StateError('Document changed while saving');
      }
      // Validate the record commit on the app volume first. Until the final
      // rename, lookup rejects the not-yet-published file's size or mtime.
      // The separate claim keeps other windows from taking this key.
      if (pending != null) {
        uncommitted = await pending.rename(record.path);
        pending = null;
      }
      if (copy != null) {
        if (!await _unchanged(output, expected)) {
          throw StateError('Save target changed');
        }
        // Slot removal is immediate even if a lease keeps the native client
        // alive. Do not await between this last ownership check and publish.
        if (stillCurrent?.call() == false) throw StateError('Save cancelled');
        await copy.rename(output.path);
        copy = null;
        reservation = null;
      } else if (await _stamp(output) != expected) {
        throw StateError('Save target changed');
      }
      uncommitted = null;
      return File(expected.path);
    } finally {
      if (reservation != null) {
        await _discard(reservation.file, empty: reservation.empty);
      }
      await _discard(uncommitted);
      await _discard(pending);
      await _discard(claim);
      await _discard(copy);
      await _discard(staging);
    }
  }

  static Future<void> _copy(File source, File copy) async {
    final handle = await copy.open(mode: FileMode.write);
    try {
      await for (final chunk in source.openRead()) {
        await handle.writeFrom(chunk);
      }
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  static Future<bool> _unchanged(File file, _Stamp expected) async =>
      await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file &&
      await _stamp(file) == expected;

  // Exclusive creation works across Flutter engines, unlike a Dart mutex or
  // process-scoped POSIX file locks. Hold it only during the final commit.
  static Future<File> _claim(File record) async {
    var pending = File('${record.path}.pending');
    for (var attempt = 0; ; attempt++) {
      try {
        return await pending.create(exclusive: true);
      } on PathExistsException {
        if (attempt >= 200) rethrow;
        final stat = await pending.stat();
        if (stat.type == FileSystemEntityType.notFound) continue;
        if (stat.type != FileSystemEntityType.file) rethrow;
        // After a crash all contenders use the same next generation. Never
        // unlink a stale claim: another window may already have replaced it.
        final age = DateTime.now().difference(stat.modified);
        if (age > const Duration(minutes: 10)) {
          pending = File('${pending.path}.next');
          continue;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }

  static Future<void> _discard(FileSystemEntity? item, {_Stamp? empty}) async {
    if (item == null) return;
    try {
      if (empty != null && !await _unchanged(item as File, empty)) return;
      await item.delete();
    } on FileSystemException {
      // Best-effort cleanup of our own temporaries only. Never retry a
      // successful export because a scanner still has the directory open.
    }
  }
}
