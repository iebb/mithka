import 'package:flutter/material.dart';

/// The app mark: Mithka's penguin.
///
/// The artwork is the transparent 1024 px `assets/penguin.png`, drawn at
/// whatever size the layout asks for, so every logo placement paints the same
/// mascot.
class BrandMark extends StatelessWidget {
  /// A square [size] box holding the penguin.
  const BrandMark({super.key, required this.size, this.opacity = 1})
    : ink = null;

  /// The mark exactly [ink] tall, with the box hugging it. For layouts that
  /// space the mark by its own geometry rather than by a square slot.
  const BrandMark.ink({super.key, required this.ink, this.opacity = 1})
    : size = null;

  /// Square slot; null on [BrandMark.ink].
  final double? size;

  /// Mark height; null on the square constructor.
  final double? ink;

  /// Multiplies the artwork's alpha, for watermarks.
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final box = size ?? ink!;
    return SizedBox(
      width: box,
      height: box,
      child: Opacity(
        opacity: opacity,
        child: Image.asset(
          'assets/penguin.png',
          key: const ValueKey('brandMarkInk'),
          width: box,
          height: box,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}
