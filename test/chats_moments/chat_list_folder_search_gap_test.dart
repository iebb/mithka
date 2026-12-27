import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/scaled_app_view.dart';
import 'package:mithka/app/top_corner_cluster.dart';
import 'package:mithka/chats/chat_list_view.dart';
import 'package:mithka/l10n/app_localizations.dart';
import 'package:mithka/tdlib/td_client.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _closedDuo = TopOcclusionData(
  safeTop: 82,
  statusBarBottom: 2,
  windowWidth: 466,
  regions: [Rect.fromLTWH(266, 0, 200, 82), Rect.fromLTWH(399.7, 29.3, 37, 37)],
);

const _openedDuo = TopOcclusionData(
  safeTop: 82,
  statusBarBottom: 2,
  windowWidth: 951,
  regions: [Rect.fromLTWH(807, 0, 144, 82)],
);

final _add = find.byKey(const ValueKey('chat-list-header-add-hit'));
final _avatar = find.byKey(const ValueKey('chat-list-header-avatar-hit'));
final _lane = find.byKey(const ValueKey('chat-folder-tabs-lane'));
final _visual = find.byKey(const ValueKey('chat-folder-tabs-visual'));
final _search = find.byKey(const ValueKey('chat-list-inline-search'));
final _searchHit = find.byKey(const ValueKey('chat-list-search-hit'));

/// Exact distance from the folder tab bar's single bottom divider
/// (`chat-folder-tabs-visual` bottom == lane bottom) to the visible search
/// pill top, in virtual points (window points multiply by interface scale):
/// the 4pt (`AppSpacing.xs`) top inset inside the search container's
/// continuous `listHeaderTint` wash. There is no extra divider or
/// background-coloured tail between them.
const _expectedDividerToPillGap = 4.0;

Map<String, dynamic> _chat(int index) {
  final id = 100 + index;
  return {
    '@type': 'chat',
    'id': id,
    'title': 'Row chat $index',
    'type': {'@type': 'chatTypePrivate', 'user_id': 2000 + id},
    'last_message': {
      '@type': 'message',
      'id': id * 10,
      'chat_id': id,
      'date': 1000 - index,
      'is_outgoing': false,
      'content': {
        '@type': 'messageText',
        'text': {
          '@type': 'formattedText',
          'text': 'hi',
          'entities': <Object>[],
        },
      },
    },
    'positions': [
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListMain'},
        'order': 1000 - index,
        'is_pinned': false,
      },
    ],
  };
}

