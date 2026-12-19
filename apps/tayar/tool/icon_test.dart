// Draws the app icon (the kit's bike, paper on ink) at 1024 px:
//   flutter test tool/icon_test.dart && tool/icons.sh
import 'dart:io';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('icon', (t) async {
    t.view
      ..physicalSize = const Size(1024, 1024)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const c = MadarColors.light;
    await t.pumpWidget(
      Theme(
        data: MadarTheme.light(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            child: ColoredBox(
              color: c.chrome,
              child: Center(
                child: MadarGlyphIcon(
                  MadarGlyph.bike,
                  size: 620,
                  color: c.onChrome,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first,
    );
    await t.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('build').createSync();
      File('build/icon.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
