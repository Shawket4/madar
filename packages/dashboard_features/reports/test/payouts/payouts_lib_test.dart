// The Pay-outs page's arithmetic: period sizes, periods from Saturday, the
// type order with Unspecified last, the change from the previous period,
// the cash flow split and the list's filters.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/payouts/payouts_lib.dart';
import 'package:dashboard_reports/src/payouts/payouts_list.dart';
import 'package:flutter_test/flutter_test.dart';

PayoutRow _row(
  String id, {
  String? type,
  String? item,
  String teller = 't1',
  String note = '',
  int amount = 100,
  String? act,
  String? method,
  bool corrected = false,
}) => PayoutRow(
  actId: act,
  method: method,
  isCash: method == null,
  canFixAmount: true,
  canFixLabels: true,
  amount: amount,
  branchCode: 'ZAM',
  branchId: 'b1',
  branchName: 'Zamalek',
  businessDate: '2026-10-01',
  corrected: corrected,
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
  test('Fix on any part of a split pay-out is the whole of it, its amount and '
      'cancelling left to a till', () {
    final rows = [
      _row('cash', amount: 3000, act: 'a'),
      _row('card', amount: 2000, act: 'a', method: 'card'),
      _row('was', amount: 900, act: 'a', method: 'card', corrected: true),
      _row('other', amount: 700),
    ];
    for (final r in rows.take(2)) {
      final p = payoutToFix(r, rows);
      expect((p.actId, p.amount), ('a', 5000));
      expect(p.parts, [
        (method: 'cash', amount: 3000),
        (method: 'card', amount: 2000),
      ]);
      expect((p.canFixAmount, p.canFixLabels), (false, true));
    }
    final alone = payoutToFix(rows.last, rows);
    expect((alone.actId, alone.amount, alone.canFixAmount), (null, 700, true));
  });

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
    // The edges (both dashboards): up to 32 days Daily, up to 186 Weekly.
    String size(int days) => defaultPayoutGranularity(
      '2026-01-01T00:00:00.000Z',
      DateTime.utc(2026)
          .add(Duration(days: days))
          .subtract(const Duration(milliseconds: 1))
          .toIso8601String(),
    );
    expect(size(32), 'day');
    expect(size(33), 'week');
    expect(size(186), 'week');
    expect(size(187), 'month');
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
    // Up to 1,000 periods are filled (the web's MAX_FILLED): 500 days by day
    // are 500 bars, empty ones included; 1,001 are not filled.
    expect(
      payoutPeriods('2025-01-01', '2026-05-15', 'day', const []),
      hasLength(500),
    );
    expect(maxPayoutPeriods, 1000);
    expect(
      payoutPeriods('2024-01-01', '2026-09-27', 'day', const ['2026-01-01']),
      ['2026-01-01'],
    );
  });

  test('types in the page\'s order: the five, Unspecified, then a newer '
      'word (the web\'s PAYOUT_TYPE_KEYS, then the raw word)', () {
    expect(orderPayoutTypes([null, 'bank_deposit', 'tips', 'expense']), [
      'expense',
      'bank_deposit',
      null,
      'tips',
    ]);
  });

  test('the change: a ratio, none without a previous period or from zero', () {
    expect(payoutChange(150, 100), 0.5);
    expect(payoutChange(50, 100), -0.5);
    expect(payoutChange(50, 0), isNull);
    expect(payoutChange(50, null), isNull);
  });

  test('the tile\'s change line: none without a previous period or with '
      'nothing in either, new from nothing, the same, up or down', () {
    expect(payoutChangeOf(100, null).kind, PayoutChangeKind.none);
    expect(payoutChangeOf(0, 0).kind, PayoutChangeKind.none);
    expect(payoutChangeOf(100, 0).kind, PayoutChangeKind.fresh);
    expect(payoutChangeOf(100, 100).kind, PayoutChangeKind.same);
    expect(payoutChangeOf(150, 100), (kind: PayoutChangeKind.up, ratio: 0.5));
    expect(payoutChangeOf(0, 100), (kind: PayoutChangeKind.down, ratio: 1.0));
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
    final out = payoutCashFlowLines(r);
    expect(out.owner, 5000);
    expect(out.bank, 2000);
    // A line per cost type, the four always, then the newer word.
    expect(out.costs, [
      (type: 'expense', amount: 1000),
      (type: 'stock_purchase', amount: 0),
      (type: 'staff_payment', amount: 0),
      (type: null, amount: 300),
      (type: 'tips', amount: 200),
    ]);
    // Every type is a line, the five and Unspecified always.
    expect(
      [for (final l in payoutTypeLines(r)) l.type],
      [
        'expense',
        'stock_purchase',
        'owner_withdrawal',
        'staff_payment',
        'bank_deposit',
        null,
        'tips',
      ],
    );
    expect(payoutTypeLines(r).first.previous, isNull);
    // A word only the previous period used still gets its line.
    final prevOnly = PayoutsReport.fromJson({
      ...r.toJson(),
      'totals': <Object?>[],
      'previous_from': '2026-09-01T00:00:00Z',
      'previous_totals': [
        {'payout_type': 'tips', 'amount': 700, 'count': 1},
      ],
    });
    final tips = payoutTypeLines(prevOnly).last;
    expect((tips.type, tips.amount, tips.previous), ('tips', 0, 700));
  });

  test('stock items: largest first; an item whose purchases were all '
      'corrected is left out', () {
    final r = PayoutsReport.fromJson({
      'granularity': 'day',
      'totals': <Object?>[],
      'previous_totals': <Object?>[],
      'trend': <Object?>[],
      'by_branch': <Object?>[],
      'by_teller': <Object?>[],
      'stock_items': [
        {'item_id': 'a', 'item_name': 'Milk', 'amount': 500, 'count': 1},
        {'item_id': 'b', 'item_name': 'Gone', 'amount': 0, 'count': 0},
        {'item_id': null, 'item_name': null, 'amount': 900, 'count': 2},
      ],
      'cash_flow': {
        'tills': 1,
        'net_cash_payment': 0,
        'pay_ins': 0,
        'pay_outs': 0,
        'safe_drops': 0,
        'cash_adjustments': 0,
        'left_in_drawers': 0,
      },
    });
    expect([for (final i in payoutStockItems(r)) i.itemId], [null, 'a']);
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