void main() {
  final updates = StreamController<Map<String, dynamic>>.broadcast();
  setUpAll(() {
    TdClient.shared.configureProxy(
      TdClientProxyTransport(
        accountSlot: 0,
        query: (request) async => switch (request['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Tester'},
          'getConnectionState' => {'@type': 'connectionStateReady'},
          _ => {'@type': 'ok'},
        },
        send: (_) async {},
        updates: updates.stream,
      ),
    );
  });
  tearDownAll(() async {
    await TdClient.shared.closeProxy();
    await updates.close();
  });

  void expectContinuousHeaderWashAndCompactGap(
    WidgetTester tester, {
    required double interfaceScale,
  }) {
    expect(_visual, findsOneWidget);
    expect(_lane, findsOneWidget);
    expect(_search, findsOneWidget);
    expect(_searchHit, findsOneWidget);

    final laneRect = tester.getRect(_lane);
    final visualRect = tester.getRect(_visual);
    final searchRect = tester.getRect(_search);
    final hitRect = tester.getRect(_searchHit);

    // The visual tab bar is the full lane: one wash and its single divider
    // at the lane bottom, meeting the tinted search container flush below.
    expect(visualRect.height, closeTo(laneRect.height, 0.5));
    expect(visualRect.bottom, moreOrLessEquals(laneRect.bottom));
    expect(laneRect.bottom, moreOrLessEquals(searchRect.top, epsilon: 0.5));

    final searchContainer = tester.widget<Container>(_search);
    expect(searchContainer.color, AppColors.light.listHeaderTint);
    final visualBox = tester.widget<DecoratedBox>(_visual);
    final visualDeco = visualBox.decoration as BoxDecoration;
    expect(visualDeco.color, AppColors.light.listHeaderTint);
    expect(visualDeco.border!.bottom.color, AppColors.light.divider);

    // Compact, exact divider-to-pill distance: 4pt in virtual coordinates.
    final gap = hitRect.top - visualRect.bottom;
    expect(
      gap,
      moreOrLessEquals(
        _expectedDividerToPillGap * interfaceScale,
        epsilon: 0.5,
      ),
    );
    expect(gap, lessThan(6 * interfaceScale));

    // The search slot reserved by the list matches the rendered search
    // container exactly, so the pill never overlaps the first chat row.
    final firstRowText = tester.getRect(find.text('Row chat 0'));
    expect(searchRect.height, greaterThan(hitRect.height));
    expect(firstRowText.top, greaterThanOrEqualTo(searchRect.bottom - 0.5));
    expect(hitRect.bottom, lessThan(firstRowText.top));
  }

  for (final (label, interfaceScale, textScale) in const [
    ('scale 1', 1.0, 1.0),
    ('interface scale 1.483', 1.483, 1.0),
    ('text scale 1.6', 1.0, 1.6),
  ]) {
    testWidgets(
      'off Duo: folder strip and search form one header surface at $label',
      (tester) async {
        await _pumpChatList(
          tester,
          updates,
          folders: true,
          showSearch: true,
          topInset: 62,
          interfaceScale: interfaceScale,
          textScale: textScale,
        );
        expect(tester.takeException(), isNull);
        expectContinuousHeaderWashAndCompactGap(
          tester,
          interfaceScale: interfaceScale,
        );
        await _dispose(tester);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  for (final (name, occlusion) in const [
    ('closed', _closedDuo),
    ('opened', _openedDuo),
  ]) {
    for (final scale in const [1.0, 1.483]) {
      testWidgets(
        '$name Duo at scale $scale: no blank seam and Duo + clears search',
        (tester) async {
          final width = occlusion.windowWidth;
          await _pumpChatList(
            tester,
            updates,
            folders: true,
            showSearch: true,
            size: Size(width, name == 'closed' ? 1000 : 669),
            topInset: 82,
            interfaceScale: scale,
            occlusion: occlusion,
          );
          expect(tester.takeException(), isNull);
          expectContinuousHeaderWashAndCompactGap(
            tester,
            interfaceScale: scale,
          );

          final add = tester.getRect(_add);
          final avatar = tester.getRect(_avatar);
          final searchHit = tester.getRect(_searchHit);
          final tabs = tester.getRect(
            find.byKey(const ValueKey('chat-folder-tabs')),
          );
          expect(add.width, moreOrLessEquals(44 * scale));
          expect(add.height, moreOrLessEquals(44 * scale));
          expect(add.right, moreOrLessEquals(width - 16 * scale, epsilon: 0.5));
          expect(
            add.center.dy,
            moreOrLessEquals(
              tester.getCenter(find.text('Work')).dy,
              epsilon: 1,
            ),
          );
          expect(add.top, greaterThan(avatar.bottom));
          expect(tabs.right, lessThanOrEqualTo(add.left + 0.5));
          expect(find.byType(ShaderMask), findsOneWidget);

          // The 44pt + target spans the full 44pt tab lane (lane.top to
          // lane.bottom), while the search hit box starts 4pt below the
          // lane bottom: tap targets never overlap.
          expect(add.bottom, lessThan(searchHit.top));
          expect(tester.takeException(), isNull);
          await _dispose(tester);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets(
    'folder tab capsules and labels sit centered in the full tab lane',
    (tester) async {
      for (final (name, size, topInset, scale, occlusion)
          in <(String, Size, double, double, TopOcclusionData?)>[
            ('off Duo scale 1', const Size(440, 956), 62, 1.0, null),
            ('off Duo scale 1.483', const Size(440, 956), 62, 1.483, null),
            ('closed Duo scale 1', const Size(466, 1000), 82, 1.0, _closedDuo),
            (
              'closed Duo scale 1.483',
              const Size(466, 1000),
              82,
              1.483,
              _closedDuo,
            ),
            ('opened Duo scale 1', const Size(951, 669), 82, 1.0, _openedDuo),
            (
              'opened Duo scale 1.483',
              const Size(951, 669),
              82,
              1.483,
              _openedDuo,
            ),
          ]) {
        await _pumpChatList(
          tester,
          updates,
          folders: true,
          showSearch: true,
          size: size,
          topInset: topInset,
          interfaceScale: scale,
          occlusion: occlusion,
        );
        expect(tester.takeException(), isNull, reason: name);
        final capsuleFinder = find.byKey(
          const ValueKey('chat-folder-tab-capsule-all'),
        );
        expect(_lane, findsOneWidget, reason: name);
        expect(capsuleFinder, findsOneWidget, reason: name);

        final lane = tester.getRect(_lane);
        final capsule = tester.getRect(capsuleFinder);
        final topGap = capsule.top - lane.top;
        final bottomGap = lane.bottom - capsule.bottom;
        expect(
          topGap,
          closeTo(bottomGap, 0.8),
          reason: '$name top vs bottom capsule inset',
        );
        expect(
          topGap,
          closeTo((lane.height - capsule.height) / 2, 0.8),
          reason: '$name capsule inset from lane midline',
        );

        final labels = find.descendant(
          of: capsuleFinder,
          matching: find.byType(Text),
        );
        expect(labels, findsWidgets, reason: name);
        expect(
          tester.getCenter(labels.first).dy,
          closeTo(lane.center.dy, 1),
          reason: '$name label center on lane midline',
        );

        if (occlusion != null) {
          final add = tester.getRect(_add);
          expect(add.center.dy, closeTo(capsule.center.dy, 1), reason: name);
          expect(add.top, greaterThanOrEqualTo(lane.top - 0.5), reason: name);
        }

        await _dispose(tester);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'without folder tabs the search slot keeps its standalone geometry',
    (tester) async {
      await _pumpChatList(
        tester,
        updates,
        folders: false,
        showSearch: true,
        topInset: 62,
      );
      expect(tester.takeException(), isNull);
      expect(_lane, findsNothing);
      expect(_search, findsOneWidget);
      expect(_searchHit, findsOneWidget);
      final searchRect = tester.getRect(_search);
      final hitRect = tester.getRect(_searchHit);
      expect(searchRect.height, greaterThan(hitRect.height));
      expect(hitRect.top, greaterThan(searchRect.top));
      expect(
        tester.getRect(find.text('Row chat 0')).top,
        greaterThanOrEqualTo(searchRect.bottom - 0.5),
      );
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'with folder tabs and search disabled no search bar or blank slot appears',
    (tester) async {
      await _pumpChatList(
        tester,
        updates,
        folders: true,
        showSearch: false,
        topInset: 62,
      );
      expect(tester.takeException(), isNull);
      expect(_visual, findsOneWidget);
      expect(_search, findsNothing);
      expect(_searchHit, findsNothing);
      final visualRect = tester.getRect(_visual);
      final firstRowTop = tester.getRect(find.text('Row chat 0')).top;
      expect(tester.getRect(_lane).height, greaterThan(0));
      expect(firstRowTop, greaterThanOrEqualTo(visualRect.bottom - 0.5));
      await _dispose(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

Future<void> _pumpChatList(
  WidgetTester tester,
  StreamController<Map<String, dynamic>> updates, {
  required bool folders,
  required bool showSearch,
  Size size = const Size(440, 956),
  double topInset = 47,
  double interfaceScale = 1,
  double textScale = 1,
  TopOcclusionData? occlusion,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(top: topInset);
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    'communitiesEnabled': false,
    'showChatListSearch': showSearch,
  });
  final theme = ThemeController(await SharedPreferences.getInstance());
  addTearDown(theme.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: [AppColors.light]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: ScaledAppView(
            textScale: 1,
            interfaceScale: interfaceScale,
            child: Builder(
              builder: (context) => TopOcclusionGeometry(
                data: occlusion?.inViewScale(ScaledAppView.scaleOf(context)),
                child: child!,
              ),
            ),
          ),
        ),
        home: const Scaffold(body: ChatListView()),
      ),
    ),
  );

  updates.add({
    '@type': 'updateConnectionState',
    'state': {'@type': 'connectionStateReady'},
  });
  updates.add({
    '@type': 'updateChatFolders',
    'chat_folders': [
      if (folders) ...[
        {'id': 1, 'title': 'Work'},
        {'id': 2, 'title': 'Personal'},
      ],
    ],
  });
  for (var i = 0; i < 6; i++) {
    updates.add({'@type': 'updateNewChat', 'chat': _chat(i)});
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pumpAndSettle();
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}
