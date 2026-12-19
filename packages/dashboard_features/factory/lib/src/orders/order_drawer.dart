/// One production order (`factory-start.html`, `factory-complete.html`,
/// `factory-stock.html`): its ingredients against what the factory holds, the
/// used column editable while it is in progress, the timeline, and the steps
/// this person may take; a done order also shows what it posted, the batch
/// labels and Void.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CancelProductionRequest,
        ProductionInputEdit,
        ProductionOrder,
        ProductionOrderInput,
        ProductionStamp,
        UpdateProductionOrderRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/mini_table.dart';
import 'complete_dialog.dart';
import 'edit_dialogs.dart';
import 'labels.dart';
import 'void_dialog.dart';

/// Opens the drawer on order [orderId].
Future<void> showOrderDrawer(
  BuildContext context, {
  required String orderId,
  required ReadyPlace place,
  required String today,
}) => showDashSidePanel<void>(
  context,
  builder: (_) => OrderDrawer(orderId: orderId, place: place, today: today),
);

/// The typed Used figures of one order, by ingredient (only what was typed).
final usedEditsProvider = NotifierProvider.autoDispose
    .family<FormCell<Map<String, String>>, Map<String, String>, String>(
      (id) => FormCell(() => const {}),
    );

/// Whether any typed Used figure differs from the saved one.
bool usedIsDirty(ProductionOrder o, Map<String, String> typed) {
  for (final i in o.inputs) {
    final v = typed[i.orgIngredientId];
    if (v == null) continue;
    final n = parseQty(v);
    if (n != null && milli(n) != milli(i.actualQty)) return true;
  }
  return false;
}

/// The typed figures that changed, as the PATCH's inputs.
List<ProductionInputEdit> usedEdits(
  ProductionOrder o,
  Map<String, String> typed,
) => [
  for (final i in o.inputs)
    if (parseQty(typed[i.orgIngredientId] ?? '') case final n?)
      if (milli(n) != milli(i.actualQty))
        ProductionInputEdit(orgIngredientId: i.orgIngredientId, actualQty: n),
];

class OrderDrawer extends ConsumerWidget {
  const OrderDrawer({
    required this.orderId,
    required this.place,
    required this.today,
    super.key,
  });

  final String orderId;
  final ReadyPlace place;
  final String today;

  /// A step: run it, refresh, toast.
  Future<void> _step(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() run,
    String done,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      await run();
      bus.invalidate(factoryPathFamilies);
      if (context.mounted) DashToast.success(context, done);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _saveUsed(
    BuildContext context,
    WidgetRef ref,
    ProductionOrder o,
  ) async {
    final typed = ref.read(usedEditsProvider(o.id));
    final api = ref.read(apiProvider).production;
    final t = ref.read(tProvider);
    await _step(
      context,
      ref,
      () async {
        await api.updateProductionOrder(
          id: o.id,
          body: UpdateProductionOrderRequest(inputs: usedEdits(o, typed)),
        );
        ref.read(usedEditsProvider(o.id).notifier).set(const {});
      },
      t.f('factory.order.usedSaved', 'Saved'),
    );
  }

  Future<void> _complete(
    BuildContext context,
    WidgetRef ref,
    ProductionOrder o,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    var current = o;
    final typed = ref.read(usedEditsProvider(o.id));
    if (usedIsDirty(o, typed)) {
      try {
        await api.updateProductionOrder(
          id: o.id,
          body: UpdateProductionOrderRequest(inputs: usedEdits(o, typed)),
        );
        current = await api.getProductionOrder(id: o.id);
        ref.read(usedEditsProvider(o.id).notifier).set(const {});
      } on Object catch (e) {
        if (context.mounted) DashToast.error(context, errorMessage(e, t));
        return;
      }
    }
    if (!context.mounted) return;
    await showCompleteDialog(context, order: current);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(productionOrderProvider(orderId));
    final o = q.value;
    if (o == null) {
      return DashSurface(
        title: t.f('factory.orders.title', 'Production orders'),
        body: q.failedFirst
            ? DashErrorState(
                message: errorMessage(q.error, t),
                retrying: q.isLoading,
                onRetry: () => ref.invalidate(productionOrderProvider(orderId)),
              )
            : const DashSkeleton(width: Space.xxl * 6),
      );
    }
    return _Loaded(
      order: o,
      place: place,
      today: today,
      drawer: this,
    );
  }
}

class _Loaded extends ConsumerWidget {
  const _Loaded({
    required this.order,
    required this.place,
    required this.today,
    required this.drawer,
  });

