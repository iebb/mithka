import 'package:flutter_test/flutter_test.dart';

import '../../packages/mithka_sticker/hook/build.dart' as sticker;

void main() {
  test('HarmonyOS sticker decoder uses the SDK target and C headers', () {
    final compiler = Uri.file(
      '/opt/sdk/default/openharmony/native/llvm/bin/clang',
    );
    expect(sticker.ohosCompilerFlags(compiler, 'arm64'), [
      '--target=aarch64-linux-ohos',
      '--sysroot=/opt/sdk/default/openharmony/native/sysroot',
    ]);
    expect(
      sticker.ohosCompilerFlags(Uri.file('/usr/bin/clang'), 'arm64'),
      isEmpty,
    );
    expect(sticker.ohosCompilerFlags(null, 'arm64'), isEmpty);
  });
}
