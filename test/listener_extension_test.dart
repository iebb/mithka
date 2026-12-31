import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every mention of an extension method is a new closure, equal to no other.
/// `removeListener(_onTick)` therefore removes nothing when `_onTick` lives in
/// an extension: the page stays in memory and keeps reacting after it closed.
void main() {
  test('no listener is removed through an extension method', () {
    final sources = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path: file.readAsStringSync(),
    };
    String libraryOf(String path) {
      final part = RegExp(
        r"^part of '([^']+)'",
        multiLine: true,
      ).firstMatch(sources[path]!);
      return part == null ? path : Uri(path: path).resolve(part[1]!).path;
    }

    final extensionBlock = RegExp(
      r'^extension [^{]*\{(.*?)^\}',
      multiLine: true,
      dotAll: true,
    );
    final method = RegExp(r'^  void (_?\w+)\(', multiLine: true);
    final removal = RegExp(r'\bremove\w*\(\s*(_?\w+)\s*,?\s*\)');
    final inExtension = <String, Set<String>>{};
    final elsewhere = <String, Set<String>>{};
    for (final MapEntry(key: path, value: text) in sources.entries) {
      final library = libraryOf(path);
      for (final block in extensionBlock.allMatches(text)) {
        (inExtension[library] ??= {}).addAll([
          for (final m in method.allMatches(block[1]!)) m[1]!,
        ]);
      }
      (elsewhere[library] ??= {}).addAll([
        for (final m in method.allMatches(text.replaceAll(extensionBlock, '')))
          m[1]!,
      ]);
    }
    final wrong = [
      for (final MapEntry(key: path, value: text) in sources.entries)
        for (final m in removal.allMatches(text))
          if ((inExtension[libraryOf(path)] ?? const {}).contains(m[1]) &&
              !(elsewhere[libraryOf(path)] ?? const {}).contains(m[1]))
            '$path: ${m[0]}',
    ];
    expect(wrong, isEmpty);
  });
}
