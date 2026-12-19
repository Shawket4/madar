/// Complete an order (`factory-complete.html`): the good and rejected
/// figures, each ingredient's Expected / Used / Difference from the server's
/// preview (debounced, writes nothing), the batch cost, the cost per unit
/// against the plan, the yield and the formula, the warnings, and "Plan the
/// shortfall". Confirm and post completes the order and then shows the
/// warnings the posting raised.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CompleteProductionRequest,
        ProductionCompleted,
        ProductionInputEdit,
        ProductionOrder,
        ProductionPreview,
        ProductionWarning;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/mini_table.dart';

/// The dialog's inputs: the typed good / rejected and each ingredient's used.
class CompleteForm {
  const CompleteForm({
    required this.good,
    required this.scrap,
    required this.used,
    this.plan = false,
    this.busy = false,
    this.last,
    this.done,
  });

  final String good;
  final String scrap;

  /// Ingredient id → the typed used quantity.
  final Map<String, String> used;
  final bool plan;
  final bool busy;

  /// The newest preview that answered (kept while the next one is asked).
  final ProductionPreview? last;

  /// What posting answered (the warnings step).
  final ProductionCompleted? done;

  CompleteForm copyWith({
    String? good,
    String? scrap,
    Map<String, String>? used,
    bool? plan,
    bool? busy,
    ProductionPreview? last,
    ProductionCompleted? done,
  }) => CompleteForm(
    good: good ?? this.good,
    scrap: scrap ?? this.scrap,
    used: used ?? this.used,
    plan: plan ?? this.plan,
    busy: busy ?? this.busy,
    last: last ?? this.last,
    done: done ?? this.done,
  );
}

/// What a dialog opening starts from, as a value key: the order and its saved
/// figures (`id|good|scrap|id:qty;…`).
typedef CompleteOpening = ({String orderId, String start});

CompleteOpening completeOpening(ProductionOrder o) => (
  orderId: o.id,
  start:
      '${o.goodQty ?? o.plannedQty}|${o.scrapQty ?? 0}|'
      '${inputsSignature({for (final i in o.inputs) i.orgIngredientId: i.actualQty})}',
);

/// The form of one opening, started from [CompleteOpening.start].
final completeFormProvider = NotifierProvider.autoDispose
    .family<FormCell<CompleteForm>, CompleteForm, CompleteOpening>((k) {
      final parts = k.start.split('|');
      return FormCell(
        () => CompleteForm(
          good: parts[0],
          scrap: parts[1],
          used: {
            for (final e in parseInputEdits(parts[2]))
              e.orgIngredientId: '${e.actualQty}',
          },
        ),
      );
    });

/// Opens the dialog for [order] (with its inputs); the completed order once
/// it was posted.
Future<ProductionOrder?> showCompleteDialog(
  BuildContext context, {
  required ProductionOrder order,
}) => showDashDialog<ProductionOrder>(
  context,
  builder: (_) => CompleteDialog(order: order),
);

/// The words of one warning.
String warningText(
  Translator t,
  DashFormat f,
  ProductionWarning w,
  Map<String, String> units,
) {
  final name = w.name ?? '';
  final qty = w.qty == null
      ? ''
      : qtyWithUnit(f, w.qty!, units[w.orgIngredientId]);
  return switch (w.code.value) {
    'OVERUSE' => t.f(
      'factory.complete.overuse',
      '{{name}}: {{qty}} more than the recipe expects.',
      args: {'name': name, 'qty': qty},
    ),
    'UNDERUSE' => t.f(
      'factory.complete.underuse',
      '{{name}}: {{qty}} less than the recipe expects.',
      args: {'name': name, 'qty': qty},
    ),
    'COST_MISSING' => t.f(
      'factory.complete.costMissing',
      '{{name}} has no cost yet. The output is posted without a cost and the average cost is left as it is.',
      args: {'name': name},
    ),
    _ => t.f(
      'factory.complete.inputShort',
      '{{name}} is short by {{qty}} at the factory. It will go below zero and be flagged.',
      args: {'name': name, 'qty': qty},
    ),
  };
}

class CompleteDialog extends ConsumerWidget {
  const CompleteDialog({required this.order, super.key});

  final ProductionOrder order;

