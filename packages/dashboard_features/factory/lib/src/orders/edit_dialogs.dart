/// The two small edits of an open order: a draft's quantity, due date and
/// note (the inputs re-scale), and an in-progress order's added ingredient.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        ProductionInputEdit,
        ProductionOrder,
        UpdateProductionOrderRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';

/// The draft edit's inputs.
typedef EditForm = ({String qty, String? due, String note, bool busy});

final editFormProvider = NotifierProvider.autoDispose
    .family<FormCell<EditForm>, EditForm, ProductionOrderStart>(
      (k) => FormCell(
        () => (qty: k.qty, due: k.due, note: k.note, busy: false),
      ),
    );

/// What the draft edit starts from, as a value key.
typedef ProductionOrderStart = ({
  String id,
  String qty,
  String? due,
  String note,
});

ProductionOrderStart editStart(ProductionOrder o) => (
  id: o.id,
  qty: '${o.plannedQty}',
  due: o.dueDate,
  note: o.note ?? '',
);

Future<bool?> showEditOrderDialog(
  BuildContext context, {
  required ProductionOrder order,
  required String today,
}) => showDashDialog<bool>(
  context,
  builder: (_) => EditOrderDialog(order: order, today: today),
);

class EditOrderDialog extends ConsumerWidget {
  const EditOrderDialog({required this.order, required this.today, super.key});

  final ProductionOrder order;
  final String today;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    FormCell<EditForm> cell,
    EditForm form,
    double qty,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final bus = ref.read(realtimeBusProvider);
    final note = form.note.trim();
    cell.update((s) => (qty: s.qty, due: s.due, note: s.note, busy: true));
    try {
      await api.updateProductionOrder(
        id: order.id,
        body: UpdateProductionOrderRequest(
          plannedQty: qty,
          dueDate: form.due,
          note: note.isEmpty ? null : note,
          explicitNulls: {
            if (form.due == null) 'due_date',
            if (note.isEmpty) 'note',
          },
        ),
      );
      bus.invalidate(factoryPathFamilies);
      if (context.mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      cell.update((s) => (qty: s.qty, due: s.due, note: s.note, busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = editStart(order);
    final form = ref.watch(editFormProvider(key));
    final cell = ref.read(editFormProvider(key).notifier);
    final qty = parseQty(form.qty);
    return DashSurface(
      title: t.f('factory.order.edit', 'Edit'),
      description: '${order.reference} · ${order.outputName}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashFormField<String>(
                  label: t.f('factory.create.quantity', 'Quantity'),
                  description: fmtUnit(order.unit),
                  builder: (context, _) => FactoryNumberInput(
                    key: const ValueKey('edit-qty'),
                    value: form.qty,
                    semanticLabel: t.f('factory.create.quantity', 'Quantity'),
                    onChanged: (v) => cell.update(
                      (s) => (qty: v, due: s.due, note: s.note, busy: s.busy),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('edit-due'),
                  label: t.f('factory.create.due', 'Due'),
                  value: dashParseYmd(form.due),
                  today: dashParseYmd(today),
                  onChanged: (d) => cell.update(
                    (s) => (
                      qty: s.qty,
                      due: dashYmd(d),
                      note: s.note,
                      busy: s.busy,
                    ),
                  ),
                  onCleared: () => cell.update(
                    (s) => (qty: s.qty, due: null, note: s.note, busy: s.busy),
                  ),
                ),
              ),
            ],
          ),
          DashFormField<String>(
            label: t.f('factory.create.note', 'Note'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => DashTextInput(
              key: const ValueKey('edit-note'),
              value: form.note,
              semanticLabel: t.f('factory.create.note', 'Note'),
              minLines: 2,
              maxLines: 4,
              onChanged: (v) => cell.update(
                (s) => (qty: s.qty, due: s.due, note: v, busy: s.busy),
              ),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('edit-save'),
          label: t('common.save', defaultValue: 'Save'),
          loading: form.busy,
          onPressed: qty != null && qty > 0
              ? () => _save(context, ref, cell, form, qty)
              : null,
        ),
      ],
    );
  }
}

/// The added ingredient's inputs: the catalog item and the quantity used.
typedef AddInputForm = ({String? itemId, String qty, bool busy});

final addInputFormProvider = NotifierProvider.autoDispose
    .family<FormCell<AddInputForm>, AddInputForm, String>(
      (id) => FormCell(() => (itemId: null, qty: '', busy: false)),
    );

Future<bool?> showAddInputDialog(
  BuildContext context, {
  required ProductionOrder order,
  required String orgId,
}) => showDashDialog<bool>(
  context,
  builder: (_) => AddInputDialog(order: order, orgId: orgId),
);

class AddInputDialog extends ConsumerWidget {
  const AddInputDialog({required this.order, required this.orgId, super.key});

  final ProductionOrder order;
  final String orgId;

  Future<void> _add(
    BuildContext context,
    WidgetRef ref,
    FormCell<AddInputForm> cell,
    String itemId,
    double qty,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final bus = ref.read(realtimeBusProvider);
    cell.update((s) => (itemId: s.itemId, qty: s.qty, busy: true));
    try {
      await api.updateProductionOrder(
        id: order.id,
        body: UpdateProductionOrderRequest(
          inputs: [ProductionInputEdit(orgIngredientId: itemId, actualQty: qty)],
        ),
      );
      bus.invalidate(factoryPathFamilies);
      if (context.mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      cell.update((s) => (itemId: s.itemId, qty: s.qty, busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final form = ref.watch(addInputFormProvider(order.id));
    final cell = ref.read(addInputFormProvider(order.id).notifier);
    final catalog = ref.watch(factoryCatalogProvider(orgId)).value ?? const [];
    final onOrder = {for (final i in order.inputs) i.orgIngredientId};
    final item = catalog.firstWhereOrNull((i) => i.id == form.itemId);
    final qty = parseQty(form.qty);
    return DashSurface(
      title: t.f('factory.order.addInput', 'Add an ingredient'),
      description: '${order.reference} · ${order.outputName}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('add-input-item'),
            label: t.f('factory.order.ingredient', 'Ingredient'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: form.itemId,
            options: [
              for (final i in catalog)
                if (i.isActive &&
                    i.archivedAt == null &&
                    i.id != order.outputItemId &&
                    !onOrder.contains(i.id))
                  DashOption(
                    value: i.id,
                    label: i.name,
                    hint: fmtUnit(i.unit),
                    keywords: i.categoryName,
                  ),
            ],
            onChanged: (v) =>
                cell.update((s) => (itemId: v, qty: s.qty, busy: s.busy)),
          ),
          DashFormField<String>(
            label: t.f('factory.order.used', 'Used'),
            description: item == null ? null : fmtUnit(item.unit),
            builder: (context, _) => FactoryNumberInput(
              key: const ValueKey('add-input-qty'),
              value: form.qty,
              semanticLabel: t.f('factory.order.used', 'Used'),
              onChanged: (v) =>
                  cell.update((s) => (itemId: s.itemId, qty: v, busy: s.busy)),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('add-input-submit'),
          label: t.f('factory.order.addInput', 'Add an ingredient'),
          loading: form.busy,
          onPressed: item != null && qty != null && qty > 0
              ? () => _add(context, ref, cell, item.id, qty)
              : null,
        ),
      ],
    );
  }
}