  final ProductionOrder order;
  final ReadyPlace place;
  final String today;
  final OrderDrawer drawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = order;
    final status = o.status.value;
    final authz = ref.watch(authzProvider);
    final canEdit = authz.can(Cap.productionOrdersEdit);
    final canComplete = authz.can(Cap.productionOrdersComplete);
    final canVoid = authz.can(Cap.productionOrdersVoid);
    final canRead = authz.can(Cap.productionOrdersRead);
    final typed = ref.watch(usedEditsProvider(o.id));
    final dirty = usedIsDirty(o, typed);
    final voidUntil = o.voidUntil;
    final voidOpen =
        status == 'done' &&
        voidUntil != null &&
        voidUntil.isAfter(ref.watch(clockProvider)());
    final batches = o.bomOutputQty <= 0 ? 0 : o.plannedQty / o.bomOutputQty;

    final summary = t.f(
      'factory.order.summary',
      '{{location}} · {{product}} · {{qty}}',
      args: {
        'location': o.branchName,
        'product': o.outputName,
        'qty': qtyWithUnit(f, o.plannedQty, o.unit),
      },
    );

    return DashSurface(
      title: o.reference,
      titleTrailing: OrderStatusPill(status),
      description: o.dueDate == today
          ? '$summary · ${t.f('factory.order.dueTodaySuffix', 'due today')}'
          : summary,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          if (status == 'draft')
            Text(
              t.f(
                'factory.order.filledFrom',
                'Filled in from recipe version {{version}}: {{batches}}.',
                args: {
                  'version': o.bomVersion,
                  'batches': t.f(
                    'factory.batchOf',
                    '{{count}} batch of {{qty}}',
                    count: batches,
                    args: {
                      'count': f.fmtNumber(batches),
                      'qty': f.fmtNumber(o.bomOutputQty),
                    },
                  ),
                },
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
          if (status == 'in_progress')
            FactoryCallout(
              key: const ValueKey('order-frozen'),
              tone: DashTone.info,
              text: t.f(
                'factory.order.frozen',
                'Recipe version {{version}} is frozen on this order. Type what was really used.',
                args: {'version': o.bomVersion},
              ),
            ),
          if (o.shortfallOf != null)
            Text(
              t.f(
                'factory.order.shortfallOf',
                'Shortfall of {{ref}}',
                args: {'ref': o.shortfallOf},
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
          _InputsTable(
            order: o,
            typed: typed,
            editable: status == 'in_progress' && canEdit,
            onTyped: (id, v) => ref
                .read(usedEditsProvider(o.id).notifier)
                .update((s) => {...s, id: v}),
          ),
          if (status == 'in_progress' && canEdit)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: const ValueKey('order-add-input'),
                label: t.f('factory.order.addInput', 'Add an ingredient'),
                icon: 'plus',
                variant: DashButtonVariant.link,
                size: DashButtonSize.compact,
                onPressed: () =>
                    showAddInputDialog(context, order: o, orgId: place.orgId),
              ),
            ),
          _Totals(order: o),
          if (o.costMissing && status == 'done')
            FactoryCallout(
              tone: DashTone.warning,
              text: t.f(
                'factory.order.costMissing',
                'An ingredient has no cost yet, so this output carries no cost.',
              ),
            ),
          _Timeline(order: o),
          if (status == 'done') _Posting(order: o, place: place),
          if (voidOpen && canVoid)
            Text(
              t.f(
                'factory.order.voidUntil',
                'Can be voided until {{time}}',
                args: {'time': f.fmtDateTime(voidUntil)},
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
        ],
      ),
      actions: [
        if (status == 'done' && canRead)
          DashButton(
            key: const ValueKey('order-labels'),
            label: t.f('factory.order.printLabels', 'Print batch labels'),
            icon: 'printer',
            variant: DashButtonVariant.outline,
            onPressed: () => showLabelsDialog(context, order: o),
          ),
        if (voidOpen && canVoid)
          DashButton(
            key: const ValueKey('order-void'),
            label: t.f('factory.order.void', 'Void'),
            variant: DashButtonVariant.destructive,
            onPressed: () => showVoidDialog(context, order: o),
          ),
        if (isOpen(status) && canEdit)
          DashButton(
            key: const ValueKey('order-cancel'),
            label: t.f('factory.order.cancelOrder', 'Cancel order'),
            variant: DashButtonVariant.outline,
            onPressed: () async {
              final ok = await showDashConfirm(
                context,
                title: t.f(
                  'factory.order.cancelConfirm',
                  'Cancel {{ref}}? Nothing has been posted, so no stock changes.',
                  args: {'ref': ltr(o.reference)},
                ),
                confirmLabel: t.f('factory.order.cancelOrder', 'Cancel order'),
                destructive: true,
              );
              if (!ok || !context.mounted) return;
              await drawer._step(
                context,
                ref,
                () => ref
                    .read(apiProvider)
                    .production
                    .cancelProductionOrder(
                      id: o.id,
                      body: const CancelProductionRequest(),
                    ),
                t.f('factory.status.cancelled', 'Cancelled'),
              );
            },
          ),
        if (status == 'draft' && canEdit) ...[
          DashButton(
            key: const ValueKey('order-edit'),
            label: t.f('factory.order.edit', 'Edit'),
            variant: DashButtonVariant.outline,
            onPressed: () =>
                showEditOrderDialog(context, order: o, today: today),
          ),
          DashButton(
            key: const ValueKey('order-start'),
            label: t.f('factory.order.start', 'Start'),
            onPressed: () => drawer._step(
              context,
              ref,
              () => ref.read(apiProvider).production.startProductionOrder(id: o.id),
              t.f('factory.status.in_progress', 'In progress'),
            ),
          ),
        ],
        if (status == 'in_progress' && canEdit && dirty)
          DashButton(
            key: const ValueKey('order-save-used'),
            label: t('common.save', defaultValue: 'Save'),
            variant: DashButtonVariant.outline,
            onPressed: () => drawer._saveUsed(context, ref, o),
          ),
        if (status == 'in_progress' && canComplete)
          DashButton(
            key: const ValueKey('order-complete'),
            label: t.f('factory.order.complete', 'Complete'),
            onPressed: () => drawer._complete(context, ref, o),
          ),
      ],
    );
  }
}

/// Ingredient, Needed, Used and Value; a draft has no Used column.
class _InputsTable extends ConsumerWidget {
  const _InputsTable({
    required this.order,
    required this.typed,
    required this.editable,
    required this.onTyped,
  });

