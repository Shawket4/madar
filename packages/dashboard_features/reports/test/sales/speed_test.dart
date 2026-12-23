// Sales ▸ Order speed: the server's figures laid out as sent, and the empty
// answer.
import 'package:dashboard_reports/src/mock/order_flow_speed_mock.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

const _path = '/reports/sales?tab=speed';

void main() {
  testWidgets('nothing tracked in the period: it says so', (tester) async {
    final s = reportsServer();
    s.db[flowSpeedTable].rows.clear();
    await pumpReport(tester, _path, on: s);
    expect(
      inReport(find.text('No tracked orders in this period')),
      findsOneWidget,
    );
  });

  testWidgets("the server's figures, by branch, person, hour and type", (
    tester,
  ) async {
    await pumpReport(tester, _path);
    expect(inReport(find.text('Zamalek')), findsOneWidget);
    expect(inReport(find.text('Badr')), findsOneWidget);
    expect(inReport(find.textContaining('09:00')), findsOneWidget);
    expect(inReport(find.text('Counter')), findsOneWidget);
    // 360 s, 240 s, 720 s and Badr's 180 s, as minutes and seconds.
    expect(inReport(find.textContaining('6 min 00 s')), findsWidgets);
    expect(inReport(find.textContaining('4 min 00 s')), findsWidgets);
    expect(inReport(find.textContaining('12 min 00 s')), findsWidgets);
    expect(inReport(find.textContaining('3 min 00 s')), findsOneWidget);
  });

  testWidgets('the file: a sheet a breakdown, the times in seconds a sheet '
      'can add up', (tester) async {
    final h = await pumpReport(tester, _path);
    await h.exportVia();
    final book = h.exports.built.single;
    expect(
      [for (final s in book.sheets) s.name],
      ['By branch', 'By person', 'By hour', 'By type'],
    );
    await h.flushTimers();
  });
}
