/// Production orders ▸ Plan: what to make, from the requests and the stock
/// levels. A list only: nothing is made until "Create draft orders" turns the
/// ticked rows into draft orders (one each, the suggested quantity, due today).
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateProductionOrderRequest, ProductionPlanRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';

/// The rows ticked (by product id).
final planSelectionProvider = NotifierProvider.autoDispose
    .family<FormCell<Set<Object>>, Set<Object>, String>(
      (branch) => FormCell<Set<Object>>(() => <Object>{}),
    );

/// The rows a plan can turn into orders: those with something to make.
List<ProductionPlanRow> makeable(List<ProductionPlanRow> rows) => [
  for (final r in rows)
    if (r.suggested > 0) r,
];

final _planBusyProvider = NotifierProvider.autoDispose<FormCell<bool>, bool>(
  () => FormCell(() => false),
);

/// The Plan tab's parts of the orders page.
FactoryView planView(BuildContext context, WidgetRef ref, ReadyPlace place) {
  final t = ref.watch(tProvider);
  final sel = ref.watch(planSelectionProvider(place.branchId));
  final rows =
      ref.watch(productionPlanProvider(place.branchId)).value ?? const [];
  final toMake = makeable(rows).any((r) => sel.contains(r.outputItemId));
  return FactoryView(
    description: t.f(
      'factory.plan.hint',
      'Suggestions from requests and stock levels. Nothing is made until you create an order.',
    ),
    primary: DashButton(
      key: const ValueKey('plan-create'),
      label: t.f('factory.plan.createDrafts', 'Create draft orders'),
      loading: ref.watch(_planBusyProvider),
      onPressed: toMake ? () => _create(context, ref, place) : null,
    ),
    child: PlanBody(place: place),
  );
}

/// One draft per ticked row; a retry of the same row is the same order (its
/// `client_ref`), and a row made is no longer ticked.
Future<void> _create(
  BuildContext context,
  WidgetRef ref,
  ReadyPlace place,
) async {
  final t = ref.read(tProvider);
  final api = ref.read(apiProvider).production;
  final bus = ref.read(realtimeBusProvider);
  final today = ref.read(formatProvider).businessDate();
  final sel = ref.read(planSelectionProvider(place.branchId));
  final rows =
      ref.read(productionPlanProvider(place.branchId)).value ?? const [];
  final ticks = ref.read(planSelectionProvider(place.branchId).notifier);
  final keys = ticks.keys;
  final busy = ref.read(_planBusyProvider.notifier)..set(true);
  var made = 0;
  try {
    for (final r in makeable(rows)) {
      if (!sel.contains(r.outputItemId)) continue;
      final act = {'plan': r.outputItemId, 'qty': r.suggested, 'due': today};
      await api.createProductionOrder(
        branchId: place.branchId,
        body: CreateProductionOrderRequest(
          outputItemId: r.outputItemId,
          plannedQty: r.suggested,
          dueDate: today,
          clientRef: keys.keyFor(act),
        ),
      );
      keys.settle(act);
      made++;
      ticks.update((x) => {...x}..remove(r.outputItemId));
    }
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, errorMessage(e, t));
  }
  bus.invalidate(factoryPathFamilies);
  busy.set(false);
  if (made > 0 && context.mounted) {
    DashToast.success(
      context,
      t.f(
        'factory.plan.created',
        '{{count}} draft order created',
        count: made,
        args: {'count': made},
      ),
    );
  }
}

class PlanBody extends ConsumerWidget {
  const PlanBody({required this.place, super.key});

  final ReadyPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(productionPlanProvider(place.branchId));
    final sel = ref.watch(planSelectionProvider(place.branchId));
    return DashDataTable<ProductionPlanRow>(
      key: const ValueKey('plan-table'),
      rows: q.value ?? const [],
      rowKey: (r) => r.outputItemId,
      loading: q.awaitingFirst,
      errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(productionPlanProvider(place.branchId)),
      retrying: q.isLoading,
      selectable: true,
      selectedKeys: sel,
      onSelectionChanged: (s) =>
          ref.read(planSelectionProvider(place.branchId).notifier).set(s),
      empty: DashEmptyState(
        icon: 'calendar-range',
        title: t.f(
          'factory.plan.empty',
          'Nothing to make. Stock covers the requests and stock levels.',
        ),
      ),
      columns: [
        DashColumn<ProductionPlanRow>(
          id: 'product',
          label: t.f('factory.plan.cols.product', 'Product'),
          text: (r) => r.name,
          cell: (context, r) => Text(r.name, style: DashType.bodyMedium),
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 3,
        ),
        _num(
          t.f('factory.plan.cols.onHand', 'On hand'),
          'on',
          (r) => r.onHand,
          f,
        ),
        DashColumn<ProductionPlanRow>(
          id: 'par',
          label: t.f('inventory.catalog.parMax', 'Order up to'),
          searchable: false,
          cell: (context, r) => FigureText(
            qtyWithUnit(f, math.max(r.parMin, r.parMax ?? 0), r.unit),
          ),
          numeric: true,
          minWidth: Space.xxl * 2 + Space.lg,
        ),
        _num(
          t.f('factory.plan.cols.requests', 'Requested'),
          'req',
          (r) => r.openRequests,
          f,
        ),
        _num(
          t.f('factory.plan.cols.planned', 'Planned'),
          'plan',
          (r) => r.planned,
          f,
        ),
        _num(t.f('factory.plan.cols.need', 'Need'), 'need', (r) => r.need, f),
        DashColumn<ProductionPlanRow>(
          id: 'batches',
          label: t.f('factory.plan.cols.batches', 'Batches'),
          searchable: false,
          cell: (context, r) => FigureText('${r.batches}'),
          numeric: true,
          minWidth: Space.xxl * 2,
        ),
        DashColumn<ProductionPlanRow>(
          id: 'suggested',
          label: t.f('factory.plan.cols.suggested', 'Suggested'),
          searchable: false,
          cell: (context, r) =>
              FigureText(qtyWithUnit(f, r.suggested, r.unit), bold: true),
          numeric: true,
          minWidth: Space.xxl * 2 + Space.lg,
        ),
        DashColumn<ProductionPlanRow>(
          id: 'ingredients',
          label: t.f('factory.plan.cols.ingredients', 'Ingredients'),
          searchable: false,
          cell: (context, r) => r.shortages.isEmpty
              ? Text(t.f('factory.plan.enough', 'Enough'))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final s in r.shortages)
                      Text(
                        t.f(
                          'factory.plan.shortLine',
                          'short: {{name}} {{qty}}',
                          args: {
                            'name': s.name,
                            'qty': qtyWithUnit(f, s.short, s.unit),
                          },
                        ),
                        style: DashType.small.copyWith(color: c.danger),
                      ),
                  ],
                ),
          minWidth: Space.xxl * 4,
        ),
      ],
    );
  }

  DashColumn<ProductionPlanRow> _num(
    String label,
    String id,
    double Function(ProductionPlanRow r) get,
    DashFormat f,
  ) => DashColumn<ProductionPlanRow>(
    id: id,
    label: label,
    searchable: false,
    cell: (context, r) => FigureText(f.fmtNumber(get(r))),
    numeric: true,
    minWidth: Space.xxl * 2,
  );
}
