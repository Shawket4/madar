/// `/factory/orders/:orderId` (web `order-page.tsx`): one production order.
/// Draft to start, in progress to complete (what was really used is typed
/// here), done to read, print labels and void.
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
import 'package:go_router/go_router.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/page_parts.dart';
import '../shared/mini_table.dart';
import 'complete_dialog.dart';
import 'edit_dialogs.dart';
import 'labels.dart';
import 'void_dialog.dart';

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
    if (dashAmountRefused(v)) return true;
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

class ProductionOrderPage extends ConsumerWidget {
  const ProductionOrderPage({required this.orderId, super.key});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(productionOrderProvider(orderId));
    final o = q.value;
    return DashPageScope(
      branch: false,
      dates: false,
      child: o == null
          ? DashRecordPage(
              back: _back(context, ref, t, orderId),
              title: '',
              loading: q.awaitingFirst,
              error: q.failedFirst ? q.error : null,
              retrying: q.isLoading,
              onRetry: () => ref.invalidate(productionOrderProvider(orderId)),
              child: const SizedBox.shrink(),
            )
          : _Loaded(order: o),
    );
  }
}

DashBack _back(
  BuildContext context,
  WidgetRef ref,
  Translator t,
  String orderId,
) {
  final to = ref.dashBackTarget(
    productionOrderPath(orderId),
    context.scopedTo('/factory/orders'),
  );
  return DashBack(
    to: to,
    label: t.f('factory.orders.title', 'Production orders'),
    onBack: () => context.go(to),
  );
}

class _Loaded extends ConsumerStatefulWidget {
  const _Loaded({required this.order});

  final ProductionOrder order;

  @override
  ConsumerState<_Loaded> createState() => _LoadedState();
}

class _LoadedState extends ConsumerState<_Loaded> {
  bool _busy = false;

  /// A step: run it, refresh, toast. True when it worked.
  Future<bool> _step(Future<void> Function() run, [String? done]) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await run();
      bus.invalidate(factoryPathFamilies);
      if (mounted && done != null) DashToast.success(context, done);
      return true;
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(factoryPathFamilies);
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _saveUsed(ProductionOrder o) async {
    final typed = ref.read(usedEditsProvider(o.id));
    if (typed.values.any(dashAmountRefused)) {
      DashToast.error(context, ref.read(tProvider)('inputs.unreadable'));
      return false;
    }
    final edits = ref.read(usedEditsProvider(o.id).notifier);
    final api = ref.read(apiProvider).production;
    final t = ref.read(tProvider);
    return _step(() async {
      await api.updateProductionOrder(
        id: o.id,
        body: UpdateProductionOrderRequest(inputs: usedEdits(o, typed)),
      );
      // The order's own rows hold them now.
      ref.invalidate(productionOrderProvider(o.id));
      await ref.read(productionOrderProvider(o.id).future);
      edits.set(const {});
    }, t.f('common.saved', 'Saved'));
  }

  /// What was typed is saved first, so the figures the dialog previews are
  /// the ones on the order.
  Future<void> _complete(ProductionOrder o) async {
    if (usedIsDirty(o, ref.read(usedEditsProvider(o.id))) &&
        !await _saveUsed(o)) {
      return;
    }
    if (!mounted) return;
    final now = ref.read(productionOrderProvider(o.id)).value ?? o;
    await showCompleteDialog(context, order: now);
  }

