import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// What a widget that failed to build shows in a release build.
///
/// Flutter's default is an unlabelled grey box the size of the available
/// space: a report of "a large grey area in the chat" carried no clue about
/// which message broke or why, and a chat with no adb access could not show
/// the exception either. This card names the failure and prints the first
/// line of the exception, so the reporter can photograph it and the fix can
/// start from the real error.
///
/// It must never throw itself: no Theme, no MediaQuery, no Directionality
/// dependency and no unbounded layout.
class RenderFailureCard extends StatelessWidget {
  const RenderFailureCard({super.key, required this.details});

  final FlutterErrorDetails details;

  @override
  Widget build(BuildContext context) {
    final text = details.exceptionAsString();
    final firstLine = text.split('\n').first.trim();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A2E),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF4A4A52)),
          ),
          // No UI copy: this card is a diagnostic, and the exception is the
          // message. A localized title would only repeat "failed" in words the
          // reporter already knows.
          child: Text(
            firstLine.isEmpty ? text : firstLine,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              height: 1.35,
              color: Color(0xFFFFB4AB),
              fontFamily: 'monospace',
            ),
          ),
        ),
      ),
    );
  }
}

/// Installs [RenderFailureCard] for release builds.
///
/// Debug keeps Flutter's own widget: the red screen with the stack is what a
/// developer wants, and widget tests assert on it.
void installRenderFailureCard() {
  ErrorWidget.builder = (details) => kDebugMode
      ? ErrorWidget(details.exception)
      : RenderFailureCard(details: details);
}