  final ProductionOrder order;
  final Map<String, String> typed;
  final bool editable;
  final void Function(String id, String value) onTyped;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = order;
    final open = isOpen(o.status.value);
    final showUsed = o.status.value != 'draft';

    Widget ingredient(ProductionOrderInput i) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(i.name),
            if (!i.fromBom)
              DashBadge(t.f('factory.order.added', 'Added'), outline: true),
          ],
        ),
        if (open && i.onHand != null)
          Text(
            t.f(
              'factory.order.onHandLine',
              'On hand: {{qty}}',
              args: {'qty': qtyWithUnit(f, i.onHand!, i.unit)},
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
        if (open && (i.short ?? 0) > 0)
          Text(
            t.f(
              'factory.order.shortLine',
              'short {{qty}}',
              args: {'qty': qtyWithUnit(f, i.short!, i.unit)},
            ),
            key: ValueKey('order-short-${i.orgIngredientId}'),
            style: DashType.small.copyWith(color: c.danger),
          ),
      ],
    );

    return MiniTable(
      key: const ValueKey('order-inputs'),
      columns: [
        MiniColumn(t.f('factory.order.ingredient', 'Ingredient'), flex: 2.2),
        MiniColumn(t.f('factory.order.needed', 'Needed'), numeric: true),
        if (showUsed)
          MiniColumn(
            t.f('factory.order.used', 'Used'),
            flex: editable ? 1.5 : 1,
            numeric: true,
          ),
        MiniColumn(t.f('factory.order.value', 'Value'), numeric: true),
      ],
      rows: [
        for (final i in o.inputs)
          [
            ingredient(i),
            FigureText(qtyWithUnit(f, i.expectedQty, i.unit)),
            if (showUsed)
              editable
                  ? SizedBox(
                      width: Space.xxl * 2 + Space.lg,
                      child: FactoryNumberInput(
                        key: ValueKey('order-used-${i.orgIngredientId}'),
                        value: typed[i.orgIngredientId] ?? '${i.actualQty}',
                        semanticLabel:
                            '${t.f('factory.order.used', 'Used')} ${i.name}',
                        onChanged: (v) => onTyped(i.orgIngredientId, v),
                      ),
                    )
                  : FigureText(qtyWithUnit(f, i.actualQty, i.unit)),
            FigureText(f.fmtMoney(i.value)),
          ],
      ],
    );
  }
}

/// Ingredients, extra and the batch cost (planned while open).
class _Totals extends ConsumerWidget {
  const _Totals({required this.order});

  final ProductionOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final o = order;
    final open = isOpen(o.status.value);
    int? ingredients = 0;
    for (final i in o.inputs) {
      final v = i.value;
      ingredients = (ingredients == null || v == null) ? null : ingredients + v;
    }
    final extra = open
        ? scaleExtra(o.extraCostPerBatch, o.plannedQty, o.bomOutputQty)
        : o.extraCost;
    return Column(
      key: const ValueKey('order-totals'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashSummaryLine(
          label: t.f('factory.order.ingredients', 'Ingredients'),
          value: f.fmtMoney(open ? ingredients : o.consumedCost ?? ingredients),
        ),
        DashSummaryLine(
          label: t.f('factory.order.extraCost', 'Extra cost (gas and labour)'),
          value: f.fmtMoney(extra),
        ),
        DashSummaryLine(
          emphasis: true,
          label: open
              ? t.f('factory.order.plannedBatchCost', 'Planned batch cost')
              : t.f('factory.complete.batchCost', 'Batch cost'),
          value: f.fmtMoney(open ? o.plannedBatchCost : o.totalCost),
        ),
      ],
    );
  }
}

