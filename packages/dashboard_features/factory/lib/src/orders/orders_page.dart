/// Production orders (`/factory/orders`; `factory-make.html`,
/// `factory-start.html`): Draft / In progress / Done / All, grouped into "Due
/// today" and "Earlier" (and "Later"), a row opening the order's drawer, and
/// New production order.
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
import 'new_order_dialog.dart';
import 'order_drawer.dart';

/// The tab shown (not remembered across visits).
final ordersTabProvider = NotifierProvider.autoDispose<FormCell<String>, String>(
  () => FormCell(() => 'all'),
);

class OrdersPage extends ConsumerWidget {
  const OrdersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return FactoryPage(
      title: t.f('factory.orders.title', 'Production orders'),
      view: (context, ref, place) {
        final canCreate = ref.watch(
          authzProvider.select((a) => a.can(Cap.productionOrdersCreate)),
        );
        final today = ref.watch(formatProvider).businessDate();
        return (
          tabs: OrderTabs(place: place),
          actions: [
            if (canCreate)
              DashButton(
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
                onPressed: () async {
                  final id = await showNewOrderDialog(
                    context,
                    place: place,
                    today: today,
                  );
                  if (id != null && context.mounted) {
                    await showOrderDrawer(
                      context,
                      orderId: id,
                      place: place,
                      today: today,
                    );
                  }
                },
              ),
          ],
          body: OrdersBody(place: place, today: today),
        );
      },
    );
  }
}

OrdersKey _key(ReadyPlace p) => (branchId: p.branchId, limit: ordersWindow);

/// The tabs, with the counts of what was read.
class OrderTabs extends ConsumerWidget {
  const OrderTabs({required this.place, super.key});

  final ReadyPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final tab = ref.watch(ordersTabProvider);
    final rows = ref.watch(productionOrdersProvider(_key(place))).value;
    final counts = rows == null ? null : tabCounts(rows);
    return DashPageTabs<String>(
      tabs: [
        for (final s in orderTabs)
          DashTab<String>(
            value: s,
            label: t.f(
              'factory.orders.tabs.$s',
              switch (s) {
                'draft' => 'Draft',
                'in_progress' => 'In progress',
                'done' => 'Done',
                _ => 'All',
              },
            ),
            // The web shows a count on the working tab only.
            count: s == 'in_progress' && (counts?[s] ?? 0) > 0
                ? counts![s]
                : null,
          ),
      ],
      value: tab,
      onChanged: (v) => ref.read(ordersTabProvider.notifier).set(v),
    );
  }
}

class OrdersBody extends ConsumerWidget {
  const OrdersBody({required this.place, required this.today, super.key});

  final ReadyPlace place;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final tab = ref.watch(ordersTabProvider);
    final q = ref.watch(productionOrdersProvider(_key(place)));
    final rows = ordersForTab(q.value ?? const [], tab);
    final groups = groupOrders(rows, today);

    Widget table(List<ProductionOrder> list, {required bool first}) =>
        OrdersTable(
          rows: list,
          loading: q.awaitingFirst,
          errorText: q.failedFirst ? errorMessage(q.error, t) : null,
          onRetry: () => ref.invalidate(productionOrdersProvider(_key(place))),
          retrying: q.isLoading,
          today: today,
          place: place,
          showEmpty: first,
        );

    if (q.awaitingFirst || q.failedFirst || groups.isEmpty) {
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
              table(g.orders, first: i == 0),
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
      hideViewOptions: true,
      empty: DashEmptyState(
        icon: 'clipboard-list',
        title: t.f('factory.orders.empty', 'No production orders here yet.'),
      ),
      onRowIntent: (o) => ref.warm(productionOrderProvider(o.id)),
      onRowTap: (o) =>
          showOrderDrawer(context, orderId: o.id, place: place, today: today),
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
          phone: DashPhoneRole.title,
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
          id: 'for',
          label: t.f('factory.orders.cols.for', 'For'),
          searchable: false,
          cell: (context, o) =>
              Text(t.f('factory.factoryStock', 'Factory stock')),
          initiallyHidden: true,
          minWidth: Space.xxl * 3,
        ),
        DashColumn<ProductionOrder>(
          id: 'due',
          label: t.f('factory.orders.cols.due', 'Due'),
          text: (o) => o.dueDate ?? '',
          cell: (context, o) => Text(dueLabel(t, f, o.dueDate, today)),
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
