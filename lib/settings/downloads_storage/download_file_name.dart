import 'dart:convert';
import 'dart:io';

String safeDownloadFileName(String value) {
  var normalized = value
      .replaceAll(
        RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]'),
        '_',
      )
      .trim()
      .replaceFirst(RegExp(r'^\.+'), '')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (normalized.isEmpty) {
    return 'download';
  }
  final stem = normalized.split('.').first.toUpperCase();
  if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$').hasMatch(stem)) {
    normalized = '_$normalized';
  }
  return _truncateUtf8(normalized, 180);
}

String _truncateUtf8(String value, int maximumBytes) {
  final output = StringBuffer();
  var byteCount = 0;
  for (final rune in value.runes) {
    final character = String.fromCharCode(rune);
    final characterBytes = utf8.encode(character).length;
    if (byteCount + characterBytes > maximumBytes) break;
    output.write(character);
    byteCount += characterBytes;
  }
  return output.isEmpty ? 'download' : output.toString();
}

/// Reserve the name before writing, so simultaneous saves cannot overwrite one another.
Future<File> reserveDownloadFile(Directory folder, String name) async {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  for (var index = 1; ; index++) {
    final leaf = index == 1 ? name : '$stem ($index)$extension';
    final file = File('${folder.path}/$leaf');
    try {
      return await file.create(exclusive: true);
    } on PathExistsException {
      continue;
    } on FileSystemException {
      // Some systems report access denied for an existing directory.
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        rethrow;
      }
    }
  }
}
