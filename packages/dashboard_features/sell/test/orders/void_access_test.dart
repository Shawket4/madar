// FDASH-W2-6 (the web's WEB-11): "Void order" is offered as far as the
// server would take it: `orders:delete` = `orders.void`, judged against its
// limits (`own`: the ORDER's teller; `max_age_minutes`: whole minutes since
// the sale). Over a limit the server wants a manager's live approval, which
// only the till collects: the action is shown disabled, saying why.
import 'package:dashboard_api/dashboard_api.dart' show LimitsView, MyAuthz;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_sell/src/orders/order_sheet.dart';
import 'package:dashboard_sell/src/orders/void_access.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sell_harness.dart';
import 'orders_support.dart';

const _overLimit =
    'Beyond your void limit for this sale. A manager can void it, or '
    'approve it on the till.';

void main() {
  group('the rule', () {
    Authz authz({bool held = true, LimitsView? limits}) => Authz.from(
      MyAuthz(
        userId: 'me',
        epoch: 1,
        specVersion: 2,
        owner: false,
        platform: false,
        roleKinds: const ['branch_manager'],
        capabilities: [if (held) Cap.ordersVoid],
        askManager: const [],
        limits: {Cap.ordersVoid: ?limits},
      ),
    );
    final at = DateTime.utc(2026, 10, 8, 10);

    test('not held: none', () {
      expect(
        voidAccess(
          authz(held: false),
          tellerId: 'me',
          createdAt: at,
          meId: 'me',
          now: at,
        ),
        VoidAccess.none,
      );
    });

    test('held, no limits: allowed', () {
      expect(
        voidAccess(authz(), tellerId: 'x', createdAt: at, meId: 'me', now: at),
        VoidAccess.allowed,
      );
    });

    test('own: only a sale the person rang up', () {
      final a = authz(limits: const LimitsView(own: true));
      expect(
        voidAccess(a, tellerId: 'x', createdAt: at, meId: 'me', now: at),
        VoidAccess.overLimit,
      );
      expect(
        voidAccess(a, tellerId: 'me', createdAt: at, meId: 'me', now: at),
        VoidAccess.allowed,
      );
    });

    test('max_age_minutes: whole minutes since the sale', () {
      final a = authz(limits: const LimitsView(maxAgeMinutes: 10));
      VoidAccess after(Duration d) => voidAccess(
        a,
        tellerId: 'x',
        createdAt: at,
        meId: 'me',
        now: at.add(d),
      );
      expect(
        after(const Duration(minutes: 10, seconds: 59)),
        VoidAccess.allowed,
      );
      expect(after(const Duration(minutes: 11)), VoidAccess.overLimit);
    });
  });

  group('the page', () {
    testWidgets('without orders.void: no Void order in the row menu or the '
        'sheet', (tester) async {
      final s = ordersServer();
      dropCaps(s.server, {Cap.ordersVoid});
      final h = await pumpOrders(tester, server: s.server, db: s.db);
      final offline = OrderSeedIds.showcase('offline');
      await h.tap(find.byKey(ValueKey('order-actions-$offline')));
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Void order'), findsNothing);
      await h.tap(find.text('Details'));
      expect(find.byType(OrderSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('order-sheet-void')), findsNothing);
    });

    testWidgets('orders.void for their own sales only: another teller\'s '
        'sale shows Void order disabled, saying why', (tester) async {
      final s = ordersServer();
      dropCaps(
        s.server,
        const {},
        limits: {Cap.ordersVoid: const LimitsView(own: true)},
      );
      final h = await pumpOrders(tester, server: s.server, db: s.db);
      final offline = OrderSeedIds.showcase('offline');
      await h.tap(find.byKey(ValueKey('order-actions-$offline')));
      expect(find.text('Void order'), findsOneWidget);
      expect(find.text(_overLimit), findsOneWidget);
      await h.tap(find.text('Void order'));
      expect(dialogButton('Void order'), findsNothing);
      await h.tap(find.text('Details'));
      final button = tester.widget<DashButton>(
        find.byKey(const ValueKey('order-sheet-void')),
      );
      expect(button.onPressed, isNull);
    });
  });
}
