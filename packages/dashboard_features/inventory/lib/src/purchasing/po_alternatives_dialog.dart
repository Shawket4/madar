/// The quotes for the same need side by side, the cheapest marked;
/// confirming one cancels the others with a note (web
/// `po-alternatives-dialog.tsx`).
library;

import 'package:dashboard_api/dashboard_api.dart' show PurchaseOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_labels.dart';
import 'po_actions.dart';
import 'purchasing_data.dart';

Future<void> showPoAlternativesDialog(BuildContext context, String orderId) =>
    DashDialog.show<void>(
      context,
      builder: (_) => PoAlternativesDialog(orderId: orderId),
    );

class PoAlternativesDialog extends ConsumerStatefulWidget {
  const PoAlternativesDialog({required this.orderId, super.key});

  final String orderId;

  @override
  ConsumerState<PoAlternativesDialog> createState() =>
      _PoAlternativesDialogState();
}

class _PoAlternativesDialogState extends ConsumerState<PoAlternativesDialog> {
  String _note = '';

  Future<void> _confirm(PurchaseOrder po) async {
    final done = await PoActions(context, ref).submit(
      po.id,
      cancelAlternativesNote: _note.trim().isEmpty ? null : _note.trim(),
    );
    if (done && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(poAlternativesProvider(widget.orderId));
    final rows = async.value ?? const <PurchaseOrder>[];
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
    );
    final busy = ref.watch(busyOrdersProvider);
    final totals = [for (final r in rows) ?r.total];
    final cheapest = rows.length > 1 && totals.isNotEmpty
        ? totals.reduce((a, b) => a < b ? a : b)
        : null;
    return DashDialog(
      title: t('inventory.purchasing.compareAlternatives'),
      description: t('inventory.purchasing.alternativesCancelled'),
      actions: const DashDialogActions.close(),
      children: [
        if (async.failedFirst)
          DashErrorState(
            message: errorMessage(async.error, t),
            onRetry: () =>
                ref.invalidate(poAlternativesProvider(widget.orderId)),
            retrying: async.isLoading,
          )
        else if (async.awaitingFirst)
          const DashSkeleton(height: Space.xxl * 4),
        for (final r in rows)
          Container(
            key: ValueKey('po-alt-${r.id}'),
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.hairline),
            ),
            child: Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.xs,
                    children: [
                      Wrap(
                        spacing: Space.sm,
                        runSpacing: Space.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            r.supplierName ?? '—',
                            style: DashType.bodyMedium.copyWith(
                              color: c.textPrimary,
                            ),
                          ),
                          Text(
                            poReference(id: r.id, reference: r.reference),
                            textDirection: TextDirection.ltr,
                            style: DashType.small.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                          DashStatusPill(
                            label: poStatusLabel(t, r.status),
                            tone: poTone(r.status),
                            small: true,
                          ),
                          if (cheapest != null && r.total == cheapest)
                            DashStatusPill(
                              label: t('inventory.purchasing.cheapest'),
                              tone: DashTone.success,
                              small: true,
                            ),
                        ],
                      ),
                      Text(
                        dashFigure(f.fmtMoney(r.total ?? 0)),
                        style: DashType.mono.copyWith(color: c.textPrimary),
                      ),
                    ],
                  ),
                ),
                if (canEdit && isRfq(r.status))
                  DashButton(
                    key: ValueKey('po-alt-confirm-${r.id}'),
                    label: t('inventory.purchasing.confirmThis'),
                    size: DashButtonSize.compact,
                    loading: busy.contains(r.id),
                    onPressed: () => _confirm(r),
                  ),
              ],
            ),
          ),
        DashTextAreaField(
          key: const ValueKey('po-alt-note'),
          label: t('inventory.purchasing.cancelAlternativesNote'),
          value: _note,
          minLines: 2,
          maxLines: 4,
          onChanged: (v) => setState(() => _note = v),
        ),
      ],
    );
  }
}
