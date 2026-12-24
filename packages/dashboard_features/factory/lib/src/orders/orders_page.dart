/// Production orders (`/factory/orders`; web `orders-page.tsx`): the orders by
/// status, grouped into "Due today", "Later" and "Earlier", and on the second
/// tab the plan (`?tab=plan`). An order opens as a page.
library;

import 'package:dashboard_api/dashboard_api.dart' show ProductionOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/page_parts.dart';
import '../today/today_page.dart' show makeProduct;
import '../plan/plan_tab.dart';

/// The status shown; back to All with each visit.
final orderStatusFilterProvider =
    NotifierProvider.autoDispose<FormCell<String>, String>(
      () => FormCell(() => 'all'),
    );

/// How many of the newest orders are read; back to [ordersWindow] with each
/// visit.
final _ordersLimitProvider = NotifierProvider.autoDispose<FormCell<int>, int>(
  () => FormCell(() => ordersWindow),
);

class OrdersPage extends ConsumerWidget {
  const OrdersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    // The plan's only act is creating orders: someone who can't has nothing
    // to do there.
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.productionOrdersCreate)),
    );
    final plan = canCreate && context.pageParam('tab') == 'plan';
    return FactoryPage(
      title: t.f('factory.orders.title', 'Production orders'),
      view: (context, ref, place) {
        final v = plan
            ? planView(context, ref, place)
            : _ordersView(context, ref, place, canCreate: canCreate);
        return FactoryView(
          description: v.description,
          primary: v.primary,
          exportButton: v.exportButton,
          filters: v.filters,
          tabs: DashTabs<String>(
            value: plan ? 'plan' : 'orders',
            onChange: (x) =>
                context.setPageParams({'tab': x == 'plan' ? x : null}),
            onIntent: (x) {
              if (x == 'plan') {
                ref.warm(productionPlanProvider(place.branchId));
              }
            },
            items: [
              DashTab(
                value: 'orders',
                label: t.f('inventory.purchasing.ordersTab', 'Orders'),
              ),
              DashTab(
                value: 'plan',
                label: t.f('factory.plan.title', 'Plan'),
                hidden: !canCreate,
              ),
            ],
          ),
          child: v.child,
        );
      },
    );
  }

  FactoryView _ordersView(
    BuildContext context,
    WidgetRef ref,
    ReadyPlace place, {
    required bool canCreate,
  }) {
    final t = ref.watch(tProvider);
    final status = ref.watch(orderStatusFilterProvider);
    final key = _key(ref, place);
    final rows = ref.watch(productionOrdersProvider(key)).value ?? const [];
    return FactoryView(
      description: t.f(
        'factory.orders.subtitle',
        'What the factory makes for its own stock, and what is on the way.',
      ),
      exportButton: DashExportButton(
        key: const ValueKey('orders-export'),
        enabled: rows.isNotEmpty,
        rowCount: rows.length < key.limit ? rows.length : null,
        onExport: (_) => _export(context, ref, key),
      ),
      primary: canCreate
          ? DashButton(
              key: const ValueKey('orders-new'),
              label: t.f('factory.orders.new', 'New production order'),
              icon: 'plus',
              onIntent: () => ref
                ..warm(
                  productionProductsProvider((
                    orgId: place.orgId,
                    branchId: place.branchId,
                  )),
                )
                ..warm(factoryStockProvider(place.branchId)),
              onPressed: () => makeProduct(context, ref, place),
            )
          : null,
      filters: [
        DashSegmentedControl<String>(
          key: const ValueKey('orders-status'),
          semanticLabel: t.f('factory.orders.cols.status', 'Status'),
          options: [
            for (final (s, en) in const [
              ('all', 'All'),
              ('draft', 'Draft'),
              ('in_progress', 'In progress'),
              ('done', 'Done'),
            ])
              DashOption(value: s, label: t.f('factory.orders.tabs.$s', en)),
          ],
          value: status,
          onChanged: (v) => ref.read(orderStatusFilterProvider.notifier).set(v),
        ),
      ],
      child: OrdersBody(
        place: place,
        today: ref.watch(formatProvider).businessDate(),
      ),
    );
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    OrdersKey key,
  ) async {
    final t = ref.read(tProvider);
    final List<ProductionOrder> rows;
    try {
      rows = await fetchAllOrders(
        ref.read(transportProvider),
        key,
        run: ref.read(exportRunProvider.notifier),
      );
    } on ExportCancelled catch (e) {
      if (context.mounted) DashToast.info(context, e.message(t));
      return;
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      return;
    }
    if (!context.mounted) return;
    ExcelColumn<ProductionOrder> col(
      String key,
      String en,
      Object? Function(ProductionOrder o) get, {
      ExcelColumnType type = ExcelColumnType.text,
      double width = 12,
    }) => ExcelColumn(
      header: t.f('factory.orders.cols.$key', en),
      accessor: get,
      type: type,
      width: width,
    );
    return exportFactoryRows<ProductionOrder>(
      context,
      ref,
      filename: 'Madar-Production-Orders',
      title: t.f('factory.orders.title', 'Production orders'),
      rows: rows,
      columns: [
        col('ref', 'Ref', (o) => o.reference),
        col('product', 'Product', (o) => o.outputName, width: 26),
        col(
          'planned',
          'Planned',
          (o) => o.plannedQty,
          type: ExcelColumnType.number,
        ),
        col('good', 'Good', (o) => o.goodQty, type: ExcelColumnType.number),
        col(
          'rejected',
          'Rejected',
          (o) => o.scrapQty,
          type: ExcelColumnType.number,
        ),
        col('due', 'Due', (o) => o.dueDate ?? ''),
        col('status', 'Status', (o) => statusLabel(t, o.status.value)),
      ],
    );
  }
}

