/// Factory reports (`/factory/reports`): yield and scrap, input variance, unit
/// cost trend, factory consumption and output by day, over the scope's period
/// for the factory shown. Done orders only, by completion; voided ones left
/// out (the server's rule).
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
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';

const List<String> reportTabs = [
  'yield',
  'variance',
  'costTrend',
  'consumption',
  'output',
];

final reportTabProvider =
    NotifierProvider.autoDispose<FormCell<String>, String>(
      () => FormCell(() => 'yield'),
    );

class ReportsPage extends ConsumerWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return FactoryPage(
      title: t.f('factory.reports.title', 'Factory reports'),
      view: (context, ref, place) {
        final tab = ref.watch(reportTabProvider);
        return (
          tabs: DashPageTabs<String>(
            tabs: [
              for (final s in reportTabs)
                DashTab<String>(
                  value: s,
                  label: t.f('factory.reports.tabs.$s', switch (s) {
                    'yield' => 'Yield and scrap',
                    'variance' => 'Input variance',
                    'costTrend' => 'Unit cost trend',
                    'consumption' => 'Factory consumption',
                    _ => 'Output by day',
                  }),
                ),
            ],
            value: tab,
            onChanged: (v) => ref.read(reportTabProvider.notifier).set(v),
          ),
          actions: const <Widget>[],
          body: ReportBody(place: place, tab: tab),
        );
      },
    );
  }
}

class ReportBody extends ConsumerWidget {
  const ReportBody({required this.place, required this.tab, super.key});

  final ReadyPlace place;
  final String tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final key = scope.reportKey(place.branchId);
    if (key == null) return const SizedBox.shrink();
    String cols(String k, String en) => t.f('factory.reports.cols.$k', en);
    DashColumn<R> text<R>(
      String id,
      String label,
      String Function(R) get, {
      bool title = false,
    }) => DashColumn<R>(
      id: id,
      label: label,
      text: get,
      cell: (context, r) => Text(get(r)),
      phone: title ? DashPhoneRole.title : DashPhoneRole.auto,
      minWidth: Space.xxl * 3,
    );
    DashColumn<R> fig<R>(String id, String label, String Function(R) get) =>
        DashColumn<R>(
          id: id,
          label: label,
          searchable: false,
          cell: (context, r) => FigureText(get(r)),
          numeric: true,
          minWidth: Space.xxl * 2 + Space.lg,
        );
    String q(num v, String unit) => qtyWithUnit(f, v, unit);
    String cost(String? ignored, int? v) => v == null
        ? t.f('factory.reports.costMissing', 'no cost')
        : f.fmtMoney(v);

    Widget table<R>(
      AsyncValue<List<R>> a,
      VoidCallback retry,
      Object Function(R) rowKey,
      List<DashColumn<R>> columns,
    ) => DashDataTable<R>(
      key: ValueKey('report-$tab'),
      rows: a.value ?? const [],
      rowKey: rowKey,
      loading: a.awaitingFirst,
      errorMessage: a.failedFirst ? errorMessage(a.error, t) : null,
      onRetry: retry,
      retrying: a.isLoading,
      hideViewOptions: true,
      searchPlaceholder: t('common.search'),
      empty: DashEmptyState(
        icon: 'file-bar-chart',
        title: t.f(
          'factory.reports.empty',
          'No completed production orders in this period.',
        ),
      ),
      columns: columns,
    );

