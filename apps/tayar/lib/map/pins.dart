/// The small pictures on the map, drawn here so that they follow the kit's
/// colours in light and dark: PNG bytes, so many pixels to a point.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// The rider from above: an arrow on a disc, pointing up.
Future<Uint8List> drawArrow(MapPinInk ink, double ratio) =>
    _png(const Size.square(48), ratio, (canvas) {
      const centre = Offset(24, 24);
      canvas
        ..drawCircle(centre, 22, Paint()..color = ink.ring)
        ..drawCircle(centre, 18.5, Paint()..color = ink.fill)
        ..drawPath(
          Path()
            ..moveTo(24, 12.5)
            ..lineTo(32.5, 32.5)
            ..lineTo(24, 28.5)
            ..lineTo(15.5, 32.5)
            ..close(),
          Paint()..color = ink.glyph,
        );
    });

/// Which way the road goes: a mark on the line, pointing up.
Future<Uint8List> drawChevron(MapPinInk ink, double ratio) =>
    _png(const Size(12, 9), ratio, (canvas) {
      canvas.drawPath(
        Path()
          ..moveTo(3, 6.5)
          ..lineTo(6, 3)
          ..lineTo(9, 6.5),
        Paint()
          ..color = ink.glyph
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    });

const _pinSize = Size(52, 63);

/// A round pin with a glyph of the kit's, its tip on the place.
Future<Uint8List> drawPin(String icon, MapPinInk ink, double ratio) =>
    _png(_pinSize, ratio, (canvas) => _paintPin(canvas, icon, ink));

/// The same pin as a widget, for a still picture of a place.
class MapPin extends StatelessWidget {
  const MapPin(this.icon, this.ink, {super.key});

  final String icon;
  final MapPinInk ink;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: _pinSize, painter: _PinPainter(icon, ink));
}

class _PinPainter extends CustomPainter {
  const _PinPainter(this.icon, this.ink);

  final String icon;
  final MapPinInk ink;

  @override
  void paint(Canvas canvas, Size size) => _paintPin(canvas, icon, ink);

  @override
  bool shouldRepaint(_PinPainter old) => old.icon != icon || old.ink != ink;
}

void _paintPin(Canvas canvas, String icon, MapPinInk ink) {
  const centre = Offset(26, 26);
  final shape = Path.combine(
    PathOperation.union,
    Path()..addOval(Rect.fromCircle(center: centre, radius: 22)),
    Path()
      ..moveTo(16, 42)
      ..lineTo(26, 60)
      ..lineTo(36, 42)
      ..close(),
  );
  canvas
    ..drawPath(shape, Paint()..color = ink.fill)
    ..drawPath(
      shape,
      Paint()
        ..color = ink.ring
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 3,
    );
  final glyph = madarIconCatalog[icon]!;
  final text = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(glyph.codePoint),
      style: TextStyle(
        fontFamily: glyph.fontFamily,
        package: glyph.fontPackage,
        fontSize: 24,
        height: 1,
        color: ink.glyph,
      ),
    ),
  )..layout();
  text
    ..paint(canvas, centre - Offset(text.width / 2, text.height / 2))
    ..dispose();
}

/// What a pin is printed in.
typedef MapPinInk = ({Color fill, Color glyph, Color ring});

/// Ink for where the rider goes and for the rider; paper for the other end.
({MapPinInk heading, MapPinInk other}) mapPinInks(MadarColors c, Color paper) =>
    (
      heading: (fill: c.accent, glyph: c.textOnAccent, ring: paper),
      other: (fill: c.surface, glyph: c.textPrimary, ring: c.accent),
    );

Future<Uint8List> _png(
  Size size,
  double ratio,
  void Function(Canvas canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder)..scale(ratio));
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (size.width * ratio).ceil(),
    (size.height * ratio).ceil(),
  );
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}