/// The list on screen: the factory, the status picked, the window.
OrdersKey _key(WidgetRef ref, ReadyPlace p) {
  final status = ref.watch(orderStatusFilterProvider);
  return (
    branchId: p.branchId,
    status: status == 'all' ? null : status,
    limit: ref.watch(_ordersLimitProvider),
  );
}

class OrdersBody extends ConsumerWidget {
  const OrdersBody({required this.place, required this.today, super.key});

  final ReadyPlace place;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = _key(ref, place);
    final q = ref.watch(productionOrdersProvider(key));
    // While the window widens, the rows it had stay on screen.
    final shown =
        q.value ??
        (key.limit > ordersWindow
            ? ref
                  .watch(
                    productionOrdersProvider((
                      branchId: key.branchId,
                      status: key.status,
                      limit: ordersWindow,
                    )),
                  )
                  .value
            : null);
    final groups = groupOrders(shown ?? const [], today);

    Widget table(
      List<ProductionOrder> list, {
      required bool first,
      bool last = false,
    }) => OrdersTable(
      rows: list,
      loading: shown == null && q.awaitingFirst,
      errorText: q.failedFirst ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(productionOrdersProvider(key)),
      retrying: q.isLoading,
      today: today,
      place: place,
      showEmpty: first,
      more: last
          ? DashRowWindow(
              hasMore:
                  (q.value?.length ?? 0) >= key.limit &&
                  key.limit < ordersWindowMax,
              onMore: () =>
                  ref.read(_ordersLimitProvider.notifier).set(ordersWindowMax),
            )
          : null,
    );

    if (shown == null || q.failedFirst || groups.isEmpty) {
      return table(const [], first: true);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        for (final (i, g) in groups.indexed)
          Column(
            key: ValueKey('orders-group-${g.group.name}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              DashSectionHeader(
                title: switch (g.group) {
                  OrderGroup.dueToday => t.f(
                    'factory.orders.dueToday',
                    'Due today',
                  ),
                  OrderGroup.earlier => t.f(
                    'factory.orders.earlier',
                    'Earlier',
                  ),
                  OrderGroup.later => t.f('factory.orders.later', 'Later'),
                },
                count: g.orders.length,
              ),
              table(g.orders, first: i == 0, last: i == groups.length - 1),
            ],
          ),
      ],
    );
  }
}

