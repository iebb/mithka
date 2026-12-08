import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Reads the setting on each save, including in detached preview engines.
class DesktopDownloadFolder {
  static bool get _usesBookmarks =>
      defaultTargetPlatform == TargetPlatform.macOS;
  static const _channel = MethodChannel('mithka/desktop_download_folder');

  static Future<File> _setting() async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/desktop-download-folder.v1');
  }

  static Future<String?> selected() async {
    if (_usesBookmarks) return _channel.invokeMethod<String>('selected');
    try {
      return await (await _setting()).readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  static Future<String?> pick() async {
    if (_usesBookmarks) return _channel.invokeMethod<String>('pick');
    final path = await FilePicker.platform.getDirectoryPath();
    if (path == null || path.isEmpty) return null;
    final setting = await _setting();
    await setting.parent.create(recursive: true);
    final staging = await setting.parent.createTemp('download-folder-');
    try {
      final pending = File('${staging.path}/setting');
      await pending.writeAsString(path, flush: true);
      await pending.rename(setting.path);
    } finally {
      await staging.delete(recursive: true);
    }
    return path;
  }

  static Future<void> reset() async {
    if (_usesBookmarks) return _channel.invokeMethod<void>('reset');
    try {
      await (await _setting()).delete();
    } on PathNotFoundException {
      // Already using the default.
    }
  }

  static Future<T> withFolder<T>(Future<T> Function(Directory?) use) async {
    final path = _usesBookmarks
        ? await _channel.invokeMethod<String>('startAccess')
        : await selected();
    if (path == null) return use(null);
    try {
      final folder = Directory(path);
      if (!await folder.exists()) {
        throw FileSystemException('Download folder unavailable', path);
      }
      return await use(folder);
    } finally {
      if (_usesBookmarks) {
        await _channel.invokeMethod<void>('stopAccess', path);
      }
    }
  }
}
