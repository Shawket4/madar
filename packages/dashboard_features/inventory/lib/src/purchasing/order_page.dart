/// `/inventory/purchasing/:orderId` (web `order-page.tsx`): one purchase
/// order. Its lines, what arrived and what went back, its history, and every
/// step open to this person: the next one is the main button, the rest are in
/// the ⋮ menu.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show GoodsReceipt, OrgIngredient, PurchaseOrderFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/page_parts.dart';
import 'po_actions.dart';
import 'po_alternatives_dialog.dart';
import 'purchasing_data.dart';
import 'return_dialog.dart';

/// The server's total; summed from the lines for a server that sends none.
int orderTotalOf(PurchaseOrderFull po) =>
    po.total ?? po.lines.fold<int>(0, (s, l) => s + l.lineCost);

class OrderPage extends ConsumerWidget {
  const OrderPage({required this.orderId, super.key});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final async = ref.watch(purchaseOrderProvider(orderId));
    final po = async.value;
    // Every step's effect shows as soon as it lands.
    final receipts = ref.watch(poReceiptsProvider(orderId));
    final authz = ref.watch(authzProvider);
    final payables = ref.watch(poPayablesProvider);
    final act = PoActions(context, ref);
    final steps = po == null ? const <PoStep>[] : act.stepsOf(po.status);
    bool has(PoStep s) => steps.contains(s);
    final reference = po == null
        ? ''
        : poReference(id: po.id, reference: po.reference);
    final busy = ref.watch(
      busyOrdersProvider.select((b) => b.contains(orderId)),
    );
    final total = po == null ? 0 : orderTotalOf(po);
    final received =
        po?.status == 'received' || po?.status == 'partially_received';
    final overLine = po?.approvalLine != null && total > po!.approvalLine!;
    final canBill =
        payables &&
        authz.can(Cap.purchasingBillsCreate) &&
        received &&
        po?.supplierId != null;
    void bill() => ref.openRecord(context, '/inventory/payables', {
      'forOrder': orderId,
    });

    // One main button: the next thing this order waits for.
    final next = [
      PoStep.approve,
      PoStep.submit,
      PoStep.receive,
    ].where(has).firstOrNull;
    final primary = switch (next) {
      PoStep.approve => DashButton(
        key: const ValueKey('po-page-approve'),
        label: t('inventory.purchasing.approve'),
        icon: 'check',
        loading: busy,
        onPressed: () => act.approve(orderId),
      ),
      PoStep.submit => DashButton(
        key: const ValueKey('po-page-submit'),
        label: overLine && !authz.can(Cap.purchasingOrdersApprove)
            ? t('inventory.purchasing.submitForApproval')
            : t('inventory.purchasing.placeOrder'),
        icon: 'send-horizonal',
        loading: busy,
        onPressed: () => act.submit(orderId),
      ),
      PoStep.receive => DashButton(
        key: const ValueKey('po-page-receive'),
        label: receiveWords(t, po!.status),
        icon: 'package-check',
        onPressed: () => act.receive(orderId),
      ),
      _ when canBill => DashButton(
        key: const ValueKey('po-page-bill'),
        label: t('payables.action.createBillShort'),
        icon: 'file-text',
        onPressed: bill,
      ),
      _ => null,
    };
    final edit = has(PoStep.edit)
        ? DashButton(
            key: const ValueKey('po-page-edit'),
            label: t('common.edit'),
            icon: 'pencil',
            variant: DashButtonVariant.outline,
            onPressed: busy ? null : () => act.edit(orderId),
          )
        : null;

