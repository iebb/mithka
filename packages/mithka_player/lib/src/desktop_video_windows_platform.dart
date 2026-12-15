import 'package:flutter/foundation.dart';

import 'desktop_video_window_arguments.dart';

abstract interface class MithkaVideoDesktopWindowsPlatform {
  bool get isSupported;
  bool get isCurrentWindow;

  MithkaVideoDesktopWindowErrorHandler? get onError;
  set onError(MithkaVideoDesktopWindowErrorHandler? value);

  Set<int> get activeWindowIds;
  ValueListenable<bool> get currentWindowFullscreen;
  ValueListenable<bool> get currentWindowAlwaysOnTop;
  ValueListenable<int> get currentWindowCloseRevision;

  Future<MithkaVideoDesktopWindowArguments?> initialize(
    List<String> arguments, {
    required String windowType,
  });

  Future<int?> open(
    MithkaVideoDesktopWindowArguments arguments, {
    MithkaVideoDesktopWindowClosed? onClosed,
    required Duration timeout,
  });

  Future<void> configureCurrentWindow({
    required String title,
    int? videoWidth,
    int? videoHeight,
  });

  Future<bool> focus(int windowId);
  Future<void> focusCurrentWindow();
  Future<void> hideCurrentWindow();
  Future<void> closeCurrentWindow();
  Future<void> close(int windowId);
  Future<void> closeAll();
  Future<bool> setCurrentWindowFullscreen(bool fullscreen);
  Future<void> toggleCurrentWindowFullscreen();
  Future<bool> setCurrentWindowAlwaysOnTop(bool alwaysOnTop);
  Future<void> toggleCurrentWindowAlwaysOnTop();
}
