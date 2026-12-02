//
//  render_failure_card_test.dart
//
//  A widget that throws during build paints an unlabelled grey box in release.
//  The card exists so the reporter can read the exception off the screen; it
//  must never throw a second time and must never demand a Theme, MediaQuery or
//  an ancestor of any kind.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/app/render_failure_card.dart';

void main() {
  testWidgets('the card names the failure and prints the exception', (
    tester,
  ) async {
    final details = FlutterErrorDetails(
      exception: StateError('Boom: monospace span out of range'),
      stack: StackTrace.current,
      library: 'chat',
    );
    await tester.pumpWidget(RenderFailureCard(details: details));

    expect(
      find.textContaining('Boom: monospace span out of range'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the card renders without any ancestor of its own', (
    tester,
  ) async {
    // ErrorWidget.builder runs wherever the failure happened: no Directionality
    // above it, no Material, no MediaQuery. The card carries its own.
    final details = FlutterErrorDetails(
      exception: Exception('x'),
      stack: StackTrace.current,
    );
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(height: 200, child: Placeholder()),
      ),
    );
    await tester.pumpWidget(RenderFailureCard(details: details));

    expect(tester.takeException(), isNull);
    expect(find.byType(RenderFailureCard), findsOneWidget);
  });
}
