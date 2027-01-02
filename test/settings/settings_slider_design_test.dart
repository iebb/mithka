//
//  Unified Mithka settings slider design and adapter behavior across
//  interface scale, content size and sticker size settings.
//

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mithka/components/app_settings_slider.dart';
import 'package:mithka/settings/appearance/content_size_settings_view.dart';
import 'package:mithka/settings/appearance/interface_scale_control.dart';
import 'package:mithka/settings/appearance/sticker_size_settings_view.dart';
import 'package:mithka/theme/app_theme.dart';
import 'package:mithka/theme/content_size.dart';
import 'package:mithka/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/l10n_fixtures.dart';

Widget _app(Widget child) => MaterialApp(
  theme: ThemeData(extensions: [AppColors.light]),
  home: Scaffold(body: Center(child: child)),
);

BoxDecoration _thumbDecoration(WidgetTester tester, Finder thumb) {
  final widget = tester.widget(thumb);
  final decoration = switch (widget) {
    DecoratedBox(:final decoration) => decoration,
    Container(:final decoration) => decoration,
    _ => null,
  };
  return decoration! as BoxDecoration;
}

SemanticsProperties _sliderSemantics(WidgetTester tester, Finder parent) {
  return tester
      .widgetList<Semantics>(
        find.descendant(of: parent, matching: find.byType(Semantics)),
      )
      .firstWhere((widget) => widget.properties.slider == true)
      .properties;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => L10nFixtures.load().install());

  testWidgets('thumb uses brand core with card ring and gradient track', (
    tester,
  ) async {
    final previousBrand = AppTheme.brand;
    AppTheme.brand = const Color(0xFF7C3AED);
    addTearDown(() => AppTheme.brand = previousBrand);

    await tester.pumpWidget(
      _app(
        Padding(
          padding: const EdgeInsets.all(20),
          child: ColoredBox(
            color: AppColors.light.card,
            child: AppSettingsSlider(
              key: const ValueKey('design-slider'),
              value: 50,
              min: 0,
              max: 100,
              divisions: 20,
              semanticLabel: 'Design slider',
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    final sliderRect = tester.getRect(
      find.byKey(const ValueKey('design-slider')),
    );
    expect(sliderRect.height, 48);

    final thumb = find.byKey(const ValueKey('app-settings-slider-thumb'));
    expect(tester.getSize(thumb), const Size(24, 24));
    final thumbDeco = _thumbDecoration(tester, thumb);
    expect(thumbDeco.color, AppTheme.brand);
    expect(thumbDeco.color, isNot(AppColors.light.card));
    final border = thumbDeco.border! as Border;
    expect(border.top.color, AppColors.light.card);
    expect(border.top.width, 3);
    expect(thumbDeco.boxShadow, isNotNull);
    expect(thumbDeco.boxShadow, isNotEmpty);

    final track = find.byKey(const ValueKey('app-settings-slider-track'));
    expect(tester.getSize(track).height, 8);
    final trackDeco = _thumbDecoration(tester, track);
    expect(trackDeco.color, AppColors.light.insetFill);
    expect(trackDeco.borderRadius, BorderRadius.circular(4));

    final active = find.byKey(
      const ValueKey('app-settings-slider-active-track'),
    );
    final activeDeco = _thumbDecoration(tester, active);
    expect(activeDeco.color, isNull);
    final gradient = activeDeco.gradient as LinearGradient;
    expect(gradient.colors.first, AppTheme.brand.withValues(alpha: 0.68));
    expect(gradient.colors.last, AppTheme.brand);
    expect(tester.getSize(active).width, greaterThan(0));
    expect(tester.getSize(active).width, lessThan(tester.getSize(track).width));
    expect(tester.getSize(active).width, isNot(tester.getSize(track).width));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tap, drag, keyboard and semantics snap and end once', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final changes = <double>[];
    final ends = <double>[];
    var value = 40.0;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => _app(
          SizedBox(
            width: 324,
            child: AppSettingsSlider(
              key: const ValueKey('snap-slider'),
              value: value,
              min: 0,
              max: 100,
              divisions: 20,
              semanticLabel: 'Stepped value',
              focusNode: focusNode,
              onChanged: (next) {
                changes.add(next);
                setState(() => value = next);
              },
              onChangeEnd: ends.add,
            ),
          ),
        ),
      ),
    );

    final slider = find.byKey(const ValueKey('snap-slider'));
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.left + rect.width * 0.8, rect.center.dy));
    await tester.pump();
    expect(changes, isNotEmpty);
    expect(ends, hasLength(1));
    expect(ends.single, changes.last);
    expect(ends.single % 5, closeTo(0, 1e-6));

    changes.clear();
    ends.clear();
    await tester.drag(slider, const Offset(50, 0));
    await tester.pump();
    expect(changes.length, greaterThan(1));
    expect(ends, hasLength(1));
    expect(ends.single, changes.last);

    changes.clear();
    ends.clear();
    final beforeKey = value;
    focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(ends, hasLength(1));
    expect(changes.single, ends.single);
    expect(changes.single - beforeKey, closeTo(5, 1e-6));

    final beforeSemantics = value;
    changes.clear();
    ends.clear();
    final semantics = _sliderSemantics(tester, slider);
    semantics.onIncrease!();
    await tester.pump();
    expect(value, closeTo(beforeSemantics + 5, 1e-6));
    expect(ends, hasLength(1));
    _sliderSemantics(tester, slider).onDecrease!();
    await tester.pump();
    expect(value, closeTo(beforeSemantics, 1e-6));

    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled slider dims and ignores input', (tester) async {
    var ended = 0;
    await tester.pumpWidget(
      _app(
        AppSettingsSlider(
          key: const ValueKey('disabled-slider'),
          value: 30,
          min: 0,
          max: 100,
          divisions: 10,
          semanticLabel: 'Disabled slider',
          onChangeEnd: (_) => ended++,
        ),
      ),
    );
    final slider = find.byKey(const ValueKey('disabled-slider'));
    final opacities = tester.widgetList<Opacity>(
      find.descendant(of: slider, matching: find.byType(Opacity)),
    );
    expect(opacities.any((widget) => widget.opacity < 1), isTrue);
    await tester.tap(slider);
    await tester.pump();
    final semantics = _sliderSemantics(tester, slider);
    expect(semantics.onIncrease, isNull);
    expect(semantics.onDecrease, isNull);
    expect(ended, 0);
  });

  testWidgets('interface scale control uses AppSettingsSlider and steps 10%', (
    tester,
  ) async {
    final values = <double>[];
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 360,
          child: InterfaceScaleControl(
            value: 1,
            renderedScale: 1,
            onChanged: values.add,
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(InterfaceScaleControl),
        matching: find.byType(AppSettingsSlider),
      ),
      findsOneWidget,
    );
    final slider = find.byKey(const ValueKey('interface-scale-slider'));
    final thumbDeco = _thumbDecoration(
      tester,
      find.byKey(const ValueKey('interface-scale-thumb')),
    );
    expect(thumbDeco.color, AppTheme.brand);

    _sliderSemantics(tester, slider).onIncrease!();
    await tester.pump();
    expect(values, isNotEmpty);
    expect(values.last, closeTo(1.1, 1e-6));

    values.clear();
    await tester.tap(find.byKey(const ValueKey('interface-scale-reset')));
    await tester.pump();
    expect(values.single, 1);
  });

  testWidgets('content size slider uses brand thumb and preset stops', (
    tester,
  ) async {
    final values = <double>[];
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 340,
          child: ContentSizeSlider(value: 1, onChanged: values.add),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(ContentSizeSlider),
        matching: find.byType(AppSettingsSlider),
      ),
      findsOneWidget,
    );
    final thumb = find.byKey(const ValueKey('content-size-thumb'));
    expect(tester.getSize(thumb), const Size(24, 24));
    expect(_thumbDecoration(tester, thumb).color, AppTheme.brand);

    await tester.tap(find.byKey(const ValueKey('content-size-step-up')));
    await tester.pump();
    expect(values, [contentSizePresets[2]]);

    values.clear();
    final lane = find.byKey(const ValueKey('content-size-slider-lane'));
    expect(lane, findsOneWidget);
    await tester.tap(lane);
    await tester.pump();
    expect(values, isNotEmpty);
    expect(contentSizePresets, contains(values.last));
  });

  testWidgets('sticker size slider uses AppSettingsSlider with 5% notches', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: const MaterialApp(home: StickerSizeSettingsView()),
      ),
    );
    await tester.pump();

    final slider = find.byKey(const ValueKey('sticker-size-slider'));
    expect(slider, findsOneWidget);
    expect(tester.widget(slider), isA<AppSettingsSlider>());
    final brand = AppTheme.brand;
    expect(
      find.descendant(
        of: slider,
        matching: find.byWidgetPredicate((widget) {
          if (widget is! DecoratedBox || widget.decoration is! BoxDecoration) {
            return false;
          }
          final deco = widget.decoration as BoxDecoration;
          return deco.shape == BoxShape.circle && deco.color == brand;
        }),
      ),
      findsOneWidget,
    );

    await tester.drag(slider, const Offset(24, 0));
    await tester.pumpAndSettle();
    final percent = (theme.stickerMediaScale * 100).round();
    expect(percent, isNot(100));
    expect(percent % 5, 0);
  });
}
