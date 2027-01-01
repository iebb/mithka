//
//  natural_layout_builder.dart
//
//  A LayoutBuilder that can stand inside an IntrinsicWidth.
//

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A [LayoutBuilder] for content whose parent may ask how large it would like
/// to be.
///
/// A plain LayoutBuilder cannot answer: a debug build stops drawing everything
/// around it. The comment row under a channel post asks exactly that of the
/// post, so whatever a message contains has to answer. This one says [width]
/// and [height], and leaves the rest to the parts beside it.
class NaturalLayoutBuilder extends StatelessWidget {
  const NaturalLayoutBuilder({
    super.key,
    this.width = 0,
    this.height = 0,
    required this.builder,
  });

  final double width;
  final double height;
  final LayoutWidgetBuilder builder;

  @override
  Widget build(BuildContext context) => _NaturalSize(
    natural: Size(width, height),
    child: LayoutBuilder(builder: builder),
  );
}

class _NaturalSize extends SingleChildRenderObjectWidget {
  const _NaturalSize({required this.natural, super.child});

  final Size natural;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNaturalSize(natural);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _RenderNaturalSize).natural = natural;
}

class _RenderNaturalSize extends RenderProxyBox {
  _RenderNaturalSize(this._natural);

  Size _natural;
  set natural(Size value) {
    if (value == _natural) return;
    _natural = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _natural.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _natural.width;

  @override
  double computeMinIntrinsicHeight(double width) => _natural.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _natural.height;
}