    return DashPageScope(
      branch: false,
      dates: false,
      child: DashRecordPage(
        back: recordBack(
          context,
          ref,
          path: orderPath(orderId),
          fallback: '/inventory/purchasing',
          label: t('inventory.purchasing.title'),
        ),
        title: reference,
        status: po == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: [
                  DashStatusPill(
                    label: poStatusLabel(t, po.status),
                    tone: poTone(po.status),
                  ),
                  if (po.isLate ?? false)
                    DashStatusPill(
                      key: const ValueKey('po-page-late'),
                      label: t('inventory.purchasing.late'),
                      tone: DashTone.danger,
                      small: true,
                    ),
                ],
              ),
        subtitleWidget: po == null
            ? null
            : _Subtitle(
                po: po,
                canOpenSupplier: authz.can(Cap.purchasingSuppliersRead),
              ),
        primary: edit == null
            ? primary
            : Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [edit, ?primary],
              ),
        more: [
          if (po != null) ...[
            if (has(PoStep.receive) && next != PoStep.receive)
              DashAct(
                label: receiveWords(t, po.status),
                run: () => act.receive(orderId),
              ),
            if (canBill && next != null)
              DashAct(
                label: t('payables.action.createBillShort'),
                run: bill,
              ),
            if (has(PoStep.reject))
              DashAct(
                label: t('inventory.purchasing.reject'),
                run: () => act.reject(orderId, reference),
              ),
            if (has(PoStep.send)) ...[
              DashAct(
                label: isRfq(po.status)
                    ? t('inventory.purchasing.rfqPdf')
                    : t('inventory.purchasing.sendPdf'),
                run: () => act.send(po, whatsapp: false),
              ),
              DashAct(
                label: t('inventory.purchasing.sendWhatsapp'),
                run: () => act.send(po, whatsapp: true),
              ),
            ],
            if (payables &&
                authz.can(Cap.purchasingOrdersCreate) &&
                isRfq(po.status))
              DashAct(
                label: t('inventory.purchasing.addAlternative'),
                run: () => act.alternative(orderId),
              ),
            if (has(PoStep.returnGoods))
              DashAct(
                label: t('inventory.purchasing.newReturn'),
                run: () => showReturnDialog(
                  context,
                  branchId: po.branchId,
                  poId: po.id,
                ),
              ),
            if (has(PoStep.closeShort))
              DashAct(
                label: t('inventory.purchasing.closeShort'),
                run: () => act.closeShort(orderId, reference),
              ),
            if (has(PoStep.cancel))
              DashAct(
                label: t('inventory.purchasing.cancel'),
                danger: true,
                run: () => act.cancel(orderId, reference),
              ),
          ],
        ],
        loading: async.awaitingFirst,
        error: async.failedFirst ? async.error : null,
        onRetry: () => ref.invalidate(purchaseOrderProvider(orderId)),
        retrying: async.isLoading,
        child: po == null
            ? const SizedBox.shrink()
            : RecordColumns(
                main: [
                  if (po.status == 'to_approve')
                    _ApprovalPanel(
                      po: po,
                      total: total,
                      canApprove: authz.can(Cap.purchasingOrdersApprove),
                    ),
                  DashFormSection(
                    title: t('inventory.purchasing.lines'),
                    children: [_LinesTable(po: po, total: total)],
                  ),
                  DashFormSection(
                    title: t('inventory.purchasing.deliveries'),
                    children: [
                      if (receipts.failedFirst)
                        DashErrorState(
                          message: errorMessage(receipts.error, t),
                          onRetry: () =>
                              ref.invalidate(poReceiptsProvider(orderId)),
                          retrying: receipts.isLoading,
                        )
                      else if (receipts.awaitingFirst)
                        const DashSkeleton(height: Space.xxl * 2)
                      else if (receipts.value?.isEmpty ?? true)
                        Text(
                          t('inventory.purchasing.noDeliveries'),
                          key: const ValueKey('po-page-no-deliveries'),
                          style: DashType.body.copyWith(color: c.textSecondary),
                        )
                      else
                        for (final r in receipts.value!) _Delivery(receipt: r),
                    ],
                  ),
                ],
                side: [
                  DashFormSection(
                    title: t('common.details'),
                    children: [
                      _Details(po: po, payables: payables),
                      if (po.alternativeGroupId != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: DashButton(
                            key: const ValueKey('po-page-compare'),
                            label: t(
                              'inventory.purchasing.compareAlternatives',
                            ),
                            icon: 'scale',
                            variant: DashButtonVariant.outline,
                            size: DashButtonSize.compact,
                            onPressed: () =>
                                showPoAlternativesDialog(context, orderId),
                          ),
                        ),
                    ],
                  ),
                  DashFormSection(
                    title: t('inventory.purchasing.history'),
                    children: [
                      _Timeline(
                        stamps: poTimeline(
                          t,
                          po,
                          receipts.value ?? const <GoodsReceipt>[],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

/// The supplier (its page, for who may open it) and where it goes.
class _Subtitle extends ConsumerWidget {
  const _Subtitle({required this.po, required this.canOpenSupplier});

  final PurchaseOrderFull po;
  final bool canOpenSupplier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final style = DashType.body.copyWith(color: c.textSecondary);
    final id = po.supplierId;
    final name = po.supplierName ?? t('inventory.purchasing.noSupplier');
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (id != null && canOpenSupplier)
          DashPressable(
            key: const ValueKey('po-page-supplier'),
            onTap: () => ref.openRecord(context, supplierPath(id)),
            to: supplierPath(id),
            semanticLabel: name,
            builder: (context, s) => Text(
              name,
              style: style.copyWith(decoration: TextDecoration.underline),
            ),
          )
        else
          Text(name, style: style),
        if (po.branchName != null)
          Text(
            ' · ${t('inventory.purchasing.deliverToLine', args: {'place': po.branchName!})}',
            style: style,
          ),
      ],
    );
  }
}

/// Why it waits: the total against the approval line, and who sent it.
class _ApprovalPanel extends ConsumerWidget {
  const _ApprovalPanel({
    required this.po,
    required this.total,
    required this.canApprove,
  });

  final PurchaseOrderFull po;
  final int total;
  final bool canApprove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final line = po.approvalLine;
    final over = line == null ? 0 : total - line;
    return DashCard(
      key: const ValueKey('po-page-approval'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          DashSummaryLine(
            label: t('inventory.purchasing.orderTotal'),
            value: f.fmtMoney(total),
            emphasis: true,
          ),
          if (line != null)
            DashSummaryLine(
              label: t('inventory.purchasing.approvalLine'),
              value: f.fmtMoney(line),
            ),
          if (po.submittedAt != null)
            Text(
              stamped(
                t,
                'inventory.purchasing.submittedBy',
                name: po.submittedByName,
                when: f.fmtDateTime(po.submittedAt),
              ),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          if (over > 0)
            Text(
              t(
                canApprove
                    ? 'inventory.purchasing.overLineBy'
                    : 'inventory.purchasing.overLineWaits',
                args: {'amount': f.fmtMoney(over)},
              ),
              style: DashType.body.copyWith(color: c.textPrimary),
            ),
        ],
      ),
    );
  }
}

class _LinesTable extends ConsumerWidget {
  const _LinesTable({required this.po, required this.total});

  final PurchaseOrderFull po;
  final int total;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final archived = watchArchivedIds(ref);
    final closed = po.closedShort ?? false;
    final arrived =
        po.status != 'draft' || po.lines.any((l) => l.quantityReceived > 0);
    String qty(num n, String unit) =>
        '${f.fmtNumber(n)} ${poUnitWord(t, unit)}';
    return DashSheetTable(
      key: const ValueKey('po-page-lines'),
      compact: true,
      columns: [
        DashSheetColumn(t('inventory.purchasing.item'), minWidth: 140),
        DashSheetColumn(t('inventory.purchasing.qtyOrdered'), figures: true),
        if (arrived) ...[
          DashSheetColumn(t('inventory.purchasing.receivedQty'), figures: true),
          DashSheetColumn(t('inventory.purchasing.backorder'), figures: true),
        ],
        DashSheetColumn(
          t('inventory.purchasing.lineTotalShort'),
          figures: true,
        ),
      ],
      rows: [
        for (final l in po.lines)
          DashSheetRow([
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: Space.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l.ingredientName,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    if (archived.contains(l.orgIngredientId))
                      const ArchivedBadge(),
                  ],
                ),
                if ((l.quantityReturned ?? 0) > 0 ||
                    (l.quantityToReplace ?? 0) > 0)
                  Text(
                    [
                      if ((l.quantityReturned ?? 0) > 0)
                        '${t('inventory.purchasing.returned')}: ${qty(l.quantityReturned!, l.purchaseUnit)}',
                      if ((l.quantityToReplace ?? 0) > 0)
                        '${t('inventory.purchasing.outcomeReplacement')}: ${qty(l.quantityToReplace!, l.purchaseUnit)}',
                    ].join(' · '),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
            qty(l.quantityOrdered, l.purchaseUnit),
            if (arrived) ...[
              f.fmtNumber(l.quantityReceived),
              // Closed without the rest: nothing more is awaited.
              f.fmtNumber(closed ? 0 : poLineBackorder(l)),
            ],
            f.fmtMoney(l.lineCost),
          ], key: ValueKey('po-page-line-${l.id}')),
        DashSheetRow.total([
          t('inventory.purchasing.grandTotal'),
          null,
          if (arrived) ...[null, null],
          f.fmtMoney(total),
        ]),
      ],
    );
  }
}

/// One delivery (or return): when, who, and what each line cost.
class _Delivery extends ConsumerWidget {
  const _Delivery({required this.receipt});

