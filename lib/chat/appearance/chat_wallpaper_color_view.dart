import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../components/app_icons.dart';
import '../../components/app_interactive_surface.dart';
import '../../components/labeled_tap.dart';
import '../../components/ui_components.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import 'chat_wallpaper.dart';

class ChatWallpaperColorView extends StatefulWidget {
  const ChatWallpaperColorView({
    super.key,
    required this.controller,
    required this.dark,
    this.initial,
    this.colorOnly = false,
  });

  final ChatWallpaperController controller;
  final bool dark;
  final ChatWallpaper? initial;

  /// Presents only Telegram's HSV color controls. This is reused by the
  /// built-in theme tint editor, where wallpaper patterns are not applicable.
  final bool colorOnly;

  @override
  State<ChatWallpaperColorView> createState() => _ChatWallpaperColorViewState();
}

class _ChatWallpaperColorViewState extends State<ChatWallpaperColorView> {
  late List<HSVColor> _colors;
  int _selectedColor = 0;
  int _rotationAngle = 0;
  ChatWallpaper? _pattern;
  List<ChatWallpaper> _patterns = const [];
  int _intensity = 35;
  bool _moving = false;
  bool _loadingPatterns = true;
  bool _patternsFailed = false;

  @override
  void initState() {
    super.initState();
    final initialColors = widget.initial?.colors ?? const <int>[];
    _colors = [
      for (final color
          in initialColors.isEmpty ? const [0x4B8DEE] : initialColors.take(4))
        HSVColor.fromColor(Color(0xFF000000 | (color & 0x00FFFFFF))),
    ];
    _rotationAngle = widget.initial?.rotationAngle ?? 0;
    if (widget.initial?.remoteType == 'pattern') {
      _pattern = widget.initial;
      _intensity = widget.initial!.intensity.clamp(0, 100);
      _moving = widget.initial!.isMoving;
    }
    if (!widget.colorOnly) _loadPatterns();
  }

  Future<void> _loadPatterns() async {
    try {
      final values = await widget.controller.installedBackgrounds(
        dark: widget.dark,
      );
      if (!mounted) return;
      setState(() {
        _patterns = values
            .where((item) => item.remoteType == 'pattern')
            .toList(growable: false);
        _loadingPatterns = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingPatterns = false;
        _patternsFailed = true;
      });
    }
  }

  HSVColor get _color => _colors[_selectedColor];

  List<int> get _rgbColors => [
    for (final color in _colors) color.toColor().toARGB32() & 0x00FFFFFF,
  ];

