import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// The HarmonyOS Flutter fork reports itself as Linux; it has no call engine.
bool _isOhos(Uri? compiler) =>
    compiler != null && compiler.path.contains('/openharmony/native/llvm/bin/');

String _engineFileName(OS os) => switch (os) {
  OS.macOS => 'libntgcalls.dylib',
  OS.windows => 'ntgcalls.dll',
  _ => 'libntgcalls.so',
};

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final os = code.targetOS;
  if (os != OS.macOS && os != OS.windows && os != OS.linux) return;
  if (_isOhos(code.cCompiler?.compiler)) return;

  // The engine is a pinned, git-ignored input like tdjson. A build without it
  // still succeeds and reports calls as unavailable, so tests and contributor
  // builds need no 37 MB download, and an architecture without a published
  // engine still ships.
  final engine = input.packageRoot.resolve(
    '../../native-libs/ntgcalls/'
    '${os.name}-${code.targetArchitecture.name}/${_engineFileName(os)}',
  );
  output.dependencies.add(engine);
  if (File.fromUri(engine).existsSync()) {
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'ntgcalls',
        linkMode: DynamicLoadingBundled(),
        file: engine,
      ),
    );
  }

  await CBuilder.library(
    name: 'mithka_call',
    assetName: 'mithka_call.dart',
    language: Language.cpp,
    std: 'c++17',
    includes: ['src'],
    sources: [
      'src/engine.cpp',
      if (os == OS.macOS) 'src/platform_macos.mm',
      if (os == OS.windows) 'src/platform_windows.cpp',
      if (os == OS.linux) ...[
        'src/platform_linux.cpp',
        'src/platform_linux_portal.cpp',
      ],
    ],
    libraries: [
      if (os == OS.windows) ...['gdi32', 'shell32', 'user32'],
      if (os == OS.linux) ...['dl', 'pthread'],
    ],
    flags: [
      if (os == OS.windows) ...['/EHsc', '/utf-8'],
      if (os != OS.windows) '-fvisibility=hidden',
      if (os == OS.macOS) ...[
        // CBuilder names the language itself; the last one wins.
        '-x',
        'objective-c++',
        '-fobjc-arc',
        for (final framework in const [
          'AppKit',
          'AudioToolbox',
          'AVFoundation',
          'CoreGraphics',
          'CoreMedia',
          'CoreVideo',
          'Foundation',
        ]) ...['-framework', framework],
        // Newer than the app's minimum system; every use is availability-checked.
        '-weak_framework',
        'ScreenCaptureKit',
      ],
    ],
  ).run(input: input, output: output);
});
