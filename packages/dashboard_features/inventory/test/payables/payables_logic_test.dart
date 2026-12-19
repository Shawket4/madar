// Payables' pure rules: the payment preview (oldest due first, the rest on
// account), the match sentences for the BL-124 example, the statement's
// totals and formula, the schedule's selected cash, bp <-> percent, and the
// branch manager's "Record payment".
import 'package:dashboard_api/dashboard_api.dart'
    show
        BillControl,
        MatchWarningPriceOff,
        PaymentMethod,
        PriceAgainst;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/src/payables/payables_logic.dart';
import 'package:flutter_test/flutter_test.dart';

OpenLine _line(String id, String ref, String due, int residual) => OpenLine(
  installmentId: id,
  docId: 'd-$ref',
  ref: ref,
  dueDate: due,
  residual: residual,
);

Translator _en() => Translator(
  Strings({
    'en': {
      'payables.match.priceAboveOrder':
          'Price {{pct}} above the order. Your tolerance is {{tol}}. '
          'Price difference: {{amount}}.',
      'payables.statement.formula':
          'Closing balance = opening + credits − debits: {{opening}} + '
          '{{credit}} − {{debit}} = {{closing}}.',
    },
  }),
  'en',
);

void main() {
  const f = DashFormat();

  group('payment preview', () {
    final open = [
      _line('i2', 'BL-124', '2027-01-01', 2156000),
      _line('i1', 'BL-118', '2026-12-18', 1500000),
    ];

    test('oldest due first, each takes min(open, what is left)', () {
      final p = autoAllocate(open, 1000000);
      expect([for (final r in p.rows) r.line.ref], ['BL-118', 'BL-124']);
      expect([for (final r in p.rows) r.amount], [1000000, 0]);
      expect([for (final r in p.rows) r.after], [500000, 2156000]);
      expect(p.onAccount, 0);
    });

    test('more than everything open leaves the rest on account', () {
      final p = autoAllocate(open, 4000000);
      expect([for (final r in p.rows) r.amount], [1500000, 2156000]);
      expect(p.onAccount, 344000);
    });

    test('edits override, never above what is open, and flag over', () {
      final auto = autoAllocate(open, 1000000);
      final e = withEdits(auto, 1000000, {'i1': 99999999, 'i2': 100});
      expect([for (final r in e.rows) r.amount], [1500000, 100]);
      expect(e.over, isTrue);
      final ok = withEdits(auto, 1000000, {'i1': 400000});
      expect(ok.onAccount, 600000);
      expect(ok.over, isFalse);
    });

    test('only lines with something set against them go to the server', () {
      final p = autoAllocate(open, 1000000);
      final pay = allocationsPayload(p.rows);
      expect(pay.length, 1);
      expect(pay.single.installmentId, 'i1');
      expect(pay.single.amount, 1000000);
    });
  });

  group('branch manager', () {
    test('without payments.post a bank payment is only recorded', () {
      expect(
        paymentActionKey(canPost: false, method: PaymentMethod.bankTransfer),
        'payables.action.recordPayment',
      );
      expect(
        paymentActionKey(canPost: true, method: PaymentMethod.bankTransfer),
        'payables.action.postPayment',
      );
    });

    test('cash from a till posts at once for anyone', () {
      expect(
        paymentPostsAtOnce(canPost: false, method: PaymentMethod.tillCash),
        isTrue,
      );
    });
  });

  group('match sentences (BL-124: 14 sacks at 1,540 against 1,500)', () {
    // 21,560 against 21,000 = 2.67%: 2.7% to one decimal.
    final w = MatchWarningPriceOff(
      against: PriceAgainst.order,
      diffBp: 267,
      toleranceBp: 200,
      amount: 56000,
    );

    test('the price sentence', () {
      final s = warningSentence(f, w, control: BillControl.received)!;
      expect(s.key, 'payables.match.priceAboveOrder');
      expect(s.warn, isTrue);
      expect(s.args, {'pct': '2.7%', 'tol': '2%', 'amount': 'EGP 560.00'});
      expect(
        s.text(_en()),
        'Price 2.7% above the order. Your tolerance is 2%. '
        'Price difference: EGP 560.00.',
      );
    });

    test('below the receipt picks the other words', () {
      final below = MatchWarningPriceOff(
        against: PriceAgainst.receipt,
        diffBp: -150,
        toleranceBp: 100,
        amount: -300,
      );
      expect(
        warningSentence(f, below, control: BillControl.received)!.key,
        'payables.match.priceBelowReceipt',
      );
    });
  });

  group('statement', () {
    final totals = statementTotals(
      openingBalance: 0,
      totalDebit: 1956000,
      totalCredit: 4056000,
      closingBalance: 2100000,
    );

    test('closing = opening + credits - debits', () {
      expect(totals.consistent, isTrue);
      expect(
        statementTotals(
          openingBalance: 0,
          totalDebit: 1,
          totalCredit: 5,
          closingBalance: 9,
        ).consistent,
        isFalse,
      );
    });

    test('the formula sentence shows the figures without currency', () {
      expect(formulaArgs(f, totals), {
        'opening': '0.00',
        'credit': '40,560.00',
        'debit': '19,560.00',
        'closing': '21,000.00',
      });
      expect(
        _en().call('payables.statement.formula', args: formulaArgs(f, totals)),
        'Closing balance = opening + credits − debits: 0.00 + 40,560.00 − '
        '19,560.00 = 21,000.00.',
      );
    });
  });

  group('schedule', () {
    test('selected cash = open less already scheduled, ticked only', () {
      final lines = [
        (installmentId: 'a', residual: 500000, scheduled: 0),
        (installmentId: 'b', residual: 2100000, scheduled: 0),
        (installmentId: 'c', residual: 600000, scheduled: 100000),
        (installmentId: 'd', residual: 750000, scheduled: 750000),
      ];
      expect(selectedCash(lines, {'a', 'b', 'c'}), 3100000);
      expect(selectedCash(lines, {'d'}), 0);
      expect(selectedCash(lines, {}), 0);
    });
  });

  group('basis points', () {
    test('percent text <-> bp', () {
      expect(percentTextToBp('2.5'), 250);
      expect(percentTextToBp('2'), 200);
      expect(percentTextToBp('0.07'), 7);
      expect(percentTextToBp('100'), 10000);
      expect(percentTextToBp('100.01'), isNull);
      expect(percentTextToBp('abc'), isNull);
      expect(bpToPercentText(250), '2.5');
      expect(bpToPercentText(200), '2');
      expect(bpToPercentText(7), '0.07');
      expect(bpToPercentText(0), '0');
      expect(fmtBp(f, 267, digits: 1), '2.7%');
    });

    test('posting needs an approver only when it is blocked', () {
      expect(
        postMode(blocksPosting: false, canApprove: false),
        PostMode.post,
      );
      expect(postMode(blocksPosting: true, canApprove: true), PostMode.approve);
      expect(
        postMode(blocksPosting: true, canApprove: false),
        PostMode.blocked,
      );
    });
  });

  test('dates', () {
    expect(daysBetween('2026-12-17', '2027-01-01'), 15);
    expect(addDays('2026-12-30', 3), '2027-01-02');
    expect(ymd(parseYmd('2026-02-03')), '2026-02-03');
  });
}
