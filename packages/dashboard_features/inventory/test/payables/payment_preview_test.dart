// The New payment dialog's preview, untouched (walk 7b): after the amount is
// typed, the rows' own fields SHOW the oldest-first plan (BL-1, due first,
// gets the 1,000.00), not zeros under the "oldest due bill first" hint.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/src/payables/payables_logic.dart';
import 'package:dashboard_inventory/src/payables/payment_dialog.dart'
    show OpenBillsTable;
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _words = {
  'payables.col.bill': 'Bill',
  'payables.col.due': 'Due',
  'payables.col.open': 'Open',
  'payables.col.setAgainst': 'Set against',
  'payables.col.openAfter': 'Open after',
  'payables.pay.nothingOnAccount': 'Nothing is left on account.',
  'payables.pay.leftOnAccount': '{{amount}} stays on account.',
  'payables.pay.overAmount': 'Over.',
  'payables.pay.derivedStatus': 'Worked out.',
};

void main() {
  testWidgets('an untouched preview shows BL-1 = the amount in its field', (
    tester,
  ) async {
    const lines = [
      OpenLine(
        installmentId: 'i2',
        docId: 'd2',
        ref: 'BL-2',
        dueDate: '2026-10-10',
        residual: 150000,
      ),
      OpenLine(
        installmentId: 'i1',
        docId: 'd1',
        ref: 'BL-1',
        dueDate: '2026-08-21',
        residual: 100000,
      ),
    ];
    final prev = withEdits(autoAllocate(lines, 100000), 100000, const {});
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
            child: Consumer(
              builder: (context, ref, _) => OpenBillsTable(
                rows: prev.rows,
                onAccount: prev.onAccount,
                over: prev.over,
                loading: false,
                f: const DashFormat(),
                t: Translator(Strings({'en': _words}), 'en'),
                onEdit: (_, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    String fieldText(String id) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(ValueKey('pay-set-$id')),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    expect(fieldText('i1'), contains('1,000'));
    expect(fieldText('i2'), anyOf('0.00', '0', ''));
  });
}
