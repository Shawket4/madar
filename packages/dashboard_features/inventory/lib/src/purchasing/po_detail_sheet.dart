/// The order sheet (Release D2, payables on): one order with its lines
/// (Ordered / Received / Backorder), when it is expected and whether it is
/// late, the approval panel, the timeline from the order's stamps and its
/// deliveries, the quotes it competes with, and the actions its status
/// allows. A row of the orders table opens it; without payables the row
/// opens the receive dialog as before.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show GoodsReceipt, PurchaseOrder, PurchaseOrderFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_labels.dart';
import 'po_actions.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';
import 'purchasing_widgets.dart';
import 'receive_dialog.dart';
import 'return_dialog.dart';

Future<void> showPoDetailSheet(
  BuildContext context, {
  required String purchaseOrderId,
}) => showDashSidePanel<void>(
  context,
  width: DashMetrics.sidePanel + Space.xxl * 3,
  builder: (_) => PoDetailSheet(purchaseOrderId: purchaseOrderId),
);

class PoDetailSheet extends ConsumerWidget {
  const PoDetailSheet({required this.purchaseOrderId, super.key});

  final String purchaseOrderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final async = ref.watch(purchaseOrderProvider(purchaseOrderId));
    final po = async.value;
    if (po == null) {
      return DashSurface(
        title: t('inventory.purchasing.orders'),
        body: async.failedFirst
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () =>
                    ref.invalidate(purchaseOrderProvider(purchaseOrderId)),
                retrying: async.isLoading,
              )
            : const DashSkeleton(height: Space.xxl * 6, radius: Radii.card),
      );
    }
    return _Loaded(po: po);
  }
}

class _Loaded extends ConsumerWidget {
  const _Loaded({required this.po});