/// Created, started, completed / cancelled / voided, each with who and when.
class _Timeline extends ConsumerWidget {
  const _Timeline({required this.order});

  final ProductionOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = order;
    final steps = <(String, String?, ProductionStamp?)>[
      (
        t.f('factory.order.timeline.created', 'Created for factory stock'),
        t.f(
          'factory.order.timeline.createdDetail',
          '{{qty}} {{product}} · no request needed',
          args: {'qty': f.fmtNumber(o.plannedQty), 'product': o.outputName},
        ),
        o.created,
      ),
      if (o.started != null)
        (
          t.f('factory.order.timeline.started', 'Started'),
          t.f(
            'factory.order.timeline.startedDetail',
            'Recipe frozen on the order',
          ),
          o.started,
        ),
      if (o.completed != null)
        (
          t.f('factory.order.timeline.completed', 'Completed and posted'),
          null,
          o.completed,
        ),
      if (o.cancelled != null)
        (
          t.f('factory.order.timeline.cancelled', 'Cancelled'),
          null,
          o.cancelled,
        ),
      if (o.voided != null)
        (
          t.f('factory.order.timeline.voided', 'Voided'),
          o.voidNote,
          o.voided,
        ),
    ];
    return Column(
      key: const ValueKey('order-timeline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        for (final (title, detail, stamp) in steps)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      stamp == null ? title : '$title · ${stamp.byName}',
                      style: DashType.bodyMedium,
                    ),
                    if (detail != null && detail.isNotEmpty)
                      Text(
                        detail,
                        style: DashType.small.copyWith(color: c.textMuted),
                      ),
                  ],
                ),
              ),
              if (stamp != null)
                Text(
                  f.fmtTime(stamp.at),
                  style: DashType.small.copyWith(color: c.textMuted),
                ),
            ],
          ),
      ],
    );
  }
}

/// What a done order posted (`factory-stock.html`'s lower panel).
class _Posting extends ConsumerWidget {
  const _Posting({required this.order, required this.place});

  final ProductionOrder order;
  final ReadyPlace place;

  String _signedQty(DashFormat f, double change, String unit) {
    final sign = change < 0 ? minusSign : '+';
    return '$sign${qtyWithUnit(f, change.abs(), unit)}';
  }

  String _signedMoney(DashFormat f, int? v) {
    if (v == null) return '—';
    final sign = v < 0 ? minusSign : '+';
    return '$sign${f.fmtMoney(v.abs())}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = order;
    final s = postingSummary(o);
    return DashCard(
      key: const ValueKey('order-posting'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(
            t.f(
              'factory.stock.posted',
              '{{location}} · posted {{time}} by {{name}}',
              args: {
                'location': o.branchName,
                'time': o.completed == null ? '—' : f.fmtTime(o.completed!.at),
                'name': o.completed?.byName ?? '—',
              },
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
          MiniTable(
            columns: [
              MiniColumn(
                t.f('factory.stock.itemAt', 'Item at the factory'),
                flex: 2,
              ),
              MiniColumn(
                t.f('factory.stock.change', 'Change'),
                numeric: true,
              ),
              MiniColumn(t.f('factory.stock.value', 'Value'), numeric: true),
            ],
            rows: [
              for (final r in s.rows)
                [
                  twoLines(
                    context,
                    r.name,
                    r.output
                        ? t.f(
                            'factory.stock.madeByLine',
                            'Made by {{ref}}',
                            args: {'ref': ltr(o.reference)},
                          )
                        : t.f(
                            'factory.stock.usedBy',
                            'Used by {{ref}}',
                            args: {'ref': ltr(o.reference)},
                          ),
                  ),
                  FigureText(_signedQty(f, r.change, r.unit)),
                  FigureText(_signedMoney(f, r.value)),
                ],
            ],
          ),
          DashSummaryLine(
            label: t.f(
              'factory.stock.ingredientsLeft',
              'Ingredients left the stock',
            ),
            value: s.ingredientsValue == null
                ? '—'
                : '$minusSign${f.fmtMoney(s.ingredientsValue)}',
          ),
          DashSummaryLine(
            label: t.f('factory.stock.outputCameIn', 'Output came in'),
            value: s.outputValue == null
                ? '—'
                : '+${f.fmtMoney(s.outputValue)}',
          ),
          if (s.extra != null)
            Text(
              t.f(
                'factory.stock.extraDiff',
                'The {{amount}} between them is the extra cost per batch (gas and labour).',
                args: {'amount': f.fmtMoney(s.extra)},
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}
