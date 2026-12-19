/// The transfer drawer (INV-TRF-013…024; web `transfer-drawer.tsx` at
/// af50aa63): one transfer's lines, who did what, and the steps this person
/// may take (the step table, at each side's location), with the receive and
/// the decline / cancel dialogs.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        AcceptTransferRequest,
        BranchKind,
        CloseTransferRequest,
        ReceiveTransferLine,
        ReceiveTransferRequest,
        StockTransfer,
        StockTransferLine,
        TransferLineInput,
        TransferReceipt,
        TransferStamp;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import '../shared/number_input.dart';
import 'dispatch_dialog.dart';
import 'transfer_dialog.dart';
import 'transfers_data.dart';
import 'transfers_reports.dart' show SettleButton, settledAsText;
import 'transfers_rules.dart';
import 'transfers_page.dart' show TransferRoute, transferBranches;

/// Opens the drawer on [transfer]; [listKey] is the list it came from (a
/// newer copy of the transfer there replaces the drawer's).
Future<void> showTransferDrawer(
  BuildContext context, {
  required StockTransfer transfer,
  required TransfersKey listKey,
}) => showDashSidePanel<void>(
  context,
  builder: (_) => TransferDrawer(transfer: transfer, listKey: listKey),
);

/// The drawer's reads, warmed on a row's intent: what each side holds.
void warmDrawer(WidgetRef ref, StockTransfer tr) => ref
  ..warm(authzAtProvider(tr.sourceBranchId))
  ..warm(authzAtProvider(tr.destinationBranchId));

/// The colour of a short (red) or over (amber) figure, pulled toward the
/// text like the web's 50% colour-mix.
Color _diffColor(MadarColors c, double diff) =>
    Color.lerp(diff < 0 ? c.danger : c.warning, c.textPrimary, 0.5)!;

class TransferDrawer extends ConsumerStatefulWidget {
  const TransferDrawer({
    required this.transfer,
    required this.listKey,
    super.key,
  });

  final StockTransfer transfer;
  final TransfersKey listKey;

  @override
  ConsumerState<TransferDrawer> createState() => _TransferDrawerState();
}

class _TransferDrawerState extends ConsumerState<TransferDrawer> {
  /// The transfer shown: the opened row, then each step's answer, then any
  /// newer copy the list brings (INV-TRF-009).
  late StockTransfer _tr = widget.transfer;
  bool _busy = false;

  void _show(StockTransfer? next) {
    if (next != null && mounted) setState(() => _tr = next);
  }

  /// A step: run it, invalidate inventory, toast, show its answer; a
  /// failure toasts and (when stale) refreshes inventory too (INV-TRF-024).
  Future<void> _act(Future<StockTransfer> Function() step, String done) async {
    final t = ref.read(tProvider);
    // Captured now: inventory refreshes even if the drawer closes mid-call.
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      final next = await step();
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, done);
      _show(next);
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(inventoryPathFamilies);
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// INV-TRF-019 (Release D): the Send dialog (accepted quantities, less
  /// with a note, an expected arrival), then dispatch.
  Future<void> _dispatch(StockTransfer tr) async {
    final send = await showDispatchDialog(context, tr);
    if (send == null || !mounted) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    await _act(
      () => api.dispatchTransfer(id: tr.id, body: send.body),
      t('inventory.transfers.dispatchedToast'),
    );
  }

  /// An offer (the sender proposed it) is answered as it stands: the
  /// receiving side confirms and accepts with no lines; it never edits the
  /// lines, sends, or reads the sender's stock (walk finding, D1).
  Future<void> _acceptOffer(StockTransfer tr) async {
    final t = ref.read(tProvider);
    final ok = await showDashConfirm(
      context,
      title: t('inventory.transfers.acceptOfferTitle'),
      description: t('inventory.transfers.acceptOfferHint'),
      confirmLabel: t('inventory.transfers.accept'),
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider).inventory;
    await _act(
      () => api.acceptTransfer(id: tr.id, body: const AcceptTransferRequest()),
      t('inventory.transfers.acceptedToast'),
    );
  }

