// Purchasing D2 on the Flutter dashboard: the price dialog (exact
// piastres), the return dialog (capped at received minus returned, posts the
// receipt line and the outcome), the Returns tab's outcome words and the
// supplier dialog's payables fields. The widgets are opened from the
// purchasing page's own context, so the tests do not depend on how the page
// wires its tabs.
import 'dart:async';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/dashboard_inventory.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/purchasing/price_line_dialog.dart';
import 'package:dashboard_inventory/src/purchasing/purchasing_d2_data.dart';
import 'package:dashboard_inventory/src/purchasing/return_dialog.dart';
import 'package:dashboard_inventory/src/purchasing/returns_tab.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _priceLines = '/purchasing/orgs/{org_id}/price-lines';
const _returns = '/purchasing/branches/{branch_id}/returns';

Future<DashHarness> pumpD2(
  WidgetTester tester, {
  bool payables = true,
  void Function(MockDb db)? seed,
}) {
  // Rows of the test's own go in once the area's seed is in (the harness
  // only takes a `db` with a server of its own).
  final seeded = MockDb.seeded();
  final server = MockServer(persona: Persona.owner, clock: seeded.clock);
  registerCoreMocks(server, seeded);
  registerInventoryMocks(server, seeded);
  seed?.call(seeded);
  return DashHarness.pump(
    tester,
    areas: const [inventoryArea],
    path: purchasingPath,
    persona: Persona.owner,
    server: server,
    db: seeded,
    overrides: [
      orgModulesProvider.overrideWithValue(
        OrgModulesState(
          modules: [
            for (final m in OrgModule.all)
              if (m != OrgModule.payables) m,
            if (payables) OrgModule.payables,
          ],
          known: true,
        ),
      ),
    ],
  );
}

/// Opens [open] with the page's own context.
Future<void> openFromPage(
  DashHarness h,
  Future<Object?> Function(BuildContext context) open,
) async {
  unawaited(open(h.tester.element(page)));
  await h.settle();
}

Finder get _options => find.byType(DashOptionList<String>);

Future<void> choose(
  DashHarness h,
  String key,
  String label, {
  bool search = false,
}) async {
  await h.tap(byKey(key));
  // Long lists build lazily: narrow to the one wanted.
  if (search) await h.enterText(_options, label);
  await h.tap(
    find
        .descendant(of: _options, matching: find.text(label))
        .hitTestable()
        .last,
  );
}

