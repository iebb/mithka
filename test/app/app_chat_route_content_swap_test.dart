//
//  app_chat_route_content_swap_test.dart
//
//  A topic switch swaps the transcript in place with a content-swap route.
//  The incoming page must dissolve in over the outgoing one with a symmetric
//  curve: a front-loaded curve covers the outgoing page (the new-topic card
//  above all) within a frame or two and reads as a cut.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/app_navigator.dart';

void main() {
  testWidgets('the content swap dissolves the incoming page in evenly', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Center(child: Text('outgoing page'))),
      ),
    );
    await tester.pumpAndSettle();

    unawaited(
      navigatorKey.currentState!.push<void>(
        AppChatPageRoute<void>(
          contentSwap: true,
          transitionDuration: const Duration(milliseconds: 200),
          builder: (_) =>
              const Scaffold(body: Center(child: Text('incoming page'))),
        ),
      ),
    );
    await tester.pump();
    // A fifth of the way in.
    await tester.pump(const Duration(milliseconds: 40));
    final entering = find.ancestor(
      of: find.text('incoming page'),
      matching: find.byType(FadeTransition),
    );
    expect(entering, findsWidgets);
    final opacities = [
      for (final element in entering.evaluate())
        (element.widget as FadeTransition).opacity.value,
    ];
    final opacity = opacities.reduce((a, b) => a < b ? a : b);
    expect(
      opacity,
      lessThan(0.25),
      reason: 'a front-loaded curve has already covered the outgoing page',
    );
    expect(opacity, greaterThan(0), reason: 'the page is mid-dissolve');

    await tester.pumpAndSettle();
    final settled = [
      for (final element
          in find
              .ancestor(
                of: find.text('incoming page'),
                matching: find.byType(FadeTransition),
              )
              .evaluate())
        (element.widget as FadeTransition).opacity.value,
    ];
    expect(settled.every((value) => value > 0.999), isTrue);
  });
}
