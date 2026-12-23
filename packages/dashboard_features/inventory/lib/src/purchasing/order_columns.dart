/// The purchase-order columns and what a row can do, wherever orders are
/// listed: Purchasing, and a supplier's own page.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, BranchKind, PurchaseOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_labels.dart';
import '../shared/page_parts.dart';
import 'po_actions.dart';
import 'purchasing_data.dart';

String _refOf(PurchaseOrder po) =>
    poReference(id: po.id, reference: po.reference);

/// [place]: under All branches, where each is delivered, with a factory's or
/// a warehouse's glyph ([places]). [supplier] false on a supplier's own page.
List<DashColumn<PurchaseOrder>> orderColumns(
  BuildContext context,
  WidgetRef ref, {
  bool place = false,
  bool supplier = true,
  List<Branch> places = const [],
}) {
  final t = ref.watch(tProvider);
  final f = ref.watch(formatProvider);
  final c = context.madarColors;
  final payables = ref.watch(poPayablesProvider);
  final kinds = {for (final b in places) b.id: b.kind};

  Widget name(String? v) => MadarClippedText(
    v ?? '—',
    textDirection: v == null ? null : dashTextDirectionOf(v),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: DashType.body.copyWith(
      color: v == null ? c.textMuted : c.textPrimary,
    ),
  );

  return [
    DashColumn(
      id: 'reference',
      label: t('inventory.purchasing.reference'),
      text: _refOf,
      cell: (context, po) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          Flexible(
            child: MadarClippedText(
              _refOf(po),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
          ),
          if (payables && (po.isLate ?? false))
            DashStatusPill(
              key: ValueKey('po-late-${po.id}'),
              label: t('inventory.purchasing.late'),
              tone: DashTone.danger,
              small: true,
            ),
        ],
      ),
      phone: DashPhoneRole.title,
      minWidth: Space.xxl * 4 + Space.lg,
    ),
    if (place)
      DashColumn(
        id: 'branch_name',
        label: t('inventory.purchasing.deliversTo'),
        text: (po) => po.branchName ?? '—',
        cell: (context, po) {
          final icon = switch (kinds[po.branchId]) {
            BranchKind.factory_ => 'factory',
            BranchKind.warehouse => 'warehouse',
            _ => null,
          };
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs + DashMetrics.hair,
            children: [
              if (icon != null)
                DashIcon(icon, size: IconSize.xs, color: c.textSecondary),
              Flexible(child: name(po.branchName)),
            ],
          );
        },
        minWidth: Space.xxl * 3 + Space.lg,
      ),
    if (supplier)
      DashColumn(
        id: 'supplier_name',
        label: t('inventory.purchasing.supplier'),
        text: (po) => po.supplierName ?? '',
        cell: (context, po) => name(po.supplierName),
        minWidth: Space.xxl * 4 + Space.lg,
      ),
    DashColumn(
      id: 'status',
      label: t('inventory.purchasing.status'),
      text: (po) => poStatusLabel(t, po.status),
      cell: (context, po) => DashStatusPill(
        label: poStatusLabel(t, po.status),
        tone: poTone(po.status),
      ),
      // Wide enough for "Partially received" in its pill.
      minWidth: Space.xxl * 5 + Space.sm,
    ),
    if (payables)
      DashColumn(
        id: 'total',
        label: t('inventory.purchasing.grandTotal'),
        text: (po) => f.fmtMoney(po.total ?? 0),
        sortValue: (po) => po.total ?? 0,
        numeric: true,
        // "EGP 11,200.00" whole.
        minWidth: Space.xxl * 4 + Space.sm,
      ),
    DashColumn(
      id: 'expected_at',
      label: t('inventory.purchasing.expectedAt'),
      text: (po) => f.fmtDate(po.expectedAt),
      sortValue: (po) => po.expectedAt?.millisecondsSinceEpoch ?? 0,
      numeric: true,
      minWidth: Space.xxl * 4 + Space.sm,
    ),
    DashColumn(
      id: 'created_at',
      label: t('inventory.purchasing.createdAt'),
      text: (po) => f.fmtDate(po.createdAt),
      sortValue: (po) => po.createdAt.millisecondsSinceEpoch,
      // Every place and the totals leave no room for it: under Columns.
      initiallyHidden: place && payables,
      numeric: true,
      minWidth: Space.xxl * 4 + Space.sm,
    ),
  ];
}

