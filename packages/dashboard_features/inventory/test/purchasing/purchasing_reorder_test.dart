// Release D 4.9 / 4.10: the Reorder tab counts what is already on order or on
// the way (and works under All branches), and a purchase order says where it
// is delivered.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/purchasing/purchase_order_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import '../dialog_buttons.dart';

const _factory = '00000000-0000-4000-8000-00000000fac1';
const _store = '00000000-0000-4000-8000-00000000c0de';

Map<String, Object?> _line(
  String key, {
  required double onHand,
  required double suggested,
  double onOrder = 0,
  double onOrderDraft = 0,
  double inTransit = 0,
  bool covered = false,
  String? packUnit,
  double? packSize,
  double? packs,
  List<Map<String, Object?>> openOrders = const [],
}) => {
  'org_ingredient_id': PurIds.ingredient(key),
  'ingredient_name': key,
  'unit': 'kg',
  'on_hand': onHand,
  'par_min': 150.0,
  'par_max': 600.0,
  'suggested_qty': suggested,
  'on_order': onOrder,
  'on_order_draft': onOrderDraft,
  'in_transit': inTransit,
  'covered': covered,
  'pack_unit': packUnit,
  'pack_size': packSize,
  'suggested_packs': packs,
  'open_orders': openOrders,
};

Map<String, Object?> _group(
  String branchId,
  String branchName,
  List<Map<String, Object?>> lines,
) => {
  'branch_id': branchId,
  'branch_name': branchName,
  'branch_kind': 'branch',
  'supplier_id': PurIds.supplier('delta-dairy'),
  'supplier_name': 'Delta Dairy',
  'lines': [
    for (final l in lines)
      {...l, 'branch_id': branchId, 'branch_name': branchName},
  ],
};

/// A server whose Reorder answer is [groups].
({MockServer server, MockDb db}) _serverWith(
  List<Map<String, Object?>> groups,
) {
  final s = purchasingServer();
  s.server.on('GET', PurT.reorder, (req) => MockResponse.ok(groups));
  return s;
}

List<Map<String, Object?>> get _zamalekGroups => [
  _group(SeedIds.zamalek, 'Zamalek', [
    _line(
      'full-cream',
      onHand: 100,
      suggested: 500,
      onOrder: 0,
      packUnit: 'sack',
      packSize: 50,
      packs: 10,
    ),
    _line(
      'skimmed',
      onHand: 6,
      suggested: 0,
      onOrder: 48,
      onOrderDraft: 12,
      covered: true,
      openOrders: [
        {
          'id': PurIds.po('po-1042'),
          'reference': 'PO-221',
          'status': 'ordered',
          'supplier_name': 'Delta Mills',
          'quantity': 48.0,
        },
      ],
    ),
  ]),
];

/// Opens the select keyed [key] and picks [label].
Future<void> _choose(
  DashHarness h,
  String key,
  String label, {
  String? search,
}) async {
  await h.tap(byKey(key));
  if (search != null) {
    await h.enterText(find.byType(DashOptionList<String>), search);
  }
  await h.tap(
    find
        .descendant(
          of: find.byType(DashOptionList<String>),
          matching: find.text(label),
        )
        .hitTestable()
        .last,
  );
}