  final PurchaseOrderFull po;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
    );
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );
    final canApprove = ref.watch(poCanApproveProvider);
    final receipts =
        ref.watch(poReceiptsProvider(po.id)).value ?? const <GoodsReceipt>[];
    final reference = poReference(id: po.id, reference: po.reference);
    final actions = PoActions(context, ref);
    final open = po.status != 'received' && po.status != 'cancelled';
    final total = po.lines.fold<int>(0, (s, l) => s + l.lineCost);

    Widget figure(String text) => Text(
      dashFigure(text),
      textDirection: TextDirection.ltr,
      style: DashType.mono.copyWith(color: c.textPrimary),
    );

    // ── details ──
    final expected = po.expectedAt;
    final leadDays = expected?.difference(po.createdAt).inDays;
    final details = LabelValueGrid(
      entries: [
        (
          t('inventory.purchasing.supplier'),
          Text(
            [
              po.supplierName ?? '—',
              if (po.supplierRef != null && po.supplierRef!.isNotEmpty)
                po.supplierRef!,
            ].join(' · '),
          ),
        ),
        (t('inventory.purchasing.deliversTo'), Text(po.branchName ?? '—')),
        (
          t('inventory.purchasing.expectedAt'),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              expected == null
                  ? Text('—', style: TextStyle(color: c.textMuted))
                  : Text(
                      leadDays == null || leadDays < 0
                          ? f.fmtDate(expected)
                          : t(
                              'inventory.purchasing.expectedLead',
                              args: {
                                'date': f.fmtDate(expected),
                                'lead': poDays(t, leadDays),
                              },
                            ),
                    ),
              if (po.isLate ?? false)
                DashStatusPill(
                  key: const ValueKey('po-sheet-late'),
                  label: t('inventory.purchasing.late'),
                  tone: DashTone.danger,
                  small: true,
                ),
            ],
          ),
        ),
        if (po.sentAt != null)
          (
            t('inventory.purchasing.send'),
            Text(
              t(
                'inventory.purchasing.sentAt',
                args: {'when': f.fmtDate(po.sentAt)},
              ),
            ),
          ),
      ],
    );

    // ── lines ──
    Widget cell(Widget w, {double? width, bool end = true}) {
      final a = Align(
        alignment: end
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: w,
      );
      return width == null
          ? Expanded(child: a)
          : SizedBox(width: width, child: a);
    }

    final head = DashType.tableHeader.copyWith(color: c.textSecondary);
    Widget headCell(String label, {double? width, bool end = true}) => cell(
      Text(label.toUpperCase(), style: head, maxLines: 1),
      width: width,
      end: end,
    );
    const fig = Space.xxl * 2;
    final lines = Container(
      key: const ValueKey('po-sheet-lines'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(Space.sm),
            child: Row(
              spacing: Space.sm,
              children: [
                headCell(t('inventory.catalog.name'), end: false),
                headCell(t('inventory.purchasing.qtyOrdered'), width: fig),
                headCell(t('inventory.purchasing.alreadyReceived'), width: fig),
                headCell(t('inventory.purchasing.backorder'), width: fig),
              ],
            ),
          ),
          for (final l in po.lines)
            Container(
              key: ValueKey('po-sheet-line-${l.id}'),
              padding: const EdgeInsets.all(Space.sm),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              child: Row(
                spacing: Space.sm,
                children: [
                  cell(
                    MadarClippedText(
                      l.ingredientName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    end: false,
                  ),
                  cell(
                    figure(
                      '${f.fmtNumber(l.quantityOrdered)} ${l.purchaseUnit}',
                    ),
                    width: fig,
                  ),
                  cell(figure(f.fmtNumber(l.quantityReceived)), width: fig),
                  cell(
                    figure(
                      f.fmtNumber(
                        (po.closedShort ?? false)
                            ? 0
                            : (l.quantityOrdered - l.quantityReceived).clamp(
                                    0,
                                    double.infinity,
                                  ) +
                                  (l.quantityToReplace ?? 0),
                      ),
                    ),
                    width: fig,
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.all(Space.sm),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('inventory.purchasing.orderTotal'),
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                ),
                figure(f.fmtMoney(total)),
              ],
            ),
          ),
        ],
      ),
    );

    // ── approval panel ──
    Widget? approval;
    final line = po.approvalLine;
    if (po.status == 'to_approve') {
      final over = line == null ? 0 : total - line;
      approval = Container(
        key: const ValueKey('po-sheet-approval'),
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.sm),
          color: DashTone.warning.wash(c),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            Text(
              t(
                canApprove
                    ? 'inventory.purchasing.overLineBy'
                    : 'inventory.purchasing.overLineWaits',
                args: {'amount': f.fmtMoney(over < 0 ? 0 : over)},
              ),
              style: DashType.bodyMedium.copyWith(
                color: DashTone.warning.foreground(c),
              ),
            ),
            if (line != null)
              Text(
                '${t('inventory.purchasing.approvalLine')}: ${f.fmtMoney(line)}',
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
            if (po.submittedAt != null)
              Text(
                t(
                  'inventory.purchasing.submittedBy',
                  args: {
                    'name': po.submittedByName ?? '—',
                    'when': f.fmtDate(po.submittedAt),
                  },
                ),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
          ],
        ),
      );
    } else if (po.rejectNote != null && po.status == 'draft') {
      approval = Text(
        '${t('inventory.purchasing.sentBack')}: ${po.rejectNote}',
        key: const ValueKey('po-sheet-rejected'),
        style: DashType.body.copyWith(color: DashTone.danger.foreground(c)),
      );
    }

    // ── timeline ──
    // "Created · Name"; the name drops out when the server has none.
    String ev(String key, String? name) => name == null || name.isEmpty
        ? t(key, args: {'name': ''}).replaceAll(RegExp(r'\s*·\s*$'), '')
        : t(key, args: {'name': name});
    final events = <(DateTime, String)>[
      (
        po.createdAt,
        ev('inventory.purchasing.timeline.created', po.createdByName),
      ),
      if (po.sentAt != null)
        (po.sentAt!, ev('inventory.purchasing.timeline.sent', po.sentByName)),
      if (po.submittedAt != null)
        (
          po.submittedAt!,
          ev('inventory.purchasing.timeline.submitted', po.submittedByName),
        ),
      if (po.approvedAt != null)
        (
          po.approvedAt!,
          ev('inventory.purchasing.timeline.approved', po.approvedByName),
        ),
      if (po.rejectedAt != null)
        (
          po.rejectedAt!,
          '${ev('inventory.purchasing.timeline.rejected', po.rejectedByName)}'
              '${po.rejectNote == null ? '' : ': ${po.rejectNote}'}',
        ),
      for (final r in receipts)
        if (!r.isReturn)
          (
            r.receivedAt,
            [
              t(
                'inventory.purchasing.timeline.received',
                args: {'name': r.receivedByName ?? ''},
              ).replaceAll(RegExp(r'\s*·\s*$'), ''),
              if (r.deliveryNoteRef != null && r.deliveryNoteRef!.isNotEmpty)
                '${t('inventory.purchasing.deliveryNote')} ${r.deliveryNoteRef}',
            ].join(' · '),
          ),
      if ((po.closedShort ?? false) && po.closedShortAt != null)
        (
          po.closedShortAt!,
          [
            t(
              'inventory.purchasing.closedShort',
              args: {'reason': po.closedShortReason ?? ''},
            ),
            if (po.closedShortByName != null) po.closedShortByName!,
          ].join(' · '),
        ),
      if (po.status == 'cancelled')
        (
          po.updatedAt,
          '${ev('inventory.purchasing.timeline.cancelled', null)}'
              '${po.cancelNote == null ? '' : ': ${po.cancelNote}'}',
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final timeline = Column(
      key: const ValueKey('po-sheet-timeline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        for (final e in events)
          Row(
            spacing: Space.md,
            children: [
              SizedBox(
                width: Space.xxl * 3,
                child: Text(
                  dashFigure(f.fmtDate(e.$1)),
                  style: DashType.mono.copyWith(color: c.textSecondary),
                ),
              ),
              Expanded(
                child: Text(
                  e.$2,
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
      ],
    );

    Widget section(String title, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        Text(
          title,
          style: DashType.sectionTitle.copyWith(color: c.textPrimary),
        ),
        child,
      ],
    );

    final inGroup = po.alternativeGroupId != null;
    final quotable = po.status == 'draft' || po.status == 'to_approve';

    return DashSurface(
      title: reference,
      description: po.branchName == null
          ? null
          : t(
              'inventory.purchasing.deliverToLine',
              args: {'place': po.branchName!},
            ),
      titleTrailing: DashStatusPill(
        label: poStatusLabel(t, po.status),
        tone: poTone(po.status),
      ),
      wrapActions: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.lg,
        children: [
          details,
          ?approval,
          lines,
          if (po.closedShort ?? false)
            Text(
              t(
                'inventory.purchasing.closedShort',
                args: {'reason': po.closedShortReason ?? ''},
              ),
              key: const ValueKey('po-sheet-closed-short'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          if (inGroup) _Alternatives(po: po, canEdit: canEdit),
          section(t('inventory.purchasing.history'), timeline),
        ],
      ),
      actions: [
        if (canCreate && quotable)
          DashButton(
            key: const ValueKey('po-sheet-add-alternative'),
            label: t('inventory.purchasing.addAlternative'),
            variant: DashButtonVariant.outline,
            onPressed: () => showPurchaseOrderDialog(
              context,
              branchId: po.branchId,
              prefill: PurchaseOrderPrefill(
                branchId: po.branchId,
                alternativeOfId: po.id,
                alternativeOfRef: reference,
                lines: [
                  for (final l in po.lines)
                    PurchaseOrderPrefillLine(
                      orgIngredientId: l.orgIngredientId,
                      quantity: l.quantityOrdered,
                      purchaseUnit: l.purchaseUnit,
                    ),
                ],
              ),
            ),
          ),
        if (canEdit && quotable)
          DashButton(
            key: const ValueKey('po-sheet-edit'),
            label: t('inventory.purchasing.editOrder'),
            variant: DashButtonVariant.outline,
            onPressed: () => showPurchaseOrderDialog(context, edit: po),
          ),
        if (canEdit && open)
          DashButton(
            key: const ValueKey('po-sheet-send'),
            label: t('inventory.purchasing.sendPdf'),
            variant: DashButtonVariant.outline,
            onPressed: () => actions.send(po, whatsapp: false),
          ),
        if (canEdit && open)
          DashButton(
            key: const ValueKey('po-sheet-whatsapp'),
            label: t('inventory.purchasing.sendWhatsapp'),
            variant: DashButtonVariant.outline,
            onPressed: () => actions.send(po, whatsapp: true),
          ),
        if (canEdit && po.status == 'partially_received')
          DashButton(
            key: const ValueKey('po-sheet-close-short'),
            label: t('inventory.purchasing.closeShort'),
            variant: DashButtonVariant.outline,
            onPressed: () => actions.closeShort(po.id, reference),
          ),
        if (canEdit &&
            (po.status == 'received' || po.status == 'partially_received'))
          DashButton(
            key: const ValueKey('po-sheet-return'),
            label: t('inventory.purchasing.newReturn'),
            variant: DashButtonVariant.outline,
            onPressed: () =>
                showReturnDialog(context, branchId: po.branchId, poId: po.id),
          ),
        if (canEdit &&
            (po.status == 'draft' ||
                po.status == 'ordered' ||
                po.status == 'to_approve'))
          DashButton(
            key: const ValueKey('po-sheet-cancel'),
            label: t('inventory.purchasing.cancel'),
            variant: DashButtonVariant.outline,
            onPressed: () => actions.cancel(po.id, reference),
          ),
        if (canApprove && po.status == 'to_approve') ...[
          DashButton(
            key: const ValueKey('po-sheet-reject'),
            label: t('inventory.purchasing.reject'),
            variant: DashButtonVariant.outline,
            onPressed: () => actions.reject(po.id, reference),
          ),
          DashButton(
            key: const ValueKey('po-sheet-approve'),
            label: t('inventory.purchasing.approve'),
            onPressed: () => actions.approve(po.id),
          ),
        ],
        if (canEdit && po.status == 'draft')
          DashButton(
            key: const ValueKey('po-sheet-submit'),
            label: t('inventory.purchasing.submitForApproval'),
            onPressed: () => actions.submit(po.id),
          ),
        if (canEdit &&
            (po.status == 'draft' ||
                po.status == 'ordered' ||
                po.status == 'partially_received'))
          DashButton(
            key: const ValueKey('po-sheet-receive'),
            label: t('inventory.purchasing.receive'),
            variant: DashButtonVariant.outline,
            onPressed: () => showReceiveDialog(context, purchaseOrderId: po.id),
          ),
      ],
    );
  }
}

/// The quotes competing for the same goods: totals side by side, the
/// cheapest marked, and "Confirm this one" cancels the others with a note.
class _Alternatives extends ConsumerWidget {
  const _Alternatives({required this.po, required this.canEdit});

  final PurchaseOrderFull po;
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final group =
        ref.watch(poAlternativesProvider(po.id)).value ??
        const <PurchaseOrder>[];
    if (group.length < 2) return const SizedBox.shrink();
    final live = [
      for (final o in group)
        if (o.status == 'draft' || o.status == 'to_approve') o,
    ];
    final cheapest = live.isEmpty
        ? null
        : live.map((o) => o.total ?? 0).reduce((a, b) => a < b ? a : b);
    return Column(
      key: const ValueKey('po-sheet-alternatives'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        Text(
          t('inventory.purchasing.compareAlternatives'),
          style: DashType.sectionTitle.copyWith(color: c.textPrimary),
        ),
        for (final o in group)
          Container(
            key: ValueKey('po-alt-${o.id}'),
            padding: const EdgeInsets.all(Space.sm),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.hairline),
            ),
            child: Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Text(
                    '${poReference(id: o.id, reference: o.reference)}'
                    ' · ${o.supplierName ?? '—'}',
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                ),
                if (o.expectedAt != null)
                  Text(
                    dashFigure(f.fmtDate(o.expectedAt)),
                    style: DashType.mono.copyWith(color: c.textSecondary),
                  ),
                Text(
                  dashFigure(f.fmtMoney(o.total ?? 0)),
                  textDirection: TextDirection.ltr,
                  style: DashType.mono.copyWith(color: c.textPrimary),
                ),
                if (cheapest != null &&
                    (o.total ?? 0) == cheapest &&
                    live.contains(o))
                  DashStatusPill(
                    label: t('inventory.purchasing.cheapest'),
                    tone: DashTone.success,
                    small: true,
                  ),
                if (canEdit && live.contains(o))
                  DashButton(
                    key: ValueKey('po-alt-confirm-${o.id}'),
                    label: t('inventory.purchasing.confirmThis'),
                    variant: DashButtonVariant.outline,
                    size: DashButtonSize.compact,
                    onPressed: () async {
                      final note = await showPoNoteDialog(
                        context,
                        title: t('inventory.purchasing.confirmThis'),
                        hint: t('inventory.purchasing.alternativesCancelled'),
                        label: t('inventory.purchasing.cancelAlternativesNote'),
                        confirmLabel: t('inventory.purchasing.confirmThis'),
                      );
                      if (note == null || !context.mounted) return;
                      await PoActions(context, ref).submit(
                        o.id,
                        cancelAlternativesNote: note.isEmpty ? null : note,
                      );
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
