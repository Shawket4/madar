// A supplier payment whose answer is lost, posted again from the window that
// is still open, is one payment, though the open bills were read again
// meanwhile (`attempt_keys.dart`, the server's `idempotency.rs`).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/payables/payment_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payables_mock.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

class _Bill {
  _Bill(this.n, this.due, this.open);
  final int n;
  final String due;
  int open;
}

/// The seeded server with [bills] of Nile Roasters open, and the payments it
/// has booked by their key.
({MockServer server, MockDb db, Map<String, int> booked}) _backend(
  List<_Bill> bills,
) {
  final db = MockDb.seeded();
  final server = MockServer(persona: Persona.owner, clock: db.clock);
  registerCoreMocks(server, db);
  payablesArea.registerMocks!(server, db);
  final booked = <String, int>{};
  final first = SupplierPayment(
    allocated: 0,
    allocations: const [],
    amount: 1,
    createdAt: DateTime.utc(2026, 10, 8),
    createdBy: mockUuid('payables:user'),
    id: paymentId(9),
    method: PaymentMethod.bankTransfer,
    number: 9,
    orgId: SeedIds.sabahOrg,
    paidOn: '2026-10-08',
    ref: 'PAY-9',
    status: PaymentStatus.posted,
    supplierId: nile,
    supplierName: 'Nile Roasters',
    unallocated: 0,
  );
  server
    ..on(
      'GET',
      PayT.due,
      (r) => MockResponse.ok(
        DueSchedule(
          today: '2026-10-08',
          groups: [
            DueGroupView(
              cashNeeded: 0,
              group: DueGroup.later,
              lines: [
                for (final b in bills)
                  DueLine(
                    amount: b.open,
                    branchName: 'Zamalek',
                    docId: billId(b.n),
                    dueDate: b.due,
                    installmentId: installmentId(b.n, 1),
                    installmentsOf: 1,
                    ref: 'BL-${b.n}',
                    residual: b.open,
                    scheduled: 0,
                    seq: 1,
                    supplierId: nile,
                    supplierName: 'Nile Roasters',
                  ),
              ],
            ),
          ],
        ).toJson(),
      ),
    )
    ..on('POST', PayT.payments, (r) {
      final body = r.bodyAs(CreateSupplierPayment.fromJson);
      if (!booked.containsKey(body.clientRef)) {
        booked[body.clientRef!] = body.amount;
        // Oldest due first, as the server does for an untouched preview.
        var left = body.amount;
        for (final b in [...bills]..sort((a, b) => a.due.compareTo(b.due))) {
          final take = b.open < left ? b.open : left;
          b.open -= take;
          left -= take;
        }
      }
      return MockResponse.created(first.toJson());
    });
  return (server: server, db: db, booked: booked);
}

/// Payments ▸ New payment to Nile Roasters: [amount], posted; the server books
/// it and its answer is lost. Then Post payment again, as the dialog (still
/// open) invites.
Future<DashHarness> _payTwice(
  WidgetTester tester,
  ({MockServer server, MockDb db, Map<String, int> booked}) s,
  String amount, {
  String? againstFirst,
}) async {
  s.server.loseAnswer('POST', PayT.payments);
  final h = await DashHarness.pump(
    tester,
    areas: [payablesArea],
    path: '/inventory/payables?tab=payments&supplier=$nile',
    server: s.server,
    db: s.db,
  );
  await h.tap(_key('payables-new-payment'));
  expect(find.byType(PaymentDialog), findsOneWidget);
  await h.enterText(_key('pay-amount'), amount);
  if (againstFirst != null) {
    await h.enterText(_key('pay-set-${installmentId(1, 1)}'), againstFirst);
  }
  final post = find.descendant(
    of: find.byType(PaymentDialog),
    matching: find.text('Post payment'),
  );
  await h.tap(post);
  await h.expectToast("Couldn't confirm the save — checking…");
  expect(find.byType(PaymentDialog), findsOneWidget);
  expect(s.booked.values, hasLength(1));
  await h.tap(post);
  await h.settle();
  expect(find.byType(PaymentDialog), findsNothing);
  expect(h.server.callsTo(PayT.payments, method: 'POST'), hasLength(2));
  await h.flushTimers();
  return h;
}

void main() {
  testWidgets('a payment on account (no open bill), posted again '
      'after a lost answer, is one payment', (tester) async {
    final s = _backend([]);
    await _payTwice(tester, s, '2700');
    expect(s.booked.values.toList(), [270000]);
  });

  testWidgets('a payment of the oldest bill, posted again after a lost answer, '
      'is one payment', (tester) async {
    final bills = [
      _Bill(1, '2026-10-05', 270000),
      _Bill(5, '2026-10-20', 300000),
    ];
    final s = _backend(bills);
    await _payTwice(tester, s, '2700');
    // Paid once: BL-1 closed, BL-5 still owed.
    expect(s.booked.values.toList(), [270000]);
    expect([for (final b in bills) b.open], [0, 300000]);
  });

  testWidgets('and so is one whose split was typed', (tester) async {
    final s = _backend([
      _Bill(1, '2026-10-05', 270000),
      _Bill(5, '2026-10-20', 300000),
    ]);
    await _payTwice(tester, s, '2700', againstFirst: '2000');
    expect(s.booked.values.toList(), [270000]);
  });
}
