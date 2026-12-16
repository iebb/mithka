import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  const root = 'src/libvpx/';
  final sources =
      Directory.fromUri(input.packageRoot.resolve(root))
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((file) => file.path.endsWith('.c'))
          .map((file) => file.uri.path.substring(input.packageRoot.path.length))
          .toList()
        ..sort();
  final windows = input.config.code.targetOS == OS.windows;
  await CBuilder.library(
    name: 'mithka_sticker',
    assetName: 'mithka_sticker.dart',
    includes: [root],
    sources: ['src/sticker.c', ...sources],
    flags: windows ? ['/std:c11', '/FS'] : ['-fvisibility=hidden'],
  ).run(input: input, output: output);
});
