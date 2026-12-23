// The three-way match panel on the BL-124 example (Delta Mills, flour, 14
// sacks): 1,500.00 ordered and received, 1,540.00 billed, so 21,560.00
// against 21,000.00: price 2.7% above the order, tolerance 2%, difference
// 560.00; quantity matches; invoice 5610 not used before.
import 'package:dashboard_api/dashboard_api.dart'
    show
        BillControl,
        DocMatch,
        DocMatchLine,
        MatchWarningPriceOff,
        PriceAgainst;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/src/payables/bill_sheet.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _words = {
  'payables.match.title': 'Three-way match',
  'payables.match.ordered': 'Ordered',
  'payables.match.received': 'Received',
  'payables.match.billed': 'Billed',
  'payables.match.quantity': 'Quantity',
  'payables.match.pricePer': 'Price per {{unit}}',
  'payables.match.lineTotal': 'Line total',
  'payables.match.priceAboveOrder':
      'Price {{pct}} above the order. Your tolerance is {{tol}}. '
      'Price difference: {{amount}}.',
  'payables.match.qtyOk':
      'Quantity matches. {{ordered}} ordered, {{received}} received, '
      '{{billed}} billed.',
  'payables.match.numberUnused':
      'Invoice {{number}} not used before for {{supplier}}.',
  'payables.match.advisory': 'Warnings never block.',
  'payables.match.noPoLines': 'No purchase order lines.',
};

DocMatch _match() => DocMatch(
  docId: 'doc',
  billControl: BillControl.received,
  toleranceBp: 200,
  matchBlocks: false,
  blocksPosting: false,
  canApprove: true,
  warnings: const [],
  lines: [
    DocMatchLine(
      docLineId: 'l1',
      purchaseOrderId: 'po',
      purchaseOrderLineId: 'pol',
      itemName: 'Flour',
      purchaseUnit: 'sack',
      orderedQty: 14,
      receivedQty: 14,
      returnedQty: 0,
      billedQty: 14,
      toBillQty: 0,
      poUnitPrice: 150000,
      receiptUnitPrice: 150000,
      billUnitPrice: 154000,
      poLineTotal: 2100000,
      receiptLineTotal: 2100000,
      billLineTotal: 2156000,
      warnings: [
        MatchWarningPriceOff(
          against: PriceAgainst.order,
          diffBp: 267,
          toleranceBp: 200,
          amount: 56000,
        ),
      ],
    ),
  ],
);

void main() {
  testWidgets('BL-124: the columns, the figures and the sentences', (
    tester,
  ) async {
    await pumpDashApp(
      tester,
      ProviderScope(
        overrides: [
          formatProvider.overrideWithValue(const DashFormat()),
          tProvider.overrideWithValue(
            Translator(Strings({'en': _words}), 'en'),
          ),
        ],
        child: Scaffold(
          body: SingleChildScrollView(
            child: MatchPanel(
              match: _match(),
              supplierName: 'Delta Mills',
              supplierNumber: '5610',
            ),
          ),
        ),
      ),
    );
    for (final w in [
      'ORDERED',
      'RECEIVED',
      'BILLED',
      'Quantity',
      'Line total',
    ]) {
      expect(find.text(w), findsOneWidget, reason: w);
    }
    expect(find.text('Price per sack'), findsOneWidget);
    expect(find.text('EGP 21,560.00'), findsOneWidget);
    expect(find.text('EGP 21,000.00'), findsNWidgets(2));
    expect(
      find.text(
        'Price 2.7% above the order. Your tolerance is 2%. '
        'Price difference: EGP 560.00.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Quantity matches. 14 ordered, 14 received, 14 billed.'),
      findsOneWidget,
    );
    expect(
      find.text('Invoice 5610 not used before for Delta Mills.'),
      findsOneWidget,
    );
  });
}
