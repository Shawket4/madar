/// A picture of the built-in catalogue of category art.
///
/// The catalogue (madar-shared `category_image`) draws every kind of menu
/// category as one SVG in ONE ink: a 2.5 line, and a 14% wash of the same
/// ink behind it. So a picture is its ink's opacity and nothing else, and it
/// is tinted whole: the widget's `color` replaces the ink wherever it is drawn, in light
/// and in dark, on the till's box and in the dashboard's picker.
///
/// The SVG text comes from whoever holds the catalogue: the till's Rust core
/// (`bridge.categoryArt(key)`, compiled in, so it draws offline), or the
/// dashboard's fetch of the address the server lists.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

class MadarCategoryArt extends StatelessWidget {
  const MadarCategoryArt({
    required this.svg,
    required this.color,
    this.size = 32,
    this.fallback,
    super.key,
  });

  /// The picture, as SVG text.
  final String svg;

  /// The ink it is drawn in.
  final Color color;

  /// The side of the square it is drawn in.
  final double size;

  /// Shown instead when the text is not a picture after all.
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      // The category's name is beside it: the picture says nothing more.
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback ?? SizedBox.square(dimension: size),
    );
  }
}
