//
//  video_bottom_row_layout_test.dart
//
//  The player's bottom control row spends its width in priority order: the
//  transport and the right-hand action buttons keep their 44dp targets, the
//  volume slider takes the leftover (capped, hidden below 40dp), and the mute
//  button hides last. The fixed-width row used to overflow by 72px on a
//  360dp phone with a video queue, pushing the right buttons off screen.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/chat/media/video_player_view.dart';

void main() {
  test('wide hosts keep every control', () {
    final layout = resolveVideoBottomRowLayout(
      width: 800,
      wide: true,
      compactQueueNavigation: false,
      showsSpeed: true,
      rightIconButtons: 3,
    );
    expect(layout.showVolumeSlider, isTrue);
    expect(layout.sliderWidth, 74);
    expect(layout.showVolumeButton, isTrue);
  });

  test('a roomy phone keeps the slider at its cap', () {
    // Single video, two right buttons, 390dp phone inside the 16dp insets.
    final layout = resolveVideoBottomRowLayout(
      width: 358,
      wide: false,
      compactQueueNavigation: false,
      showsSpeed: false,
      rightIconButtons: 2,
    );
    expect(layout.showVolumeSlider, isTrue);
    expect(layout.sliderWidth, 64);
    expect(layout.showVolumeButton, isTrue);
  });

  test('the slider shrinks before the row overflows', () {
    // Queue flanks + two right buttons at 358: 358 - 190 - 100 - 8 = 60.
    final layout = resolveVideoBottomRowLayout(
      width: 358,
      wide: false,
      compactQueueNavigation: true,
      showsSpeed: false,
      rightIconButtons: 2,
    );
    expect(layout.showVolumeSlider, isTrue);
    expect(layout.sliderWidth, 60);
    expect(layout.showVolumeButton, isTrue);
  });

  test('a tight queue row hides the slider, then the mute button', () {
    // 360dp phone inside the insets: 328dp for queue + three right buttons.
    final tight = resolveVideoBottomRowLayout(
      width: 328,
      wide: false,
      compactQueueNavigation: true,
      showsSpeed: false,
      rightIconButtons: 3,
    );
    expect(tight.showVolumeSlider, isFalse);
    expect(tight.showVolumeButton, isFalse);

    // 390dp phone: the mute button still fits, the slider does not.
    final roomy = resolveVideoBottomRowLayout(
      width: 358,
      wide: false,
      compactQueueNavigation: true,
      showsSpeed: false,
      rightIconButtons: 3,
    );
    expect(roomy.showVolumeSlider, isFalse);
    expect(roomy.showVolumeButton, isTrue);
  });

  test('the resolved row always fits its width with breathing room', () {
    // Available widths for 320..460dp phones inside the 16dp side insets.
    // The app only flanks play with the queue below 340dp screen width, and
    // the speed button only appears without the flanks.
    for (final width in [288.0, 308.0, 328.0, 343.0, 358.0, 396.0, 428.0]) {
      for (final compact in [false, true]) {
        if (compact && width < 308) continue;
        for (final right in [0, 1, 2, 3]) {
          for (final speed in [false, true]) {
            if (speed && compact) continue;
            final layout = resolveVideoBottomRowLayout(
              width: width,
              wide: false,
              compactQueueNavigation: compact,
              showsSpeed: speed,
              rightIconButtons: right,
            );
            final left =
                (compact ? 188.0 : 92.0) - (layout.showVolumeButton ? 0 : 48.0);
            final used =
                left +
                (layout.showVolumeSlider ? 2 + layout.sliderWidth : 0) +
                (speed ? 60.0 : 0) +
                right * 50.0;
            expect(
              used,
              lessThanOrEqualTo(width - 8 + 0.01),
              reason: 'width $width compact $compact right $right speed $speed',
            );
          }
        }
      }
    }
  });
}
