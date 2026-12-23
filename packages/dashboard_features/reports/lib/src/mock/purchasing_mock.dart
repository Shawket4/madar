/// The purchasing reports' mock handlers
/// (`/purchasing/orgs/{org_id}/reports/*`, MadarRust `payables/reports.rs`):
/// a small fixed book, refused without the `payables` module, as the server
/// does.
library;

import 'package:dashboard_api/mock.dart';

const _nile = ('sup-nile', 'Nile Roastery');
const _delta = ('sup-delta', 'Delta Dairy Co.');

Map<String, Object?> _purchase(
  String month,
  (String, String) supplier,
  String item,
  String unit,
  double qty,
  double back,
  int unitCost,
) => {
  'month': month,
  'supplier_id': supplier.$1,
  'supplier_name': supplier.$2,
  'branch_id': SeedIds.zamalek,
  'branch_name': 'Zamalek',
  'org_ingredient_id': 'ing-$item',
  'item_name': item,
  'unit': unit,
  'qty_received': qty,
  'qty_returned': back,
  'qty_net': qty - back,
  'value_received': (qty * unitCost).round(),
  'value_returned': (back * unitCost).round(),
  'value_net': ((qty - back) * unitCost).round(),
};

void registerPurchasingReportMocks(MockServer server, MockDb db) {
  void report(String name, String cap, Object? Function() rows) => server.on(
    'GET',
    '/purchasing/orgs/{org_id}/reports/$name',
    (req) {
      final modules = (db['orgs'].find(req.orgId!)?['modules'] as List?) ?? [];
      if (!modules.contains('payables')) {
        req.fail(MockResponse.forbidden('Suppliers and payables is off.'));
      }
      req.requireCap(cap);
      return MockResponse.ok(rows());
    },
  );

  report(
    'by-supplier',
    'purchasing.orders.read',
    () => [
      _purchase('2026-09', _nile, 'Espresso beans', 'kg', 24, 2, 62000),
      _purchase('2026-09', _delta, 'Whole milk', 'l', 320, 0, 4200),
      _purchase('2026-08', _delta, 'Cream', 'l', 40, 4, 11000),
    ],
  );
  report(
    'performance',
    'purchasing.orders.read',
    () => [
      {
        'supplier_id': _nile.$1,
        'supplier_name': _nile.$2,
        'orders': 6,
        'on_time_bp': 8333,
        'fill_bp': 9800,
        'avg_lead_days': 2.5,
        'qty_on_time': 100,
        'qty_ordered': 120,
        'qty_received': 118,
      },
      {
        'supplier_id': _delta.$1,
        'supplier_name': _delta.$2,
        'orders': 14,
        'on_time_bp': null,
        'fill_bp': null,
        'avg_lead_days': null,
        'qty_on_time': 0,
        'qty_ordered': 0,
        'qty_received': 0,
      },
    ],
  );
  report(
    'open-pos',
    'purchasing.orders.read',
    () => [
      for (final (i, late) in [true, false].indexed)
        {
          'purchase_order_id': 'po-$i-0000000',
          'purchase_order_line_id': 'line-$i',
          'reference': i == 0 ? 'PO-1042' : null,
          'supplier_id': _nile.$1,
          'supplier_name': _nile.$2,
          'branch_id': SeedIds.maadi,
          'branch_name': 'Maadi',
          'item_name': 'Espresso beans',
          'purchase_unit': 'bag',
          'expected_at': i == 0 ? '2026-09-15' : null,
          'late': late,
          'ordered': 10,
          'received': 4,
          'returned': 0,
          'remaining': 6,
          'remaining_value': 372000,
          'status': 'partially_received',
        },
    ],
  );
  report(
    'ppv',
    'purchasing.bills.read',
    () => [
      {
        'doc_id': 'doc-1',
        'doc_date': '2026-09-12',
        'ref': 'BILL-310',
        'supplier_name': _nile.$2,
        'item_name': 'Espresso beans',
        'purchase_order_line_id': 'line-9',
        'purchase_unit': 'kg',
        'quantity': 20,
        'po_unit_price': 62000,
        'receipt_unit_price': null,
        'bill_unit_price': 63500.5,
        'variance': 30010,
      },
    ],
  );
  report(
    'match-exceptions',
    'purchasing.bills.read',
    () => {
      'warned_bills': [
        {
          'doc_id': 'doc-1',
          'doc_date': '2026-09-12',
          'ref': 'BILL-310',
          'status': 'posted',
          'supplier_name': _nile.$2,
          'warnings': [
            {
              'kind': 'price_off',
              'against': 'order',
              'diff_bp': 270,
              'tolerance_bp': 200,
              'amount': 30010,
              'against_unit_price': 62000,
              'billed_unit_price': 63500.5,
            },
          ],
        },
      ],
      'received_not_billed': [
        {
          'purchase_order_id': 'po-7',
          'purchase_order_line_id': 'line-7',
          'reference': 'PO-1038',
          'branch_name': 'Zamalek',
          'supplier_name': _delta.$2,
          'item_name': 'Whole milk',
          'purchase_unit': 'l',
          'qty_to_bill': 80,
          'value': 336000,
        },
      ],
      'billed_not_received': [
        {
          'doc_id': 'doc-4',
          'ref': 'BILL-322',
          'item_name': 'Cream',
          'purchase_order_id': 'po-8',
          'purchase_order_line_id': 'line-8',
          'billed_qty': 12,
          'received_qty': 10,
        },
      ],
    },
  );
  report(
    'input-vat',
    'purchasing.bills.read',
    () => [
      {
        'month': '2026-09',
        'branch_id': SeedIds.zamalek,
        'branch_name': 'Zamalek',
        'bills': 9,
        'subtotal': 4200000,
        'vat': 588000,
        'total': 4788000,
      },
      {
        'month': '2026-09',
        'branch_id': null,
        'branch_name': null,
        'bills': 2,
        'subtotal': 900000,
        'vat': 126000,
        'total': 1026000,
      },
    ],
  );
}