void main() {
  group('price dialog', () {
    testWidgets('1,500.00 EGP is sent as exactly 150000 piastres', (
      tester,
    ) async {
      final h = await pumpD2(tester);
      await openFromPage(
        h,
        (c) => showPriceLineDialog(c, orgId: SeedIds.sabahOrg),
      );
      await choose(h, 'price-supplier', 'Delta Dairy');
      await choose(h, 'price-item', 'Skimmed Milk', search: true);
      await h.enterText(byKey('price-price'), '1,500.00'.replaceAll(',', ''));
      expect(button(tester, 'price-save').onPressed, isNotNull);
      await h.tap(byKey('price-save'));
      final body = lastBody(h, _priceLines, 'POST');
      expect(body['price_exact'], 150000);
      expect(body['supplier_id'], PurIds.supplier('delta-dairy'));
      expect(body['org_ingredient_id'], PurIds.ingredient('skimmed'));
      expect(body['client_ref'], isNotNull);
      // A unit the item knows: the server derives the factor.
      expect(body.containsKey('units_per_purchase_unit'), isFalse);
      await h.flushTimers();
    });

    testWidgets('a price keeps its decimals (up to 8) and never rounds', (
      tester,
    ) async {
      final h = await pumpD2(tester);
      await openFromPage(
        h,
        (c) => showPriceLineDialog(c, orgId: SeedIds.sabahOrg),
      );
      await choose(h, 'price-supplier', 'Delta Dairy');
      await choose(h, 'price-item', 'Skimmed Milk', search: true);
      await h.enterText(byKey('price-price'), '0.045679');
      await h.tap(byKey('price-save'));
      expect(lastBody(h, _priceLines, 'POST')['price_exact'], 4.5679);
      await h.flushTimers();
    });

    testWidgets('an unknown unit asks for the units per purchase unit', (
      tester,
    ) async {
      final h = await pumpD2(tester);
      await openFromPage(
        h,
        (c) => showPriceLineDialog(c, orgId: SeedIds.sabahOrg),
      );
      await choose(h, 'price-supplier', 'Delta Dairy');
      await choose(h, 'price-item', 'Skimmed Milk', search: true);
      expect(byKey('price-units-per'), findsNothing);
      await choose(h, 'price-unit', h.t('inventory.purchasing.otherUnit'));
      await h.enterText(byKey('price-other-unit'), 'crate');
      expect(byKey('price-units-per'), findsOneWidget);
      await h.enterText(byKey('price-price'), '10');
      expect(button(tester, 'price-save').onPressed, isNull);
      await h.enterText(byKey('price-units-per'), '12000');
      await h.tap(byKey('price-save'));
      final body = lastBody(h, _priceLines, 'POST');
      expect(body['purchase_unit'], 'crate');
      expect(body['units_per_purchase_unit'], 12000);
      await h.flushTimers();
    });
  });

  group('return dialog', () {
    final lidLine = mockUuid('goods-receipt:r-1039-a:line:1');

    testWidgets('caps each line at received minus returned and posts the '
        'receipt line and the outcome', (tester) async {
      // 40 of the 1,000 lids already went back against this line.
      void seed(MockDb db) {
        for (final r in db[InvTables.receipts].where(
          (r) => r['purchase_order_id'] == PurIds.po('po-1039'),
        )) {
          db[InvTables.receipts].update(r['id']! as String, {
            'lines': [
              for (final l in (r['lines']! as List).cast<MockRow>())
                {...l, if (l['id'] == lidLine) 'returned_qty': 40.0},
            ],
          });
        }
      }

      final h = await pumpD2(tester, seed: seed);
      await openFromPage(
        h,
        (c) => showReturnDialog(c, poId: PurIds.po('po-1039')),
      );
      // One delivery: it is already picked.
      expect(textHas('960'), findsWidgets);
      await h.enterText(byKey('return-qty-$lidLine'), '2000');
      expect(inputText(tester, 'return-qty-$lidLine'), '960');
      await h.enterText(byKey('return-qty-$lidLine'), '10');
      await h.enterText(byKey('return-reason'), 'crushed');
      await h.tap(byKey('return-for-replacement'));
      await h.tap(byKey('return-submit'));
      final body = lastBody(h, _returns, 'POST');
      expect(body['for_credit'], false);
      expect(body['reason'], 'crushed');
      expect(body['purchase_order_id'], PurIds.po('po-1039'));
      final line = (body['lines']! as List).single as Map;
      expect(line['receipt_line_id'], lidLine);
      expect(line['quantity'], 10);
      expect(line['org_ingredient_id'], PurIds.ingredient('cup-lid'));
      await h.flushTimers();
    });

    testWidgets('credit is the default outcome', (tester) async {
      final h = await pumpD2(tester);
      await openFromPage(
        h,
        (c) => showReturnDialog(c, poId: PurIds.po('po-1039')),
      );
      await h.enterText(byKey('return-qty-$lidLine'), '5');
      await h.tap(byKey('return-submit'));
      expect(lastBody(h, _returns, 'POST')['for_credit'], true);
      await h.flushTimers();
    });
  });

  group('returns tab', () {
    testWidgets('says Credit, Replacement or a dash', (tester) async {
      void seed(MockDb db) {
        for (final credit in [true, false]) {
          db[InvTables.receipts].insert({
            'branch_id': SeedIds.zamalek,
            'purchase_order_id': PurIds.po('po-1039'),
            'supplier_id': PurIds.supplier('packright'),
            'supplier_name': 'Packright',
            'is_return': true,
            'reference': credit ? 'RT-C' : 'RT-R',
            'for_credit': credit,
            'reason': 'near expiry',
            'received_by': SeedIds.user('karim'),
            'received_at': '2026-10-05T09:00:00Z',
            'lines': [
              {
                'id': 'l-$credit',
                'org_ingredient_id': PurIds.ingredient('cup-lid'),
                'ingredient_name': 'Cup Lid',
                'quantity': -10,
                'line_cost': -600,
              },
            ],
          }, timestamps: false);
        }
      }

      final h = await pumpD2(tester, seed: seed);
      await openFromPage(
        h,
        (c) => showDashDialog<bool>(
          c,
          builder: (_) => const SizedBox(
            width: 900,
            height: 600,
            child: ReturnsTab(branchId: allBranchesId, allBranches: true),
          ),
        ),
      );
      expect(
        textHas(h.t('inventory.purchasing.outcomeCredit')),
        findsOneWidget,
      );
      expect(
        textHas(h.t('inventory.purchasing.outcomeReplacement')),
        findsOneWidget,
      );
      // The seeded return predates outcomes.
      expect(textHas('—'), findsWidgets);
      expect(textHas('near expiry'), findsWidgets);
    });
  });

  group('supplier dialog', () {
    Future<void> openNewSupplier(DashHarness h) async {
      await openTab(h, 'Suppliers');
      await h.tap(byKey('purchasing-new-supplier'));
    }

    testWidgets('hides the payables fields with payables off', (tester) async {
      final h = await pumpD2(tester, payables: false);
      await openNewSupplier(h);
      expect(supplierDialog, findsOneWidget);
      for (final k in [
        'supplier-code',
        'supplier-tax-id',
        'supplier-address',
        'supplier-lead',
        'supplier-terms',
        'supplier-bank',
        'supplier-notes',
      ]) {
        expect(byKey(k), findsNothing, reason: k);
      }
      await h.enterText(byKey('supplier-name'), 'Cairo Mills');
      await h.tap(byKey('supplier-save'));
      final body = lastBody(h, PurT.suppliers, 'POST');
      expect(body.containsKey('code'), isFalse);
      expect(body.containsKey('payment_term_id'), isFalse);
      await h.flushTimers();
    });

    testWidgets('shows and sends them with payables on', (tester) async {
      final h = await pumpD2(tester);
      await openNewSupplier(h);
      await h.enterText(byKey('supplier-name'), 'Cairo Mills');
      await h.enterText(byKey('supplier-code'), 'CM-1');
      await h.enterText(byKey('supplier-tax-id'), '123-456');
      await h.enterText(byKey('supplier-lead'), '3');
      await h.tap(byKey('supplier-save'));
      final body = lastBody(h, PurT.suppliers, 'POST');
      expect(body['code'], 'CM-1');
      expect(body['tax_id'], '123-456');
      expect(body['lead_days'], 3);
      await h.flushTimers();
    });
  });
}
