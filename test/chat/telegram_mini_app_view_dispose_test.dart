//
//  telegram_mini_app_view_dispose_test.dart
//
//  Regression test: the page-ready callback chain sends theme/viewport/
//  safe-area events asynchronously; a callback that fires after the view is
//  disposed used to read State.context and throw. The mounted guards make
//  post-dispose sends a safe no-op.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/mini_apps/telegram_mini_app_view.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// Minimal headless-safe stand-in for the webview platform implementation.
///
/// On headless Linux no webview_flutter platform plugin is registered, so
/// `WebViewPlatform.instance` is null and constructing a real
/// `WebViewController` in `_TelegramMiniAppViewState.initState` asserts.
/// webview_flutter explicitly supports supplying a test implementation here.
class _FakeWebViewPlatform extends WebViewPlatform {
  static final List<_FakeWebViewController> controllers =
      <_FakeWebViewController>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final controller = _FakeWebViewController(params);
    controllers.add(controller);
    return controller;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    return _FakeNavigationDelegate(params);
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    return _FakeWebViewWidget(params);
  }
}

/// Captures the navigation delegate so the test can fire `onPageFinished`
/// after the view has been disposed.
class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  // ignore: use_super_parameters
  _FakeNavigationDelegate(PlatformNavigationDelegateCreationParams params)
    : super.implementation(params);

  PageEventCallback? onPageFinished;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback callback) =>
      Future<void>.value();

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) =>
      Future<void>.value();

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) {
    onPageFinished = callback;
    return Future<void>.value();
  }

  @override
  Future<void> setOnProgress(ProgressCallback callback) => Future<void>.value();
}

/// Delays JavaScript execution until the test completes it, reproducing the
/// asynchronous page-ready callback outliving the view's lifecycle.
class _FakeWebViewController extends PlatformWebViewController {
  // ignore: use_super_parameters
  _FakeWebViewController(PlatformWebViewControllerCreationParams params)
    : super.implementation(params);

  PlatformNavigationDelegate? _navigationDelegate;
  Completer<void>? _javaScriptCompleter;

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) {
    _navigationDelegate = handler;
    return Future<void>.value();
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    // Yield on a microtask (flushes on every pump) rather than a timer
    // (only elapses when the test binding's fake clock advances).
    await Future<void>.value();
    (_navigationDelegate as _FakeNavigationDelegate?)?.onPageFinished?.call(
      params.uri.toString(),
    );
  }

  /// Completes the most recent `runJavaScript` call.
  void completeJavaScript() {
    _javaScriptCompleter?.complete();
    _javaScriptCompleter = null;
  }

  @override
  Future<void> runJavaScript(String javaScript) {
    _javaScriptCompleter = Completer<void>();
    return _javaScriptCompleter!.future;
  }

  @override
  Future<String?> currentUrl() async => 'https://example.com';

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setOnJavaScriptAlertDialog(
    Future<void> Function(JavaScriptAlertDialogRequest request)
    onJavaScriptAlertDialog,
  ) async {}

  @override
  Future<void> setOnJavaScriptConfirmDialog(
    Future<bool> Function(JavaScriptConfirmDialogRequest request)
    onJavaScriptConfirmDialog,
  ) async {}
}

/// Placeholder widget tree emitted by the fake web view; no real rendering
/// is needed for this regression test.
class _FakeWebViewWidget extends PlatformWebViewWidget {
  // ignore: use_super_parameters
  _FakeWebViewWidget(PlatformWebViewWidgetCreationParams params)
    : super.implementation(params);

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

void main() {
  setUpAll(() {
    WebViewPlatform.instance = _FakeWebViewPlatform();
  });

  testWidgets(
    'page-ready theme/viewport/safe-area callbacks do not throw after dispose',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.ltr,
            child: TelegramMiniAppView(
              launch: TelegramMiniAppLaunch(
                title: 'Test Mini App',
                url: 'https://example.com',
                botUserId: 1,
                chatId: 1,
              ),
            ),
          ),
        ),
      );

      // Initial frame: initState builds the (fake) controller and starts
      // loading. Pump until the page-ready callback has suspended awaiting
      // JavaScript execution (the fake controller holds the pending completer).
      await tester.pump();
      int pumps = 0;
      while (_FakeWebViewPlatform.controllers.last._javaScriptCompleter ==
              null &&
          pumps++ < 20) {
        await tester.pump();
      }
      expect(
        _FakeWebViewPlatform.controllers.last._javaScriptCompleter,
        isNotNull,
        reason: 'page-ready callback should suspend awaiting JavaScript',
      );

      expect(_FakeWebViewPlatform.controllers, hasLength(1));

      // Dispose the view while the page-ready callback is still in flight.
      await tester.pumpWidget(const SizedBox.shrink());

      // Let the suspended JavaScript complete: the callback resumes against a
      // disposed state and the three event senders must not touch context.
      _FakeWebViewPlatform.controllers.last.completeJavaScript();
      await tester.pumpAndSettle();

      // If any of the three senders accessed context after dispose, the
      // exception would have been caught by the test binding.
      expect(TestWidgetsFlutterBinding.instance.takeException(), isNull);
    },
  );
}