  Future<void> _post(
    BuildContext context,
    WidgetRef ref,
    FormCell<CompleteForm> cell,
    CompleteForm form,
    double good,
    double scrap,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final keys = ref.read(factoryAttemptKeysProvider);
    final bus = ref.read(realtimeBusProvider);
    final inputs = _typedInputs(form);
    final act = {
      'order': order.id,
      'good': good,
      'scrap': scrap,
      'inputs': inputsSignature(inputs),
      'plan': form.plan,
    };
    cell.update((s) => s.copyWith(busy: true));
    try {
      final out = await api.completeProductionOrder(
        id: order.id,
        body: CompleteProductionRequest(
          goodQty: good,
          scrapQty: scrap,
          inputs: [
            for (final e in inputs.entries)
              ProductionInputEdit(orgIngredientId: e.key, actualQty: e.value),
          ],
          planShortfall: form.plan,
          clientRef: keys.keyFor(act),
        ),
      );
      keys.settle(act);
      bus.invalidate(factoryPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t.f(
          'factory.complete.posted',
          '{{ref}} posted',
          args: {'ref': out.order.reference},
        ),
      );
      if (out.warnings.isEmpty) {
        Navigator.of(context).pop(out.order);
      } else {
        cell.update((s) => s.copyWith(busy: false, done: out));
      }
    } on Object catch (e) {
      cell.update((s) => s.copyWith(busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  /// The used figures that parse.
  Map<String, double> _typedInputs(CompleteForm form) => {
    for (final e in form.used.entries)
      if (parseQty(e.value) case final v?) e.key: v,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final opening = completeOpening(order);
    final form = ref.watch(completeFormProvider(opening));
    final cell = ref.read(completeFormProvider(opening).notifier);
    final units = {for (final i in order.inputs) i.orgIngredientId: i.unit};

    final done = form.done;
    if (done != null) {
      return DashSurface(
        title: t.f(
          'factory.complete.posted',
          '{{ref}} posted',
          args: {'ref': done.order.reference},
        ),
        body: Column(
          key: const ValueKey('complete-warnings'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            for (final w in done.warnings)
              FactoryCallout(
                tone: DashTone.warning,
                text: warningText(t, f, w, units),
              ),
          ],
        ),
        actions: [
          DashButton(
            key: const ValueKey('complete-done'),
            label: t('common.done', defaultValue: 'Done'),
            onPressed: () => Navigator.of(context).pop(done.order),
          ),
        ],
      );
    }

    final good = parseQty(form.good);
    final scrap = parseQty(form.scrap) ?? 0;
    final used = _typedInputs(form);
    final asking = good != null && good > 0 && scrap >= 0;
    final key = (
      orderId: order.id,
      good: good ?? 0.0,
      scrap: scrap,
      inputs: inputsSignature(used),
    );
    if (asking) {
      ref.listen(completePreviewProvider(key), (_, next) {
        final p = next.value;
        if (p != null) cell.update((s) => s.copyWith(last: p));
      });
      ref.watch(completePreviewProvider(key));
    }
    final p = form.last;
    final unit = order.unit;
    final overUnder =
        p?.warnings.where((w) {
          final k = w.code.value;
          return k == 'OVERUSE' || k == 'UNDERUSE';
        }).toList() ??
        const <ProductionWarning>[];

    return DashSurface(
      title: t.f(
        'factory.complete.title',
        'Complete {{ref}}',
        args: {'ref': order.reference},
      ),
      description: t.f(
        'factory.complete.intro',
        '{{product}} · planned {{planned}} · started {{time}}. Check the figures before anything is posted.',
        args: {
          'product': order.outputName,
          'planned': f.fmtNumber(order.plannedQty),
          'time': order.started == null ? '—' : f.fmtTime(order.started!.at),
        },
      ),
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
                  label: t.f('factory.complete.good', 'Good'),
                  description:
                      '${f.fmtNumber(order.plannedQty)} ${fmtUnit(unit)}',
                  builder: (context, invalid) => FactoryNumberInput(
                    key: const ValueKey('complete-good'),
                    value: form.good,
                    invalid: invalid,
                    semanticLabel: t.f('factory.complete.good', 'Good'),
                    onChanged: (v) => cell.update((s) => s.copyWith(good: v)),
                  ),
                ),
              ),
              Expanded(
                child: DashFormField<String>(
                  label: t.f('factory.complete.rejected', 'Rejected'),
                  builder: (context, _) => FactoryNumberInput(
                    key: const ValueKey('complete-scrap'),
                    value: form.scrap,
                    semanticLabel: t.f('factory.complete.rejected', 'Rejected'),
                    onChanged: (v) => cell.update((s) => s.copyWith(scrap: v)),
                  ),
                ),
              ),
            ],
          ),
          if (good == null || good <= 0)
            FactoryCallout(
              key: const ValueKey('complete-zero'),
              tone: DashTone.warning,
              text: t.f(
                'factory.complete.zeroOutput',
                'Enter how many good units were made. A batch with no good output cannot be completed; cancel it and record the loss as waste.',
              ),
            ),
          MiniTable(
            key: const ValueKey('complete-table'),
            columns: [
              MiniColumn(
                t.f('factory.order.ingredient', 'Ingredient'),
                flex: 2,
              ),
              MiniColumn(
                t.f('factory.complete.expected', 'Expected'),
                numeric: true,
              ),
              MiniColumn(
                t.f('factory.complete.used', 'Used'),
                flex: 1.4,
                numeric: true,
              ),
              MiniColumn(
                t.f('factory.complete.difference', 'Difference'),
                numeric: true,
              ),
            ],
            rows: [
              for (final i in order.inputs)
                () {
                  final row = p?.inputs
                      .where((r) => r.orgIngredientId == i.orgIngredientId)
                      .firstOrNull;
                  final diff = row?.variance;
                  return [
                    Text(i.name),
                    FigureText(
                      row == null
                          ? '—'
                          : qtyWithUnit(f, row.expectedQty, i.unit),
                    ),
                    SizedBox(
                      width: Space.xxl * 2 + Space.lg,
                      child: FactoryNumberInput(
                        key: ValueKey('complete-used-${i.orgIngredientId}'),
                        value: form.used[i.orgIngredientId] ?? '',
                        semanticLabel:
                            '${t.f('factory.complete.used', 'Used')} ${i.name}',
                        onChanged: (v) => cell.update(
                          (s) => s.copyWith(
                            used: {...s.used, i.orgIngredientId: v},
                          ),
                        ),
                      ),
                    ),
                    FigureText(
                      diff == null
                          ? '—'
                          : diff == 0
                          ? '0'
                          : qtyWithUnit(f, diff, i.unit),
                      color: diff == null || diff == 0
                          ? null
                          : (diff > 0 ? c.danger : c.warning),
                    ),
                  ];
                }(),
            ],
          ),
          if (p != null) ...[
            DashSummaryLine(
              label: t.f('factory.complete.batchCost', 'Batch cost'),
              value: f.fmtMoney(p.totalCost),
            ),
            DashSummaryLine(
              label: t.f(
                'factory.complete.unitCost',
                'Cost per {{unit}}',
                args: {'unit': fmtUnit(unit)},
              ),
              value: p.plannedUnitCost == null
                  ? f.fmtMoney(p.unitCost)
                  : '${f.fmtMoney(p.unitCost)} · ${t.f('factory.complete.plannedLabel', 'planned')} ${f.fmtMoney(p.plannedUnitCost)}',
            ),
            DashSummaryLine(
              label: t.f('factory.complete.yield', 'Yield'),
              value: '${f.fmtPercent(p.yieldRatio)} · 100%',
            ),
            Text(
              t.f(
                'factory.complete.formula',
                'Ingredients {{ingredients}} + extra {{extra}} · {{total}} ÷ {{good}} good · {{good}} good of {{planned}} planned · {{scrap}} rejected',
                args: {
                  'ingredients': f.fmtMoney(p.consumedCost, currency: false),
                  'extra': f.fmtMoney(p.extraCost, currency: false),
                  'total': f.fmtMoney(p.totalCost, currency: false),
                  'good': f.fmtNumber(p.goodQty),
                  'planned': f.fmtNumber(p.plannedQty),
                  'scrap': f.fmtNumber(p.scrapQty),
                },
              ),
              key: const ValueKey('complete-formula'),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
            if (overUnder.isEmpty)
              Text(
                t.f(
                  'factory.complete.noOveruse',
                  'No overuse. Every ingredient matches what the recipe expects for {{qty}} made.',
                  args: {'qty': qtyWithUnit(f, p.goodQty + p.scrapQty, unit)},
                ),
                key: const ValueKey('complete-no-overuse'),
                style: DashType.small.copyWith(color: c.textMuted),
              ),
            for (final w in p.warnings)
              FactoryCallout(
                tone: DashTone.warning,
                text: warningText(t, f, w, units),
              ),
            if (p.shortfallQty > 0)
              DashCheckboxField(
                key: const ValueKey('complete-plan'),
                value: form.plan,
                onChanged: (v) => cell.update((s) => s.copyWith(plan: v)),
                label: t.f(
                  'factory.complete.planShortfall',
                  'Plan the shortfall as a new draft',
                ),
                description: t.f(
                  'factory.complete.shortfallHint',
                  '{{qty}} short of the plan',
                  args: {'qty': qtyWithUnit(f, p.shortfallQty, unit)},
                ),
              ),
          ],
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('complete-back'),
          label: t.f('factory.complete.back', 'Back'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('complete-confirm'),
          label: t.f('factory.complete.confirm', 'Confirm and post'),
          loading: form.busy,
          onPressed: good != null && good > 0 && scrap >= 0
              ? () => _post(context, ref, cell, form, good, scrap)
              : null,
        ),
      ],
    );
  }
}