  final GoodsReceipt receipt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = receipt;
    final org = ref.watch(orgIdProvider);
    // A delivery is kept in the ingredient's own unit, which the receipt
    // doesn't repeat.
    final units = {
      if (org != null)
        for (final i
            in ref.watch(inventoryCatalogProvider(org)).value ??
                const <OrgIngredient>[])
          i.id: i.unit,
    };
    final small = DashType.small.copyWith(color: c.textSecondary);
    return Container(
      key: ValueKey('po-page-delivery-${r.id}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.md,
              vertical: Space.sm,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.sm,
              runSpacing: Space.xs,
              children: [
                Text(
                  dashFigure(f.fmtDateTime(r.receivedAt)),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                if (r.isReturn)
                  DashStatusPill(
                    label: t('inventory.purchasing.return'),
                    tone: DashTone.danger,
                    small: true,
                  ),
                if (r.deliveryNoteRef != null && r.deliveryNoteRef!.isNotEmpty)
                  Text(
                    '${t('inventory.purchasing.deliveryNote')}: '
                    '${r.deliveryNoteRef}',
                    style: small,
                  ),
                if (r.receivedByName != null)
                  Text(r.receivedByName!, style: small),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          DashSheetTable(
            compact: true,
            bare: true,
            columns: [
              DashSheetColumn(t('inventory.purchasing.item'), minWidth: 120),
              DashSheetColumn(
                t('inventory.purchasing.receivedQty'),
                figures: true,
              ),
              DashSheetColumn(
                t('inventory.purchasing.lineTotalShort'),
                figures: true,
              ),
              DashSheetColumn(
                t('inventory.movements.cost'),
                figures: true,
              ),
            ],
            rows: [
              for (final l in r.lines)
                DashSheetRow([
                  l.ingredientName,
                  qtyWithUnit(f, l.quantity, units[l.orgIngredientId]),
                  l.lineCost == null ? '—' : f.fmtMoney(l.lineCost),
                  _perUnit(t, f, l.unitCostExact ?? l.unitCost, units[l.orgIngredientId]),
                ]),
            ],
          ),
        ],
      ),
    );
  }

