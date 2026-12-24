// A new order's key lives as long as its window: pressed again there after a
// lost answer it is the same order; ordered again later it is another.
import 'package:dashboard_factory/src/orders/new_order_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _route = '/production/branches/{branch_id}/orders';

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets('one key per opening', (tester) async {
    final s = factoryServer();
    s.server.loseAnswer('POST', _route, times: 2);
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    Future<void> tenCakes() async {
      await h.tap(_key('orders-new'));
      await h.tap(_key('order-product'));
      await h.tap(
        find
            .descendant(
              of: find.byWidgetPredicate((w) => w is DashOptionList),
              matching: find.text('Carrot cake'),
            )
            .last,
      );
      await h.enterText(_key('order-qty'), '10');
      await h.tap(find.text('Create order'));
    }

    await tenCakes();
    await h.tap(find.text('Create order'));
    await h.tap(find.text('Cancel'));
    expect(find.byType(NewOrderDialog), findsNothing);
    await h.flushTimers();
    await tenCakes();
    await h.settle();
    await h.flushTimers();
    final refs = [
      for (final c in s.server.callsTo(_route, method: 'POST'))
        (c.body! as Map)['client_ref'],
    ];
    expect(refs, hasLength(3));
    expect(refs[1], refs[0]);
    expect(refs[2], isNot(refs[0]));
  });
}
