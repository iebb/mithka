part of 'image_edit_view.dart';

extension _ImageEditControls on _ImageEditViewState {
  static const _bar = Color(0xFF181A1F);
  static const _selectedFill = Color(0xFF353943);
  static const _muted = Color(0xFFC5CAD4);

  Widget _glyph(AppIconData icon, Color color) {
    if (icon == HeroAppIcons.circle) {
      return Container(
        width: 21,
        height: 16,
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 1.6),
          borderRadius: BorderRadius.circular(9),
        ),
      );
    }
    return AppIcon(icon, size: 21, color: color);
  }

  Widget _button(
    AppIconData icon,
    String label,
    VoidCallback? action, {
    bool selected = false,
    double width = 40,
  }) {
    final enabled = !_saving && action != null;
    return AppInteractiveSurface(
      semanticLabel: label.l10n(context),
      onTap: action,
      enabled: enabled,
      selected: selected,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        width: width,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? _selectedFill : null,
          borderRadius: BorderRadius.circular(9),
        ),
        child: _glyph(
          icon,
          !enabled
              ? Colors.white30
              : selected
              ? AppTheme.brand
              : Colors.white,
        ),
      ),
    );
  }

  Widget _topBar() => ColoredBox(
    color: _bar,
    child: SizedBox(
      height: 50,
      child: Row(
        children: [
          _button(
            HeroAppIcons.xmark,
            AppStringKeys.confirmCancel,
            () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: settingsWindowDragRegion(
              context,
              Text(
                (widget.avatar
                        ? AppStringKeys.imageEditCropAvatar
                        : AppStringKeys.imageEditTitle)
                    .l10n(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (!widget.avatar) ...[
            _button(
              HeroAppIcons.rotateLeft,
              AppStringKeys.imageEditUndo,
              _undoStack.isEmpty ? null : _history,
            ),
            _button(
              HeroAppIcons.forward,
              AppStringKeys.imageEditRedo,
              _redoStack.isEmpty ? null : () => _history(redo: true),
            ),
            _button(
              HeroAppIcons.arrowsRotate,
              AppStringKeys.imageEditRotate,
              _rotateRight,
            ),
          ] else
            _button(
              HeroAppIcons.rotate,
              AppStringKeys.imageEditResetCrop,
              _resetCrop,
            ),
          const SizedBox(width: 6),
          AppInteractiveSurface(
            enabled: !_saving && _image != null,
            semanticLabel: AppStringKeys.addMembersDone.l10n(context),
            borderRadius: BorderRadius.circular(9),
            onTap: _done,
            child: Container(
              height: 34,
              constraints: const BoxConstraints(minWidth: 62, maxWidth: 98),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: _image == null || _saving
                    ? _selectedFill
                    : AppTheme.brand,
                borderRadius: BorderRadius.circular(9),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  (_saving
                          ? AppStringKeys.imageEditProcessing
                          : AppStringKeys.addMembersDone)
                      .l10n(context),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: 10 + settingsWindowChromeInset(context)),
        ],
      ),
    ),
  );

  Widget _toolBar() => ColoredBox(
    color: _bar,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 44, child: _options()),
              const SizedBox(height: 3),
              Row(
                children: [
                  for (final tool in _EditTool.values)
                    Expanded(child: _toolButton(tool)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _toolButton(_EditTool tool) {
    final selected = _tool == tool;
    final label = switch (tool) {
      _EditTool.rectangle when _ellipse => AppStringKeys.imageEditEllipse,
      _ => tool.label,
    }.l10n(context);
    final icon = switch (tool) {
      _EditTool.rectangle when _ellipse => HeroAppIcons.circle,
      _EditTool.draw when _highlighter => HeroAppIcons.highlighter,
      _ => tool.icon,
    };
    return AppInteractiveSurface(
      semanticLabel: label,
      selected: selected,
      enabled: !_saving,
      onTap: () {
        _canvasFocus.requestFocus();
        _change(() {
          _tool = tool;
          _selection = null;
        });
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: selected ? _selectedFill : null,
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _glyph(icon, selected ? AppTheme.brand : _muted),
            const SizedBox(height: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : _muted,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _options() {
    if (_tool == _EditTool.move || _tool == _EditTool.crop) {
      final center = _viewport.center(Offset.zero);
      final zoom = AppStringKeys.richTextComposerMapZoom.l10n(context);
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _button(
            HeroAppIcons.minus,
            '$zoom −',
            _zoom <= 1 ? null : () => _zoomAt(0.8, center, center),
          ),
          AppInteractiveSurface(
            onTap: () => _change(_resetZoom),
            semanticLabel: AppStringKeys.imageEditFit.l10n(context),
            child: SizedBox(
              width: 55,
              height: 40,
              child: Center(
                child: Text(
                  '${(_zoom * 100).round()}%',
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                ),
              ),
            ),
          ),
          _button(
            HeroAppIcons.plus,
            '$zoom +',
            _zoom >= 8 ? null : () => _zoomAt(1.25, center, center),
          ),
          _button(
            HeroAppIcons.expand,
            AppStringKeys.imageEditFit,
            () => _change(_resetZoom),
          ),
          if (_tool == _EditTool.crop)
            _button(
              HeroAppIcons.rotate,
              AppStringKeys.imageEditResetCrop,
              _resetCrop,
            ),
          if (_selected case final _TextLabel label)
            _button(
              HeroAppIcons.penToSquare,
              AppStringKeys.messageActionEdit,
              () => _addText(label.position, label.size, editing: label),
            ),
          if (_selection != null)
            _button(
              HeroAppIcons.trash,
              AppStringKeys.chatInfoRemove,
              _removeSelection,
            ),
        ],
      );
    }
    final mask = _tool == _EditTool.mask;
    final text = _tool == _EditTool.text || _tool == _EditTool.number;
    return Row(
      children: [
        if (mask) ...[
          if (ImageTextRecognition.supported)
            _button(
              HeroAppIcons.wandMagicSparkles,
              AppStringKeys.imageAutoMask,
              _autoMask,
              width: 34,
            ),
          _button(
            HeroAppIcons.pen,
            AppStringKeys.imageEditBrush,
            () => _change(() => _region = false),
            selected: !_region,
            width: 34,
          ),
          _button(
            HeroAppIcons.square,
            AppStringKeys.imageEditRegion,
            () => _change(() => _region = true),
            selected: _region,
            width: 34,
          ),
          const SizedBox(width: 4),
          Expanded(flex: 3, child: _maskOptions()),
        ] else ...[
          if (_tool == _EditTool.text)
            _button(
              HeroAppIcons.tableCells,
              AppStringKeys.imageWatermark,
              () => _change(() => _watermark = !_watermark),
              selected: _watermark,
              width: 36,
            ),
          if (_tool == _EditTool.rectangle) ...[
            _button(
              HeroAppIcons.square,
              AppStringKeys.imageEditRectangle,
              () => _change(() => _ellipse = false),
              selected: !_ellipse,
              width: 34,
            ),
            _button(
              HeroAppIcons.circle,
              AppStringKeys.imageEditEllipse,
              () => _change(() => _ellipse = true),
              selected: _ellipse,
              width: 34,
            ),
          ],
          if (_tool == _EditTool.draw) ...[
            _button(
              HeroAppIcons.pen,
              AppStringKeys.imageEditBrush,
              () => _change(() => _highlighter = false),
              selected: !_highlighter,
              width: 34,
            ),
            _button(
              HeroAppIcons.highlighter,
              AppStringKeys.imageEditHighlighter,
              () => _change(() => _highlighter = true),
              selected: _highlighter,
              width: 34,
            ),
          ],
          Expanded(flex: 2, child: _palette()),
        ],
        if (!mask || !_region) ...[
          const SizedBox(width: 10),
          Expanded(
            child: AppValueScrubber(
              compact: true,
              semanticLabel: AppStringKeys.mediaMetadataSize.l10n(context),
              value: mask
                  ? _maskSize
                  : text
                  ? _textSize
                  : _drawSize,
              min: mask || text ? 12 : 1,
              max: mask
                  ? 120
                  : text
                  ? 52
                  : 24,
              onChanged: (value) => _change(() {
                if (mask) {
                  _maskSize = value;
                } else if (text) {
                  _textSize = value;
                } else {
                  _drawSize = value;
                }
              }),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ],
    );
  }

  Widget _maskOptions() => Row(
    children: [
      for (final style in _MaskStyle.values)
        Expanded(
          child: AppInteractiveSurface(
            selected: style == _maskStyle,
            semanticLabel: style.label.l10n(context),
            onTap: () => _change(() => _maskStyle = style),
            borderRadius: BorderRadius.circular(7),
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: style == _maskStyle ? _selectedFill : null,
                borderRadius: BorderRadius.circular(7),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  style.label.l10n(context),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _palette() => Row(
    children: [
      for (final color in [
        AppTheme.tagRed,
        const Color(0xFFFFD644),
        const Color(0xFF39B9FF),
        Colors.white,
        Colors.black,
      ])
        Expanded(
          child: AppInteractiveSurface(
            selected: color == _ink,
            semanticLabel: AppStringKeys.appearanceColor.l10n(context),
            semanticValue:
                '#${color.toARGB32().toRadixString(16).substring(2)}',
            onTap: () => _change(() => _ink = color),
            borderRadius: BorderRadius.circular(22),
            child: SizedBox(
              height: 44,
              child: Center(
                child: Container(
                  width: color == _ink ? 26 : 19,
                  height: color == _ink ? 26 : 19,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: color == _ink ? AppTheme.brand : Colors.white38,
                      width: color == _ink ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
