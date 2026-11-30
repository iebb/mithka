import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/widgets/message_widget_document.dart';
import 'package:mithka/chat/widgets/message_widget_policy.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_models.dart';

MessageWidgetBootstrap _bootstrap({String nonce = 'n0nce'}) =>
    MessageWidgetBootstrap(
      nonce: nonce,
      isForward: false,
      chatType: 'private',
      viewer: null,
      publicData: '</script><script>alert(1)</script>',
      chatData: null,
      colorScheme: 'light',
      themeParams: const {'bg_color': '#ffffff'},
      cssVariables: const {'--tg-theme-bg-color': '#ffffff'},
      safeArea: const {'bottom': 0},
      canRequest: true,
      canRequestInBackground: false,
    );

void main() {
  test('messageWidget content parses and previews as its caption', () {
    final content = {
      '@type': 'messageWidget',
      'width': 0,
      'height': 120,
      'html': '<b>hi</b>',
      'public_data': '{"r":1}',
      'chat_data': '',
      'widget_id': '7770011223344556677',
      'caption': {'@type': 'formattedText', 'text': '', 'entities': []},
      'show_caption_above_media': false,
      'is_copy': true,
      'can_send_queries': true,
      'can_send_background_queries': true,
    };
    final widget = TDParse.widgetAttachment(content)!;
    expect(widget.height, 120);
    expect(widget.isShared, isTrue);
    expect(widget.isCopy, isTrue);
    expect(
      TDParse.messageText(content),
      AppStrings.t(AppStringKeys.tdMessageWidget),
    );
    expect(
      TDParse.messageText({
        ...content,
        'caption': {'@type': 'formattedText', 'text': 'Score', 'entities': []},
      }),
      'Score',
    );
  });

  test('request permissions follow where the widget may ask', () {
    const original = MessageWidget(
      html: 'x',
      canSendQueries: true,
      canSendBackgroundQueries: true,
    );
    final privateBot = MessageWidgetPermissions.forMessage(
      original,
      chatType: 'private',
      isPrivateChatWithBot: true,
    );
    expect(privateBot.canRequestInBackground, isTrue);
    expect(privateBot.exposesViewer, isTrue);

    final group = MessageWidgetPermissions.forMessage(
      original,
      chatType: 'supergroup',
      isPrivateChatWithBot: false,
    );
    expect(group.canRequestOnTap, isTrue);
    expect(group.canRequestInBackground, isFalse);

    // A forward of a static widget is a frozen copy: no requests, no viewer,
    // and it is told nothing about the chat it sits in.
    final staticForward = MessageWidgetPermissions.forMessage(
      const MessageWidget(html: 'x', isCopy: true, canSendQueries: true),
      chatType: 'private',
      isPrivateChatWithBot: true,
    );
    expect(staticForward.canRequestOnTap, isFalse);
    expect(staticForward.exposesViewer, isFalse);
    expect(staticForward.chatType, isNull);

    final sharedForward = MessageWidgetPermissions.forMessage(
      const MessageWidget(
        html: 'x',
        isCopy: true,
        widgetId: 9,
        canSendQueries: true,
        canSendBackgroundQueries: true,
      ),
      chatType: 'private',
      isPrivateChatWithBot: true,
    );
    expect(sharedForward.canRequestOnTap, isTrue);
    expect(sharedForward.canRequestInBackground, isFalse);

    final silent = MessageWidgetPermissions.forMessage(
      const MessageWidget(html: 'x'),
      chatType: 'private',
      isPrivateChatWithBot: true,
    );
    expect(silent.exposesViewer, isFalse);
  });

  test('links, copy text and request data are validated natively', () {
    expect(messageWidgetExternalLink('https://example.com/a?b=1'), isNotNull);
    for (final bad in [
      'http://example.com',
      'https://user:pw@example.com',
      'https://t.me/bot',
      'https://sub.telegram.dog/x',
      'javascript:alert(1)',
      'https://example.com\\@evil.com',
      'https://example.com/\n',
      'https://example.com/${'a' * 240}',
      42,
    ]) {
      expect(messageWidgetExternalLink(bad), isNull, reason: '$bad');
    }
    expect(messageWidgetTelegramLink('https://t.me/bot?start=1'), isNotNull);
    expect(messageWidgetTelegramLink('https://example.com'), isNull);
    expect(messageWidgetTelegramLink('tg://resolve?domain=x'), isNull);

    expect(isValidMessageWidgetRequestData('vote:2'), isTrue);
    expect(isValidMessageWidgetRequestData(''), isFalse);
    // 22 three-byte characters are 66 UTF-8 bytes.
    expect(isValidMessageWidgetRequestData('投' * 22), isFalse);
    expect(isValidMessageWidgetCopyText('a' * 257), isFalse);
    expect(messageWidgetAnswerData('a' * 1025), isNull);
  });

  test('one native tap unlocks one call, within its window', () {
    var now = DateTime(2026);
    final gate = MessageWidgetTapGate(clock: () => now);
    expect(gate.consume(), isFalse);
    gate.registerTap();
    expect(gate.consume(), isTrue);
    expect(gate.consume(), isFalse);
    gate.registerTap();
    now = now.add(const Duration(seconds: 2));
    expect(gate.consume(), isFalse);
  });

  test('requests are single-flight, five per five seconds, background '
      'spaced', () {
    var now = DateTime(2026);
    final limiter = MessageWidgetRequestLimiter(clock: () => now);
    expect(limiter.begin(background: true), isNull);
    expect(limiter.begin(background: false), MessageWidgetRequestError.busy);
    limiter.end();
    expect(
      limiter.begin(background: true),
      MessageWidgetRequestError.rateLimited,
    );
    for (var i = 0; i < 4; i++) {
      expect(limiter.begin(background: false), isNull);
      limiter.end();
    }
    expect(
      limiter.begin(background: false),
      MessageWidgetRequestError.rateLimited,
    );
    now = now.add(const Duration(seconds: 5));
    expect(limiter.begin(background: true), isNull);
  });

  test('static HTML cannot open a nested browsing context', () {
    final html = neutralizeMessageWidgetHtml(
      '<p>ok</p><IFRAME src="https://x"></iframe><svg><foreignObject>'
      '<iframe/></foreignObject></svg><meta http-equiv="refresh">'
      '<object data=x>',
    );
    expect(html, contains('<p>ok</p>'));
    expect(
      RegExp(r'<(iframe|meta|object)', caseSensitive: false).hasMatch(html),
      isFalse,
    );
    // Ordinary script comparisons are left alone.
    expect(neutralizeMessageWidgetHtml('if(a<frames)b()'), 'if(a<frames)b()');
  });

  test('the document pins a network-less CSP before widget code', () {
    final document = buildMessageWidgetDocument(
      '<script>fetch("https://x")</script>',
      _bootstrap(),
    );
    final csp = document.indexOf('Content-Security-Policy');
    expect(csp, greaterThan(0));
    expect(csp, lessThan(document.indexOf('<body>')));
    expect(document, contains("connect-src 'none'"));
    expect(document, contains("frame-src 'none'"));
    // eval and WebAssembly are the usual first step of a renderer exploit.
    expect(document, isNot(contains('unsafe-eval')));
    expect(document, isNot(contains('wasm-unsafe-eval')));
    expect(document, contains("lock(W,'WebAssembly',undefined)"));
    // Bot-controlled state cannot close the bootstrap script early.
    final head = document.substring(0, document.indexOf('<body>'));
    expect(head, isNot(contains('</script><script>alert')));
    expect('</script>'.allMatches(head).length, 1);
  });

  test('widgets need an isolated Android WebView renderer', () {
    expect(messageWidgetAndroidSdkSupported(null), isFalse);
    expect(messageWidgetAndroidSdkSupported(25), isFalse);
    expect(messageWidgetAndroidSdkSupported(26), isTrue);
  });

  test('viewer carries only the fields a request would reveal', () {
    final viewer = messageWidgetViewer({
      '@type': 'user',
      'id': 42,
      'first_name': 'Ada',
      'last_name': '',
      'phone_number': '15550000',
      'usernames': {
        'active_usernames': ['ab', 'ada_l'],
      },
      'is_premium': true,
    });
    expect(viewer, {
      'id': 42,
      'first_name': 'Ada',
      'username': 'ada_l',
      'is_premium': true,
    });
  });
}
