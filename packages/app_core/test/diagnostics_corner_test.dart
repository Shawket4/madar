import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(DiagnosticsLauncher.close);

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: DiagnosticsCorner(child: SizedBox.expand()),
    ),
  );

  testWidgets('seven quick taps on the corner open diagnostics', (
    tester,
  ) async {
    await pump(tester);
    for (var i = 0; i < DiagnosticsCorner.taps - 1; i++) {
      await tester.tapAt(const Offset(10, 10));
    }
    expect(DiagnosticsLauncher.request.value, isNull, reason: 'six is not it');
    await tester.tapAt(const Offset(10, 10));
    expect(DiagnosticsLauncher.request.value?.capture, 'gesture');
  });

  testWidgets('taps elsewhere on the page do nothing', (tester) async {
    await pump(tester);
    for (var i = 0; i < DiagnosticsCorner.taps * 2; i++) {
      await tester.tapAt(const Offset(200, 200));
    }
    expect(DiagnosticsLauncher.request.value, isNull);
  });
}