class OrdersTable extends ConsumerWidget {
  const OrdersTable({
    required this.rows,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    required this.retrying,
    required this.today,
    required this.place,
    required this.showEmpty,
    this.more,
    super.key,
  });

  final List<ProductionOrder> rows;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;
  final String today;
  final ReadyPlace place;
  final bool showEmpty;

  /// Paging past the last group's end widens the window.
  final DashRowWindow? more;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return DashDataTable<ProductionOrder>(
      key: const ValueKey('orders-table'),
      rows: rows,
      rowKey: (o) => o.id,
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      more: more,
      empty: DashEmptyState(
        icon: 'clipboard-list',
        title: t.f('factory.orders.empty', 'No production orders here yet.'),
      ),
      onRowIntent: (o) => ref.warm(productionOrderProvider(o.id)),
      onRowTap: (o) => openProductionOrder(context, ref, o.id),
      columns: [
        DashColumn<ProductionOrder>(
          id: 'ref',
          label: t.f('factory.orders.cols.ref', 'Ref'),
          text: (o) => o.reference,
          cell: (context, o) => Text(
            o.reference,
            style: DashType.bodyMedium,
            textDirection: TextDirection.ltr,
          ),
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 2,
        ),
        DashColumn<ProductionOrder>(
          id: 'product',
          label: t.f('factory.orders.cols.product', 'Product'),
          text: (o) => o.outputName,
          cell: (context, o) => twoLines(
            context,
            o.outputName,
            t.f(
              'factory.recipeVersion',
              'Recipe version {{version}}',
              args: {'version': o.bomVersion},
            ),
          ),
          minWidth: Space.xxl * 4,
        ),
        DashColumn<ProductionOrder>(
          id: 'planned',
          label: t.f('factory.orders.cols.planned', 'Planned'),
          text: (o) => jsNum(o.plannedQty),
          cell: (context, o) =>
              FigureText(qtyWithUnit(f, o.plannedQty, o.unit)),
          numeric: true,
          minWidth: Space.xxl * 2 + Space.lg,
        ),
        DashColumn<ProductionOrder>(
          id: 'good',
          label:
              '${t.f('factory.orders.cols.good', 'Good')} / ${t.f('factory.orders.cols.rejected', 'Rejected')}',
          searchable: false,
          cell: (context, o) => o.goodQty == null
              ? Text('–', style: DashType.body.copyWith(color: c.textMuted))
              : FigureText(
                  '${f.fmtNumber(o.goodQty)} / ${f.fmtNumber(o.scrapQty ?? 0)}',
                ),
          numeric: true,
          minWidth: Space.xxl * 2 + Space.lg,
        ),
        DashColumn<ProductionOrder>(
          id: 'due',
          label:
              '${t.f('factory.orders.cols.due', 'Due')} / ${t.f('factory.orders.cols.started', 'Started')}',
          text: (o) => o.dueDate ?? '',
          cell: (context, o) => Text(
            o.status.value == 'in_progress' && o.started != null
                ? dashFigure(f.fmtDateTime(o.started!.at))
                : dueLabel(t, f, o.dueDate, today),
          ),
          minWidth: Space.xxl * 3,
        ),
        DashColumn<ProductionOrder>(
          id: 'status',
          label: t.f('factory.orders.cols.status', 'Status'),
          text: (o) => o.status.value,
          cell: (context, o) => OrderStatusPill(o.status.value),
          minWidth: Space.xxl * 2 + Space.lg,
        ),
      ],
    );
  }
}

/// A number as the search matches it (no grouping).
String jsNum(num n) => n == n.roundToDouble() ? '${n.round()}' : '$n';
