import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderFractionalTranslation;
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/auth/account_store.dart';
import 'package:mithka/chats/chat_list_preview.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/chats/chat_row_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/date_text.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mobilePlatforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

void main() {
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  final sent = <Map<String, dynamic>>[];
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async {
          sent.add(request);
          return switch (request['@type']) {
            'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Test'},
            'getConnectionState' => {'@type': 'connectionStateReady'},
            // History cleanup re-reads the chat's own permissions.
            'getChat' => {
              '@type': 'chat',
              'id': request['chat_id'],
              'title': 'Chat ${request['chat_id']}',
              'type': {'@type': 'chatTypePrivate', 'user_id': 7},
              'can_be_deleted_only_for_self': true,
              'can_be_deleted_for_all_users': false,
            },
            _ => {'@type': 'ok'},
          };
        },
        send: (request) async {
          sent.add(request);
        },
        updates: updates.stream,
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  testWidgets(
    'long press on the avatar column opens the peek preview',
    (tester) async {
      await pumpChatList(tester, updates);
      final avatarCenter = rowAvatarCenter(tester, 'Chat 1');
      await tester.startGesture(avatarCenter);
      await tester.pump(kLongPressTimeout);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-preview-card')),
        findsOneWidget,
        reason: 'a long press inside the avatar column must peek',
      );
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
      );
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets('long press on the row body opens the peek preview', (
    tester,
  ) async {
    await pumpChatList(tester, updates);
    sent.clear();
    await tester.longPressAt(rowBodyCenter(tester, 'Chat 1'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-list-preview-card')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chat-list-selection-header')),
      findsNothing,
    );
    expect(
      sent.where(
        (r) => r['@type'] == 'openChat' || r['@type'] == 'viewMessages',
      ),
      isEmpty,
      reason: 'peeking never opens the chat or marks messages read',
    );
    await _dispose(tester);
  }, variant: _mobilePlatforms);

  testWidgets(
    'tapping the timestamp opens the chat; holding it selects',
    (tester) async {
      final opened = <int>[];
      await pumpChatList(
        tester,
        updates,
        onChatSelected: (selection) => opened.add(selection.chatId),
      );
      final timestamp = find.text(DateText.listLabel(10));
      await tester.tapAt(tester.getCenter(timestamp));
      await tester.pumpAndSettle();
      expect(opened, [101], reason: 'a plain tap must still open the chat');
      expect(
        find.byKey(const ValueKey('chat-list-preview-card')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
        reason: 'a plain tap must not enter edit mode',
      );

      // A hold on the same time starts edit mode instead.
      await tester.longPressAt(tester.getCenter(timestamp));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
        reason: 'holding the timestamp must enter edit mode',
      );
      expect(find.text('1'), findsWidgets);
      expect(
        find.byKey(const ValueKey('chat-list-selection-pin')),
        findsOneWidget,
      );
      // Tap a second row: membership toggles, count becomes 2.
      final second = rowBodyCenter(tester, 'Chat 2');
      await tester.tapAt(second);
      await tester.pumpAndSettle();
      expect(find.text('2'), findsWidgets);
      // Close exits edit mode.
      await tester.tap(
        find.byKey(const ValueKey('chat-list-close-selection')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
      );
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets(
    'holding the trailing area starts multi-select, not the peek',
    (tester) async {
      await pumpChatList(tester, updates);
      await tester.longPressAt(rowTrailingCenter(tester, 'Chat 1'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
        reason: 'the time/pin/mute column is the edit-mode entry',
      );
      expect(
        find.byKey(const ValueKey('chat-list-preview-card')),
        findsNothing,
      );
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets('holding the timestamp itself starts multi-select', (
    tester,
  ) async {
    await pumpChatList(tester, updates);
    final timestamp = find.text(DateText.listLabel(10));
    await tester.longPressAt(tester.getCenter(timestamp));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-list-selection-header')),
      findsOneWidget,
      reason: 'a hold on the visible time must not fall through to peek',
    );
    await _dispose(tester);
  }, variant: _mobilePlatforms);

  testWidgets(
    'a body or trailing tap opens the chat; only a hold selects',
    (tester) async {
      final opened = <int>[];
      await pumpChatList(
        tester,
        updates,
        onChatSelected: (selection) => opened.add(selection.chatId),
      );
      await tester.tapAt(rowBodyCenter(tester, 'Chat 2'));
      await tester.pumpAndSettle();
      expect(opened, [102]);
      await tester.tapAt(rowTrailingCenter(tester, 'Chat 2'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
        reason: 'a trailing tap opens the chat instead of selecting it',
      );
      expect(opened, [102, 102]);
      await _selectFromTrailing(tester, 'Chat 2');
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
      );
      expect(find.text('1'), findsWidgets);
      expect(opened, [102, 102], reason: 'a trailing hold selects');
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets(
    'a tap on the leftmost trailing counter opens the undated chat',
    (tester) async {
      final opened = <int>[];
      await pumpChatList(
        tester,
        updates,
        withUnreadActivity: true,
        onChatSelected: (selection) => opened.add(selection.chatId),
      );
      final counter = tester.getCenter(
        find.byKey(const ValueKey('chat-row-unread-mention')),
      );
      // Two counters can extend past the fallback tap strip on a row without
      // a date. The actual indicator widget must handle that outer tap.
      expect(
        rowTrailingCenter(tester, 'Chat 2').dx - counter.dx,
        greaterThan(40),
      );
      await tester.tapAt(counter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
        reason: 'a tap on the counter opens the chat',
      );
      expect(opened, [102]);
      await tester.longPressAt(counter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
        reason: 'a hold on the counter still enters edit mode',
      );
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets(
    'a timestamp moved below the preview opens the chat on tap',
    (tester) async {
      final opened = <int>[];
      await pumpChatList(
        tester,
        updates,
        width: 300,
        onChatSelected: (selection) => opened.add(selection.chatId),
      );
      final timestamp = tester.getCenter(find.text(DateText.listLabel(10)));
      expect(timestamp.dx, lessThan(170), reason: 'the date moved to the body');
      await tester.tapAt(timestamp);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsNothing,
        reason: 'a plain tap opens the chat even when the time moved',
      );
      expect(opened, [101]);
      await tester.longPressAt(timestamp);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
      );
      await _dispose(tester);
    },
    variant: _mobilePlatforms,
  );

  testWidgets(
    'preview action menu hugs its content, not the full card width',
    (tester) async {
      await pumpChatList(tester, updates);
      final avatarCenter = rowAvatarCenter(tester, 'Chat 1');
      await tester.startGesture(avatarCenter);
      await tester.pump(kLongPressTimeout);
      await tester.pumpAndSettle();
      final menu = tester.getSize(
        find.byKey(const ValueKey('chat-list-preview-actions')),
      );
      expect(
        menu.width,
        lessThanOrEqualTo(chatListPreviewMenuMaxWidth),
        reason: 'the popup must stay compact',
      );
      expect(menu.width, greaterThanOrEqualTo(chatListPreviewMenuMinWidth));
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'edit header rows keep the default header height',
    (tester) async {
      await pumpChatList(tester, updates);
      final normal = tester
          .getSize(find.byKey(const ValueKey('chat-list-header-avatar-hit')))
          .height;
      await _selectFromTrailing(tester, 'Chat 1');
      final editRow = tester
          .getSize(find.byKey(const ValueKey('chat-list-selection-pin')))
          .height;
      expect(editRow, moreOrLessEquals(normal, epsilon: 0.1));
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'overflow menu opens as a compact anchored popup and select-all works',
    (tester) async {
      await pumpChatList(tester, updates);
      await _selectFromTrailing(tester, 'Chat 1');
      await tester.tap(
        find.byKey(const ValueKey('chat-list-selection-overflow')),
      );
      await tester.pumpAndSettle();
      final menu = tester.getSize(
        find.byKey(const ValueKey('chat-list-selection-overflow-menu')),
      );
      expect(menu.width, lessThan(280), reason: 'popup hugs its labels');
      await tester.tap(
        find.byKey(const ValueKey('chat-list-selection-overflow-select-all')),
      );
      await tester.pumpAndSettle();
      expect(find.text('2'), findsWidgets);
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'overflow clear history confirms and clears without leaving the list',
    (tester) async {
      await pumpChatList(tester, updates);
      await _selectFromTrailing(tester, 'Chat 1');
      await tester.tap(
        find.byKey(const ValueKey('chat-list-selection-overflow')),
      );
      await tester.pumpAndSettle();
      sent.clear();
      await tester.tap(
        find.byKey(
          const ValueKey('chat-list-selection-overflow-clear-history'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-confirm-dialog')), findsOneWidget);
      await tester.tap(find.text('Confirm clear'));
      await tester.pumpAndSettle();
      final clears = sent
          .where((r) => r['@type'] == 'deleteChatHistory')
          .toList();
      expect(clears, hasLength(1));
      expect(clears.single['chat_id'], 101);
      expect(
        clears.single['remove_from_chat_list'],
        isFalse,
        reason: 'clearing history keeps the chat in the list',
      );
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'overflow block confirms once and blocks every selected user',
    (tester) async {
      await pumpChatList(tester, updates);
      await _selectFromTrailing(tester, 'Chat 1');
      await tester.tapAt(rowBodyCenter(tester, 'Chat 2'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('chat-list-selection-overflow')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-overflow-block')),
        findsOneWidget,
        reason: 'both rows are private conversations, so block is offered',
      );
      sent.clear();
      await tester.tap(
        find.byKey(const ValueKey('chat-list-selection-overflow-block')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block user').last);
      await tester.pumpAndSettle();
      final blocks = sent
          .where((r) => r['@type'] == 'setMessageSenderBlockList')
          .toList();
      expect(blocks, hasLength(2));
      expect(blocks.map((r) => (r['sender_id'] as Map)['user_id']).toSet(), {
        7,
        8,
      });
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'dragging a pinned row in edit mode reorders it and commits once on drop',
    (tester) async {
      await pumpChatList(tester, updates);
      updates.add(pinnedChatFixture(201, 'Pinned A', 300));
      updates.add(pinnedChatFixture(202, 'Pinned B', 200));
      updates.add(pinnedChatFixture(203, 'Pinned C', 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      sent.clear();

      await _selectFromTrailing(tester, 'Pinned A');
      // Once in edit mode, a separate hold can pick up the pinned row.
      final gesture = await tester.startGesture(
        rowBodyCenter(tester, 'Pinned A'),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
      );
      // Drag down past Pinned B: the lifted row swaps slots once, and only a
      // single setPinnedChats goes out — on drop, never per crossed slot.
      final rowHeight = tester.getSize(find.text('Pinned A')).height + 28;
      await gesture.moveBy(Offset(0, rowHeight * 1.2));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(Offset(0, rowHeight * 0.4));
      await tester.pump(const Duration(milliseconds: 100));
      expect(sent.where((r) => r['@type'] == 'setPinnedChats'), isEmpty);
      await gesture.up();
      await tester.pumpAndSettle();
      final commits = sent
          .where((r) => r['@type'] == 'setPinnedChats')
          .toList();
      expect(commits, hasLength(1));
      expect(commits.single['chat_ids'], [202, 201, 203]);

      // Order visibly changed: Pinned B now leads the band.
      expect(
        tester.getTopLeft(find.text('Pinned B')).dy <
            tester.getTopLeft(find.text('Pinned A')).dy,
        isTrue,
      );
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'the drag proxy follows the finger above the list while the row hides',
    (tester) async {
      await pumpChatList(tester, updates);
      updates.add(pinnedChatFixture(231, 'Proxy A', 300));
      updates.add(pinnedChatFixture(232, 'Proxy B', 200));
      updates.add(pinnedChatFixture(233, 'Proxy C', 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      await _selectFromTrailing(tester, 'Proxy A');
      final gesture = await tester.startGesture(
        rowBodyCenter(tester, 'Proxy A'),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      final rowHeight = tester.getSize(find.text('Proxy A')).height + 28;

      // The row's slot position before the drag — the proxy must lift from
      // exactly here.
      // The row's top edge = the text's top minus the row's leading padding
      // (the title sits 13.5pt below the row's top edge in this row style).
      final rowTopBeforeLift =
          tester.getTopLeft(find.text('Proxy A').first).dy - 13.5;

      // Past the lift threshold the proxy exists, lifted from the row's slot
      // and already carrying the 20px the finger moved — glued from frame one.
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      final proxyFinder = find.byKey(const ValueKey('chat-list-drag-proxy'));
      expect(proxyFinder, findsOneWidget, reason: 'drag lifts a proxy');
      final proxyTopAfterLift = tester.getTopLeft(proxyFinder).dy;
      expect(
        proxyTopAfterLift,
        moreOrLessEquals(rowTopBeforeLift + 20, epsilon: 2),
        reason: 'proxy lifts from the row position and tracks the finger',
      );

      // Move further: the proxy moves by the same delta — glued to finger.
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      final proxyTopAfterMove = tester.getTopLeft(proxyFinder).dy;
      expect(
        proxyTopAfterMove - proxyTopAfterLift,
        moreOrLessEquals(30, epsilon: 1),
        reason: 'proxy must track the finger 1:1',
      );

      // Cross Pinned B's midpoint: the NEIGHBOUR begins an animated slide,
      // its on-screen position is BETWEEN old and new slot mid-drag (no
      // teleport flash), and it never leaves the screen (no blank band).
      await gesture.moveBy(Offset(0, rowHeight * 0.5 + 6));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      // The neighbour slides — mid-animation its pixel rise is strictly
      // between 0 and the full row extent: 0 means the animation never ran
      // (dead), the full extent means it teleported (zero duration). Both
      // flash; neither may happen.
      final neighbourText = find.text('Proxy B');
      expect(neighbourText, findsOneWidget);
      final slide = find
          .ancestor(of: neighbourText, matching: find.byType(AnimatedSlide))
          .first;
      final renderSlide =
          tester.renderObject(slide) as RenderFractionalTranslation;
      // translation.dy is a fraction of the child's height: gliding ONE row
      // aside is exactly -1.0. Mid-animation it sits strictly between 0
      // (dead — never left the slot) and 1.0 (teleport/landed).
      final rise = -renderSlide.translation.dy;
      expect(rise, greaterThan(0.05), reason: 'neighbour must leave its slot');
      expect(
        rise,
        lessThan(0.95),
        reason: 'neighbour must still be animating, not landed',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(proxyFinder, findsNothing, reason: 'drop removes the proxy');
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'a long press on a selected pinned row keeps it selected',
    (tester) async {
      await pumpChatList(tester, updates);
      updates.add(pinnedChatFixture(221, 'Keep A', 300));
      updates.add(pinnedChatFixture(222, 'Keep B', 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      // Enter edit mode on Keep A (it becomes selected)...
      await _selectFromTrailing(tester, 'Keep A');
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
      );
      expect(find.text('1'), findsWidgets, reason: 'Keep A is selected');

      // ...then long press the SAME selected pinned row again and lift
      // without dragging: the gesture belongs to reorder only, so it must
      // NOT toggle the membership off (the reference client onItemLongClick returns
      // early for a pinned row while the action mode is showing).
      final second = await tester.startGesture(rowBodyCenter(tester, 'Keep A'));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      await second.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-list-selection-header')),
        findsOneWidget,
        reason: 'edit mode must survive',
      );
      expect(
        find.text('1'),
        findsWidgets,
        reason: 'still exactly one selected',
      );
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'a selected pinned row can also be dragged',
    (tester) async {
      await pumpChatList(tester, updates);
      updates.add(pinnedChatFixture(211, 'Sel A', 300));
      updates.add(pinnedChatFixture(212, 'Sel B', 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      sent.clear();

      // Enter edit mode on Sel A (now selected), then long press it again and
      // drag: membership must not block the drag.
      await _selectFromTrailing(tester, 'Sel A');
      final gesture = await tester.startGesture(rowBodyCenter(tester, 'Sel A'));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsWidgets);

      final rowHeight = tester.getSize(find.text('Sel A')).height + 28;
      await gesture.moveBy(Offset(0, rowHeight * 1.2));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final commits = sent
          .where((r) => r['@type'] == 'setPinnedChats')
          .toList();
      expect(commits, hasLength(1));
      expect(commits.single['chat_ids'], [212, 211]);
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

Future<void> _selectFromTrailing(WidgetTester tester, String title) async {
  await tester.longPressAt(rowTrailingCenter(tester, title));
  await tester.pumpAndSettle();
}

Offset rowTrailingCenter(WidgetTester tester, String title) {
  final row = find.ancestor(
    of: find.text(title),
    matching: find.byType(ChatRowView),
  );
  return tester.getRect(row).centerRight - const Offset(8, 0);
}

Offset rowAvatarCenter(WidgetTester tester, String title) {
  final text = tester.getTopLeft(find.text(title));
  // The title starts after inset(16) + avatar(49) + gap(12) = 77pt; the
  // avatar's center sits 16 + 24.5 = 40.5pt from the row's left edge.
  return Offset(text.dx - 77 + 40.5, text.dy + 12);
}

Offset rowBodyCenter(WidgetTester tester, String title) {
  final topLeft = tester.getTopLeft(find.text(title));
  // Left of the trailing hit strip (a third of the row at most), so this is
  // the row body rather than the time/pin/mute column.
  return Offset(topLeft.dx + 160, topLeft.dy + 6);
}

Future<void> pumpChatList(
  WidgetTester tester,
  StreamController<Map<String, dynamic>> updates, {
  ValueChanged<ChatListSelection>? onChatSelected,
  bool withUnreadActivity = false,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width * 3, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({'communitiesEnabled': false});
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = AccountStore(prefs);
  addTearDown(theme.dispose);
  addTearDown(accounts.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeController>.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        home: Scaffold(body: ChatListView(onChatSelected: onChatSelected)),
      ),
    ),
  );

  updates.add({
    '@type': 'updateConnectionState',
    'state': {'@type': 'connectionStateReady'},
  });
  updates.add({
    '@type': 'updateNewChat',
    'chat': {
      '@type': 'chat',
      'id': 101,
      'title': 'Chat 1',
      'type': {'@type': 'chatTypePrivate', 'user_id': 7},
      'last_message': {
        '@type': 'message',
        'id': 10,
        'chat_id': 101,
        'date': 10,
        'is_outgoing': false,
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'hi', 'entities': []},
        },
      },
      'positions': [
        {
          '@type': 'chatPosition',
          'list': {'@type': 'chatListMain'},
          'order': 100,
          'is_pinned': false,
        },
      ],
    },
  });
  updates.add({
    '@type': 'updateNewChat',
    'chat': {
      '@type': 'chat',
      'id': 102,
      'title': 'Chat 2',
      'type': {'@type': 'chatTypePrivate', 'user_id': 8},
      if (withUnreadActivity) 'unread_mention_count': 93,
      if (withUnreadActivity) 'unread_reaction_count': 54,
      'last_message': {
        '@type': 'message',
        'id': 11,
        'chat_id': 102,
        'date': 0,
        'is_outgoing': false,
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'yo', 'entities': []},
        },
      },
      'positions': [
        {
          '@type': 'chatPosition',
          'list': {'@type': 'chatListMain'},
          'order': 90,
          'is_pinned': false,
        },
      ],
    },
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pumpAndSettle();
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

/// Chat payloads with pinned positions, for the drag-reorder tests.
Map<String, dynamic> pinnedChatFixture(int id, String title, int order) => {
  '@type': 'updateNewChat',
  'chat': {
    '@type': 'chat',
    'id': id,
    'title': title,
    'type': {'@type': 'chatTypePrivate', 'user_id': id},
    'last_message': {
      '@type': 'message',
      'id': order,
      'chat_id': id,
      'date': order,
      'is_outgoing': false,
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'm$id', 'entities': []},
      },
    },
    'positions': [
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListMain'},
        'order': order,
        'is_pinned': true,
      },
    ],
  },
};
