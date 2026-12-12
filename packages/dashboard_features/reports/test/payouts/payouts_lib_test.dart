// The Pay-outs page's arithmetic: period sizes, periods from Saturday, the
// type order with Unspecified last, the change from the previous period,
// the cash flow split and the list's filters.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/payouts/payouts_lib.dart';
import 'package:flutter_test/flutter_test.dart';

PayoutRow _row(
  String id, {
  String? type,
  String? item,
  String teller = 't1',
  String note = '',
}) => PayoutRow(
  amount: 100,
  branchCode: 'ZAM',
  branchId: 'b1',
  branchName: 'Zamalek',
  businessDate: '2026-10-01',
  corrected: false,
  createdAt: DateTime.utc(2026, 10, 1, 8),
  expenseAdvance: false,
  id: id,
  note: note,
  payoutItemId: item,
  payoutItemName: item == null ? null : 'Item $item',
  payoutType: type,
  tellerId: teller,
  tellerName: 'Teller $teller',
  tillId: 'till',
);

void main() {
  test('the period size a range opens with', () {
    expect(
      defaultPayoutGranularity(
        '2026-09-08T21:00:00.000Z',
        '2026-10-08T20:59:59.999Z',
      ),
      'day',
    );
    expect(
      defaultPayoutGranularity(
        '2026-07-10T21:00:00.000Z',
        '2026-10-08T20:59:59.999Z',
      ),
      'week',
    );
    expect(
      defaultPayoutGranularity(
        '2025-10-08T21:00:00.000Z',
        '2026-10-08T20:59:59.999Z',
      ),
      'month',
    );
  });

  test('periods: every day; weeks from the Saturday on or before; months '
      'from the 1st; a period the server names outside is kept', () {
    expect(payoutPeriods('2026-10-01', '2026-10-03', 'day', const []), [
      '2026-10-01',
      '2026-10-02',
      '2026-10-03',
    ]);
    // 1 Oct 2026 is a Thursday: its week began on Saturday 26 Sept.
    expect(payoutPeriods('2026-10-01', '2026-10-14', 'week', const []), [
      '2026-09-26',
      '2026-10-03',
      '2026-10-10',
    ]);
    expect(payoutPeriods('2026-09-15', '2026-11-02', 'month', const []), [
      '2026-09-01',
      '2026-10-01',
      '2026-11-01',
    ]);
    expect(
      payoutPeriods('2026-10-01', '2026-10-02', 'day', const ['2026-09-30']),
      ['2026-09-30', '2026-10-01', '2026-10-02'],
    );
    // Too many to draw: only the ones with pay-outs.
    expect(
      payoutPeriods('2000-01-01', '2026-10-02', 'day', const ['2026-10-01']),
      ['2026-10-01'],
    );
  });

  test('types in the page\'s order, a newer word after the five, '
      'Unspecified last', () {
    expect(orderPayoutTypes([null, 'bank_deposit', 'tips', 'expense']), [
      'expense',
      'bank_deposit',
      'tips',
      null,
    ]);
  });

  test('the change: a ratio, none without a previous period or from zero', () {
    expect(payoutChange(150, 100), 0.5);
    expect(payoutChange(50, 100), -0.5);
    expect(payoutChange(50, 0), isNull);
    expect(payoutChange(50, null), isNull);
  });

  test('the cash flow\'s pay-outs: owner and bank apart, costs the rest', () {
    final r = PayoutsReport.fromJson({
      'granularity': 'day',
      'totals': [
        {'payout_type': 'expense', 'amount': 1000, 'count': 1},
        {'payout_type': 'owner_withdrawal', 'amount': 5000, 'count': 1},
        {'payout_type': 'bank_deposit', 'amount': 2000, 'count': 1},
        {'payout_type': null, 'amount': 300, 'count': 1},
        {'payout_type': 'tips', 'amount': 200, 'count': 1},
      ],
      'previous_totals': <Object?>[],
      'trend': <Object?>[],
      'by_branch': <Object?>[],
      'by_teller': <Object?>[],
      'stock_items': <Object?>[],
      'cash_flow': {
        'tills': 1,
        'net_cash_payment': 10000,
        'pay_ins': 0,
        'pay_outs': 8500,
        'safe_drops': 0,
        'cash_adjustments': 0,
        'left_in_drawers': 1500,
      },
    });
    final out = payoutCashOut(r);
    expect(out.owner, 5000);
    expect(out.bank, 2000);
    expect(out.costs, 1500);
    // Every type is a line, the five and Unspecified always.
    expect(
      [for (final l in payoutTypeLines(r)) l.type],
      [
        'expense',
        'stock_purchase',
        'owner_withdrawal',
        'staff_payment',
        'bank_deposit',
        'tips',
        null,
      ],
    );
    expect(payoutTypeLines(r).first.previous, isNull);
  });

  test('the list\'s filters', () {
    final rows = [
      _row('a', type: 'expense', note: 'Cleaning'),
      _row('b', type: 'stock_purchase', item: 'milk', teller: 't2'),
      _row('c', type: 'stock_purchase'),
      _row('d', note: 'old'),
    ];
    List<String> ids(List<PayoutRow> rs) => [for (final r in rs) r.id];
    expect(ids(filterPayoutRows(rows, type: payoutUnspecified)), ['d']);
    expect(ids(filterPayoutRows(rows, type: 'stock_purchase')), ['b', 'c']);
    expect(ids(filterPayoutRows(rows, item: payoutNoItem)), ['c']);
    expect(ids(filterPayoutRows(rows, item: 'milk')), ['b']);
    expect(ids(filterPayoutRows(rows, teller: 't2')), ['b']);
    expect(ids(filterPayoutRows(rows, query: 'CLEAN')), ['a']);
    final items = payoutItems(rows);
    expect(items.items.single.name, 'Item milk');
    expect(items.unnamed, isTrue);
  });
}
