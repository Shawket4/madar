import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// An Arabic till shows a refusal nothing words with the server's English
/// under it: readable left to right, and plainly the second thing to read.
void main() {
  const style = TextStyle(fontSize: 16, color: Color(0xFF112233));

  Future<Text> pump(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: MadarSaid(text, style: style),
      ),
    );
    return tester.widget<Text>(find.byType(Text));
  }

  testWidgets("the server's line is smaller, lighter and left to right", (
    tester,
  ) async {
    const said = 'السيرفر رفضها.\n\u2066Too much (20 of 20)\u2069';
    final text = await pump(tester, said);
    final span = text.textSpan! as TextSpan;
    expect(span.text, 'السيرفر رفضها.');
    final under = span.children!.single as TextSpan;
    expect(under.text, '\n\u2066Too much (20 of 20)\u2069');
    expect(under.style!.fontSize, lessThan(16));
    expect(under.style!.color!.a, lessThan(1));
    expect(find.textContaining('Too much'), findsOneWidget);
  });

  testWidgets('a sentence of its own is one text', (tester) async {
    final text = await pump(tester, 'واحد\nاتنين');
    expect(text.data, 'واحد\nاتنين');
    expect(text.style, style);
  });
}