    switch (tab) {
      case 'variance':
        return table<VarianceReportRow>(
          ref.watch(varianceReportProvider(key)),
          () => ref.invalidate(varianceReportProvider(key)),
          (r) => '${r.outputItemId}|${r.orgIngredientId}',
          [
            text<VarianceReportRow>(
              'product',
              cols('product', 'Product'),
              (r) => r.outputName,
              title: true,
            ),
            text<VarianceReportRow>(
              'ingredient',
              cols('ingredient', 'Ingredient'),
              (r) => r.name,
            ),
            fig<VarianceReportRow>(
              'orders',
              cols('orders', 'Orders'),
              (r) => f.fmtNumber(r.orders),
            ),
            fig<VarianceReportRow>(
              'expected',
              cols('expected', 'Expected'),
              (r) => q(r.expected, r.unit),
            ),
            fig<VarianceReportRow>(
              'actual',
              cols('actual', 'Used'),
              (r) => q(r.actual, r.unit),
            ),
            fig<VarianceReportRow>(
              'variance',
              cols('variance', 'Difference'),
              (r) => q(r.variance, r.unit),
            ),
            fig<VarianceReportRow>(
              'value',
              cols('varianceValue', 'Difference value'),
              (r) => f.fmtMoney(r.varianceValue),
            ),
          ],
        );
      case 'costTrend':
        return table<CostTrendReportRow>(
          ref.watch(costTrendReportProvider(key)),
          () => ref.invalidate(costTrendReportProvider(key)),
          (r) => r.orderId,
          [
            text<CostTrendReportRow>(
              'ref',
              cols('ref', 'Ref'),
              (r) => r.reference,
            ),
            text<CostTrendReportRow>(
              'product',
              cols('product', 'Product'),
              (r) => r.name,
              title: true,
            ),
            text<CostTrendReportRow>(
              'completed',
              cols('completed', 'Completed'),
              (r) => dayLabel(f, r.completedOn),
            ),
            fig<CostTrendReportRow>(
              'good',
              cols('good', 'Good'),
              (r) => q(r.goodQty, r.unit),
            ),
            fig<CostTrendReportRow>(
              'unitCost',
              cols('unitCost', 'Unit cost'),
              (r) => r.costMissing || r.unitCost == null
                  ? t.f('factory.reports.costMissing', 'no cost')
                  : f.fmtMoney(r.unitCost),
            ),
          ],
        );
      case 'consumption':
        return table<ConsumptionReportRow>(
          ref.watch(consumptionReportProvider(key)),
          () => ref.invalidate(consumptionReportProvider(key)),
          (r) => r.orgIngredientId,
          [
            text<ConsumptionReportRow>(
              'ingredient',
              cols('ingredient', 'Ingredient'),
              (r) => r.name,
              title: true,
            ),
            fig<ConsumptionReportRow>(
              'qty',
              cols('qty', 'Quantity'),
              (r) => q(r.qty, r.unit),
            ),
            fig<ConsumptionReportRow>(
              'value',
              cols('value', 'Value'),
              (r) => cost(null, r.value),
            ),
          ],
        );
      case 'output':
        return table<OutputReportRow>(
          ref.watch(outputReportProvider(key)),
          () => ref.invalidate(outputReportProvider(key)),
          (r) => '${r.day}|${r.outputItemId}',
          [
            text<OutputReportRow>(
              'day',
              cols('day', 'Day'),
              (r) => dayLabel(f, r.day),
            ),
            text<OutputReportRow>(
              'product',
              cols('product', 'Product'),
              (r) => r.name,
              title: true,
            ),
            fig<OutputReportRow>(
              'good',
              cols('good', 'Good'),
              (r) => q(r.goodQty, r.unit),
            ),
            fig<OutputReportRow>(
              'value',
              cols('value', 'Value'),
              (r) => cost(null, r.value),
            ),
          ],
        );
      default:
        return table<YieldReportRow>(
          ref.watch(yieldReportProvider(key)),
          () => ref.invalidate(yieldReportProvider(key)),
          (r) => r.outputItemId,
          [
            text<YieldReportRow>(
              'product',
              cols('product', 'Product'),
              (r) => r.name,
              title: true,
            ),
            fig<YieldReportRow>(
              'orders',
              cols('orders', 'Orders'),
              (r) => f.fmtNumber(r.orders),
            ),
            fig<YieldReportRow>(
              'planned',
              cols('planned', 'Planned'),
              (r) => q(r.planned, r.unit),
            ),
            fig<YieldReportRow>(
              'good',
              cols('good', 'Good'),
              (r) => q(r.good, r.unit),
            ),
            fig<YieldReportRow>(
              'scrap',
              cols('scrap', 'Rejected'),
              (r) => q(r.scrap, r.unit),
            ),
            fig<YieldReportRow>(
              'yield',
              cols('yield', 'Yield'),
              (r) => f.fmtPercent(r.yieldRatio),
            ),
            fig<YieldReportRow>(
              'scrapRate',
              cols('scrapRate', 'Scrap rate'),
              (r) => f.fmtPercent(r.scrapRate),
            ),
            fig<YieldReportRow>(
              'total',
              cols('totalCost', 'Total cost'),
              (r) => cost(null, r.totalCost),
            ),
            fig<YieldReportRow>(
              'avg',
              cols('avgUnitCost', 'Average unit cost'),
              (r) => f.fmtMoney(r.avgUnitCost),
            ),
          ],
        );
    }
  }
}
