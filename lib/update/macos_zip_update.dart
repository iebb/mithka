import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'background_update.dart';
import 'release_feed.dart';

typedef _Start = Void Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);

/// Only the GitHub ZIP packaging step embeds Sparkle and the bridge. Store
/// builds cannot load either, even when installed alongside a GitHub copy.
class MacOSZipUpdate {
  // Kept in sync with the bridge's progress contract (0..100 = download).
  static const _extracting = 101;
  static const _ready = 102;
  static const _zipBuild = bool.fromEnvironment('MITHKA_MACOS_ZIP');
  static String get _contents =>
      File(Platform.resolvedExecutable).parent.parent.path;
  static String get _bridge => '$_contents/Frameworks/MithkaZipUpdater.dylib';

  static String? feedSuffix() {
    if (!_zipBuild ||
        !Platform.isMacOS ||
        File('$_contents/_MASReceipt/receipt').existsSync() ||
        !File(_bridge).existsSync()) {
      return null;
    }
    return switch (Abi.current()) {
      Abi.macosArm64 => 'macos-arm64.xml',
      Abi.macosX64 => 'macos-x64.xml',
      _ => null,
    };
  }

  final _library = DynamicLibrary.open(_bridge);
  late final _start = _library
      .lookupFunction<
        _Start,
        void Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)
      >('mithkaUpdateStart');
  late final _progress = _library
      .lookupFunction<Int32 Function(), int Function()>('mithkaUpdateProgress');
  late final _finish = _library
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'mithkaUpdateFinish',
      );

  void cancel() => _finish(0);

  static ReleaseAsset? matchingArchive(
    ReleaseAsset feed,
    ReleaseInfo release,
    String suffix,
  ) {
    final prefix =
        'https://github.com/$updateRepository/releases/download/v${release.version}/';
    if (!feed.name.endsWith(suffix) || feed.url != '$prefix${feed.name}') {
      return null;
    }
    final zip = release.assetEndingWith(suffix.replaceFirst('.xml', '.zip'));
    if (zip == null ||
        zip.sha256 == null ||
        zip.name != feed.name.replaceFirst(RegExp(r'\.xml$'), '.zip') ||
        zip.url != '$prefix${zip.name}') {
      return null;
    }
    return zip;
  }

  Future<StagedUpdate> prepare(
    ReleaseAsset feed,
    ReleaseInfo release,
    void Function(UpdatePhase, {required int received, required int total})
    report,
  ) async {
    final zip = matchingArchive(feed, release, feedSuffix()!);
    if (zip == null) throw StateError('Missing matching macOS ZIP');
    using((arena) {
      _start(
        feed.url.toNativeUtf8(allocator: arena),
        zip.url.toNativeUtf8(allocator: arena),
        release.version.split('-').first.toNativeUtf8(allocator: arena),
      );
    });
    // The signed feed and archive are verified by Sparkle before extraction.
    // The bridge only publishes a ready state once it holds a relaunch reply.
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final value = _progress();
      if (value < 0) throw StateError('macOS update unavailable');
      if (value == _ready) break;
      report(
        value == _extracting ? UpdatePhase.extracting : UpdatePhase.downloading,
        received: value,
        total: value > 0 && value <= 100 ? 100 : 0,
      );
    }
    return StagedUpdate(
      discard: () async => cancel(),
      install: (_) async {
        if (_progress() != _ready) throw StateError('macOS update expired');
        _finish(1);
        // A successful relaunch terminates this process via AppKit's existing
        // primary-engine shutdown bridge. Surface a failed handoff in About.
        while (_progress() >= 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        throw StateError('macOS installation did not complete');
      },
    );
  }
}
