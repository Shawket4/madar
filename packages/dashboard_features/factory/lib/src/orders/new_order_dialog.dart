/// New production order (`factory-make.html`): product, quantity, due date
/// and a note, with the active recipe scaled to the quantity beside what the
/// factory holds (a short ingredient is flagged, never blocks) and the
/// ingredient, extra and planned batch cost under it.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        BranchStockRow,
        CreateProductionOrderRequest,
        ProductionBom,
        ProductionProduct;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/mini_table.dart';

/// The dialog's inputs.
class NewOrderForm {
  const NewOrderForm({
    this.productId,
    this.qty = '',
    this.due,
    this.note = '',
    this.busy = false,
  });

  final String? productId;
  final String qty;

  /// `YYYY-MM-DD`, null = no due date.
  final String? due;
  final String note;
  final bool busy;

  NewOrderForm copyWith({
    String? productId,
    String? qty,
    String? due,
    bool clearDue = false,
    String? note,
    bool? busy,
  }) => NewOrderForm(
    productId: productId ?? this.productId,
    qty: qty ?? this.qty,
    due: clearDue ? null : (due ?? this.due),
    note: note ?? this.note,
    busy: busy ?? this.busy,
  );
}

/// The form of one opening, per factory.
final newOrderFormProvider = NotifierProvider.autoDispose
    .family<
      FormCell<NewOrderForm>,
      NewOrderForm,
      ({String branchId, String? product, String today})
    >((k) => FormCell(() => NewOrderForm(productId: k.product, due: k.today)));

/// Opens the dialog; the created order's id once it was made.
Future<String?> showNewOrderDialog(
  BuildContext context, {
  required ReadyPlace place,
  required String today,
  String? productId,
}) => showDashDialog<String>(
  context,
  builder: (_) =>
      NewOrderDialog(place: place, today: today, productId: productId),
);

class NewOrderDialog extends ConsumerWidget {
  const NewOrderDialog({
    required this.place,
    required this.today,
    this.productId,
    super.key,
  });

  final ReadyPlace place;
  final String today;
  final String? productId;

