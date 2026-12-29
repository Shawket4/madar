/// The arithmetic behind the Pay-outs page (`/reports/payouts`), over the
/// server's aggregate (`PayoutsReport`) and its rows (`PayoutRow`). The page
/// is the web's (`src/features/reports/payouts/lib.ts`), figure for figure:
///
/// - [payoutTypeLines]: one line per type, the five and Unspecified always
///   (a zero is a fact), then any word a newer server sent, each with the
///   previous period's amount;
/// - [payoutChangeOf]: the change from the previous period as the tiles say
///   it (none, new, the same, up or down by a ratio); [payoutChange] the
///   ratio alone, for the export;
/// - [payoutTrend]: the trend pivoted to period × type, every period of the
///   range present (a day without pay-outs is a zero, not a gap) up to
///   [maxPayoutPeriods];
/// - [payoutSplit]: by branch or by who recorded it, largest first;
/// - [payoutCashFlowLines]: where the drawers' cash went, a line per cost
///   type, so the lines add up to what was left;
/// - [payoutStockItems]: stock purchases by item, all-corrected items left
///   out;
/// - [filterPayoutRows]: the list's filters (the export applies them to
///   every row it walks).
///
/// The server already nets corrections into what they correct and leaves
/// corrected pay-outs out of every total; nothing here re-adds them.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PayoutItemTotal, PayoutRow, PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:design_system/design_system.dart' show searchFinds;

/// The trend's period sizes (`granularity`).
const List<String> payoutGranularities = ['day', 'week', 'month'];

/// The period size a range opens with, on both dashboards: Daily up to 32
/// days of range, Weekly up to 186, Monthly past that (a year of days is too
/// many bars to read).
String defaultPayoutGranularity(String fromIso, String toIso) {
  final from = DateTime.tryParse(fromIso);
  final to = DateTime.tryParse(toIso);
  if (from == null || to == null) return 'day';
  final days = to.difference(from).inHours / 24;
  if (days <= 32) return 'day';
  if (days <= 186) return 'week';
  return 'month';
}

/// One type's figures for the period.
class PayoutTypeLine {
  const PayoutTypeLine({
    required this.type,
    required this.amount,
    required this.count,
    this.previous,
  });

  /// Null = Unspecified.
  final String? type;

  /// Piastres, positive, net of corrections.
  final int amount;

  /// Pay-outs not corrected.
  final int count;

  /// The previous period's amount; null when there is no previous period.
  final int? previous;
}

/// Whether [r] carries a previous period to compare with (the page always
/// sends both ends, so the server always answers one).
bool hasPreviousPeriod(PayoutsReport r) =>
    r.previousFrom != null || r.previousTotals.isNotEmpty;

/// The five types and Unspecified, always, then any word a newer server
/// sent; each with its total and the previous period's.
List<PayoutTypeLine> payoutTypeLines(PayoutsReport r) {
  final cur = {for (final x in r.totals) x.payoutType: x};
  final prev = {for (final x in r.previousTotals) x.payoutType: x};
  final withPrev = hasPreviousPeriod(r);
  final types = orderPayoutTypes([
    ...payoutTypes,
    null,
    ...cur.keys,
    ...prev.keys,
  ]);
  return [
    for (final ty in types)
      PayoutTypeLine(
        type: ty,
        amount: cur[ty]?.amount ?? 0,
        count: cur[ty]?.count ?? 0,
        previous: withPrev ? (prev[ty]?.amount ?? 0) : null,
      ),
  ];
}

/// Every pay-out of the period (piastres), net of corrections.
int payoutTotal(PayoutsReport r) =>
    r.totals.fold<int>(0, (s, x) => s + x.amount);

/// Pay-outs of the period, corrected ones left out.
int payoutCount(PayoutsReport r) =>
    r.totals.fold<int>(0, (s, x) => s + x.count);

/// The previous period's total; null without one.
int? payoutPreviousTotal(PayoutsReport r) => hasPreviousPeriod(r)
    ? r.previousTotals.fold<int>(0, (s, x) => s + x.amount)
    : null;

/// The change as a ratio (0.25 = +25%); null without a previous period or
/// when it had nothing (a rise from zero has no percentage).
double? payoutChange(int current, int? previous) =>
    previous == null || previous == 0 ? null : (current - previous) / previous;

/// How a tile words its change (the web's `changeOf`).
enum PayoutChangeKind {
  /// No line: no previous period, or nothing in either.
  none,

  /// "None in the previous period": nothing then, something now.
  fresh,

  /// "Same as the previous period".
  same,

  /// "12.5% more than the previous period".
  up,

  /// "12.5% less than the previous period".
  down,
}

/// A tile's change from the previous period: its kind and, up or down, the
/// size as a positive ratio.
typedef PayoutChangeLine = ({PayoutChangeKind kind, double ratio});

