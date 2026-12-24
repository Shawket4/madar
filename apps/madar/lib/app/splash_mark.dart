import 'package:flutter/widgets.dart';

/// The orbit from Madar's app icon, drawn the way the native launch screen
/// draws it, so the hand-off from the OS splash to the boot splash keeps the
/// same picture in the same place.
///
/// Source: the Madar Design System kit, `app/masters/launch-image-*.svg`:
/// Ink on a light ground, Paper on a dark one, with a small gap round the
/// satellite (owner, 2026-12-24). The numbers are the kit's, in the orbit's
/// 100-unit box.
class SplashOrbit extends StatelessWidget {
  /// Creates the orbit with its 100-unit box [box] logical pixels wide.
  const SplashOrbit({super.key, this.box = 120, this.dark = false});

  /// Width of the orbit's 100-unit box. 120 matches the native splash: the
  /// iOS launch image (box 120 of its 150 pt square) and the Android one.
  final double box;

  /// Paper (for a dark ground) instead of Ink.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Madar',
      image: true,
      child: CustomPaint(
        size: Size.square(box),
        painter: SplashOrbitPainter(dark: dark),
      ),
    );
  }
}

/// Paints [SplashOrbit]; public so a test can check the geometry.
class SplashOrbitPainter extends CustomPainter {
  /// Creates the painter.
  const SplashOrbitPainter({required this.dark});

  /// Paper instead of Ink.
  final bool dark;

  /// Ink and Paper: the brand kit's palette, not UI tokens.
  /// This is artwork that must match the native splash pixel for pixel (like
  /// the symbol PNGs, which carry their colours too), so it does not follow
  /// the theme's colours.
  static const ink = Color(0xFF14181E);
  static const paper = Color(0xFFEFF3F4);

  static const double _ringR = 34;
  static const double _ringStroke = 6.5;
  static const double _dotR = 12;
  static const Offset _satellite = Offset(24.04, -24.04);
  static const double _satR = 8.6;
  static const double _gapR = 13.5;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / 100;
    final c = size.center(Offset.zero);
    final satellite = c + _satellite * k;
    final fg = dark ? paper : ink;
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(Rect.fromCircle(center: satellite, radius: _gapR * k)),
      )
      ..drawCircle(
        c,
        _ringR * k,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _ringStroke * k
          ..color = fg
          ..isAntiAlias = true,
      )
      ..restore()
      ..drawCircle(c, _dotR * k, Paint()..color = fg)
      ..drawCircle(satellite, _satR * k, Paint()..color = fg);
  }

  @override
  bool shouldRepaint(SplashOrbitPainter oldDelegate) =>
      oldDelegate.dark != dark;
}
