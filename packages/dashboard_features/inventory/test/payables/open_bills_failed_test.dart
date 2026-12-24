// Open bills that could not be read are an error with Retry, in New payment:
// never "this supplier has no open bills", which the server would not agree
// with (it sets the money against the oldest ones).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/payables/payment_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payables_mock.dart';

void main() {
  testWidgets(
    'a failed read of the open bills says so, and Retry brings them',
    (tester) async {
      final db = MockDb.seeded();
      final server = MockServer(persona: Persona.owner, clock: db.clock);
      registerCoreMocks(server, db);
      payablesArea.registerMocks!(server, db);
      final h = await DashHarness.pump(
        tester,
        areas: [payablesArea],
        path: '/inventory/payables?tab=payments&supplier=$nile',
        server: server,
        db: db,
      );
      server.fail(
        'GET',
        PayT.due,
        MockResponse.error(500, 'down'),
        times: null,
      );
      await h.tap(find.byKey(const ValueKey('payables-new-payment')));
      final failed = find.descendant(
        of: find.byType(PaymentDialog),
        matching: find.byType(DashErrorState),
      );
      expect(failed, findsOneWidget);
      expect(find.byType(OpenBillsTable), findsNothing);

      server.clearFailures();
      await h.tap(
        find.descendant(of: failed, matching: find.byType(DashButton)),
      );
      expect(failed, findsNothing);
      expect(find.byType(OpenBillsTable), findsOneWidget);
      expect(find.textContaining('no open bills'), findsNothing);
    },
  );
}