  static String _perUnit(
    Translator t,
    DashFormat f,
    num? cost,
    String? unit,
  ) => cost == null
      ? '—'
      : t(
          'inventory.purchasing.costPerUnit',
          args: {
            'cost': f.fmtMoney(cost, maxFractionDigits: 6),
            'unit': unit == null
                ? t('inventory.purchasing.unitWord')
                : fmtUnit(unit),
          },
        );
}

class _Details extends ConsumerWidget {
  const _Details({required this.po, required this.payables});

  final PurchaseOrderFull po;
  final bool payables;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    String orDash(String? v) => v == null || v.isEmpty ? '—' : v;
    return FactGrid(
      facts: [
        (
          t('inventory.purchasing.expectedAt'),
          FactGrid.text(
            context,
            po.expectedAt == null ? '—' : f.fmtDate(po.expectedAt),
          ),
        ),
        (
          t('inventory.purchasing.createdAt'),
          FactGrid.text(context, f.fmtDate(po.createdAt)),
        ),
        if (payables)
          (
            t('inventory.purchasing.supplierRef'),
            FactGrid.text(context, orDash(po.supplierRef)),
          ),
      ],
    );
  }
}

/// One line of an order's history.
typedef OrderStamp = ({DateTime at, String text, String? note});

/// The order's history, oldest first, from the stamps the server keeps
/// (receipts are the deliveries).
List<OrderStamp> poTimeline(
  Translator t,
  PurchaseOrderFull po,
  List<GoodsReceipt> receipts,
) {
  String ev(String key, [String? name]) =>
      stamped(t, 'inventory.purchasing.timeline.$key', name: name);
  // The server stamps every placed order; one that never waited for a yes
  // was simply placed.
  final waited =
      po.approvedAt != null ||
      po.rejectedAt != null ||
      const ['draft', 'to_approve', 'cancelled'].contains(po.status);
  final out = <OrderStamp>[
    (at: po.createdAt, text: ev('created', po.createdByName), note: null),
    if (po.submittedAt != null)
      (
        at: po.submittedAt!,
        text: ev(waited ? 'submitted' : 'placed', po.submittedByName),
        note: null,
      ),
    if (po.rejectedAt != null)
      (
        at: po.rejectedAt!,
        text: ev('rejected', po.rejectedByName),
        note: po.rejectNote,
      ),
    if (po.approvedAt != null)
      (
        at: po.approvedAt!,
        text: ev('approved', po.approvedByName),
        note: null,
      ),
    if (po.sentAt != null)
      (at: po.sentAt!, text: ev('sent', po.sentByName), note: null),
    for (final r in receipts)
      if (!r.isReturn)
        (
          at: r.receivedAt,
          text: ev('received', r.receivedByName),
          note: r.deliveryNoteRef == null || r.deliveryNoteRef!.isEmpty
              ? null
              : '${t('inventory.purchasing.deliveryNote')}: '
                    '${r.deliveryNoteRef}',
        ),
    if ((po.closedShort ?? false) && po.closedShortAt != null)
      (
        at: po.closedShortAt!,
        text: ev('closedShort', po.closedShortByName),
        note: po.closedShortReason == null
            ? null
            : t(
                'inventory.purchasing.closedShort',
                args: {'reason': po.closedShortReason!},
              ),
      ),
    if (po.status == 'cancelled')
      (at: po.updatedAt, text: ev('cancelled'), note: po.cancelNote),
  ];
  return out..sort((a, b) => a.at.compareTo(b.at));
}

class _Timeline extends ConsumerWidget {
  const _Timeline({required this.stamps});

  final List<OrderStamp> stamps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Container(
      key: const ValueKey('po-page-timeline'),
      padding: const EdgeInsetsDirectional.only(start: Space.md),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: c.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          for (final e in stamps)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  e.text,
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
                Text(
                  dashFigure(f.fmtDateTime(e.at)),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
                if (e.note != null && e.note!.isNotEmpty)
                  Text(
                    e.note!,
                    style: DashType.small.copyWith(color: c.textPrimary),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
