/// Factory reports (`/factory/reports`; web `reports-page.tsx`): yield and
/// scrap, input variance, unit cost trend, factory consumption and output by
/// day, over the top bar's period for the factory shown. Done orders only, by
/// completion; voided ones left out (the server's rule). The tab is in the
/// address (`?tab=`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ConsumptionReportRow,
        CostTrendReportRow,
        OutputReportRow,
        VarianceReportRow,
        YieldReportRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/page_parts.dart';

const Map<String, String> reportTabs = {
  'yield': 'Yield and scrap',
  'variance': 'Input variance',
  'costTrend': 'Unit cost trend',
  'consumption': 'Factory consumption',
  'output': 'Output by day',
};

/// One column of a report, on screen and in the file. On screen the unit
/// stands with the quantity; the file keeps it apart, so quantities add up.
class _Col<R> {
  const _Col(
    this.id,
    this.label,
    this.value,
    this.type, {
    this.show,
    this.title = false,
    this.fileOnly = false,
    this.total = false,
  });

  final String id;
  final String label;
  final Object? Function(R r) value;
  final ExcelColumnType type;

  /// The cell's words; a text column shows its value.
  final String Function(R r)? show;
  final bool title;
  final bool fileOnly;
  final bool total;

  bool get _words =>
      type == ExcelColumnType.text || type == ExcelColumnType.date;

  DashColumn<R> get onScreen => DashColumn<R>(
    id: id,
    label: label,
    text: show ?? (r) => '${value(r) ?? '—'}',
    sortValue: (r) => switch (value(r)) {
      final num n => n,
      final String s => s,
      _ => null,
    },
    numeric: !_words,
    phone: title ? DashPhoneRole.title : DashPhoneRole.auto,
    minWidth: _words ? Space.xxl * 3 : Space.xxl * 2 + Space.lg,
  );

  ExcelColumn<R> get inFile => ExcelColumn<R>(
    header: label,
    accessor: value,
    type: type,
    width: title ? 26 : 14,
    total: total,
  );
}

