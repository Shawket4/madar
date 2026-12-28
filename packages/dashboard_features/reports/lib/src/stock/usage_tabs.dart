/// Stock & purchasing ▸ Consumption, Shrinkage, Waste and Price changes: what
/// left the shelf, what went missing, what was thrown away, what got dearer.
/// A branch in the top bar is that branch; All branches is the whole business.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ConsumptionRow, MaterialCostTrendRow, ShrinkageRow, WasteReportRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import 'stock_reads.dart';

/// `t(key)` when the tables have it, else the server's own word.
String _wordOf(Translator t, String prefix, String code) {
  final key = '$prefix.$code';
  return t.exists(key) ? t(key) : code;
}

/// A quantity and its unit: together on screen, apart in the file, so the
/// quantities add up.
List<ReportColumn<R>> _quantity<R>(
  Translator t,
  DashFormat f, {
  required double Function(R r) of,
  required String Function(R r) unit,
}) => [
  ReportColumn(
    'qty',
    t('inventory.reports.qty'),
    of,
    type: ExcelColumnType.quantity,
    text: (r) => f.withUnit(f.fmtNumber(of(r)), unit(r)),
  ),
  ReportColumn(
    'unit',
    t('inventory.catalog.unit'),
    (r) => f.fmtUnit(unit(r)),
    fileOnly: true,
    width: 10,
  ),
];

ReportColumn<R> _ingredient<R>(Translator t, String Function(R r) of) =>
    ReportColumn(
      'ingredient',
      t('inventory.reports.ingredient'),
      of,
      title: true,
      width: 28,
    );

/// What the rows add up to, and how many ingredients they name.
List<DashLedgerItem> _totals(
  Translator t,
  String label,
  Iterable<(String id, int? value)> rows,
) {
  final known = [for (final r in rows) ?r.$2];
  final unknown = {
    for (final r in rows)
      if (r.$2 == null) r.$1,
  }.length;
  return [
    DashLedgerItem(
      key: 'total',
      label: label,
      value: known.fold<int>(0, (s, v) => s + v),
      // Nothing has a cost: that is not a value of zero.
      valueText: known.isEmpty && unknown > 0 ? '—' : null,
      format: DashStatFormat.money,
      hint: unknown > 0 ? t('inventory.reports.noCost', count: unknown) : null,
    ),
    countFigure(
      'items',
      t('reports.stock.items'),
      {for (final r in rows) r.$1}.length,
    ),
  ];
}

/// What was used.
class ConsumptionTab extends ConsumerWidget {
  const ConsumptionTab({required this.at, super.key});

