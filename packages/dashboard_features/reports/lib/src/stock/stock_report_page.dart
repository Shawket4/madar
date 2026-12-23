/// Reports › Stock & purchasing: what was used, lost and bought, and what the
/// staff drank (the web's `features/reports/stock`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_page.dart';
import '../tabs.dart';
import 'purchasing_tabs.dart';
import 'staff_drinks_reads.dart';
import 'staff_drinks_tab.dart';
import 'stock_reads.dart';
import 'usage_tabs.dart';

/// The route's page.
Widget stockReportPageBuilder(BuildContext context, GoRouterState state) =>
    ReportPage(
      report: Report.stock,
      uri: state.uri,
      onTabIntent: (ref, tab) => _reads(
        tab,
        ref.read(currentScopeProvider),
        ref.read(formatProvider),
        payables: ref.read(payablesOnProvider),
      ).forEach(ref.warm),
      body: (context, tab, query) =>
          _StockTab(tab: tab, supplier: query['supplier']),
    );

/// The first tab this person sees.
void prefetchStockReport(DashPrefetcher warm, Scope s) {
  final open = openReportTab(
    null,
    Report.stock.visible(warm.read(reportAccessProvider)),
  );
  if (open == null) return;
  for (final read in _reads(
    open.id,
    s,
    warm.read(formatProvider),
    payables: warm.read(payablesOnProvider),
  )) {
    warm(read);
  }
}

/// What [tab] reads when it mounts.
List<FutureProvider<Object?>> _reads(
  String tab,
  Scope s,
  DashFormat f, {
  required bool payables,
}) {
  final at = s.stockKey;
  final ask = s.purchasingKey(f);
  if (at == null || ask == null) return const [];
  return switch (tab) {
    'consumption' => [consumptionProvider(at)],
    'shrinkage' => [shrinkageProvider(at)],
    'waste' => [wasteProvider(at)],
    'purchases' => [
      if (payables) purchasesProvider(ask) else supplierSpendProvider(at),
    ],
    'suppliers' => [
      if (payables) supplierPerformanceProvider(ask) else leadTimeProvider(at),
    ],
    'prices' => [costTrendProvider(at)],
    'openOrders' => [if (payables) openOrdersProvider(ask)],
    'differences' => [differencesProvider(ask)],
    'exceptions' => [exceptionsProvider(ask)],
    'inputVat' => [inputVatProvider(ask)],
    _ => switch (staffDrinksKeys(f, s)) {
      null => const [],
      final k => [
        staffPoolTodayProvider(k.today),
        staffDrinksProvider(k.drinks),
        staffDrinksSummaryProvider(k.drinks),
      ],
    },
  };
}

class _StockTab extends ConsumerWidget {
  const _StockTab({required this.tab, required this.supplier});

  final String tab;
  final String? supplier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tab == 'staffDrinks') return const StaffDrinksTab();
    final scope = ref.watch(currentScopeProvider);
    final at = scope.stockKey;
    final ask = scope.purchasingKey(
      ref.watch(formatProvider),
      supplierId: supplier,
    );
    if (at == null || ask == null) return const DashSkeleton(height: 256);
    return switch (tab) {
      'consumption' => ConsumptionTab(at: at),
      'shrinkage' => ShrinkageTab(at: at),
      'waste' => WasteTab(at: at),
      'purchases' => PurchasesTab(at: at, ask: ask),
      'suppliers' => SuppliersTab(at: at, ask: ask),
      'prices' => PricesTab(at: at),
      'openOrders' => OpenOrdersTab(ask: ask),
      'differences' => DifferencesTab(ask: ask),
      'exceptions' => ExceptionsTab(ask: ask),
      _ => InputVatTab(ask: ask),
    };
  }
}
