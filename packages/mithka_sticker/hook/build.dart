import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

// The HarmonyOS Flutter fork passes the SDK's clang to the Linux code
// asset builder without the target or sysroot that hvigor supplies to CMake.
List<String> ohosCompilerFlags(Uri? compiler, String architecture) {
  if (compiler == null ||
      !compiler.path.contains('/openharmony/native/llvm/bin/')) {
    return const [];
  }
  final target = switch (architecture) {
    'arm64' => 'aarch64-linux-ohos',
    'arm' => 'arm-linux-ohos',
    'x64' => 'x86_64-linux-ohos',
    _ => throw UnsupportedError('Unsupported HarmonyOS ABI: $architecture'),
  };
  final sysroot = compiler.resolve('../../sysroot').toFilePath();
  return ['--target=$target', '--sysroot=$sysroot'];
}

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
  final code = input.config.code;
  await CBuilder.library(
    name: 'mithka_sticker',
    assetName: 'mithka_sticker.dart',
    includes: [root],
    sources: ['src/sticker.c', ...sources],
    flags: code.targetOS == OS.windows
        ? ['/std:c11', '/FS']
        : [
            '-fvisibility=hidden',
            ...ohosCompilerFlags(
              code.cCompiler?.compiler,
              code.targetArchitecture.name,
            ),
          ],
  ).run(input: input, output: output);
});
