//
//  bot_topic_tab_strip_test.dart
//
//  The topic tab strip must borrow the chat list's folder-tab language:
//  an "All" tab first, per-topic tabs with the folder-style unread badge
//  pill, and the 4pt selection indicator under the chosen tab only. Its
//  scroll offset must survive a topic switch, because opening a topic
//  rebuilds the whole transcript beneath it.
//

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/channels/topic_navigation.dart';
import 'package:mithka/channels/topic_tabs_placement.dart';
import 'package:mithka/components/app_icons.dart';
import 'package:mithka/components/ui_components.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _botChatAllTabKey = ValueKey('topic-tab-all');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget stripHost({
    required List<TopicNavigationItem> topics,
    required int chatId,
    int? selectedTopicId,
    bool showUnreadBadges = true,
    bool isLoading = false,
    ValueChanged<int?>? onSelected,
    void Function(TopicNavigationItem topic, Rect anchor)? onLongPress,
    TopicTabsPlacement placement = TopicTabsPlacement.top,
    VoidCallback? onTogglePlacement,
    bool reordering = false,
    ValueChanged<List<int>>? onReorder,
    VoidCallback? onReorderDone,
    bool canCreateTopics = true,
  }) => MaterialApp(
    theme: ThemeData(extensions: [AppColors.light]),
    locale: const Locale('en'),
    localizationsDelegates: const [AppLocalizations.delegate],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: TopicTabStrip(
        chatId: chatId,
        topics: topics,
        selectedTopicId: selectedTopicId,
        showUnreadBadges: showUnreadBadges,
        isLoading: isLoading,
        onSelected: onSelected ?? (_) {},
        onLongPress: onLongPress,
        placement: placement,
        onTogglePlacement: onTogglePlacement,
        reordering: reordering,
        onReorder: onReorder,
        onReorderDone: onReorderDone,
        canCreateTopics: canCreateTopics,
      ),
    ),
  );

  Widget sideBarHost({
    required List<TopicNavigationItem> topics,
    required int chatId,
    int? selectedTopicId,
    bool showUnreadBadges = true,
    bool isLoading = false,
    ValueChanged<int?>? onSelected,
    void Function(TopicNavigationItem topic, Rect anchor)? onLongPress,
    TopicTabsPlacement placement = TopicTabsPlacement.side,
    VoidCallback? onTogglePlacement,
    ValueChanged<int>? onMarkRead,
    Widget? trailing,
    Key? boundaryKey,
    bool canCreateTopics = true,
  }) => RepaintBoundary(
    key: boundaryKey,
    child: MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      locale: const Locale('en'),
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          height: 600,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TopicTabsSideBar(
                chatId: chatId,
                topics: topics,
                selectedTopicId: selectedTopicId,
                showUnreadBadges: showUnreadBadges,
                isLoading: isLoading,
                onSelected: onSelected ?? (_) {},
                onLongPress: onLongPress,
                onTogglePlacement: onTogglePlacement,
                onMarkRead: onMarkRead,
                canCreateTopics: canCreateTopics,
              ),
              Expanded(child: trailing ?? const SizedBox()),
            ],
          ),
        ),
      ),
    ),
  );

  final topics = [
    const TopicNavigationItem(id: 10, name: 'Support', unreadCount: 3),
    const TopicNavigationItem(
      id: 20,
      name: 'FAQ',
      unreadCount: 150,
      isMuted: true,
    ),
  ];

  final manyTopics = [
    for (var i = 1; i <= 8; i++)
      TopicNavigationItem(id: i * 10, name: 'Topic $i'),
  ];

  testWidgets('renders All tab first, then topic tabs with badges', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      stripHost(chatId: 1, topics: topics, selectedTopicId: 10),
    );

    expect(find.byKey(_botChatAllTabKey), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Support'), findsOneWidget);
    expect(find.text('FAQ'), findsOneWidget);
    // Folder-style badge pills after each topic label.
    expect(find.byType(UnreadBadge), findsNWidgets(2));
    expect(find.byKey(const ValueKey('topic-tab-unread-10')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-tab-unread-10')),
        matching: find.text('3'),
      ),
      findsOneWidget,
    );
    // The overflow cap matches the folder badge default (99+).
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-tab-unread-20')),
        matching: find.text('99+'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the All tab wears the filled accent rounded rectangle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      stripHost(chatId: 1, topics: topics, selectedTopicId: 10),
    );

    // The All pseudo-tab is a filled accent rounded rectangle (no stroke),
    // separate from the underline form the topic tabs keep.
    final allTab = find.byKey(_botChatAllTabKey);
    expect(allTab, findsOneWidget);
    final decorations = find
        .descendant(of: allTab, matching: find.byType(Container))
        .evaluate()
        .map((e) => (e.widget as Container).decoration)
        .whereType<BoxDecoration>()
        .toList();
    expect(decorations, isNotEmpty);
    final tiles = decorations
        .where((d) => d.color != null && d.border == null)
        .toList();
    expect(tiles, isNotEmpty);
    // The accent box wraps the compose glyph alone: square and small, with
    // the label riding beside it, like the reference tile.
    final tileBox = tester.getRect(
      find.descendant(of: allTab, matching: find.byType(Container)).first,
    );
    expect(tileBox.width, closeTo(tileBox.height, 0.5));
    expect(tileBox.width, lessThan(34));
    // The topic tabs keep the underline indicator — a thin bar, never a
    // filled tile wrapping the label.
    final supportTab = find.byKey(const ValueKey('topic-tab-10'));
    expect(supportTab, findsOneWidget);
    final supportTileHeights = find
        .descendant(of: supportTab, matching: find.byType(Container))
        .evaluate()
        .map((e) => e.widget as Container)
        .where(
          (w) =>
              w.constraints is BoxConstraints &&
              (w.constraints as BoxConstraints).hasBoundedHeight,
        )
        .map((w) => (w.constraints as BoxConstraints).maxHeight);
    // No topic tab carries a boxy filled tile: only the 4px underline bar
    // is a fixed-height colored box.
    expect(supportTileHeights.where((h) => h > 8).isEmpty, isTrue);
  });

  testWidgets('the side rail paints its unread badge whole', (tester) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      sideBarHost(chatId: 7, topics: topics, selectedTopicId: 10),
    );
    // The rail is 64dp wide and each glyph slot is 34dp tall, yet the pill's
    // hit box is 32dp and paints itself outside that box by design. A clipping
    // slot cut the badge's top and right edge off.
    // The visual pill is the badge's Text inside its own Container, not the
    // 32dp hit box (which is deliberately larger and centred differently).
    final rail = tester.getRect(find.byType(TopicTabsSideBar));
    final label = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('topic-tab-unread-10')),
        matching: find.text('3'),
      ),
    );
    // The pill's own painted box: the Container directly above the Text.
    final pill = tester.getRect(
      find.ancestor(of: find.text('3'), matching: find.byType(Container)).first,
    );
    debugPrint(
      'GEO rail=$rail pill=$pill '
      'overflowRight=${pill.right - rail.right} '
      'overflowTop=${rail.top - pill.top}',
    );
    expect(
      pill.top,
      greaterThanOrEqualTo(rail.top - 0.5),
      reason: 'the pill is drawn whole inside the rail',
    );
    expect(
      pill.right,
      lessThanOrEqualTo(rail.right + 0.5),
      reason: 'the pill is not clipped by the rail\'s trailing edge',
    );
    expect(
      rail.contains(label.center),
      isTrue,
      reason: 'the counter text is inside the rail',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a dragged side-rail badge leaves the rail whole', (
    tester,
  ) async {
    // Dragging the pill is how a topic's unread counter is cleared. The pill
    // paints past the 64dp rail while it travels; inside the rail's ListView
    // that outer part was clipped and every later row painted over it. The
    // flying copy comes from the root overlay, so it must stay whole.
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      sideBarHost(
        chatId: 77,
        topics: topics,
        selectedTopicId: 10,
        onMarkRead: (_) {},
        boundaryKey: const ValueKey('rail-page'),
        trailing: const ColoredBox(color: Color(0xFF00FF00)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final rail = tester.getRect(find.byType(TopicTabsSideBar));
    final badge = tester.getRect(
      find.byKey(const ValueKey('topic-tab-unread-10')),
    );
    final pillCentre = Offset(badge.right - 9, badge.top + 9);
    final gesture = await tester.startGesture(pillCentre);
    await tester.pump();
    // Past the rail's trailing edge, under the 46dp break distance.
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();

    expect(
      find.byKey(UnreadBadge.flyingBadgeKey),
      findsOneWidget,
      reason: 'the drag lifts the pill into the root overlay',
    );

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('rail-page')),
    );
    late final ui.Image image;
    late final ByteData pixels;
    await tester.runAsync(() async {
      image = await boundary.toImage();
      pixels = (await image.toByteData())!;
    });
    // Count the flown pill (its ring, the counter glyph is a white block in
    // widget tests) and the tether, across the pane that sits right of the
    // rail. Nothing of it may survive there if it is still painted inside the
    // rail's ListView.
    var badgePixels = 0;
    for (var x = 66; x <= 92; x += 2) {
      for (var y = 108; y <= 132; y += 2) {
        final index = (y * image.width + x) * 4;
        final r = pixels.getUint8(index);
        final g = pixels.getUint8(index + 1);
        final b = pixels.getUint8(index + 2);
        if (r > 200 && g < 160 && b < 160) badgePixels++;
      }
    }
    expect(
      badgePixels,
      greaterThan(4),
      reason:
          'the pill is painted whole past the rail edge '
          '(rail=$rail badge=$badge)',
    );

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 250));
    image.dispose();
  });

  testWidgets('an unread badge never grows the strip', (tester) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(stripHost(chatId: 3, topics: topics));
    final plain = tester.getSize(find.byType(TopicTabStrip));

    // The pill's touch box is taller than the tab's label row. It has to stay
    // inside the bar: a badge that grows the strip pushes the transcript down
    // (and, at the bottom placement, lifts the composer) on arrival.
    await tester.pumpWidget(stripHost(chatId: 4, topics: topics));
    final badged = tester.getSize(find.byType(TopicTabStrip));

    expect(badged.height, plain.height);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unread badge never grows the strip at a given text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget host(List<TopicNavigationItem> items, double scale) => MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: stripHost(chatId: 5, topics: items),
    );

    final quiet = [
      for (final topic in topics)
        TopicNavigationItem(
          id: topic.id,
          name: topic.name,
          iconCustomEmojiId: topic.iconCustomEmojiId,
          iconColor: topic.iconColor,
          lastPreview: topic.lastPreview,
          lastSender: topic.lastSender,
          lastMessageDate: topic.lastMessageDate,
        ),
    ];

    for (final scale in <double>[1.0, 1.4, 1.8, 2.2]) {
      await tester.pumpWidget(host(quiet, scale));
      final plain = tester.getSize(find.byType(TopicTabStrip));
      await tester.pumpWidget(host(topics, scale));
      final badged = tester.getSize(find.byType(TopicTabStrip));
      // ignore: avoid_print
      print('PROBE scale=$scale plain=$plain badged=$badged');
      expect(
        badged.height,
        plain.height,
        reason: 'the unread pill must not grow the tab strip (scale $scale)',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a badge never grows the strip at any text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    List<TopicNavigationItem> withUnread(int unread) => [
      for (final topic in topics)
        TopicNavigationItem(
          id: topic.id,
          name: topic.name,
          iconCustomEmojiId: topic.iconCustomEmojiId,
          iconColor: topic.iconColor,
          unreadCount: unread,
          lastPreview: topic.lastPreview,
          lastSender: topic.lastSender,
          lastMessageDate: topic.lastMessageDate,
        ),
    ];

    Widget host(int unread, double scale) => MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: stripHost(chatId: 6, topics: withUnread(unread)),
    );

    for (final scale in <double>[1.0, 1.4, 1.8, 2.2]) {
      await tester.pumpWidget(host(0, scale));
      final plain = tester.getSize(find.byType(TopicTabStrip));
      await tester.pumpWidget(host(9, scale));
      final badged = tester.getSize(find.byType(TopicTabStrip));
      expect(
        badged.height,
        plain.height,
        reason: 'the unread pill must not reserve height (scale $scale)',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a badge never grows a side bar row', (tester) async {
    tester.view.physicalSize = const Size(600, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    List<TopicNavigationItem> withUnread(int unread) => [
      for (final topic in topics)
        TopicNavigationItem(
          id: topic.id,
          name: topic.name,
          iconCustomEmojiId: topic.iconCustomEmojiId,
          iconColor: topic.iconColor,
          unreadCount: unread,
          lastPreview: topic.lastPreview,
          lastSender: topic.lastSender,
          lastMessageDate: topic.lastMessageDate,
        ),
    ];

    await tester.pumpWidget(sideBarHost(chatId: 7, topics: withUnread(0)));
    final plain = tester.getSize(find.byType(TopicTabsSideBar));

    await tester.pumpWidget(sideBarHost(chatId: 8, topics: withUnread(9)));
    final badged = tester.getSize(find.byType(TopicTabsSideBar));

    // The rail is a fixed 600dp column here; its width must not move, and the
    // rows must not change height when a badge appears.
    expect(badged.width, TopicTabsSideBar.barWidth);
    expect(badged.height, plain.height);
    expect(tester.takeException(), isNull);
  });

  testWidgets('honours the folder badge visibility setting', (tester) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      stripHost(chatId: 2, topics: topics, showUnreadBadges: false),
    );
    expect(find.byType(UnreadBadge), findsNothing);
  });

  testWidgets('long press reports the topic tab and its rect, never All', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final pressed = <int>[];
    Rect? anchor;
    await tester.pumpWidget(
      stripHost(
        chatId: 3,
        topics: topics,
        onLongPress: (topic, rect) {
          pressed.add(topic.id);
          anchor = rect;
        },
      ),
    );

    final tab = find.byKey(const ValueKey('topic-tab-10'));
    final tabRect = tester.getRect(tab);
    await tester.longPress(tab);
    expect(pressed, [10]);
    // The host hangs its menu off the tab itself, so the reported anchor is
    // the tab's own box, not the strip or the touch point.
    expect(anchor!.left, closeTo(tabRect.left, 0.01));
    expect(anchor!.top, closeTo(tabRect.top, 0.01));
    expect(anchor!.width, closeTo(tabRect.width, 0.01));
    expect(anchor!.height, closeTo(tabRect.height, 0.01));

    // The All pseudo-topic has nothing to manage.
    await tester.longPress(find.byKey(_botChatAllTabKey));
    expect(pressed, [10]);
  });

  // `isLoading` only fires while the topic page is empty, so the placeholder
  // is the last slot and the strip is ["All", placeholder]. Reading topics[0]
  // there used to throw, and Flutter swaps a failed list item for an error
  // box — release builds paint that as an opaque grey block over the right
  // side of the bar, in both light and dark themes.
  testWidgets('loading with an empty topic page shows no error box', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      stripHost(chatId: 9, topics: const [], isLoading: true),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    // The "All" tab stays put while the page is in flight.
    expect(find.byKey(_botChatAllTabKey), findsOneWidget);
    // The bar spans the full width so the header colour covers all of it.
    expect(tester.getSize(find.byType(TopicTabStrip)).width, 390);
  });

  testWidgets('selection follows the open transcript and taps switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final selections = <int?>[];
    await tester.pumpWidget(
      stripHost(
        chatId: 3,
        topics: topics,
        selectedTopicId: 20,
        onSelected: selections.add,
      ),
    );

    // The selected tab's 4pt indicator paints solid brand; the unselected
    // tabs keep the fully transparent variant, so exactly one is lit.
    final lit = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == AppTheme.brand &&
          (widget.constraints is BoxConstraints) &&
          (widget.constraints as BoxConstraints).maxHeight == 4,
    );
    expect(lit, findsOneWidget);

    await tester.tap(find.text('Support'));
    await tester.pump();
    expect(selections, equals([10]));

    await tester.tap(find.text('All'));
    await tester.pump();
    expect(selections, equals([10, null]));
  });

  // Opening a topic replaces the whole ChatView (its state reads the topic
  // once), so the strip is a brand-new widget/state each time. The offset
  // memory is the only thing carrying the user's scroll position across.
  testWidgets('scroll offset survives a topic switch (transcript rebuild)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TopicTabStripScrollMemory.resetForTesting();

    int? selected = 10;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => stripHost(
          chatId: 7,
          topics: manyTopics,
          selectedTopicId: selected,
          onSelected: (id) => setState(() => selected = id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Scroll the strip so several topics sit off-screen to the right.
    await tester.drag(find.byType(TopicTabStrip), const Offset(-260, 0));
    await tester.pumpAndSettle();
    final offsetBefore = TopicTabStripScrollMemory.read(7);
    expect(offsetBefore, isNotNull);
    expect(offsetBefore! > 0, isTrue, reason: 'strip must be scrolled');

    // The transcript swap: fresh strip state, different selected topic.
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => stripHost(
          chatId: 7,
          topics: manyTopics,
          selectedTopicId: 80,
          onSelected: (id) => setState(() => selected = id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      TopicTabStripScrollMemory.read(7),
      closeTo(offsetBefore, 0.5),
      reason: 'switching topics must not move the tab strip',
    );
    // And the live scroll position reflects the memory, not a reset to 0.
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TopicTabStrip),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, closeTo(offsetBefore, 0.5));
  });

  testWidgets('the placement toggle walks top, side, bottom and back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var toggles = 0;
    await tester.pumpWidget(
      stripHost(chatId: 11, topics: topics, onTogglePlacement: () => toggles++),
    );

    // Tabs on top offer the reference client's first step: dock at the side.
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppIcon && identical(widget.icon, HeroAppIcons.arrowLeft),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic-tabs-placement-toggle')));
    expect(toggles, 1);

    // The side bar's own control offers the way down to the composer.
    await tester.pumpWidget(
      sideBarHost(
        chatId: 11,
        topics: topics,
        onTogglePlacement: () => toggles++,
      ),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppIcon && identical(widget.icon, HeroAppIcons.arrowDown),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic-tabs-placement-toggle')));
    expect(toggles, 2);

    // Tabs above the composer offer the way back up.
    await tester.pumpWidget(
      stripHost(
        chatId: 11,
        topics: topics,
        placement: TopicTabsPlacement.bottom,
        onTogglePlacement: () => toggles++,
      ),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppIcon && identical(widget.icon, HeroAppIcons.arrowUp),
      ),
      findsOneWidget,
    );
  });

  testWidgets('reorder mode drags only pinned tabs and closes on Done', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final pinnedTopics = [
      const TopicNavigationItem(id: 10, name: 'Pinned A', isPinned: true),
      const TopicNavigationItem(id: 20, name: 'Pinned B', isPinned: true),
      const TopicNavigationItem(id: 30, name: 'Recent'),
    ];
    var done = 0;
    List<int>? reordered;
    await tester.pumpWidget(
      stripHost(
        chatId: 12,
        topics: pinnedTopics,
        reordering: true,
        onReorder: (ids) => reordered = ids,
        onReorderDone: () => done++,
      ),
    );

    expect(find.byKey(const ValueKey('topic-tabs-reorder')), findsOneWidget);
    // Unpinned topics stay out of the draggable block, and the All tab is not
    // part of the pin order.
    expect(find.text('Pinned A'), findsOneWidget);
    expect(find.text('Pinned B'), findsOneWidget);
    expect(find.text('Recent'), findsNothing);
    expect(find.byKey(const ValueKey('topic-tab-all')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic-tabs-placement-toggle')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('topic-tabs-reorder-done')));
    expect(done, 1);
    expect(reordered, isNull);
  });

  test('a drag move rewrites only the pinned order', () {
    expect(reorderPinnedTopicIds([10, 20, 30], 0, 2), [20, 30, 10]);
    expect(reorderPinnedTopicIds([10, 20, 30], 2, 0), [30, 10, 20]);
    // Out-of-range requests leave the order alone.
    expect(reorderPinnedTopicIds([10, 20], 5, 0), [10, 20]);
  });

  // The reference client's side tabs (`TopicsTabsView`'s `VerticalTabView`s): a 64dp
  // column docked at the conversation's left edge, the glyph above up to
  // three lines of the name, the unread pill on the glyph and the brand bar
  // on the selected row's left edge.
  testWidgets('the side bar docks 64dp wide with icon-over-name tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      sideBarHost(chatId: 21, topics: topics, selectedTopicId: 10),
    );

    expect(tester.getSize(find.byType(TopicTabsSideBar)).width, 64);
    expect(find.byKey(const ValueKey('topic-tabs-side-bar')), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Support'), findsOneWidget);
    expect(find.text('FAQ'), findsOneWidget);
    expect(find.byType(UnreadBadge), findsNWidgets(2));

    // The selected row carries the brand bar on its left edge; the other rows
    // stay plain.
    final brandBars = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == AppTheme.brand &&
          widget.constraints is BoxConstraints &&
          (widget.constraints as BoxConstraints).maxWidth == 3,
    );
    expect(brandBars, findsOneWidget);
  });

  testWidgets('side bar taps and long presses resolve their topic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final selections = <int?>[];
    final pressed = <int>[];
    await tester.pumpWidget(
      sideBarHost(
        chatId: 22,
        topics: topics,
        onSelected: selections.add,
        onLongPress: (topic, _) => pressed.add(topic.id),
      ),
    );

    await tester.tap(find.text('Support'));
    await tester.pump();
    expect(selections, [10]);

    await tester.longPress(find.byKey(const ValueKey('topic-tab-10')));
    expect(pressed, [10]);

    // The All pseudo-topic has nothing to manage.
    await tester.longPress(find.byKey(_botChatAllTabKey));
    expect(pressed, [10]);
  });

  testWidgets('the side bar keeps an empty topic page quiet', (tester) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      sideBarHost(chatId: 23, topics: const [], isLoading: true),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byKey(_botChatAllTabKey), findsOneWidget);
  });

  testWidgets('side reorder drags the pinned topics and closes on Done', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final pinnedTopics = [
      const TopicNavigationItem(id: 10, name: 'Pinned A', isPinned: true),
      const TopicNavigationItem(id: 20, name: 'Pinned B', isPinned: true),
      const TopicNavigationItem(id: 30, name: 'Recent'),
    ];
    var done = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: Row(
              children: [
                TopicTabsSideBar(
                  chatId: 24,
                  topics: pinnedTopics,
                  selectedTopicId: 10,
                  onSelected: (_) {},
                  reordering: true,
                  onReorder: (_) {},
                  onReorderDone: () => done++,
                ),
                const Expanded(child: SizedBox()),
              ],
            ),
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('topic-tabs-side-reorder')),
      findsOneWidget,
    );
    expect(find.text('Pinned A'), findsOneWidget);
    expect(find.text('Pinned B'), findsOneWidget);
    expect(find.text('Recent'), findsNothing);
    expect(
      find.byKey(const ValueKey('topic-tabs-placement-toggle')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('topic-tabs-reorder-done')));
    expect(done, 1);
  });

  testWidgets('the All tab drops the compose glyph without topic rights', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Finder allTabIcon(AppIconData icon) => find.descendant(
      of: find.byKey(_botChatAllTabKey),
      matching: find.byWidgetPredicate(
        (widget) => widget is AppIcon && identical(widget.icon, icon),
      ),
    );

    // With the right to start a topic the All tab keeps the compose tile.
    await tester.pumpWidget(
      stripHost(chatId: 1, topics: topics, selectedTopicId: 10),
    );
    expect(allTabIcon(HeroAppIcons.penToSquare), findsOneWidget);
    expect(allTabIcon(HeroAppIcons.inbox), findsNothing);

    // Without it the tile must not promise a create action: the neutral
    // inbox glyph replaces the compose glyph, in the strip and the rail.
    await tester.pumpWidget(
      stripHost(
        chatId: 1,
        topics: topics,
        selectedTopicId: 10,
        canCreateTopics: false,
      ),
    );
    expect(allTabIcon(HeroAppIcons.penToSquare), findsNothing);
    expect(allTabIcon(HeroAppIcons.inbox), findsOneWidget);

    await tester.pumpWidget(
      sideBarHost(
        chatId: 1,
        topics: topics,
        selectedTopicId: 10,
        canCreateTopics: false,
      ),
    );
    expect(allTabIcon(HeroAppIcons.penToSquare), findsNothing);
    expect(allTabIcon(HeroAppIcons.inbox), findsOneWidget);
  });

  test('the placement store round-trips the side home', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TopicTabsPlacementStore.shared;
    store.resetForTesting();
    await store.save(0, 42, TopicTabsPlacement.side);
    expect(store.placementFor(0, 42), TopicTabsPlacement.side);
    expect(await store.load(0, 42), TopicTabsPlacement.side);
    await store.save(0, 42, TopicTabsPlacement.bottom);
    expect(await store.load(0, 42), TopicTabsPlacement.bottom);
    // The reference client's cycle order is top → side → bottom → top.
    expect(
      nextTopicTabsPlacement(TopicTabsPlacement.top),
      TopicTabsPlacement.side,
    );
    expect(
      nextTopicTabsPlacement(TopicTabsPlacement.side),
      TopicTabsPlacement.bottom,
    );
    expect(
      nextTopicTabsPlacement(TopicTabsPlacement.bottom),
      TopicTabsPlacement.top,
    );
  });
}
