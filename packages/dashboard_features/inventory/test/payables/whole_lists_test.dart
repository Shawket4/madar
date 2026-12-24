// A read that asks for the most rows the server gives wants the whole list:
// it goes on past 500, for a supplier's page and the bill pickers.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/payables/payables_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payables_mock.dart';

void main() {
  testWidgets("a supplier's 1201 bills are all in the list", (tester) async {
    final db = MockDb.seeded();
    final server = MockServer(persona: Persona.owner, clock: db.clock);
    registerCoreMocks(server, db);
    payablesArea.registerMocks!(server, db);
    final h = await DashHarness.pump(
      tester,
      areas: [payablesArea],
      path: '/inventory/payables?tab=payments',
      server: server,
      db: db,
    );
    final seed = ((await h.container.read(
      supplierDocsProvider(_key(25)).future,
    )).items).first.toJson();
    server.on('GET', PayT.docs, (r) {
      final from = r.qInt('offset') ?? 0;
      return MockResponse.ok({
        'items': [
          for (var n = 1201 - from; n > 0 && n > 1201 - from - 500; n--)
            {...seed, 'id': billId(n), 'ref': 'BL-$n'},
        ],
        'total': 1201,
      });
    });
    final all = h.container.listen(
      supplierDocsProvider(_key(payablesAll)).future,
      (_, _) {},
    );
    await h.settle();
    final page = await all.read();
    expect(page.items, hasLength(1201));
    expect(page.items.last.ref, 'BL-1');
    await h.flushTimers();
  });
}

DocsKey _key(int limit) => (
  orgId: SeedIds.sabahOrg,
  kind: null,
  status: null,
  supplierId: null,
  branchId: null,
  payState: null,
  onHold: null,
  from: null,
  to: null,
  q: null,
  limit: limit,
  offset: 0,
);