  ChatWallpaper get _result {
    final pattern = _pattern;
    if (pattern == null) {
      return ChatWallpaper.telegram(
        backgroundId: 0,
        remoteType: 'fill',
        colors: _rgbColors,
        rotationAngle: _rotationAngle,
      );
    }
    return pattern
        .withColors(_rgbColors)
        .withRotationAngle(_rotationAngle)
        .withIntensity(_intensity)
        .withMoving(_moving);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsPageScaffold(
      title: widget.colorOnly
          ? AppStringKeys.chatWallpaperColor
          : AppStringKeys.chatWallpaperColorTitle,
      onBack: () => Navigator.of(context).pop(),
      bottomNavigationBar: _saveBar(c),
      child: SettingsListView(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: SizedBox(
              height: 230,
              child: ChatWallpaperBackground(
                wallpaper: widget.controller.resolvedWallpaper(_result),
                fallbackColor: c.chatBackground,
                brightness: widget.dark ? Brightness.dark : Brightness.light,
                child: const Center(
                  child: AppIcon(
                    HeroAppIcons.palette,
                    size: 44,
                    color: Color(0xCCFFFFFF),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          _label(AppStringKeys.chatWallpaperColor),
          const SizedBox(height: 10),
          _colorStops(),
          const SizedBox(height: 12),
          _slider(
            name: AppStringKeys.chatWallpaperColor,
            value: _color.hue / 360,
            painter: const _HueTrackPainter(),
            onChanged: (value) => setState(
              () => _colors[_selectedColor] = _color.withHue(value * 360),
            ),
          ),
          const SizedBox(height: 12),
          _slider(
            name: AppStringKeys.chatWallpaperColor,
            value: _color.saturation,
            painter: _SaturationTrackPainter(_color.withSaturation(1)),
            onChanged: (value) => setState(
              () => _colors[_selectedColor] = _color.withSaturation(value),
            ),
          ),
          const SizedBox(height: 12),
          _slider(
            name: AppStringKeys.chatWallpaperColor,
            value: _color.value,
            painter: _ValueTrackPainter(_color.withValue(1)),
            onChanged: (value) => setState(
              () => _colors[_selectedColor] = _color.withValue(value),
            ),
          ),
          if (!widget.colorOnly) ...[
            const SizedBox(height: 22),
            _label(AppStringKeys.chatWallpaperPattern),
            const SizedBox(height: 10),
            SizedBox(
              height: 92,
              child: _loadingPatterns
                  ? const Center(child: AppActivityIndicator(size: 22))
                  : _patternsFailed
                  ? Center(
                      child: SettingsHeaderAction(
                        label: AppStringKeys.privacyRetry,
                        onTap: () {
                          setState(() {
                            _loadingPatterns = true;
                            _patternsFailed = false;
                          });
                          unawaited(_loadPatterns());
                        },
                      ),
                    )
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _patterns.length + 1,
                      separatorBuilder: (_, _) => const SizedBox(width: 9),
                      itemBuilder: (context, index) {
                        if (index == 0) return _noPatternChoice();
                        return _patternChoice(_patterns[index - 1], index);
                      },
                    ),
            ),
            if (_pattern != null) ...[
              const SizedBox(height: 20),
              _label(AppStringKeys.chatWallpaperIntensity),
              const SizedBox(height: 9),
              _slider(
                name: AppStringKeys.chatWallpaperIntensity,
                value: _intensity / 100,
                painter: _PlainTrackPainter(c.linkBlue),
                onChanged: (value) =>
                    setState(() => _intensity = (value * 100).round()),
              ),
              const SizedBox(height: 16),
              _effectToggle(
                AppStringKeys.chatWallpaperMotion,
                HeroAppIcons.rotate,
                _moving,
                () => setState(() => _moving = !_moving),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _saveBar(AppColors colors) => ColoredBox(
    color: colors.card,
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md + AppSpacing.xxs,
        AppSpacing.xl,
        AppSpacing.md + AppSpacing.xxs,
      ),
      child: SettingsButton(
        label: AppStringKeys.accentColorPickerSave,
        onTap: () => Navigator.of(context).pop(_result),
      ),
    ),
  );

  Widget _label(String key) => Text(
    key.l10n(context),
    style: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: context.colors.textSecondary,
    ),
  );

  Widget _slider({
    required String name,
    required double value,
    required CustomPainter painter,
    required ValueChanged<double> onChanged,
  }) {
    return _WallpaperValueSlider(
      name: name.l10n(context),
      value: value,
      painter: painter,
      onChanged: onChanged,
    );
  }

  Widget _noPatternChoice() {
    return _patternFrame(
      label: AppStrings.t(AppStringKeys.groupAppearanceNone),
      selected: _pattern == null,
      onTap: () => setState(() => _pattern = null),
      child: ColoredBox(
        color: _color.toColor(),
        child: Center(
          child: AppIcon(
            HeroAppIcons.circleXmark,
            size: 25,
            color: _color.value > 0.6
                ? const Color(0xAA000000)
                : const Color(0xCCFFFFFF),
          ),
        ),
      ),
    );
  }

  Widget _patternChoice(ChatWallpaper wallpaper, int number) {
    final selected = _pattern?.backgroundId == wallpaper.backgroundId;
    final preview = wallpaper
        .withColors(_rgbColors)
        .withRotationAngle(_rotationAngle)
        .withIntensity(_intensity);
    final resolved = widget.controller.resolvedWallpaper(preview);
    return _patternFrame(
      label: '${AppStrings.t(AppStringKeys.chatWallpaperPattern)} $number',
      selected: selected,
      onTap: () => setState(() => _pattern = wallpaper),
      child: ChatWallpaperBackground(
        wallpaper: resolved,
        fallbackColor: _color.toColor(),
        brightness: widget.dark ? Brightness.dark : Brightness.light,
      ),
    );
  }

  Widget _colorStops() {
    final c = context.colors;
    return Row(
      children: [
        for (var index = 0; index < _colors.length; index++) ...[
          LabeledTap(
            label:
                '${AppStrings.t(AppStringKeys.appearanceColor)} ${index + 1}',
            selected: index == _selectedColor,
            explainOnHover: false,
            borderRadius: BorderRadius.circular(999),
            onTap: () => setState(() => _selectedColor = index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 34,
              height: 34,
              padding: EdgeInsets.all(index == _selectedColor ? 3 : 1),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: index == _selectedColor ? c.linkBlue : c.divider,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _colors[index].toColor(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (_colors.length < 4)
          _colorAction(
            HeroAppIcons.plus,
            AppStrings.t(AppStringKeys.storyAdd),
            () => setState(() {
              final source = _color;
              _colors.add(source.withHue((source.hue + 38) % 360));
              _selectedColor = _colors.length - 1;
            }),
          ),
        if (_colors.length > 1) ...[
          const SizedBox(width: 8),
          _colorAction(
            HeroAppIcons.minus,
            AppStrings.t(AppStringKeys.stickerStudioRemove),
            () => setState(() {
              _colors.removeAt(_selectedColor);
              _selectedColor = _selectedColor.clamp(0, _colors.length - 1);
            }),
          ),
        ],
        const Spacer(),
        if (_colors.length == 2)
          _colorAction(
            HeroAppIcons.rotate,
            AppStrings.t(AppStringKeys.imageEditRotate),
            () => setState(() => _rotationAngle = (_rotationAngle + 45) % 360),
          ),
      ],
    );
  }

  Widget _colorAction(AppIconData icon, String label, VoidCallback onTap) {
    final c = context.colors;
    return LabeledTap(
      label: label,
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.card,
          border: Border.all(color: c.divider),
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: AppIcon(icon, size: 17, color: c.linkBlue),
      ),
    );
  }

  Widget _patternFrame({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
  }) {
    final c = context.colors;
    return LabeledTap(
      label: label,
      selected: selected,
      explainOnHover: false,
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      child: Container(
        width: 78,
        padding: EdgeInsets.all(selected ? 3 : 1),
        decoration: BoxDecoration(
          color: selected ? c.linkBlue : c.divider,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: child,
        ),
      ),
    );
  }

  Widget _effectToggle(
    String key,
    AppIconData icon,
    bool selected,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    return AppInteractiveSurface(
      borderRadius: BorderRadius.circular(AppRadius.card),
      onTap: onTap,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? c.linkBlue.withValues(alpha: 0.13) : c.card,
          border: Border.all(color: selected ? c.linkBlue : c.divider),
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Row(
          children: [
            AppIcon(
              icon,
              size: 20,
              color: selected ? c.linkBlue : c.textSecondary,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                key.l10n(context),
                style: TextStyle(fontSize: 15, color: c.textPrimary),
              ),
            ),
            AppIcon(
              selected ? HeroAppIcons.circleCheck : HeroAppIcons.circle,
              size: 20,
              color: selected ? c.linkBlue : c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _WallpaperValueSlider extends StatelessWidget {
  const _WallpaperValueSlider({
    required this.name,
    required this.value,
    required this.painter,
    required this.onChanged,
  });

  final String name;
  final double value;
  final CustomPainter painter;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    void update(Offset local, double width) =>
        onChanged((local.dx / width).clamp(0.0, 1.0));
    String percent(double value) => '${(value.clamp(0, 1) * 100).round()}%';
    return Semantics(
      slider: true,
      label: name,
      value: percent(value),
      increasedValue: percent(value + 0.05),
      decreasedValue: percent(value - 0.05),
      onIncrease: () => onChanged((value + 0.05).clamp(0.0, 1.0)),
      onDecrease: () => onChanged((value - 0.05).clamp(0.0, 1.0)),
      child: LayoutBuilder(
        builder: (context, constraints) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (details) =>
              update(details.localPosition, constraints.maxWidth),
          onHorizontalDragUpdate: (details) =>
              update(details.localPosition, constraints.maxWidth),
          child: SizedBox(
            height: 30,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned.fill(
                  top: 9,
                  bottom: 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: CustomPaint(painter: painter),
                  ),
                ),
                Positioned(
                  left: value.clamp(0.0, 1.0) * (constraints.maxWidth - 24),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0x33000000)),
                      boxShadow: const [
                        BoxShadow(color: Color(0x30000000), blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HueTrackPainter extends CustomPainter {
  const _HueTrackPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SaturationTrackPainter extends CustomPainter {
  const _SaturationTrackPainter(this.color);
  final HSVColor color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [const Color(0xFFFFFFFF), color.toColor()],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_SaturationTrackPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ValueTrackPainter extends CustomPainter {
  const _ValueTrackPainter(this.color);
  final HSVColor color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [const Color(0xFF000000), color.toColor()],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_ValueTrackPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _PlainTrackPainter extends CustomPainter {
  const _PlainTrackPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [color.withValues(alpha: 0.15), color],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_PlainTrackPainter oldDelegate) =>
      oldDelegate.color != color;
}
