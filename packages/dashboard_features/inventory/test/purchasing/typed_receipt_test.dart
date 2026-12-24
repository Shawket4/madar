// What is typed while receiving a delivery is what is received; a line or a
// total that cannot be read holds the receipt back, it is not left out.
import 'package:flutter_test/flutter_test.dart';

import '../dialog_buttons.dart';
import 'support.dart';

final String _beans = PurIds.line('po-1042', 0); // 5 kg ordered
final String _other = PurIds.line('po-1042', 1); // 1 kg ordered

/// Types [qty] and [total] on the beans, presses Receive; the lines sent.
Future<List<Map<String, Object?>>> _receive(
  WidgetTester tester, {
  required String qty,
  String total = '',
}) async {
  final h = await pumpPurchasing(tester);
  await orderMenu(h, PurIds.po('po-1042'), 'View order');
  await h.tap(byKey('po-page-receive'));
  await h.enterText(byKey('receive-qty-$_beans'), qty);
  await h.enterText(byKey('receive-total-$_beans'), total);
  await h.tap(dialogSave);
  await h.flushTimers();
  return [
    for (final c in h.server.callsTo(PurT.receive))
      ...((c.body! as Map)['lines']! as List).cast<Map<String, Object?>>(),
  ];
}

void main() {
  testWidgets('control: 2.5 kg for 62.5 pounds', (tester) async {
    final l = await _receive(tester, qty: '2.5', total: '62.5');
    expect((l.first['quantity_received'], l.first['line_cost']), (2.5, 6250));
    expect(l, hasLength(2));
  });
  testWidgets('2,5 kg is two and a half', (tester) async {
    final l = await _receive(tester, qty: '2,5');
    expect(l.first['quantity_received'], 2.5);
  });
  testWidgets('62,5 pounds is 62.50', (tester) async {
    final l = await _receive(tester, qty: '2.5', total: '62,5');
    expect(l.first['line_cost'], 6250);
  });
  testWidgets('a total that cannot be read (62.5.0) is not sent as no price', (
    tester,
  ) async {
    final l = await _receive(tester, qty: '2.5', total: '62.5.0');
    expect(l, isEmpty, reason: 'nothing is received until it can be read');
  });
  testWidgets('a quantity that cannot be read (2.5.0) is not left out', (
    tester,
  ) async {
    final l = await _receive(tester, qty: '2.5.0');
    expect([for (final x in l) x['line_id']], isNot([_other]));
  });
}
