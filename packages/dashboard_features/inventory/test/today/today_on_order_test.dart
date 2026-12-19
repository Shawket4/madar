// Release D §4.9 on Today: the low-stock table shows what is already on
// order, and "Create PO" prefills the netted suggestion (nothing when open
// orders or transfers on the way cover it).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/purchasing/purchase_order_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Map<String, Object?> _row(
  String key, {
  required double suggested,
  required double onOrder,
  double onOrderDraft = 0,
  double inTransit = 0,
}) => {
  'branch_id': SeedIds.zamalek,
  'branch_name': 'Zamalek',
  'ingredient_name': key,
  'org_ingredient_id': InvIds.ingredient(key),
  'on_hand': 2.0,
  'par_min': 10.0,
  'par_max': 40.0,
  'suggested_qty': suggested,
  'supplier_id': null,
  'supplier_name': null,
  'unit': 'kg',
  'on_order': onOrder,
  'on_order_draft': onOrderDraft,
  'in_transit': inTransit,
};

void main() {
  group('low stock with orders on the way (Release D 4.9)', () {
    testWidgets('an On order column; Create PO prefills the netted '
        'suggestion and skips a covered row', (tester) async {
      final s = todayServer();
      s.server.on(
        'GET',
        branchLow,
        (req) => MockResponse.ok([
          _row('sugar', suggested: 12.4, onOrder: 6, onOrderDraft: 6),
          _row('hibiscus', suggested: 0, onOrder: 40, inTransit: 5),
        ]),
      );
      final h = await pumpToday(
        tester,
        server: s.server,
        db: s.db,
        branch: SeedIds.zamalek,
      );
      expect(find.text('ON ORDER'), findsWidgets);
      expect(find.textContaining('40', findRichText: true), findsWidgets);

      // 12.4 netted, rounded up to 13.
      await h.tap(
        byKey(
          'today-create-po-${SeedIds.zamalek}-'
          '${InvIds.ingredient('sugar')}',
        ),
      );
      var dialog = tester.widget<PurchaseOrderDialog>(
        find.byType(PurchaseOrderDialog),
      );
      expect(dialog.prefill!.lines.single.quantity, 13);
      await h.tap(find.text('Cancel').hitTestable());

      // Covered: the suggestion is 0, so no line is prefilled.
      await h.tap(
        byKey(
          'today-create-po-${SeedIds.zamalek}-'
          '${InvIds.ingredient('hibiscus')}',
        ),
      );
      dialog = tester.widget<PurchaseOrderDialog>(
        find.byType(PurchaseOrderDialog),
      );
      expect(dialog.prefill!.lines, isEmpty);
    });
  });
}