void main() {
  group('Reorder counts what is on order (4.9)', () {
    testWidgets('asks for the covered rows too; a covered row says "Nothing '
        'to order", with its open order under the name', (tester) async {
      final s = _serverWith(_zamalekGroups);
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        server: s.server,
        db: s.db,
      );
      await openTab(h, 'Reorder');
      expect(h.server.callsTo(PurT.reorder).single.query['include_covered'], [
        'true',
      ]);
      expect(inPage(find.text('Nothing to order')), findsOneWidget);
      expect(inPage(find.text('PO-221 · Delta Mills')), findsOneWidget);
      expect(inPage(find.text('12 kg in drafts')), findsOneWidget);
      for (final head in ['REORDER POINT', 'ON ORDER', 'ON THE WAY']) {
        expect(inPage(find.text(head)), findsOneWidget, reason: head);
      }
    });

    testWidgets('a pack item suggests "500 kg · 10 sacks"', (tester) async {
      final s = _serverWith(_zamalekGroups);
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        server: s.server,
        db: s.db,
      );
      await openTab(h, 'Reorder');
      expect(inPage(textHas('10 sack')), findsOneWidget);
    });

    testWidgets('Create draft PO skips covered lines and orders a pack item '
        'in packs, at the group\'s place', (tester) async {
      final s = _serverWith(_zamalekGroups);
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        server: s.server,
        db: s.db,
      );
      await openTab(h, 'Reorder');
      await h.tap(byKey('reorder-create-0'));
      final dialog = tester.widget<PurchaseOrderDialog>(poDialog);
      final lines = dialog.prefill!.lines;
      expect(lines, hasLength(1));
      expect(lines.single.orgIngredientId, PurIds.ingredient('full-cream'));
      expect(lines.single.quantity, 10);
      expect(lines.single.purchaseUnit, 'sack');
      expect(dialog.prefill!.branchId, SeedIds.zamalek);
      expect(inputText(tester, 'po-line-qty-0'), '10');
      expect(byKey('po-line-qty-1'), findsNothing);
    });

    testWidgets('works under All branches: the nil UUID, each group '
        'named by its place and ordered for it', (tester) async {
      final s = _serverWith([
        ..._zamalekGroups,
        _group(SeedIds.maadi, 'Maadi', [
          _line('full-cream', onHand: 20, suggested: 100),
        ]),
      ]);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await openTab(h, 'Reorder');
      expect(
        h.server.callsTo(PurT.reorder).single.path,
        '/purchasing/branches/$allBranchesId/reorder-suggestions',
      );
      expect(inPage(textHas('Maadi · ')), findsOneWidget);
      await h.tap(byKey('reorder-create-1'));
      final dialog = tester.widget<PurchaseOrderDialog>(poDialog);
      expect(dialog.prefill!.branchId, SeedIds.maadi);
      expect(
        tester.widget<DashSelect<String>>(byKey('po-deliver-to')).value,
        SeedIds.maadi,
      );
    });
  });

  group('Deliver to (4.10)', () {
    void addPlaces(MockDb db) {
      db['branches'].insert({
        ...db['branches'].get(SeedIds.maadi),
        'id': _factory,
        'name': 'Central Kitchen',
        'code': 'CK',
        'kind': 'factory',
      });
      db['branches'].insert({
        ...db['branches'].get(SeedIds.maadi),
        'id': _store,
        'name': 'Central Store',
        'code': 'CS',
        'kind': 'warehouse',
      });
    }

    testWidgets('under All branches nothing is chosen: Place order waits, '
        'the options are Factories, Warehouses, Branches', (tester) async {
      final s = purchasingServer();
      addPlaces(s.db);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      final newOrder = button(tester, 'purchasing-new-order');
      expect(newOrder.onPressed, isNotNull);
      await h.tap(byKey('purchasing-new-order'));
      final deliver = tester.widget<DashSelect<String>>(byKey('po-deliver-to'));
      expect(deliver.value, isNull);
      expect({for (final o in deliver.options) o.group}.toList(), [
        'Factories',
        'Warehouses',
        'Branches',
      ]);
      expect(
        [
          for (final o in deliver.options)
            if (o.group == 'Factories') o.label,
        ],
        ['Central Kitchen'],
      );
      // A full line still cannot go out without a place.
      await _choose(
        h,
        'po-line-ingredient-0',
        'Full Cream Milk',
        search: 'Full Cream Milk',
      );
      await h.enterText(byKey('po-line-qty-0'), '12');
      await h.enterText(byKey('po-line-total-0'), '10');
      expect(tester.widget<DashButton>(dialogSave).onPressed, isNull);
    });

    testWidgets('the order is created at the chosen place', (tester) async {
      final s = purchasingServer();
      addPlaces(s.db);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(byKey('purchasing-new-order'));
      await _choose(h, 'po-deliver-to', 'Central Store');
      await _choose(
        h,
        'po-line-ingredient-0',
        'Full Cream Milk',
        search: 'Full Cream Milk',
      );
      await h.enterText(byKey('po-line-qty-0'), '12');
      await h.enterText(byKey('po-line-total-0'), '10');
      expect(tester.widget<DashButton>(dialogSave).onPressed, isNotNull);
      await h.tap(dialogSave);
      final post = h.server.callsTo(PurT.orders, method: 'POST').single;
      expect(post.path, '/purchasing/branches/$_store/orders');
      await h.flushTimers();
    });

    testWidgets('scoped to a branch, Deliver to starts on it', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      await h.tap(byKey('purchasing-new-order'));
      expect(
        tester.widget<DashSelect<String>>(byKey('po-deliver-to')).value,
        SeedIds.zamalek,
      );
    });
  });
}
