// The cross-area seams (dashboard_core's areaOpenersProvider) in the
// assembled app: a page whose package cannot depend on sell or team opens
// the REAL sheet or dialog, and its intent warms that sheet's first read.
// - reports/operations: a sitting's customer → their page (sell);
// - reports/tills: a session → sell's till report, a pay-out → its Fix;
// - reports/staff-pool: "View order" → sell's order sheet;
// - setup/loyalty: a member row → their page, on the card.
import 'dart:async';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar_dashboard/areas.dart';

import 'support.dart';

/// A widget of the area-private class [name] (the app cannot import an
/// area's `src`).
Finder _type(String name) =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == name);

Finder _pressable(String label) => find.byWidgetPredicate(
  (w) => w is DashPressable && w.semanticLabel == label,
);

Future<void> _rest(WidgetTester tester, DashHarness h, Finder f) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await tester.ensureVisible(f);
  await h.settle();
  await mouse.moveTo(tester.getCenter(f));
  await h.settle();
}

Map<String, String> _at(String branchId) => {
  ScopePrefKeys.branch: '{"org":"${SeedIds.sabahOrg}","branch":"$branchId"}',
};

void main() {
  testWidgets('operations: a sitting\'s customer opens their page, warmed', (
    tester,
  ) async {
    final h = await pumpShell(
      tester,
      path: '/reports/operations',
      prefs: _at(SeedIds.heliopolis),
    );
    h.allowUnmatched = true; // the order sheet's own extra reads
    await h.tap(
      find
          .descendant(
            of: find.byKey(const ValueKey('ops-table-name')),
            matching: find.text('T1'),
          )
          .first,
    );
    final customer = MockSeed.instance.customers[0];
    final link = _pressable(customer.name);
    expect(link, findsOneWidget);
    await _rest(tester, h, link);
    expect(h.server.callsTo('/customers/{id}'), hasLength(1));
    await h.tap(link);
    expect(h.location.path, '/customers/${customer.id}');
    expect(_type('CustomerPage'), findsOneWidget);
    expect(_type('OpsCustomerSheet'), findsNothing);
    expect(
      h.server.callsTo('/customers/{id}'),
      hasLength(1),
      reason: 'opened from the warmed read',
    );
  });

  testWidgets('tills: a report page opens a till\'s report and a pay-out\'s '
      'Fix; both are sell\'s own, over the page', (tester) async {
    final h = await pumpShell(
      tester,
      path: '/reports/tills',
      prefs: _at(SeedIds.heliopolis),
    );
    h.allowUnmatched = true; // the report's own extra reads
    final at = h.location;
    final page = tester.element(find.byType(Navigator).last);
    final openers = h.container.read(areaOpenersProvider);
    final till = h.db!['tills'].rows.firstWhere(
      (t) => t['branch_id'] == SeedIds.heliopolis && t['status'] == 'open',
    );

    unawaited(openers.tillReport!.open(page, till['id']! as String));
    await h.settle();
    expect(_type('TillReportView'), findsOneWidget);
    expect(h.location, at, reason: 'the page stays under it');
    await h.tap(find.bySemanticsLabel(h.t('common.close')).last);
    expect(_type('TillReportView'), findsNothing);

    unawaited(
      openers.payoutFix!(
        page,
        PayoutToFix(
          id: 'm1',
          tillId: till['id']! as String,
          branchId: SeedIds.heliopolis,
          amount: 8500,
          note: 'Milk',
          canFixAmount: true,
          canFixLabels: true,
          tillOpen: true,
        ),
      ),
    );
    await h.settle();
    expect(_type('PayoutFixDialog'), findsOneWidget);
    expect(find.text('Fix this pay-out'), findsOneWidget);
    await h.tap(find.text(h.t('common.close')).last);
    expect(_type('PayoutFixDialog'), findsNothing);
  });

  testWidgets('staff pool: View order opens sell\'s order sheet, warmed', (
    tester,
  ) async {
    final h = await pumpShell(
      tester,
      path: '/reports/staff-pool?branchId=${SeedIds.heliopolis}&preset=today',
    );
    h.allowUnmatched = true; // the order sheet's own extra reads
    final view = find.text('View order').first;
    await _rest(tester, h, view);
    // The drink's sale is in the shared orders: the orders area answers it.
    expect(h.server.callsTo('/orders/{order_id}'), hasLength(1));
    expect(h.server.callsTo('/orders/{order_id}').single.status, 200);
    await h.tap(view);
    expect(_type('OrderSheet'), findsOneWidget);
    expect(_type('StaffDrinkOrderSheet'), findsNothing);
    expect(
      h.server.callsTo('/orders/{order_id}'),
      hasLength(1),
      reason: 'opened from the warmed read',
    );
  });

  testWidgets('loyalty: a member row opens their page on the card, warmed', (
    tester,
  ) async {
    final h = await pumpShell(
      tester,
      path: '/settings/loyalty?branchId=${SeedIds.zamalek}',
    );
    await h.tap(
      find.descendant(
        of: find.byKey(const ValueKey('loyalty-tabs')),
        matching: find.text(h.t('loyalty.tabMembers')),
      ),
    );
    final nada = _pressable('Nada Kamal');
    if (nada.evaluate().isEmpty) {
      await h.enterText(find.byType(DashSearchInput).last, 'Nada');
      await tester.pump(const Duration(milliseconds: 350));
      await h.settle();
    }
    final reads = h.server.callsTo('/customers/{id}').length;
    await _rest(tester, h, nada);
    expect(h.server.callsTo('/customers/{id}'), hasLength(reads + 1));
    await h.tap(nada);
    expect(h.location.path, startsWith('/customers/'));
    expect(h.location.queryParameters['tab'], 'card');
    expect(_type('CustomerPage'), findsOneWidget);
    expect(_type('MemberSheet'), findsNothing);
    expect(h.server.callsTo('/customers/{id}'), hasLength(reads + 1));
  });
}
