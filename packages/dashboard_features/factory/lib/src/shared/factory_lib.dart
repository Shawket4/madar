/// The factory's pure rules and wording helpers: the quantity maths the
/// server pins (madar-shared `production` vectors), the scaling preview of a
/// recipe, the order grouping, the product kind and the posting summary.
///
/// Nothing here reads a provider: every function takes the rows it works on,
/// so the tests drive them directly.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashTone, dashParseNumber;

/// One English default, with the words' key: `t.f('factory.x.y', 'Words')`.
/// Every visible string passes through here so a table that lacks the key
/// still reads in English (the keys sync from the web at integration).
extension FactoryWords on Translator {
  String f(
    String key,
    String english, {
    Map<String, Object?>? args,
    num? count,
  }) => call(key, defaultValue: english, args: args, count: count);
}

/// A quantity in whole thousandths, as the server compares them
/// (`madar_inventory::milli`): half away from zero.
int milli(num q) => (q * 1000).round();

/// Whole thousandths back to a quantity.
double fromMilli(int m) => m / 1000;

/// Half away from zero of `a / b` in integers (`b > 0`).
int _divRound(int a, int b) {
  final n = a.abs();
  final q = (n * 2 + b) ~/ (2 * b);
  return a < 0 ? -q : q;
}

/// The server's scale rule: `bomQty * planned / bomOutput`, rounded only at
/// the leaf, to whole thousandths, half away from zero.
double scaleQty(double bomQty, double planned, double bomOutput) {
  final out = milli(bomOutput);
  if (out <= 0) return 0;
  return fromMilli(_divRound(milli(bomQty) * milli(planned), out));
}

/// The extra cost of an order: `extra * planned / bomOutput` in whole
/// piastres, half away from zero.
int scaleExtra(int extraPerBatch, double planned, double bomOutput) {
  final out = milli(bomOutput);
  if (out <= 0) return 0;
  return _divRound(extraPerBatch * milli(planned), out);
}

/// One recipe line scaled to an order, against what the factory holds.
typedef ScaledLine = ({
  String id,
  String name,
  String unit,
  double qty,
  double onHand,
  double short,
  double? unitCost,
  int? value,
});

/// The preview of a new order: the active recipe scaled to [planned] (rounded
/// at the leaf), each line against [onHand] (a missing id holds nothing).
/// A line is short by `max(0, qty - onHand)`, compared in whole thousandths.
List<ScaledLine> scaleBom(
  ProductionBom bom,
  double planned,
  Map<String, double> onHand,
) => [
  for (final l in bom.lines)
    () {
      final qty = scaleQty(l.quantity, planned, bom.outputQty);
      final have = onHand[l.orgIngredientId] ?? 0;
      final shortM = milli(qty) - milli(have);
      final cost = l.unitCost;
      return (
        id: l.orgIngredientId,
        name: l.name,
        unit: l.unit,
        qty: qty,
        onHand: have,
        short: shortM > 0 ? fromMilli(shortM) : 0.0,
        unitCost: cost,
        value: cost == null ? null : (qty * cost).round(),
      );
    }(),
];

/// The figures under a new order's table.
typedef PlannedCost = ({int? ingredients, int extra, int? total});

/// Σ ingredients (null when any has no cost), the extra scaled, and their sum.
PlannedCost plannedCost(
  List<ScaledLine> lines,
  int extraPerBatch,
  double planned,
  double bomOutput,
) {
  int? ingredients = 0;
  for (final l in lines) {
    final v = l.value;
    ingredients = (ingredients == null || v == null) ? null : ingredients + v;
  }
  final extra = scaleExtra(extraPerBatch, planned, bomOutput);
  return (
    ingredients: ingredients,
    extra: extra,
    total: ingredients == null ? null : ingredients + extra,
  );
}

/// The order status's tone.
DashTone statusTone(String status) => switch (status) {
  'in_progress' => DashTone.info,
  'done' => DashTone.success,
  'voided' => DashTone.danger,
  'cancelled' => DashTone.neutral,
  _ => DashTone.neutral,
};

/// `factory.status.<s>`, an unknown status raw.
String statusLabel(Translator t, String status) =>
    t.f('factory.status.$status', switch (status) {
      'draft' => 'Draft',
      'in_progress' => 'In progress',
      'done' => 'Done',
      'cancelled' => 'Cancelled',
      'voided' => 'Voided',
      _ => status,
    });

/// The open statuses (an order that can still change).
bool isOpen(String status) => status == 'draft' || status == 'in_progress';

/// The tabs of the orders list.
const List<String> orderTabs = ['draft', 'in_progress', 'done', 'all'];

/// What a tab shows: its own status, or everything for `all`.
List<ProductionOrder> ordersForTab(List<ProductionOrder> rows, String tab) =>
    tab == 'all'
    ? rows
    : [
        for (final o in rows)
          if (o.status.value == tab) o,
      ];

/// The groups of the list: today's, the earlier ones, and the rest (a later
/// due date). An open order with no due date is due today.
enum OrderGroup { dueToday, earlier, later }

