// Every page of the area opens at 1440 in English and at 390 in Arabic,
// with nothing overflowing (the harness fails on it), and is saved as a
// picture when FDASH_SHOTS names a folder.
import 'dart:convert';

import 'package:dashboard_core/dashboard_core.dart' show ScopePrefKeys;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payables/payables_mock.dart';

final String _ingredient =
    '/inventory/ingredients/${InvIds.ingredient('full-cream')}';
final String _supplier = '/inventory/suppliers/${InvIds.supplier('metro')}';
String _order(String key) =>
    '/inventory/purchasing/${InvIds.purchaseOrder(key)}';

/// Name, address, the branch picked (null = all), and what to press.
final List<(String, String, String?, String?)> _pages = [
  ('today', '/inventory/today', SeedIds.zamalek, null),
  ('today-all', '/inventory/today', null, null),
  ('ingredients', '/inventory/ingredients', SeedIds.zamalek, null),
  ('ingredients-new', '/inventory/ingredients', null, 'ingredients-new'),
  ('categories', '/inventory/ingredients?tab=categories', null, null),
  ('ingredient', _ingredient, SeedIds.zamalek, null),
  ('ingredient-stock', '$_ingredient?tab=stock', SeedIds.zamalek, null),
  ('ingredient-places', '$_ingredient?tab=stock', null, null),
  ('ingredient-used', '$_ingredient?tab=used', null, null),
  ('orders', '/inventory/purchasing', null, null),
  ('order-new', '/inventory/purchasing', null, 'purchasing-new-order'),
  ('order-draft', _order('po-1040'), null, null),
  ('order-part', _order('po-1041'), null, null),
  ('order-receive', _order('po-1041'), null, 'po-page-receive'),
  ('reorder', '/inventory/purchasing?tab=reorder', SeedIds.zamalek, null),
  ('suppliers', '/inventory/purchasing?tab=suppliers', null, null),
  ('prices', '/inventory/purchasing?tab=suppliers&view=prices', null, null),
  ('returns', '/inventory/purchasing?view=returns', null, null),
  ('supplier', _supplier, null, null),
  ('bills', '/inventory/payables', null, null),
  ('payments', '/inventory/payables?tab=payments', null, null),
  ('due', '/inventory/payables?tab=payments&view=schedule', null, null),
  ('balances', '/inventory/payables?tab=balances', null, null),
  ('aging', '/inventory/payables?tab=balances&view=aging', null, null),
  ('bill-new', '/inventory/payables', null, 'payables-new-bill'),
  ('statement', '$_supplier?tab=statement', null, null),
  ('counts', '/inventory/counts', SeedIds.zamalek, null),
  ('count', '/inventory/counts', SeedIds.newCairo, null),
  ('waste', '/inventory/waste', SeedIds.zamalek, null),
  ('waste-new', '/inventory/waste', SeedIds.zamalek, 'waste-record'),
  ('transfers', '/inventory/transfers', SeedIds.zamalek, null),
  ('transfers-diff', '/inventory/transfers?tab=differences', null, null),
];

void main() {
  for (final (size, locale) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    group('${size.name} $locale', () {
      for (final (name, path, branch, press) in _pages) {
        testWidgets(name, (tester) async {
          final h = await DashHarness.pump(
            tester,
            areas: [payablesArea],
            path: path,
            size: size,
            locale: locale,
            prefs: {
              if (branch != null)
                ScopePrefKeys.branch: jsonEncode({
                  'org': SeedIds.sabahOrg,
                  'branch': branch,
                }),
            },
          );
          expect(find.byType(ErrorWidget), findsNothing);
          if (press != null) await h.tap(find.byKey(ValueKey(press)));
          await h.shot('pages/$name');
        });
      }
    });
  }
}
