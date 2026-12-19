/// Void a done order: the exact opposite of the completion is posted (the
/// made quantity leaves the factory's stock, the ingredients come back). Needs
/// `production.orders.void`, the 24-hour window and a note (the server also
/// refuses a blank note: `PRODUCTION_NOTE_REQUIRED`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ProductionOrder, VoidProductionRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';

/// The note typed and whether the call is running.
typedef VoidForm = ({String note, bool busy});

final voidFormProvider = NotifierProvider.autoDispose
    .family<FormCell<VoidForm>, VoidForm, String>(
      (id) => FormCell(() => (note: '', busy: false)),
    );

/// A voided order may not be sent without words.
bool voidNoteOk(String note) => note.trim().isNotEmpty;

Future<ProductionOrder?> showVoidDialog(
  BuildContext context, {
  required ProductionOrder order,
}) => showDashDialog<ProductionOrder>(
  context,
  builder: (_) => VoidDialog(order: order),
);

class VoidDialog extends ConsumerWidget {
  const VoidDialog({required this.order, super.key});

  final ProductionOrder order;

  Future<void> _void(
    BuildContext context,
    WidgetRef ref,
    FormCell<VoidForm> cell,
    String note,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final bus = ref.read(realtimeBusProvider);
    cell.update((s) => (note: s.note, busy: true));
    try {
      final out = await api.voidProductionOrder(
        id: order.id,
        body: VoidProductionRequest(note: note.trim()),
      );
      bus.invalidate(factoryPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t.f('factory.status.voided', 'Voided'),
      );
      Navigator.of(context).pop(out);
    } on Object catch (e) {
      cell.update((s) => (note: s.note, busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final form = ref.watch(voidFormProvider(order.id));
    final cell = ref.read(voidFormProvider(order.id).notifier);
    return DashSurface(
      title: t.f(
        'factory.void.title',
        'Void {{ref}}',
        args: {'ref': ltr(order.reference)},
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Text(
            t.f(
              'factory.void.body',
              'This posts the exact opposite of the completion: the {{qty}} made leave the factory stock and the ingredients come back. It can be done within 24 hours while the output is still in stock.',
              args: {
                'qty': qtyWithUnit(f, order.goodQty ?? 0, order.unit),
              },
            ),
          ),
          DashFormField<String>(
            label: t.f('factory.void.note', 'Why is it voided?'),
            requiredMark: true,
            builder: (context, _) => DashTextInput(
              key: const ValueKey('void-note'),
              value: form.note,
              semanticLabel: t.f('factory.void.note', 'Why is it voided?'),
              minLines: 2,
              maxLines: 4,
              onChanged: (v) => cell.update((s) => (note: v, busy: s.busy)),
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('void-cancel'),
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('void-confirm'),
          label: t.f('factory.void.confirm', 'Void and reverse'),
          variant: DashButtonVariant.destructive,
          loading: form.busy,
          onPressed: voidNoteOk(form.note)
              ? () => _void(context, ref, cell, form.note)
              : null,
        ),
      ],
    );
  }
}