  Future<void> _submit(
    BuildContext context,
    WidgetRef ref,
    FormCell<NewOrderForm> cell,
    NewOrderForm form,
    double qty,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final keys = ref.read(factoryAttemptKeysProvider);
    final bus = ref.read(realtimeBusProvider);
    final note = form.note.trim();
    final act = {
      'branch': place.branchId,
      'product': form.productId,
      'qty': qty,
      'due': form.due,
      'note': note,
    };
    cell.update((s) => s.copyWith(busy: true));
    try {
      final order = await api.createProductionOrder(
        branchId: place.branchId,
        body: CreateProductionOrderRequest(
          outputItemId: form.productId!,
          plannedQty: qty,
          dueDate: form.due,
          note: note.isEmpty ? null : note,
          clientRef: keys.keyFor(act),
        ),
      );
      keys.settle(act);
      bus.invalidate(factoryPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t.f(
          'factory.orders.created',
          '{{ref}} created',
          args: {'ref': ltr(order.reference)},
        ),
      );
      Navigator.of(context).pop(order.id);
    } on Object catch (e) {
      cell.update((s) => s.copyWith(busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final key = (branchId: place.branchId, product: productId, today: today);
    final form = ref.watch(newOrderFormProvider(key));
    final cell = ref.read(newOrderFormProvider(key).notifier);
    final products = ref.watch(
      productionProductsProvider((
        orgId: place.orgId,
        branchId: place.branchId,
      )),
    );
    final makeable = [
      for (final p in products.value ?? const <ProductionProduct>[])
        if (p.isProducible) p,
    ];
    final product = makeable.firstWhereOrNull(
      (p) => p.orgIngredientId == form.productId,
    );
    final qty = parseQty(form.qty);
    final hasBom = product?.activeBom != null;

    final bomAsync = product == null || !hasBom
        ? null
        : ref.watch(
            productionBomsProvider((
              orgId: place.orgId,
              branchId: place.branchId,
              outputItemId: product.orgIngredientId,
              includeInactive: false,
            )),
          );
    final bom = bomAsync?.value?.firstWhereOrNull((b) => b.isActive);
    final stock = ref.watch(factoryStockProvider(place.branchId)).value;
    final onHand = <String, double>{
      for (final s in stock ?? const <BranchStockRow>[])
        s.orgIngredientId: s.onHand,
    };
    final valid = product != null && hasBom && qty != null && qty > 0;
    final scaled = bom != null && qty != null && qty > 0
        ? scaleBom(bom, qty, onHand)
        : const <ScaledLine>[];
    final cost = bom == null || qty == null || qty <= 0
        ? null
        : plannedCost(scaled, bom.extraCostPerBatch, qty, bom.outputQty);

    return DashSurface(
      title: t.f('factory.create.title', 'New production order'),
      description: t.f(
        'factory.create.hint',
        'Choose what to make and how many. No request is needed.',
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('order-product'),
            label: t.f('factory.create.product', 'Product'),
            placeholder: t.f('factory.create.product', 'Product'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: form.productId,
            options: [
              for (final p in makeable)
                DashOption(
                  value: p.orgIngredientId,
                  label: p.name,
                  hint: p.activeBom == null
                      ? null
                      : t.f(
                          'factory.recipeVersion',
                          'Recipe version {{version}}',
                          args: {'version': p.activeBom!.version},
                        ),
                ),
            ],
            onChanged: (v) => cell.update((s) => s.copyWith(productId: v)),
          ),
          if (product != null && !hasBom)
            FactoryCallout(
              tone: DashTone.warning,
              text: t.f(
                'factory.create.noBom',
                'This product has no active recipe yet. Set one in Products and BOMs.',
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashFormField<String>(
                  label: t.f('factory.create.quantity', 'Quantity'),
                  description: product == null ? null : fmtUnit(product.unit),
                  builder: (context, _) => FactoryNumberInput(
                    key: const ValueKey('order-qty'),
                    value: form.qty,
                    semanticLabel: t.f('factory.create.quantity', 'Quantity'),
                    onChanged: (v) => cell.update((s) => s.copyWith(qty: v)),
                  ),
                ),
              ),
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('order-due'),
                  label: t.f('factory.create.due', 'Due'),
                  value: dashParseYmd(form.due),
                  today: dashParseYmd(today),
                  onChanged: (d) =>
                      cell.update((s) => s.copyWith(due: dashYmd(d))),
                  onCleared: () =>
                      cell.update((s) => s.copyWith(clearDue: true)),
                ),
              ),
            ],
          ),
          Text(
            t.f(
              'factory.create.forStockHint',
              "The output goes into the factory's own stock. Requests are filled from it later.",
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
          if (scaled.isNotEmpty && bom != null)
            _Preview(bom: bom, lines: scaled, cost: cost!),
          DashFormField<String>(
            label: t.f('factory.create.note', 'Note'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => DashTextInput(
              key: const ValueKey('order-note'),
              value: form.note,
              semanticLabel: t.f('factory.create.note', 'Note'),
              minLines: 2,
              maxLines: 4,
              onChanged: (v) => cell.update((s) => s.copyWith(note: v)),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('order-cancel'),
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('order-submit'),
          label: t.f('factory.create.submit', 'Create order'),
          loading: form.busy,
          onPressed: valid
              ? () => _submit(context, ref, cell, form, qty)
              : null,
        ),
      ],
    );
  }
}

/// The scaled recipe against the factory's stock, and the three figures.
class _Preview extends ConsumerWidget {
  const _Preview({required this.bom, required this.lines, required this.cost});

  final ProductionBom bom;
  final List<ScaledLine> lines;
  final PlannedCost cost;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        MiniTable(
          key: const ValueKey('order-preview'),
          columns: [
            MiniColumn(
              t.f(
                'factory.create.ingredientCol',
                'Ingredient (recipe version {{version}})',
                args: {'version': bom.version},
              ),
              flex: 2.4,
            ),
            MiniColumn(t.f('factory.create.needed', 'Needed'), numeric: true),
            MiniColumn(
              t.f('factory.create.onHand', 'On hand'),
              flex: 1.6,
              numeric: true,
            ),
          ],
          rows: [
            for (final l in lines)
              [
                Text(l.name),
                FigureText(qtyWithUnit(f, l.qty, l.unit)),
                l.short > 0
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FigureText(qtyWithUnit(f, l.onHand, l.unit)),
                          Text(
                            t.f(
                              'factory.create.shortBy',
                              'short {{qty}}',
                              args: {'qty': qtyWithUnit(f, l.short, l.unit)},
                            ),
                            key: ValueKey('order-short-${l.id}'),
                            style: DashType.small.copyWith(color: c.danger),
                          ),
                        ],
                      )
                    : FigureText(qtyWithUnit(f, l.onHand, l.unit)),
              ],
          ],
        ),
        DashSummaryLine(
          label: t.f('factory.create.ingredients', 'Ingredients'),
          value: f.fmtMoney(cost.ingredients),
        ),
        DashSummaryLine(
          label: t.f('factory.create.extraCost', 'Extra cost (gas and labour)'),
          value: f.fmtMoney(cost.extra),
        ),
        DashSummaryLine(
          emphasis: true,
          label: t.f('factory.create.plannedBatchCost', 'Planned batch cost'),
          value: f.fmtMoney(cost.total),
        ),
      ],
    );
  }
}