  Future<void> _cancel(ProductionOrder o) async {
    final t = ref.read(tProvider);
    final sure = await dashConfirm(
      context,
      title: t.f(
        'factory.order.cancelTitle',
        'Cancel {{ref}}?',
        args: {'ref': ltr(o.reference)},
      ),
      text: t.f(
        'factory.order.cancelConfirm',
        'Nothing has been posted, so no stock changes.',
      ),
      verb: t.f('factory.order.cancelOrder', 'Cancel order'),
      danger: true,
    );
    if (!sure || !mounted) return;
    await _step(
      () => ref
          .read(apiProvider)
          .production
          .cancelProductionOrder(
            id: o.id,
            body: const CancelProductionRequest(),
          ),
      t.f('factory.status.cancelled', 'Cancelled'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final o = widget.order;
    final status = o.status.value;
    final today = f.businessDate();
    final authz = ref.watch(authzProvider);
    final canEdit = authz.can(Cap.productionOrdersEdit);
    final typed = ref.watch(usedEditsProvider(o.id));
    final dirty = usedIsDirty(o, typed);
    final voidUntil = o.voidUntil;
    final canVoid =
        status == 'done' &&
        authz.can(Cap.productionOrdersVoid) &&
        voidUntil != null &&
        voidUntil.isAfter(ref.watch(clockProvider)());
    final batches = o.bomOutputQty <= 0 ? 0 : o.plannedQty / o.bomOutputQty;
    final muted = DashType.small.copyWith(color: c.textSecondary);
    final due = o.dueDate;
    final dueToday =
        isOpen(status) && (due == null || due.compareTo(today) <= 0);

    final main = DashFormSection(
      title: status == 'done'
          ? t.f('factory.order.posted', 'What was posted')
          : t.f('factory.order.ingredients', 'Ingredients'),
      children: [
        if (isOpen(status)) ...[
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
                    'qty': qtyWithUnit(f, o.bomOutputQty, o.unit),
                  },
                ),
              },
            ),
            style: muted,
          ),
          if (status == 'in_progress')
            Text(
              t.f(
                'factory.order.frozen',
                'Recipe version {{version}} is frozen on this order. Type what was really used.',
                args: {'version': o.bomVersion},
              ),
              key: const ValueKey('order-frozen'),
              style: muted,
            ),
        ],
        if (o.shortfallOf != null)
          Text(
            t.f(
              'factory.order.shortfallOf',
              'Shortfall of {{ref}}',
              args: {'ref': o.shortfallOf},
            ),
            style: muted,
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
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              onPressed: () => showAddInputDialog(
                context,
                order: o,
                orgId: ref.read(orgIdProvider) ?? '',
              ),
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
        if (status == 'done') ...[
          _Posting(order: o),
          if (canVoid)
            Text(
              t.f(
                'factory.order.voidUntil',
                'Can be voided until {{time}}',
                args: {'time': f.fmtDateTime(voidUntil)},
              ),
              style: muted,
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashButton(
              key: const ValueKey('order-labels'),
              label: t.f('factory.order.printLabels', 'Print batch labels'),
              icon: 'printer',
              variant: DashButtonVariant.outline,
              onPressed: () => showLabelsDialog(context, order: o),
            ),
          ),
        ],
        if (o.note != null && o.note!.isNotEmpty)
          Text(o.note!, style: DashType.body.copyWith(color: c.textPrimary)),
        if (status == 'in_progress' && canEdit)
          DashSaveBar(
            dirty: dirty,
            busy: _busy && dirty,
            onSave: () => _saveUsed(o),
            onDiscard: () =>
                ref.read(usedEditsProvider(o.id).notifier).set(const {}),
          ),
      ],
    );
    final history = DashFormSection(
      title: t.f('inventory.purchasing.history', 'History'),
      children: [_Timeline(order: o)],
    );
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;

    return DashRecordPage(
      back: _back(context, ref, t, o.id),
      title: o.reference,
      status: OrderStatusPill(status),
      subtitle: [
        t.f(
          'factory.order.summary',
          '{{location}} · {{product}} · {{qty}}',
          args: {
            'location': o.branchName,
            'product': o.outputName,
            'qty': qtyWithUnit(f, o.plannedQty, o.unit),
          },
        ),
        if (dueToday)
          t.f('factory.order.dueTodaySuffix', 'due today')
        else if (due != null)
          dayLabel(f, due),
      ].join(' · '),
      primary: status == 'draft' && canEdit
          ? Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                DashButton(
                  key: const ValueKey('order-edit'),
                  label: t.f('factory.order.edit', 'Edit'),
                  icon: 'pencil',
                  variant: DashButtonVariant.outline,
                  onPressed: _busy
                      ? null
                      : () => showEditOrderDialog(
                          context,
                          order: o,
                          today: today,
                        ),
                ),
                DashButton(
                  key: const ValueKey('order-start'),
                  label: t.f('factory.order.start', 'Start'),
                  icon: 'play',
                  loading: _busy,
                  onPressed: () => _step(
                    () => ref
                        .read(apiProvider)
                        .production
                        .startProductionOrder(id: o.id),
                    t.f('factory.status.in_progress', 'In progress'),
                  ),
                ),
              ],
            )
          : status == 'in_progress' && authz.can(Cap.productionOrdersComplete)
          ? DashButton(
              key: const ValueKey('order-complete'),
              label: t.f('factory.order.complete', 'Complete'),
              icon: 'check-circle-2',
              onPressed: _busy ? null : () => _complete(o),
            )
          : null,
      more: [
        if (isOpen(status) && canEdit)
          DashAct(
            label: t.f('factory.order.cancelOrder', 'Cancel order'),
            icon: 'ban',
            danger: true,
            run: () => _cancel(o),
          ),
        if (canVoid)
          DashAct(
            label: t.f('factory.order.void', 'Void'),
            icon: 'rotate-ccw',
            danger: true,
            run: () => showVoidDialog(context, order: o),
          ),
      ],
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xl,
              children: [
                Expanded(flex: 2, child: main),
                Expanded(child: history),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xl,
              children: [main, history],
            ),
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
        MiniColumn(t.f('factory.order.ingredient', 'Ingredient')),
        MiniColumn(t.f('factory.order.needed', 'Needed'), numeric: true),
        if (showUsed)
          MiniColumn(t.f('factory.order.used', 'Used'), numeric: true),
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
        (t.f('factory.order.timeline.voided', 'Voided'), o.voidNote, o.voided),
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
                  dashFigure(f.fmtDateTime(stamp.at)),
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
  const _Posting({required this.order});

  final ProductionOrder order;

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
              MiniColumn(t.f('factory.stock.itemAt', 'Item at the factory')),
              MiniColumn(t.f('factory.stock.change', 'Change'), numeric: true),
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
