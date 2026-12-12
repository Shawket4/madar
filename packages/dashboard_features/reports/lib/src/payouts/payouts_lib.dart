/// The arithmetic behind the Pay-outs page (`/reports/payouts`), over the
/// server's aggregate (`PayoutsReport`) and its rows (`PayoutRow`):
///
/// - [payoutTypeLines]: one line per type, the five and Unspecified always
///   (a zero is a fact), each with the previous period's amount;
/// - [payoutChange]: the change from the previous period, null when there
///   is nothing to compare with (a rise from nothing has no percentage);
/// - [payoutTrend]: the trend pivoted to period × type, every period of the
///   range present (a day without pay-outs is a zero, not a gap);
/// - [payoutSplit]: by branch or by teller, largest first;
/// - [payoutCashOut]: the cash flow's pay-outs split into costs, owner
///   withdrawals and bank deposits, so the lines add up to what was left;
/// - [filterPayoutRows]: the list's filters.
///
/// The server already nets corrections into what they correct and leaves
/// corrected pay-outs out of every total; nothing here re-adds them.
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow, PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';

/// The trend's period sizes (`granularity`).
const List<String> payoutGranularities = ['day', 'week', 'month'];

/// The period size a range opens with: days up to a month, weeks up to half
/// a year, months past that (a year of days is too many bars to read).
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
/// "all time" range by day would be thousands of empty bars).
const int maxPayoutPeriods = 400;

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

/// The cash flow's pay-outs in three: owner withdrawals and bank deposits
/// (money that left the business's tills but is not a cost) and costs —
/// expense, stock purchase, staff payment, Unspecified and any word a newer
/// server sent: everything else, so the lines always add up.
({int costs, int owner, int bank}) payoutCashOut(PayoutsReport r) {
  int of(String type) => r.totals
      .where((x) => x.payoutType == type)
      .fold<int>(0, (s, x) => s + x.amount);
  final owner = of('owner_withdrawal');
  final bank = of('bank_deposit');
  return (costs: r.cashFlow.payOuts - owner - bank, owner: owner, bank: bank);
}

// ── The list ──────────────────────────────────────────────────────────

/// The item filter's value for a stock purchase that names no item.
const String payoutNoItem = '';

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
  final q = query.trim().toLowerCase();
  return [
    for (final r in rows)
      if ((type == null || payoutTypeKey(r.payoutType) == type) &&
          (teller == null || r.tellerId == teller) &&
          (item == null ||
              (item == payoutNoItem
                  ? r.payoutType == payoutStockPurchase &&
                        r.payoutItemId == null
                  : r.payoutItemId == item)) &&
          (q.isEmpty || r.note.toLowerCase().contains(q)))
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