/// The one next step of an order as a small button, or null.
PoStep? _nextOf(List<PoStep> steps) => const [
  PoStep.approve,
  PoStep.submit,
  PoStep.receive,
].where(steps.contains).firstOrNull;

String _stepWords(Translator t, PoStep step, String status) => switch (step) {
  PoStep.approve => t('inventory.purchasing.approve'),
  PoStep.submit => t('inventory.purchasing.placeOrder'),
  _ => receiveWords(t, status),
};

/// A row's next step as a button and the rest behind the dots; all of them
/// are on the order's page too.
class OrderRowActions extends ConsumerWidget {
  const OrderRowActions({required this.po, super.key});

  final PurchaseOrder po;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    // Rights and the module decide the steps: follow them.
    ref
      ..watch(authzProvider)
      ..watch(poPayablesProvider);
    final act = PoActions(context, ref);
    final steps = act.stepsOf(po.status);
    final next = _nextOf(steps);
    final reference = _refOf(po);
    bool has(PoStep s) => steps.contains(s);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        if (next != null)
          DashButton(
            key: ValueKey('po-next-${po.id}'),
            label: _stepWords(t, next, po.status),
            icon: switch (next) {
              PoStep.approve => 'check',
              PoStep.submit => 'send-horizonal',
              _ => 'package-check',
            },
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            loading: ref.watch(
              busyOrdersProvider.select((b) => b.contains(po.id)),
            ),
            onIntent: next == PoStep.receive
                ? () => ref.warm(purchaseOrderProvider(po.id))
                : null,
            onPressed: () => switch (next) {
              PoStep.approve => act.approve(po.id),
              PoStep.submit => act.submit(po.id),
              _ => act.receive(po.id),
            },
          ),
        DashRowMenu(
          key: ValueKey('po-menu-${po.id}'),
          name: reference,
          acts: [
            DashAct(
              label: t('inventory.purchasing.viewOrder'),
              onIntent: () => ref.warm(purchaseOrderProvider(po.id)),
              run: () => ref.openRecord(context, orderPath(po.id)),
            ),
            if (has(PoStep.receive) && next != PoStep.receive)
              DashAct(
                label: receiveWords(t, po.status),
                run: () => act.receive(po.id),
              ),
            if (has(PoStep.edit))
              DashAct(
                label: t('inventory.purchasing.editOrder'),
                run: () => act.edit(po.id),
              ),
            if (has(PoStep.send)) ...[
              DashAct(
                label: t('inventory.purchasing.sendPdf'),
                run: () => act.sendById(po.id, whatsapp: false),
              ),
              DashAct(
                label: t('inventory.purchasing.sendWhatsapp'),
                run: () => act.sendById(po.id, whatsapp: true),
              ),
            ],
            if (has(PoStep.reject))
              DashAct(
                label: t('inventory.purchasing.reject'),
                run: () => act.reject(po.id, reference),
              ),
            if (has(PoStep.closeShort))
              DashAct(
                label: t('inventory.purchasing.closeShort'),
                run: () => act.closeShort(po.id, reference),
              ),
            if (has(PoStep.cancel))
              DashAct(
                label: t('inventory.purchasing.cancel'),
                danger: true,
                run: () => act.cancel(po.id, reference),
              ),
          ],
        ),
      ],
    );
  }
}

/// The widest row's actions: its button's label measured, plus the ⋮.
double orderActionsWidth(
  BuildContext context,
  WidgetRef ref,
  List<PurchaseOrder> rows,
) {
  final t = ref.read(tProvider);
  final act = PoActions(context, ref);
  final style = DashType.meta.copyWith(fontWeight: FontWeight.w500);
  final words = {
    for (final po in rows)
      if (_nextOf(act.stepsOf(po.status)) case final s?)
        _stepWords(t, s, po.status),
  };
  var widest = 0.0;
  for (final w in words) {
    final p = TextPainter(
      text: TextSpan(text: w, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    if (p.width > widest) widest = p.width;
    p.dispose();
  }
  final button = widest == 0
      ? 0.0
      : widest + Space.md * 2 + IconSize.sm + Space.sm + Space.xs * 2;
  return button + DashMetrics.target + Space.lg;
}