  /// Accept as asked, without the quantity dialog (under request and
  /// accept; the lines are the asked quantities).
  Future<void> _acceptAsAsked(StockTransfer tr) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    await _act(
      () => api.acceptTransfer(
        id: tr.id,
        body: AcceptTransferRequest(
          lines: [
            for (final l in tr.lines)
              TransferLineInput(
                orgIngredientId: l.orgIngredientId,
                quantity: askedQty(l),
              ),
          ],
        ),
      ),
      t('inventory.transfers.acceptedToast'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    ref.listen(transfersProvider(widget.listKey), (_, next) {
      if (next.isLoading) return;
      _show(next.value?.firstWhereOrNull((x) => x.id == _tr.id));
    });
    final tr = _tr;
    final sw = watchSwitches(ref);
    final status = tr.status.value;
    final atSource =
        ref.watch(authzAtProvider(tr.sourceBranchId)).value ?? Authz.none;
    final atDest =
        ref.watch(authzAtProvider(tr.destinationBranchId)).value ?? Authz.none;
    final mine = {for (final b in transferBranches(ref)) b.id};
    final actions = transferActions(
      tr,
      mine,
      (cap, at) => (at == tr.sourceBranchId ? atSource : atDest).can(cap),
      partialReceive: sw.partialReceive,
    );
    final received = status == 'received';
    final value = received ? transitValue(tr) : 0.0;
    final twoStepAccept = sw.requestAccept || isProposal(tr);
    final busy = _busy;
    final muted = DashType.small.copyWith(color: c.textMuted);

    DashButton step(
      String key,
      String label,
      String icon,
      VoidCallback onPressed, {
      DashButtonVariant variant = DashButtonVariant.primary,
      bool loading = false,
      VoidCallback? onIntent,
    }) => DashButton(
      key: ValueKey('transfer-step-$key'),
      label: label,
      icon: icon,
      variant: variant,
      loading: loading,
      onPressed: busy ? null : onPressed,
      onIntent: onIntent,
    );

    Widget stamp(String key, String label, TransferStamp? s) => s == null
        ? const SizedBox.shrink()
        : Row(
            key: ValueKey('transfer-stamp-$key'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Text(label, style: DashType.body.copyWith(color: c.textMuted)),
              Expanded(
                child: Text(
                  // Isolated: a Latin name never pulls the Arabic date
                  // into its run.
                  '\u2068${s.byName}\u2069 · ${f.fmtDateTime(s.at)}',
                  textAlign: TextAlign.end,
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          );

    return DashSurface(
      key: const ValueKey('transfer-drawer'),
      title: tr.reference,
      headerTrailing: Padding(
        padding: const EdgeInsets.only(top: Space.sm),
        child: Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            DashStatusPill(
              label: transferPillLabel(t, tr),
              tone: transferPillTone(tr),
            ),
            if (isPartReceived(tr))
              DashStatusPill(
                key: const ValueKey('transfer-part-received'),
                label: t('inventory.transfers.status.partReceived'),
                tone: DashTone.warning,
              ),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.lg,
        children: [
          TransferRoute(
            key: const ValueKey('transfer-drawer-route'),
            source: tr.sourceBranchName,
            destination: tr.destinationBranchName,
            sourceWarehouse: tr.sourceKind != BranchKind.branch,
            destinationWarehouse: tr.destinationKind != BranchKind.branch,
            sourceFactory: tr.sourceKind.value == 'factory',
            destinationFactory: tr.destinationKind.value == 'factory',
            style: DashType.body.copyWith(color: c.textMuted),
          ),
          _Lines(tr: tr, mine: mine),
          if (sw.approveOver != null && status == 'requested')
            Text(
              t(
                tr.approvalNeeded == true
                    ? 'inventory.transfers.overApprovalLimit'
                    : 'inventory.transfers.underApprovalLimit',
                args: {'limit': f.fmtMoney(sw.approveOver)},
              ),
              key: const ValueKey('transfer-approval-caption'),
              style: muted,
            ),
          if (received && value.abs() > 0.5)
            Container(
              key: const ValueKey('transfer-transit-value'),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                color: c.surfaceAlt,
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Text(
                value < 0
                    ? t(
                        'inventory.transfers.transitLoss',
                        args: {'value': f.fmtMoney(-value)},
                      )
                    : t(
                        'inventory.transfers.transitGain',
                        args: {'value': f.fmtMoney(value)},
                      ),
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
          if (tr.note case final note? when note.isNotEmpty)
            Column(
              key: const ValueKey('transfer-note'),
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                Text(
                  t('inventory.transfers.note'),
                  style: muted.copyWith(fontWeight: FontWeight.w500),
                ),
                Text(note, style: DashType.body.copyWith(color: c.textPrimary)),
              ],
            ),
          if (received && tr.value != null) _DoneSummary(tr: tr),
          if (differencesOf(tr).isNotEmpty) _Differences(tr: tr),
          Column(
            key: const ValueKey('transfer-timeline'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: [
              if (tr.requested != null)
                stamp(
                  'requested',
                  isProposal(tr)
                      ? t('inventory.transfers.proposedBy')
                      : t('inventory.transfers.requestedBy'),
                  tr.requested,
                )
              else
                stamp(
                  'created',
                  t('inventory.transfers.createdBy'),
                  tr.created,
                ),
              stamp(
                'accepted',
                t('inventory.transfers.acceptedBy'),
                tr.accepted,
              ),
              if (tr.accepted != null && sw.requestAccept)
                Text(
                  t(
                    'inventory.transfers.quantitiesFixed',
                    args: {
                      'list': joinAnd(
                        fixedQuantities(tr).map(f.fmtNumber).toList(),
                        t('inventory.transfers.and'),
                      ),
                    },
                  ),
                  key: const ValueKey('transfer-fixed'),
                  style: muted,
                ),
              stamp(
                'sent',
                t('inventory.transfers.dispatchedBy'),
                tr.dispatched,
              ),
              if (tr.expectedAt != null)
                Text(
                  t(
                    'inventory.transfers.expectedAt',
                    args: {'time': f.fmtDateTime(tr.expectedAt)},
                  ),
                  key: const ValueKey('transfer-expected'),
                  style: muted,
                ),
              for (final (i, r) in receiptsOf(tr).indexed)
                _ReceiptRow(
                  key: ValueKey('transfer-receipt-$i'),
                  tr: tr,
                  receipt: r,
                  last: i == receiptsOf(tr).length - 1,
                ),
              stamp(
                'received',
                t('inventory.transfers.receivedBy'),
                tr.received,
              ),
              stamp('closed', t('inventory.transfers.closedBy'), tr.closed),
              if (tr.closeNote case final n? when n.isNotEmpty)
                Text(
                  n,
                  key: const ValueKey('transfer-close-note'),
                  style: muted,
                ),
              for (final (i, d) in differencesOf(tr).indexed)
                if (d.resolved != null)
                  stamp(
                    'settled-$i',
                    t('inventory.transfers.settledBy'),
                    d.resolved,
                  ),
              stamp(
                'cancelled',
                t('inventory.transfers.cancelledBy'),
                tr.cancelled,
              ),
            ],
          ),
        ],
      ),
      actions: [
        if (actions.contains(TransferAction.cancel))
          step(
            'cancel',
            status == 'requested'
                ? t('inventory.transfers.withdraw')
                : t('inventory.transfers.cancel'),
            'ban',
            () async => _show(await showCloseTransferDialog(context, tr)),
            variant: DashButtonVariant.ghost,
          ),
        if (actions.contains(TransferAction.decline))
          step(
            'decline',
            t('inventory.transfers.decline'),
            'x',
            () async => _show(
              await showCloseTransferDialog(context, tr, decline: true),
            ),
            variant: DashButtonVariant.outline,
          ),
        if (actions.contains(TransferAction.edit))
          step(
            'edit',
            t('common.edit'),
            'pencil',
            () async => _show(
              await showTransferDialog(
                context,
                mode: TransferDialogMode.edit,
                transfer: tr,
              ),
            ),
            variant: DashButtonVariant.outline,
            // Editing a request lists the catalogue; a send, the source's
            // stock.
            onIntent: () {
              if (status != 'requested') {
                ref.warm(branchStockProvider(tr.sourceBranchId));
              } else if (ref.read(orgIdProvider) case final orgId?) {
                ref.warm(inventoryCatalogProvider(orgId));
              }
            },
          ),
        if (actions.contains(TransferAction.accept) && isProposal(tr))
          step(
            'accept',
            t('inventory.transfers.acceptOfferTitle'),
            'check',
            () => _acceptOffer(tr),
          )
        else if (actions.contains(TransferAction.accept) && twoStepAccept) ...[
          step(
            'adjust',
            t('inventory.transfers.adjustQuantities'),
            'pencil',
            () async => _show(
              await showTransferDialog(
                context,
                mode: TransferDialogMode.accept,
                transfer: tr,
              ),
            ),
            variant: DashButtonVariant.outline,
          ),
          step(
            'accept',
            t('inventory.transfers.accept'),
            'check',
            () => _acceptAsAsked(tr),
          ),
        ] else if (actions.contains(TransferAction.accept))
          step(
            'accept',
            t('inventory.transfers.accept'),
            'check',
            () async => _show(
              await showTransferDialog(
                context,
                mode: TransferDialogMode.accept,
                transfer: tr,
              ),
            ),
            onIntent: () => ref.warm(branchStockProvider(tr.sourceBranchId)),
          ),
        if (actions.contains(TransferAction.dispatch))
          DashButton(
            key: const ValueKey('transfer-step-dispatch'),
            label: t('inventory.transfers.sendNow'),
            icon: 'send',
            loading: busy,
            onPressed: () => _dispatch(tr),
          ),
        if (actions.contains(TransferAction.close))
          step(
            'close',
            t('inventory.transfers.closeTransfer'),
            'x',
            () async => _show(await showClosePartialDialog(context, tr)),
            variant: DashButtonVariant.outline,
          ),
        if (actions.contains(TransferAction.receive))
          step(
            'receive',
            t('inventory.transfers.receive'),
            'package-check',
            () async => _show(await showReceiveTransferDialog(context, tr)),
          ),
      ],
    );
  }
}

/// The lines table (INV-TRF-014): Ingredient (+ the line's note, what is on
/// hand here while it is open, what is still on the way), Asked and/or Sent,
/// what arrived with the difference once received, and a Value column while
/// the cost is known; a total row when the transfer has a value.
class _Lines extends ConsumerWidget {
  const _Lines({required this.tr, required this.mine});

  final StockTransfer tr;
  final Set<String> mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final status = tr.status.value;
    final received = status == 'received';
    final receipts = receiptsOf(tr);
    final showReceived = received || receipts.isNotEmpty;
    final open = status == 'requested' || status == 'draft';
    // Under request and accept a line carries what was asked and what is
    // sent; before that one column does (Asked while requested, else Sent).
    final showAsked =
        status != 'requested' && tr.lines.any((l) => l.qtyRequested != null);
    final showValue = open && tr.lines.any((l) => l.unitCost != null);
    final head = DashType.small.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w500,
    );
    final body = DashType.body.copyWith(color: c.textPrimary);
    final muted = DashType.small.copyWith(color: c.textMuted);
    const qtyWidth = Space.xxl * 3;
    Widget num(String s, {TextStyle? style}) => SizedBox(
      width: qtyWidth,
      child: Text(
        s,
        textAlign: TextAlign.end,
        style: (style ?? body).copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    final border = BorderSide(color: c.border);
    return Column(
      key: const ValueKey('transfer-lines'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          decoration: BoxDecoration(border: Border(bottom: border)),
          child: Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(t('inventory.transfers.ingredient'), style: head),
              ),
              if (status == 'requested' || showAsked)
                num(t('inventory.transfers.asked'), style: head),
              if (status != 'requested')
                num(t('inventory.transfers.sent'), style: head),
              if (showReceived)
                num(t('inventory.transfers.received'), style: head),
              if (showValue) num(t('inventory.transfers.value'), style: head),
            ],
          ),
        ),
        for (final (i, l) in tr.lines.indexed)
          Container(
            key: ValueKey('transfer-line-${l.id}'),
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            decoration: BoxDecoration(
              border: i == tr.lines.length - 1 ? null : Border(bottom: border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WithArchivedBadge(
                        ingredientId: l.orgIngredientId,
                        child: Text(
                          l.ingredientName,
                          style: body.copyWith(fontWeight: FontWeight.w500),
                        ),
                      ),
                      if (l.note case final note? when note.isNotEmpty)
                        Text(note, style: muted),
                      if (open && l.sourceOnHand != null)
                        Text(
                          t(
                            'inventory.transfers.onHandHere',
                            args: {
                              'qty': qtyWithUnit(f, l.sourceOnHand!, l.unit),
                            },
                          ),
                          key: ValueKey('transfer-onhand-${l.id}'),
                          style: muted,
                        ),
                      if (isPartReceived(tr) && openQty(l) > 0)
                        Text(
                          t(
                            'inventory.transfers.onTheWayQty',
                            args: {'qty': qtyWithUnit(f, openQty(l), l.unit)},
                          ),
                          key: ValueKey('transfer-onway-${l.id}'),
                          style: muted,
                        ),
                    ],
                  ),
                ),
                if (status == 'requested' || showAsked)
                  num(qtyWithUnit(f, askedQty(l), l.unit)),
                if (status != 'requested')
                  num(qtyWithUnit(f, l.qtySent, l.unit)),
                if (showReceived)
                  SizedBox(
                    width: qtyWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          qtyWithUnit(f, l.qtyReceived ?? 0, l.unit),
                          textAlign: TextAlign.end,
                          style: body,
                        ),
                        if (received &&
                            l.qtyReceived != null &&
                            ((l.qtyReceived! - l.qtySent).abs() > 1e-9))
                          Text(
                            '${l.qtyReceived! - l.qtySent > 0 ? '+' : ''}'
                            '${f.fmtNumber(l.qtyReceived! - l.qtySent)}',
                            key: ValueKey('transfer-line-diff-${l.id}'),
                            style: DashType.small.copyWith(
                              color: _diffColor(c, l.qtyReceived! - l.qtySent),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (showValue)
                  num(
                    l.unitCost == null
                        ? '—'
                        : f.fmtMoney((l.qtySent * l.unitCost!).round()),
                  ),
              ],
            ),
          ),
        if (tr.value != null)
          Container(
            key: const ValueKey('transfer-total'),
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            decoration: BoxDecoration(border: Border(top: border)),
            child: Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Text(
                    mine.contains(tr.sourceBranchId)
                        ? t('inventory.transfers.valueAtYourCost')
                        : t('inventory.transfers.valueAtCost'),
                    style: head,
                  ),
                ),
                Text(
                  f.fmtMoney(tr.value),
                  style: body.copyWith(fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One receipt on the timeline: who counted what and when, with what was
/// kept in transit on the latest of a transfer still on the road.
class _ReceiptRow extends ConsumerWidget {
  const _ReceiptRow({
    required this.tr,
    required this.receipt,
    required this.last,
    super.key,
  });

  final StockTransfer tr;
  final TransferReceipt receipt;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    StockTransferLine? line(String id) =>
        tr.lines.firstWhereOrNull((l) => l.id == id);
    final got = [
      for (final x in receipt.lines)
        if (line(x.lineId) case final l?)
          '${l.ingredientName} ${qtyWithUnit(f, x.qty, l.unit)}',
    ].join(', ');
    final kept = last && tr.status.value == 'dispatched'
        ? [
            for (final l in tr.lines)
              if (openQty(l) > 0) qtyWithUnit(f, openQty(l), l.unit),
          ].join(', ')
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Text(
              t('inventory.transfers.receivedBy'),
              style: DashType.body.copyWith(color: c.textMuted),
            ),
            Expanded(
              child: Text(
                '\u2068${receipt.byName}\u2069 · ${f.fmtDateTime(receipt.at)}',
                textAlign: TextAlign.end,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
          ],
        ),
        if (got.isNotEmpty)
          Text(got, style: DashType.small.copyWith(color: c.textMuted)),
        if (kept.isNotEmpty)
          Text(
            t('inventory.transfers.keptInTransit', args: {'qty': kept}),
            key: const ValueKey('transfer-kept'),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
      ],
    );
  }
}

/// The done summary on a received transfer: sent at cost, received at the
/// destination, and what came back to the sender after a "never left".
class _DoneSummary extends ConsumerWidget {
  const _DoneSummary({required this.tr});

  final StockTransfer tr;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    var got = 0.0;
    for (final l in tr.lines) {
      if (l.unitCost != null && l.qtyReceived != null) {
        got += l.qtyReceived! * l.unitCost!;
      }
    }
    var back = 0;
    for (final d in differencesOf(tr)) {
      if (d.resolution?.value == 'not_sent') back += (d.value ?? 0).abs();
    }
    Widget row(String key, String label, num money) => Row(
      key: ValueKey(key),
      children: [
        Expanded(
          child: Text(
            label,
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        ),
        Text(
          f.fmtMoney(money),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
      ],
    );
    return Container(
      key: const ValueKey('transfer-done'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          row(
            'transfer-done-sent',
            t('inventory.transfers.sentAtCost'),
            tr.value!,
          ),
          row(
            'transfer-done-received',
            t(
              'inventory.transfers.receivedAtLoc',
              args: {'location': tr.destinationBranchName},
            ),
            got.round(),
          ),
          if (back > 0)
            row(
              'transfer-done-back',
              t(
                'inventory.transfers.backAtLoc',
                args: {'location': tr.sourceBranchName},
              ),
              back,
            ),
        ],
      ),
    );
  }
}

/// A closed transfer's differences: the line, its signed quantity and value,
/// how it was settled, or Settle… for the sender.
class _Differences extends ConsumerWidget {
  const _Differences({required this.tr});

  final StockTransfer tr;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      key: const ValueKey('transfer-differences'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          t('inventory.transfers.differences'),
          style: DashType.small.copyWith(
            color: c.textMuted,
            fontWeight: FontWeight.w500,
          ),
        ),
        for (final d in differencesOf(tr))
          Row(
            key: ValueKey('transfer-difference-${d.lineId}'),
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(
                  '${d.ingredientName} · '
                  '${signedQty(d.difference, (q) => qtyWithUnit(f, q, d.unit))}',
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
              if (settledAsText(t, d) case final text?)
                Text(text, style: DashType.small.copyWith(color: c.textMuted))
              else
                SettleButton(difference: d),
            ],
          ),
      ],
    );
  }
}

// ── Receive ─────────────────────────────────────────────────────────────

/// Opens the receive dialog; the received transfer, or null.
Future<StockTransfer?> showReceiveTransferDialog(
  BuildContext context,
  StockTransfer tr,
) => showDashDialog<StockTransfer>(
  context,
  builder: (_) => ReceiveTransferDialog(transfer: tr),
);

/// What arrived, line by line, prefilled with what is still open (what was
/// sent, on a first receipt; INV-TRF-021/022). With partial receipts on, a
/// switch keeps the rest in transit (`close: false`); every dialog opening
/// mints one `client_ref`, so a retry is the same receipt.
class ReceiveTransferDialog extends ConsumerStatefulWidget {
  const ReceiveTransferDialog({required this.transfer, super.key});

  final StockTransfer transfer;

  @override
  ConsumerState<ReceiveTransferDialog> createState() =>
      _ReceiveTransferDialogState();
}

class _ReceiveTransferDialogState extends ConsumerState<ReceiveTransferDialog> {
  late final Map<String, String> _qty = {
    for (final l in widget.transfer.lines) l.id: jsNumberString(openQty(l)),
  };
  final Map<String, String> _notes = {};
  // One key per receipt (these quantities, close or keep): a retry after a
  // lost answer carries the same key and is answered with the first receipt.
  final _attempts = AttemptKeys();
  bool _keepRest = false;
  bool _busy = false;

  Future<void> _submit(List<ReceiveTransferLine> lines) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    final act = {
      'receive': widget.transfer.id,
      'close': !_keepRest,
      'lines': [for (final l in lines) l.toJson()],
    };
    try {
      final next = await api.receiveTransfer(
        id: widget.transfer.id,
        body: ReceiveTransferRequest(
          lines: lines,
          // Absent = close (today); only "keep the rest" says it.
          close: _keepRest ? false : null,
          clientRef: _attempts.keyFor(act),
        ),
      );
      _attempts.settle(act);
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('inventory.transfers.receivedToast'));
      Navigator.of(context).pop(next);
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final tr = widget.transfer;
    final sw = watchSwitches(ref);
    final rows = [
      for (final l in tr.lines)
        () {
          final got = double.tryParse((_qty[l.id] ?? '').trim());
          final open = openQty(l);
          // The server's rule (madar-inventory's `check_receive_line`),
          // against what is still open (the whole of it on a first receipt).
          final check = got == null || !got.isFinite
              ? null
              : rules.checkReceiveLine(
                  sent: open,
                  got: got,
                  note: _notes[l.id],
                );
          final needsNote = check?.refused == 'over_needs_note';
          return (
            l: l,
            got: got,
            open: open,
            ok: check != null && check.refused == null,
            over: needsNote || check?.arrival == 'over',
            short: check?.arrival == 'short',
            needsNote: needsNote,
          );
        }(),
    ];
    // Submit only what the rule accepts: no refusal on any line.
    final valid = rows.every((r) => r.ok);
    final shortColor = _diffColor(c, -1);
    final count = rows.where((r) => (r.got ?? 0) > 0).length;
    return DashSurface(
      key: const ValueKey('transfer-receive'),
      title: t('inventory.transfers.receiveTitle', args: {'ref': tr.reference}),
      description: sw.partialReceive
          ? t('inventory.transfers.countWhatArrived')
          : t('inventory.transfers.receiveHint'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          for (final r in rows)
            Container(
              key: ValueKey('receive-line-${r.l.id}'),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  Row(
                    spacing: Space.md,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            WithArchivedBadge(
                              ingredientId: r.l.orgIngredientId,
                              child: MadarClippedText(
                                r.l.ingredientName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DashType.bodyMedium.copyWith(
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              r.l.qtyRequested != null
                                  ? t(
                                      'inventory.transfers.askedSent',
                                      args: {
                                        'asked': f.fmtNumber(r.l.qtyRequested),
                                        'sent': qtyWithUnit(
                                          f,
                                          r.l.qtySent,
                                          r.l.unit,
                                        ),
                                      },
                                    )
                                  : t(
                                      'inventory.transfers.sentQty',
                                      args: {
                                        'qty': qtyWithUnit(
                                          f,
                                          r.l.qtySent,
                                          r.l.unit,
                                        ),
                                      },
                                    ),
                              style: DashType.small.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: Space.xxl * 3 + Space.lg,
                        child: PoNumberInput(
                          key: ValueKey('receive-qty-${r.l.id}'),
                          value: _qty[r.l.id] ?? '',
                          semanticLabel: t('inventory.transfers.received'),
                          onChanged: (v) => setState(() => _qty[r.l.id] = v),
                        ),
                      ),
                    ],
                  ),
                  if (sw.partialReceive && r.got != null && r.ok)
                    Text(
                      r.short
                          ? (_keepRest
                                ? t(
                                    'inventory.transfers.arrivedOf',
                                    args: {
                                      'got': f.fmtNumber(r.got),
                                      'sent': f.fmtNumber(r.open),
                                      'open': f.fmtNumber(r.open - r.got!),
                                    },
                                  )
                                : t(
                                    'inventory.transfers.shortBy',
                                    args: {'qty': f.fmtNumber(r.open - r.got!)},
                                  ))
                          : t(
                              'inventory.transfers.allArrived',
                              args: {'qty': f.fmtNumber(r.got)},
                            ),
                      key: ValueKey('receive-arrived-${r.l.id}'),
                      style: DashType.small.copyWith(
                        color: r.short ? shortColor : c.textMuted,
                      ),
                    )
                  else if (r.short)
                    Text(
                      t(
                        'inventory.transfers.shortBy',
                        args: {'qty': f.fmtNumber(r.open - r.got!)},
                      ),
                      key: ValueKey('receive-short-${r.l.id}'),
                      style: DashType.small.copyWith(color: shortColor),
                    ),
                  if (r.over || (r.short && !(sw.partialReceive && _keepRest)))
                    DashTextInput(
                      key: ValueKey('receive-note-${r.l.id}'),
                      value: _notes[r.l.id] ?? '',
                      placeholder: r.over
                          ? t('inventory.transfers.overNote')
                          : t('inventory.transfers.shortNote'),
                      semanticLabel: r.over
                          ? t('inventory.transfers.overNote')
                          : t('inventory.transfers.shortNote'),
                      invalid: r.needsNote,
                      onChanged: (v) => setState(() => _notes[r.l.id] = v),
                    ),
                ],
              ),
            ),
          if (sw.partialReceive)
            DashSwitchField(
              key: const ValueKey('receive-keep-rest'),
              value: _keepRest,
              label: t('inventory.transfers.keepRestInTransit'),
              description: t(
                'inventory.transfers.keepRestHint',
                args: {'ref': tr.reference},
              ),
              onChanged: (v) => setState(() => _keepRest = v),
            ),
        ],
      ),
      actions: [
        DashButton(
          key: const ValueKey('receive-cancel'),
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('receive-submit'),
          label: sw.partialReceive
              ? t('inventory.transfers.receiveCount', args: {'count': '$count'})
              : t('inventory.transfers.receive'),
          loading: _busy,
          onPressed: !valid
              ? null
              : () => _submit([
                  for (final r in rows)
                    ReceiveTransferLine(
                      lineId: r.l.id,
                      qtyReceived: r.got!,
                      note: (_notes[r.l.id] ?? '').trim().isEmpty
                          ? null
                          : _notes[r.l.id]!.trim(),
                      explicitNulls: (_notes[r.l.id] ?? '').trim().isEmpty
                          ? const {'note'}
                          : const {},
                    ),
                ]),
        ),
      ],
    );
  }
}

