// A counted quantity is the number typed: "12,5" is 12.5, never 125.
import 'package:dashboard_api/mock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<Object?> _counted(WidgetTester tester, String typed) async {
  final h = await pumpCounts(tester, branch: SeedIds.newCairo);
  await waitAutosave(h);
  await typeCount(h, 'decaf', typed);
  await waitAutosave(h);
  final items = (lastBody(h, itemsRoute, 'PUT')! as Map)['items']! as List;
  return (items.single as Map)['counted_qty'];
}

void main() {
  for (final typed in ['12.5', '١٢٫٥', '12,5']) {
    testWidgets('"$typed" counted is 12.5', (tester) async {
      expect(await _counted(tester, typed), 12.5);
    });
  }
  testWidgets('a count that cannot be read does not clear the one held', (
    tester,
  ) async {
    final h = await pumpCounts(tester, branch: SeedIds.newCairo);
    await waitAutosave(h);
    await typeCount(h, 'decaf', '3');
    await waitAutosave(h);
    final before = h.server.callsTo(itemsRoute, method: 'PUT').length;
    await typeCount(h, 'decaf', '1.2.3');
    await waitAutosave(h);
    expect(h.server.callsTo(itemsRoute, method: 'PUT').length, before);
  });
}