class ReportsPage extends ConsumerWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final asked = context.pageParam('tab');
    final tab = reportTabs.containsKey(asked) ? asked! : 'yield';
    return FactoryPage(
      title: t.f('factory.reports.title', 'Factory reports'),
      dates: true,
      view: (context, ref, place) {
        final key = ref.watch(currentScopeProvider).reportKey(place.branchId);
        final tabs = DashTabs<String>(
          value: tab,
          onChange: (v) =>
              context.setPageParams({'tab': v == 'yield' ? null : v}),
          items: [
            for (final MapEntry(key: k, value: en) in reportTabs.entries)
              DashTab(value: k, label: t.f('factory.reports.tabs.$k', en)),
          ],
        );
        if (key == null) {
          return FactoryView(
            description: place.branchName,
            tabs: tabs,
            child: const SizedBox.shrink(),
          );
        }
        return _report(context, ref, t, place, key, tab, tabs);
      },
    );
  }

  FactoryView _report(
    BuildContext context,
    WidgetRef ref,
    Translator t,
    ReadyPlace place,
    ReportKey key,
    String tab,
    DashTabs<String> tabs,
  ) {
    final f = ref.watch(formatProvider);
    String c(String k, String en) => t.f('factory.reports.cols.$k', en);
    final noCost = '— (${t.f('factory.reports.costMissing', 'no cost')})';

    _Col<R> text<R>(
      String id,
      String label,
      String Function(R r) get, {
      bool title = false,
    }) => _Col(id, label, get, ExcelColumnType.text, title: title);
    _Col<R> day<R>(String id, String label, String Function(R r) get) => _Col(
      id,
      label,
      get,
      ExcelColumnType.date,
      show: (r) => dayLabel(f, get(r)),
    );
    _Col<R> count<R>(String id, String label, int Function(R r) get) => _Col(
      id,
      label,
      get,
      ExcelColumnType.number,
      show: (r) => f.fmtNumber(get(r)),
    );
    _Col<R> qty<R>(
      String id,
      String label,
      double Function(R r) get,
      String Function(R r) unit, {
      bool signed = false,
    }) => _Col(
      id,
      label,
      get,
      ExcelColumnType.number,
      show: (r) =>
          '${signed && get(r) > 0 ? '+' : ''}${qtyWithUnit(f, get(r), unit(r))}',
    );
    _Col<R> unitOf<R>(String Function(R r) get) => _Col(
      'unit',
      c('unit', 'Unit'),
      (r) => f.fmtUnit(get(r)),
      ExcelColumnType.text,
      fileOnly: true,
    );
    _Col<R> percent<R>(String id, String label, double? Function(R r) get) =>
        _Col(
          id,
          label,
          get,
          ExcelColumnType.percent,
          show: (r) => get(r) == null ? '—' : f.fmtPercent(get(r)!),
        );
    // A cost, or "—" with the "no cost" words: unknown is never shown as 0.
    _Col<R> cost<R>(
      String id,
      String label,
      num? Function(R r) get, {
      bool total = true,
    }) => _Col(
      id,
      label,
      get,
      ExcelColumnType.money,
      show: (r) => get(r) == null ? noCost : f.fmtMoney(get(r)),
      total: total,
    );

    FactoryView view<R>(
      AsyncValue<List<R>> q,
      VoidCallback retry,
      Object Function(R r) rowKey,
      List<_Col<R>> cols,
    ) {
      final rows = q.value ?? <R>[];
      return FactoryView(
        description: place.branchName,
        tabs: tabs,
        exportButton: DashExportButton(
          key: const ValueKey('factory-report-export'),
          enabled: rows.isNotEmpty,
          rowCount: rows.length,
          onExport: (_) => exportFactoryRows<R>(
            context,
            ref,
            filename: 'Madar-Factory-$tab',
            title: t.f('factory.reports.tabs.$tab', reportTabs[tab]!),
            rows: rows,
            totals: cols.any((x) => x.total),
            columns: [for (final x in cols) x.inFile],
          ),
        ),
        child: DashDataTable<R>(
          key: ValueKey('report-$tab'),
          rows: rows,
          rowKey: rowKey,
          loading: q.awaitingFirst,
          errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
          onRetry: retry,
          retrying: q.isLoading,
          empty: DashEmptyState(
            icon: 'file-bar-chart',
            title: t.f(
              'factory.reports.empty',
              'No completed production orders in this period.',
            ),
          ),
          columns: [
            for (final x in cols)
              if (!x.fileOnly) x.onScreen,
          ],
        ),
      );
    }

    final product = c('product', 'Product');
    final ingredient = c('ingredient', 'Ingredient');
    final good = c('good', 'Good');
    return switch (tab) {
      'variance' => view<VarianceReportRow>(
        ref.watch(varianceReportProvider(key)),
        () => ref.invalidate(varianceReportProvider(key)),
        (r) => '${r.outputItemId}|${r.orgIngredientId}',
        [
          text('product', product, (r) => r.outputName, title: true),
          text('ingredient', ingredient, (r) => r.name),
          count('orders', c('orders', 'Orders'), (r) => r.orders),
          qty(
            'expected',
            c('expected', 'Expected'),
            (r) => r.expected,
            (r) => r.unit,
          ),
          qty('actual', c('actual', 'Used'), (r) => r.actual, (r) => r.unit),
          qty(
            'variance',
            c('variance', 'Difference'),
            (r) => r.variance,
            (r) => r.unit,
            signed: true,
          ),
          unitOf((r) => r.unit),
          _Col(
            'value',
            c('varianceValue', 'Difference value'),
            (r) => r.varianceValue,
            ExcelColumnType.money,
            show: (r) => r.varianceValue == null
                ? '—'
                : f.fmtMoney(r.varianceValue, signed: true),
            total: true,
          ),
        ],
      ),
      'costTrend' => view<CostTrendReportRow>(
        ref.watch(costTrendReportProvider(key)),
        () => ref.invalidate(costTrendReportProvider(key)),
        (r) => r.orderId,
        [
          text('ref', c('ref', 'Ref'), (r) => r.reference, title: true),
          text('product', product, (r) => r.name),
          day('completed', c('completed', 'Completed'), (r) => r.completedOn),
          qty('good', good, (r) => r.goodQty, (r) => r.unit),
          unitOf((r) => r.unit),
          cost(
            'unitCost',
            c('unitCost', 'Unit cost'),
            (r) => r.costMissing ? null : r.unitCost,
            total: false,
          ),
        ],
      ),
      'consumption' => view<ConsumptionReportRow>(
        ref.watch(consumptionReportProvider(key)),
        () => ref.invalidate(consumptionReportProvider(key)),
        (r) => r.orgIngredientId,
        [
          text('ingredient', ingredient, (r) => r.name, title: true),
          qty('qty', c('qty', 'Quantity'), (r) => r.qty, (r) => r.unit),
          unitOf((r) => r.unit),
          cost('value', c('value', 'Value'), (r) => r.value),
        ],
      ),
      'output' => view<OutputReportRow>(
        ref.watch(outputReportProvider(key)),
        () => ref.invalidate(outputReportProvider(key)),
        (r) => '${r.day}|${r.outputItemId}',
        [
          day('day', c('day', 'Day'), (r) => r.day),
          text('product', product, (r) => r.name, title: true),
          qty('good', good, (r) => r.goodQty, (r) => r.unit),
          unitOf((r) => r.unit),
          cost('value', c('value', 'Value'), (r) => r.value),
        ],
      ),
      _ => view<YieldReportRow>(
        ref.watch(yieldReportProvider(key)),
        () => ref.invalidate(yieldReportProvider(key)),
        (r) => r.outputItemId,
        [
          text('product', product, (r) => r.name, title: true),
          count('orders', c('orders', 'Orders'), (r) => r.orders),
          qty(
            'planned',
            c('planned', 'Planned'),
            (r) => r.planned,
            (r) => r.unit,
          ),
          qty('good', good, (r) => r.good, (r) => r.unit),
          qty('scrap', c('scrap', 'Rejected'), (r) => r.scrap, (r) => r.unit),
          unitOf((r) => r.unit),
          percent('yield', c('yield', 'Yield'), (r) => r.yieldRatio),
          percent(
            'scrapRate',
            c('scrapRate', 'Scrap rate'),
            (r) => r.scrapRate,
          ),
          cost('total', c('totalCost', 'Total cost'), (r) => r.totalCost),
          cost(
            'avg',
            c('avgUnitCost', 'Average unit cost'),
            (r) => r.avgUnitCost,
            total: false,
          ),
        ],
      ),
    };
  }
}