/// [rows] split by due date against [today] (`YYYY-MM-DD`, the shop's
/// clock), each group in the server's order, empty groups left out.
List<({OrderGroup group, List<ProductionOrder> orders})> groupOrders(
  List<ProductionOrder> rows,
  String today,
) {
  final byGroup = {for (final g in OrderGroup.values) g: <ProductionOrder>[]};
  for (final o in rows) {
    final due = o.dueDate;
    final OrderGroup g;
    if (due == null) {
      g = isOpen(o.status.value) ? OrderGroup.dueToday : OrderGroup.earlier;
    } else {
      final c = due.compareTo(today);
      g = c == 0
          ? OrderGroup.dueToday
          : c < 0
          ? OrderGroup.earlier
          : OrderGroup.later;
    }
    byGroup[g]!.add(o);
  }
  return [
    for (final g in OrderGroup.values)
      if (byGroup[g]!.isNotEmpty) (group: g, orders: byGroup[g]!),
  ];
}

/// The counts of the tabs.
Map<String, int> tabCounts(List<ProductionOrder> rows) => {
  'draft': rows.where((o) => o.status.value == 'draft').length,
  'in_progress': rows.where((o) => o.status.value == 'in_progress').length,
  'done': rows.where((o) => o.status.value == 'done').length,
  'all': rows.length,
};

/// Finished or prep: a product is a prep item when another product's active
/// recipe uses it as a line.
Set<String> prepItemIds(List<ProductionBom> activeBoms) => {
  for (final b in activeBoms)
    for (final l in b.lines)
      if (l.isProducible) l.orgIngredientId,
};

/// `factory.kind.finished` / `prep`.
String kindLabel(Translator t, bool prep) => prep
    ? t.f('factory.kind.prep', 'Prep item')
    : t.f('factory.kind.finished', 'Finished product');

/// One row of what completing posted.
typedef PostingRow = ({
  String name,
  String unit,
  double change,
  int? value,
  bool output,
});

/// The lower panel of a done order (`factory-stock.html`): each ingredient
/// out (negative), the output in (positive) and the totals.
class PostingSummary {
  const PostingSummary({
    required this.rows,
    required this.ingredientsValue,
    required this.outputValue,
  });

  final List<PostingRow> rows;

  /// Σ the ingredients' value (positive), null when any has no cost.
  final int? ingredientsValue;

  /// What the output came in at (the batch's total cost), null when unknown.
  final int? outputValue;

  /// The extra cost between them (gas and labour), null when unknown.
  int? get extra => (ingredientsValue == null || outputValue == null)
      ? null
      : outputValue! - ingredientsValue!;
}

/// The posting of a done (or voided) order from its frozen figures.
PostingSummary postingSummary(ProductionOrder o) {
  int? ingredients = 0;
  final rows = <PostingRow>[];
  for (final i in o.inputs) {
    final v = i.value;
    ingredients = (ingredients == null || v == null) ? null : ingredients + v;
    rows.add((
      name: i.name,
      unit: i.unit,
      change: -i.actualQty,
      value: v == null ? null : -v,
      output: false,
    ));
  }
  final good = o.goodQty ?? 0;
  final output = o.totalCost;
  rows.add((
    name: o.outputName,
    unit: o.unit,
    change: good,
    value: output,
    output: true,
  ));
  return PostingSummary(
    rows: rows,
    ingredientsValue: ingredients,
    outputValue: output,
  );
}

/// The difference of one ingredient: used − expected, in thousandths.
double differenceOf(double expected, double used) =>
    fromMilli(milli(used) - milli(expected));

/// A typed number (Latin or Arabic digits), or null.
double? parseQty(String s) => dashParseNumber(s);

/// EGP typed → piastres (whole), null for anything but a non-negative number.
int? egpTextToPiastres(String s) {
  return egpTextToCostPiastres(s)?.round();
}

/// Piastres → the EGP text a field shows.
String piastresToEgpText(int piastres) => costPiastresToEgpText(piastres);

/// `1.5 kg`: a figure and its unit, the unit untranslated.
String qtyWithUnit(DashFormat f, num qty, String? unit) {
  final u = fmtUnit(unit);
  final n = f.fmtNumber(qty);
  return u.isEmpty ? n : '$n $u';
}

/// A `YYYY-MM-DD` as a date in the language (no zone shift: noon UTC).
String dayLabel(DashFormat f, String? ymd) {
  if (ymd == null) return '—';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(ymd);
  if (m == null) return ymd;
  final d = DateTime.utc(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
    12,
  );
  return f.fmtDate(d.toIso8601String());
}

/// `Today, <date>` for today's own date, else the date.
String dueLabel(Translator t, DashFormat f, String? ymd, String today) =>
    ymd == null
    ? '—'
    : ymd == today
    ? t.f(
        'factory.orders.todayDate',
        'Today, {{date}}',
        args: {'date': dayLabel(f, ymd)},
      )
    : dayLabel(f, ymd);