// ── Close a part-received transfer ───────────────────────────────────────

/// Opens the Close transfer confirmation; the closed transfer, or null.
Future<StockTransfer?> showClosePartialDialog(
  BuildContext context,
  StockTransfer tr,
) => showDashDialog<StockTransfer>(
  context,
  builder: (_) => ClosePartialDialog(transfer: tr),
);

/// "Close {ref}?": nothing more is coming; what is still on the way counts
/// as a difference. `POST /inventory/transfers/{id}/close` (closeTransfer).
class ClosePartialDialog extends ConsumerStatefulWidget {
  const ClosePartialDialog({required this.transfer, super.key});

  final StockTransfer transfer;

  @override
  ConsumerState<ClosePartialDialog> createState() => _ClosePartialDialogState();
}

class _ClosePartialDialogState extends ConsumerState<ClosePartialDialog> {
  String _note = '';
  bool _busy = false;

  Future<void> _submit() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    final note = _note.trim();
    setState(() => _busy = true);
    try {
      final next = await api.closeTransfer(
        id: widget.transfer.id,
        body: CloseTransferRequest(
          note: note.isEmpty ? null : note,
          explicitNulls: note.isEmpty ? const {'note'} : const {},
        ),
      );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('inventory.transfers.closedToast'));
      Navigator.of(context).pop(next);
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final tr = widget.transfer;
    return DashSurface(
      key: const ValueKey('transfer-close-open'),
      title: t('inventory.transfers.closeTitle', args: {'ref': tr.reference}),
      description: t('inventory.transfers.closeHint'),
      body: DashFormField<String>(
        label: t('inventory.transfers.reason'),
        optionalText: '(${t('common.optional')})',
        builder: (context, _) => DashTextInput(
          key: const ValueKey('transfer-close-open-note'),
          value: _note,
          semanticLabel: t('inventory.transfers.reason'),
          minLines: 2,
          maxLines: 4,
          onChanged: (v) => setState(() => _note = v),
        ),
      ),
      actions: [
        DashButton(
          key: const ValueKey('transfer-close-open-back'),
          label: t('common.back'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('transfer-close-open-submit'),
          label: t('inventory.transfers.closeTransfer'),
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ── Decline / cancel / withdraw ─────────────────────────────────────────

/// Opens the decline (reason required) or cancel/withdraw (reason
/// optional) dialog; the closed transfer, or null.
Future<StockTransfer?> showCloseTransferDialog(
  BuildContext context,
  StockTransfer tr, {
  bool decline = false,
}) => showDashDialog<StockTransfer>(
  context,
  builder: (_) => CloseTransferDialog(transfer: tr, decline: decline),
);

/// INV-TRF-023: a reason, then decline or cancel.
class CloseTransferDialog extends ConsumerStatefulWidget {
  const CloseTransferDialog({
    required this.transfer,
    required this.decline,
    super.key,
  });

  final StockTransfer transfer;
  final bool decline;

  @override
  ConsumerState<CloseTransferDialog> createState() =>
      _CloseTransferDialogState();
}

class _CloseTransferDialogState extends ConsumerState<CloseTransferDialog> {
  String _note = '';
  bool _busy = false;

  Future<void> _submit() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    final bus = ref.read(realtimeBusProvider);
    final note = _note.trim();
    final body = CloseTransferRequest(
      note: note.isEmpty ? null : note,
      explicitNulls: note.isEmpty ? const {'note'} : const {},
    );
    final id = widget.transfer.id;
    setState(() => _busy = true);
    try {
      final next = widget.decline
          ? await api.declineTransfer(id: id, body: body)
          : await api.cancelStockTransfer(id: id, body: body);
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(
        context,
        widget.decline
            ? t('inventory.transfers.declinedToast')
            : t('inventory.transfers.cancelledToast'),
      );
      Navigator.of(context).pop(next);
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final tr = widget.transfer;
    final decline = widget.decline;
    return DashSurface(
      key: const ValueKey('transfer-close'),
      title: decline
          ? t('inventory.transfers.declineTitle', args: {'ref': tr.reference})
          : t('inventory.transfers.cancelTitle', args: {'ref': tr.reference}),
      description: decline
          ? t(
              'inventory.transfers.declineHint',
              args: {'to': tr.destinationBranchName},
            )
          : tr.status.value == 'dispatched'
          ? t(
              'inventory.transfers.cancelInTransitHint',
              args: {'from': tr.sourceBranchName},
            )
          : t('inventory.transfers.cancelHint'),
      body: DashFormField<String>(
        label: t('inventory.transfers.reason'),
        optionalText: decline ? null : '(${t('common.optional')})',
        builder: (context, _) => DashTextInput(
          key: const ValueKey('transfer-close-reason'),
          value: _note,
          semanticLabel: t('inventory.transfers.reason'),
          minLines: 2,
          maxLines: 4,
          onChanged: (v) => setState(() => _note = v),
        ),
      ),
      actions: [
        DashButton(
          key: const ValueKey('transfer-close-back'),
          label: t('common.back'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('transfer-close-submit'),
          label: decline
              ? t('inventory.transfers.decline')
              : t('inventory.transfers.cancel'),
          variant: DashButtonVariant.destructive,
          loading: _busy,
          onPressed: decline && _note.trim().isEmpty ? null : _submit,
        ),
      ],
    );
  }
}