/// [current] against [previous] (null = no previous period).
PayoutChangeLine payoutChangeOf(int current, int? previous) {
  if (previous == null || (current == 0 && previous == 0)) {
    return (kind: PayoutChangeKind.none, ratio: 0);
  }
  if (previous == 0) return (kind: PayoutChangeKind.fresh, ratio: 0);
  if (current == previous) return (kind: PayoutChangeKind.same, ratio: 0);
  final ratio = (current - previous) / previous;
  return (
    kind: ratio > 0 ? PayoutChangeKind.up : PayoutChangeKind.down,
    ratio: ratio.abs(),
  );
}

// ── The trend ───────────────────────────────────────────────────────────

final RegExp _ymd = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _date(String ymd) {
  final m = _ymd.firstMatch(ymd);
  if (m == null) return null;
  return DateTime.utc(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
  );
}

String _ymdOf(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The first day of [d]'s period: itself, its week's Saturday (the
/// server's `tz::week_start_sql`), or the 1st of its month.
DateTime payoutPeriodStart(DateTime d, String granularity) =>
    switch (granularity) {
      'week' => d.subtract(Duration(days: (d.weekday - DateTime.saturday) % 7)),
      'month' => DateTime.utc(d.year, d.month),
      _ => d,
    };

DateTime _next(DateTime d, String granularity) => switch (granularity) {
  'week' => d.add(const Duration(days: 7)),
  'month' => DateTime.utc(d.year, d.month + 1),
  _ => d.add(const Duration(days: 1)),
};

/// More periods than this and only the ones with pay-outs are drawn (an
/// "all time" range by day would be thousands of empty bars). The web's
/// `MAX_FILLED`.
const int maxPayoutPeriods = 1000;

/// Every period start from [fromDate] to [toDate] (`YYYY-MM-DD`, both
/// inclusive) at [granularity], plus any period [seen] names outside them (a
/// branch in another zone), oldest first.
List<String> payoutPeriods(
  String fromDate,
  String toDate,
  String granularity,
  Iterable<String> seen,
) {
  final out = <String>{...seen};
  final from = _date(fromDate);
  final to = _date(toDate);
  if (from != null && to != null && !to.isBefore(from)) {
    final all = <String>[];
    for (
      var d = payoutPeriodStart(from, granularity);
      !d.isAfter(to) && all.length <= maxPayoutPeriods;
      d = _next(d, granularity)
    ) {
      all.add(_ymdOf(d));
    }
    if (all.length <= maxPayoutPeriods) out.addAll(all);
  }
  return out.toList()..sort();
}

/// The trend as the chart draws it: one value per period for each type.
class PayoutTrend {
  const PayoutTrend({
    required this.periods,
    required this.types,
    required this.amounts,
  });

  /// Period starts (`YYYY-MM-DD`), oldest first.
  final List<String> periods;

  /// The types with any pay-out in the trend, in the page's order.
  final List<String?> types;

  /// Per type, one amount (piastres) per period.
  final Map<String?, List<int>> amounts;

  bool get isEmpty => types.isEmpty;
}

/// [r]'s trend over [fromDate]…[toDate] (the scope's days in the active
/// zone).
PayoutTrend payoutTrend(
  PayoutsReport r, {
  required String fromDate,
  required String toDate,
}) {
  final periods = payoutPeriods(fromDate, toDate, r.granularity, [
    for (final p in r.trend) p.periodStart,
  ]);
  final at = {for (final (i, p) in periods.indexed) p: i};
  final types = orderPayoutTypes([
    for (final p in r.trend)
      if (p.amount != 0) p.payoutType,
  ]);
  final amounts = {
    for (final ty in types) ty: List<int>.filled(periods.length, 0),
  };
  for (final p in r.trend) {
    final row = amounts[p.payoutType];
    final i = at[p.periodStart];
    if (row != null && i != null) row[i] += p.amount;
  }
  return PayoutTrend(periods: periods, types: types, amounts: amounts);
}

// ── By branch, by teller ──────────────────────────────────────────────

/// One branch's (or teller's) pay-outs.
class PayoutSplitRow {
  PayoutSplitRow(this.key, this.name);

  final String key;
  final String name;

  /// Per type (null = Unspecified), piastres.
  final Map<String?, int> byType = {};
  int count = 0;

  int get total => byType.values.fold<int>(0, (s, v) => s + v);
}

/// Rows of `(key, name, type, amount, count)` gathered per key, largest
/// total first, then by name.
List<PayoutSplitRow> payoutSplit(
  Iterable<({String key, String name, String? type, int amount, int count})>
  lines,
) {
  final rows = <String, PayoutSplitRow>{};
  for (final l in lines) {
    final row = rows[l.key] ??= PayoutSplitRow(l.key, l.name);
    row.byType[l.type] = (row.byType[l.type] ?? 0) + l.amount;
    row.count += l.count;
  }
  return rows.values.toList()..sort((a, b) {
    final d = b.total.compareTo(a.total);
    return d != 0 ? d : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// [r] by branch.
List<PayoutSplitRow> payoutByBranch(PayoutsReport r) => payoutSplit([
  for (final b in r.byBranch)
    (
      key: b.branchId,
      name: b.branchName,
      type: b.payoutType,
      amount: b.amount,
      count: b.count,
    ),
]);

/// [r] by who recorded the pay-out.
List<PayoutSplitRow> payoutByTeller(PayoutsReport r) => payoutSplit([
  for (final b in r.byTeller)
    (
      key: b.tellerId,
      name: b.tellerName,
      type: b.payoutType,
      amount: b.amount,
      count: b.count,
    ),
]);

/// The types any of [rows] paid out, in the page's order (a column each).
List<String?> payoutSplitTypes(List<PayoutSplitRow> rows) => orderPayoutTypes([
  for (final r in rows)
    for (final e in r.byType.entries)
      if (e.value != 0) e.key,
]);

// ── Where the cash went ───────────────────────────────────────────────

/// The types that are a cost on the cash flow, a line each (the web's
/// `COST_KEYS`): owner withdrawals and bank deposits left the tills but are
/// not costs, and have their own lines.
const List<String?> payoutCostTypes = [
  'expense',
  'stock_purchase',
  'staff_payment',
  null,
];

/// The cash flow's lines (the web's `cashFlowLines`): a line per cost type
/// (the four always, then any word a newer server sent with an amount, by
/// name), owner withdrawals and bank deposits, from the totals by type.
({List<({String? type, int amount})> costs, int owner, int bank})
payoutCashFlowLines(PayoutsReport r) {
  final by = <String?, int>{};
  for (final x in r.totals) {
    by[x.payoutType] = (by[x.payoutType] ?? 0) + x.amount;
  }
  final newer = [
    for (final e in by.entries)
      if (e.key != null && !payoutTypes.contains(e.key) && e.value != 0) e.key!,
  ]..sort();
  return (
    costs: [
      for (final ty in [...payoutCostTypes, ...newer])
        (type: ty, amount: by[ty] ?? 0),
    ],
    owner: by['owner_withdrawal'] ?? 0,
    bank: by['bank_deposit'] ?? 0,
  );
}

// ── Stock purchases by item ───────────────────────────────────────────

/// The items the period's stock purchases named, largest first, each with
/// its share; an item whose purchases were all corrected (nothing paid,
/// none counted) is left out.
List<PayoutItemTotal> payoutStockItems(PayoutsReport r) => [
  for (final i in r.stockItems)
    if (i.amount != 0 || i.count > 0) i,
]..sort((a, b) => b.amount.compareTo(a.amount));

// ── The list ──────────────────────────────────────────────────────────

/// The item filter's value for a stock purchase that names no item: the web's
/// word, as an empty one is no filter at all in the page's address.
const String payoutNoItem = 'none';

/// [rows] under the list's filters: [type] (a type, [payoutUnspecified], or
/// null for every type), [teller] (who recorded it), [item] (an item id,
/// [payoutNoItem] for stock purchases naming none) and [query] (in the
/// note, any case).
List<PayoutRow> filterPayoutRows(
  List<PayoutRow> rows, {
  String? type,
  String? teller,
  String? item,
  String query = '',
}) {
  return [
    for (final r in rows)
      if ((type == null || payoutTypeKey(r.payoutType) == type) &&
          (teller == null || r.tellerId == teller) &&
          (item == null ||
              (item == payoutNoItem
                  ? r.payoutType == payoutStockPurchase &&
                        r.payoutItemId == null
                  : r.payoutItemId == item)) &&
          searchFinds(query, [r.note]))
        r,
  ];
}

/// The tellers [rows] name, by name: the teller filter's options.
List<({String id, String name})> payoutTellers(List<PayoutRow> rows) {
  final byId = <String, String>{};
  for (final r in rows) {
    byId.putIfAbsent(r.tellerId, () => r.tellerName);
  }
  return [for (final e in byId.entries) (id: e.key, name: e.value)]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The items [rows] name, by name, and whether any stock purchase names
/// none: the item filter's options.
({List<({String id, String name})> items, bool unnamed}) payoutItems(
  List<PayoutRow> rows,
) {
  final byId = <String, String>{};
  var unnamed = false;
  for (final r in rows) {
    final id = r.payoutItemId;
    if (id != null) {
      byId.putIfAbsent(id, () => r.payoutItemName ?? id);
    } else if (r.payoutType == payoutStockPurchase) {
      unnamed = true;
    }
  }
  return (
    items: [for (final e in byId.entries) (id: e.key, name: e.value)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    unnamed: unnamed,
  );
}