  final StockKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final value = t('inventory.reports.consumedValue');
    return ReportTableTab<ConsumptionRow>(
      title: t.reportTab('consumption'),
      read: ReportRows.of(
        ref.watch(consumptionProvider(at)),
        (List<ConsumptionRow> rows) => rows,
        onRetry: () => ref.invalidate(consumptionProvider(at)),
      ),
      figures: (rows) => _totals(t, value, [
        for (final r in rows) (r.orgIngredientId, r.consumedValue),
      ]),
      cols: [
        _ingredient(t, (r) => r.ingredientName),
        ..._quantity(t, f, of: (r) => r.consumedQty, unit: (r) => r.unit),
        ReportColumn(
          'value',
          value,
          (r) => r.consumedValue,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
        ),
      ],
      rowKey: (r) => r.orgIngredientId,
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// What a count found missing.
class ShrinkageTab extends ConsumerWidget {
  const ShrinkageTab({required this.at, super.key});

  final StockKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final value = t('reports.stock.shrinkageValue');
    return ReportTableTab<ShrinkageRow>(
      title: t.reportTab('shrinkage'),
      read: ReportRows.of(
        ref.watch(shrinkageProvider(at)),
        (List<ShrinkageRow> rows) => rows,
        onRetry: () => ref.invalidate(shrinkageProvider(at)),
      ),
      figures: (rows) => _totals(t, value, [
        for (final r in rows) (r.orgIngredientId, r.shrinkageValue),
      ]),
      cols: [
        _ingredient(t, (r) => r.ingredientName),
        ReportColumn(
          'reason',
          t('inventory.reports.reason'),
          (r) => r.reason == 'unexplained'
              ? t('inventory.varianceReasons.other')
              : _wordOf(t, 'inventory.varianceReasons', r.reason),
        ),
        ..._quantity(t, f, of: (r) => r.shrinkageQty, unit: (r) => r.unit),
        ReportColumn(
          'value',
          value,
          (r) => r.shrinkageValue,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
        ),
      ],
      rowKey: (r) => '${r.orgIngredientId}-${r.reason}',
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// What was thrown away, and why.
class WasteTab extends ConsumerWidget {
  const WasteTab({required this.at, super.key});

  final StockKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final value = t('inventory.reports.wasteValue');
    return ReportTableTab<WasteReportRow>(
      title: t.reportTab('waste'),
      read: ReportRows.of(
        ref.watch(wasteProvider(at)),
        (List<WasteReportRow> rows) => rows,
        onRetry: () => ref.invalidate(wasteProvider(at)),
      ),
      figures: (rows) => _totals(t, value, [
        for (final r in rows) (r.orgIngredientId, r.wasteValue),
      ]),
      cols: [
        _ingredient(t, (r) => r.ingredientName),
        ReportColumn(
          'reason',
          t('inventory.reports.reason'),
          (r) => _wordOf(t, 'inventory.waste.reasons', r.reason),
        ),
        ..._quantity(t, f, of: (r) => r.wasteQty, unit: (r) => r.unit),
        ReportColumn(
          'value',
          value,
          (r) => r.wasteValue,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
        ),
      ],
      rowKey: (r) => '${r.orgIngredientId}-${r.reason}',
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// Ingredients whose current supplier has raised the price on 3 or more
/// deliveries in a row, with a cheaper supplier when the data shows one.
class PricesTab extends ConsumerWidget {
  const PricesTab({required this.at, super.key});

  final StockKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    return ReportTableTab<MaterialCostTrendRow>(
      title: t.reportTab('prices'),
      read: ReportRows.of(
        ref.watch(costTrendProvider(at)),
        (List<MaterialCostTrendRow> rows) => rows,
        onRetry: () => ref.invalidate(costTrendProvider(at)),
      ),
      note: t('reports.stock.pricesNote'),
      cols: [
        _ingredient(t, (r) => r.ingredientName),
        ReportColumn('supplier', t.nSupplier, (r) => r.currentSupplierName),
        ReportColumn(
          'cost',
          t('inventory.reports.currentCost'),
          (r) => r.currentCost,
          type: ExcelColumnType.money,
        ),
        ReportColumn(
          'rise',
          t('inventory.reports.priceStreak'),
          (r) => r.pctIncrease / 100,
          type: ExcelColumnType.percent,
          minWidth: 224,
          cell: (_, r) => DashStatusPill(
            small: true,
            tone: DashTone.danger,
            icon: 'trending-up',
            label: t(
              'inventory.reports.streakBadge',
              args: {
                'pct': fmtNum(f, r.pctIncrease, maxDp: 1),
                'count': r.streakLength,
              },
            ),
          ),
        ),
        ReportColumn(
          'suggestion',
          t('inventory.reports.suggestion'),
          (r) => r.cheaperSupplierName,
          minWidth: 224,
          cell: (context, r) => r.cheaperSupplierName == null
              ? const Text('—')
              : DashStatusPill(
                  small: true,
                  tone: DashTone.info,
                  icon: DashIcon.arrowForward(context),
                  label: t(
                    'inventory.reports.switchTo',
                    args: {
                      'supplier': r.cheaperSupplierName,
                      'cost': f.fmtMoney(r.cheaperCost ?? 0),
                    },
                  ),
                ),
        ),
      ],
      rowKey: (r) => r.orgIngredientId,
      emptyTitle: t('inventory.reports.noDataPeriod'),
      emptyHint: t('inventory.reports.noCostTrend'),
    );
  }
}
