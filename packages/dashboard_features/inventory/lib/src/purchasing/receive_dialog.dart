/// Receive an order (INV-PUR-043…051; web `receive-dialog.tsx`): what arrived
/// of each line and, when the invoice says otherwise, that line's total. The
/// order stays open for the rest. What already arrived is on the order's
/// page.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart'
    show
        PurchaseOrderFull,
        PurchaseOrderLine,
        ReceiveLineInput,
        ReceivePurchaseOrderRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_lib.dart';
import '../shared/number_input.dart';
import '../shared/page_parts.dart';
import 'purchasing_data.dart';

/// Opens the dialog; true once something was received (inventory
/// invalidated, toast shown).
Future<bool?> showReceiveDialog(
  BuildContext context, {
  required String purchaseOrderId,
}) => DashDialog.show<bool>(
  context,
  // The web's: six columns, the last of them the price to type.
  size: DashDialogSize.xl,
  builder: (_) =>
      ReceiveDialog(purchaseOrderId: purchaseOrderId, page: context),
);

class ReceiveDialog extends ConsumerStatefulWidget {
  const ReceiveDialog({required this.purchaseOrderId, this.page, super.key});

  final String purchaseOrderId;

  /// The page it opened from: "Create the bill" goes on from there.
  final BuildContext? page;

  @override
  ConsumerState<ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends ConsumerState<ReceiveDialog> {
  /// One `client_ref` per delivery across tries (sweep T4).
  final _keys = AttemptKeys();
  Map<String, String> _receiving = {};

  /// The invoice's total per line; blank = the order's own line total, pro
  /// rata (the server does the same sum).
  Map<String, String> _totals = {};
  bool _busy = false;

  /// The supplier's delivery note number (payables on).
  String _deliveryNote = '';

  /// The lines an approver accepts beyond the order, and why.
  Set<String> _accepted = {};
  String _overNote = '';

  /// The order as last filled in from: a refetch with the same answer does
  /// not reset what was typed.
  String? _filledFrom;

  @override
  void initState() {
    super.initState();
    ref.listenManual(purchaseOrderProvider(widget.purchaseOrderId), (_, next) {
      final po = next.value;
      if (po == null) return;
      _closedShort = po.closedShort ?? false;
      final sig = jsonEncode(po.toJson());
      if (sig == _filledFrom) return;
      final first = _filledFrom == null;
      _filledFrom = sig;
      // A delivery with no answer may be in this one already: it stays as it
      // was typed, so Receive again is that delivery and not the rest.
      if (_keys.unanswered(_act)) return;
      void apply() {
        _receiving = {
          for (final l in po.lines)
            l.id: _open(l) > 0 ? jsNumberString(_open(l)) : '',
        };
        _totals = {};
        _accepted = {};
        _overNote = '';
        if (first) _deliveryNote = '';
      }

      first && !context.mounted ? apply() : setState(apply);
    }, fireImmediately: true);
  }

  /// The delivery as typed.
  Map<String, Object?> get _act => {
    'order': widget.purchaseOrderId,
    'quantities': _receiving,
    'totals': _totals,
    'accepted': _accepted.toList()..sort(),
    'note': _deliveryNote.trim(),
    'over': _overNote.trim(),
  };

  bool _closedShort = false;

  double _open(PurchaseOrderLine l) =>
      poLineBackorder(l, closedShort: _closedShort);

  double? _typed(PurchaseOrderLine l) {
    final n = parseInputNumber(_receiving[l.id] ?? '');
    return n.isFinite && n > 0 ? n : null;
  }

  /// Typed more than is left on the line.
  bool _over(PurchaseOrderLine l) => (_typed(l) ?? 0) > _open(l) + 1e-9;

  List<ReceiveLineInput> _payload(
    PurchaseOrderFull po, {
    required bool payables,
  }) => [
    for (final l in po.lines)
      if (_typed(l) case final qty?)
        () {
          final raw = (_totals[l.id] ?? '').trim();
          final egp = raw.isEmpty ? double.nan : parseInputNumber(raw);
          final cost = egp.isFinite && egp >= 0 ? egpToPiastres(egp) : null;
          return ReceiveLineInput(
            lineId: l.id,
            quantityReceived: qty,
            lineCost: cost,
            acceptOver: payables && _accepted.contains(l.id) && _over(l)
                ? true
                : null,
            explicitNulls: {if (cost == null) 'line_cost', 'unit_cost'},
          );
        }(),
  ];

  Future<void> _submit(PurchaseOrderFull po) async {
    final payables = ref.read(poPayablesProvider);
    // Text that is no number is not "nothing arrived" or "no price".
    if ([..._receiving.values, ..._totals.values].any(dashAmountRefused)) {
      DashToast.error(context, ref.read(tProvider)('inputs.unreadable'));
      return;
    }
    final lines = _payload(po, payables: payables);
    if (lines.isEmpty) return;
    final note = payables && _deliveryNote.trim().isNotEmpty
        ? _deliveryNote.trim()
        : null;
    final over = lines.any((l) => l.acceptOver ?? false)
        ? _overNote.trim()
        : null;
    final t = ref.read(tProvider);
    // Captured now: the lists refresh even if the dialog closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    final api = ref.read(apiProvider).purchasing;
    final act = _act;
    try {
      await _keys.save(
        act,
        () => ReceivePurchaseOrderRequest(
          lines: lines,
          deliveryNoteRef: note,
          overNote: over,
          clientRef: _keys.keyFor(act),
        ),
        (body) =>
            api.receivePurchaseOrder(id: widget.purchaseOrderId, body: body),
      );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      final page = widget.page;
      final bill =
          payables &&
          po.supplierId != null &&
          page != null &&
          ref.read(authzProvider).can(Cap.purchasingBillsCreate);
      DashToast.show(
        context,
        t('inventory.purchasing.receivedToast'),
        kind: DashToastKind.success,
        actionLabel: bill ? t('payables.action.createBillShort') : null,
        onAction: bill
            ? () {
                if (page.mounted) {
                  page.goScoped('/inventory/payables', {'forOrder': po.id});
                }
              }
            : null,
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final async = ref.watch(purchaseOrderProvider(widget.purchaseOrderId));
    final po = async.value;
    // Nothing to receive on a closed order, nor for someone without
    // purchasing.orders.edit: they see it read-only (FDASH-W2-8).
    final locked =
        po?.status == 'received' ||
        po?.status == 'cancelled' ||
        !ref.watch(
          authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
        );
    final supplier = po?.supplierName;
    final payables = ref.watch(poPayablesProvider);
    final canApprove = ref.watch(poCanApproveProvider);
    final over = [
      // Sent and not answered: more than what is left since, not than ordered.
      if (payables && po != null && !_keys.unanswered(_act))
        for (final l in po.lines)
          if (_over(l)) l,
    ];
    final accepting = over.any((l) => _accepted.contains(l.id));
    // Without the right to approve, the server decides on an over-delivery.
    final held =
        (canApprove && over.any((l) => !_accepted.contains(l.id))) ||
        (accepting && _overNote.trim().isEmpty);
    final ready =
        po != null && !held && _payload(po, payables: payables).isNotEmpty;

    return DashDialog(
      title: [
        t('inventory.purchasing.receiveTitle'),
        if (supplier != null && supplier.isNotEmpty) supplier,
      ].join(' · '),
      description: t('inventory.purchasing.partialHint'),
      actions: locked
          ? const DashDialogActions.close()
          : DashDialogActions(
              label: t('inventory.purchasing.receive'),
              busy: _busy,
              onSave: ready ? () => _submit(po) : null,
            ),
      children: [
        if (payables && !locked) ...[
          Text(
            t('inventory.purchasing.countTruck'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          DashTextField(
            key: const ValueKey('receive-delivery-note'),
            label: t('inventory.purchasing.deliveryNote'),
            value: _deliveryNote,
            textDirection: TextDirection.ltr,
            onChanged: (v) => setState(() => _deliveryNote = v),
          ),
        ],
        if (async.failedFirst)
          DashErrorState(
            message: errorMessage(async.error, t),
            onRetry: () =>
                ref.invalidate(purchaseOrderProvider(widget.purchaseOrderId)),
            retrying: async.isLoading,
          )
        else if (po == null)
          const DashSkeleton(height: Space.xxl * 5, radius: Radii.card)
        else
          _lines(context, po, locked: locked, payables: payables),
        if (over.isNotEmpty) ...[
          Text(
            t('inventory.purchasing.acceptOverHint'),
            key: const ValueKey('receive-over-hint'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
          if (canApprove && accepting)
            DashTextAreaField(
              key: const ValueKey('receive-over-note'),
              label: t('inventory.purchasing.overNote'),
              value: _overNote,
              minLines: 2,
              maxLines: 4,
              onChanged: (v) => setState(() => _overNote = v),
            ),
        ],
      ],
    );
  }

  /// A row per line; a card per line on a phone, where the inputs need room.
  Widget _lines(
    BuildContext context,
    PurchaseOrderFull po, {
    required bool locked,
    required bool payables,
  }) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final canApprove = ref.watch(poCanApproveProvider);
    final small = DashType.small.copyWith(color: c.textSecondary);
    bool off(PurchaseOrderLine l) => _open(l) <= 0 || locked;

    /// What the order says this much costs: the line total, pro rata (the
    /// server's sum for a blank total).
    String expected(PurchaseOrderLine l) {
      final arriving = _typed(l);
      if (arriving == null) return '—';
      final p = rules.deliveryCost(
        quantityReceived: arriving,
        orderedLineCost: l.lineCost,
        quantityOrdered: l.quantityOrdered,
      );
      return p == null ? '—' : piastresToEgpFixed(p);
    }

    Widget name(PurchaseOrderLine l) => WithArchivedBadge(
      ingredientId: l.orgIngredientId,
      child: Text(
        l.ingredientName,
        style: DashType.bodyMedium.copyWith(color: c.textPrimary),
      ),
    );
    Widget qty(PurchaseOrderLine l) => PoNumberInput(
      key: ValueKey('receive-qty-${l.id}'),
      value: _receiving[l.id] ?? '',
      onChanged: (v) => setState(() => _receiving[l.id] = v),
      semanticLabel:
          '${t('inventory.purchasing.receiving')} · ${l.ingredientName}',
      enabled: !off(l),
    );
    Widget total(PurchaseOrderLine l) => PoNumberInput(
      key: ValueKey('receive-total-${l.id}'),
      value: _totals[l.id] ?? '',
      onChanged: (v) => setState(() => _totals[l.id] = v),
      placeholder: expected(l),
      semanticLabel:
          '${t('inventory.purchasing.invoiceTotal')} · ${l.ingredientName}',
      enabled: !off(l),
    );

    /// "3 of 5 arrived · 2 stay on backorder", or the approver's "Accept the
    /// extra".
    List<Widget> under(PurchaseOrderLine l) {
      final arriving = _typed(l);
      return [
        if (payables && arriving != null && arriving < _open(l))
          Text(
            t(
              'inventory.purchasing.arrivedOf',
              args: {
                'received': f.fmtNumber(arriving),
                'ordered': f.fmtNumber(_open(l)),
                'left': f.fmtNumber(_open(l) - arriving),
              },
            ),
            key: ValueKey('receive-arrived-of-${l.id}'),
            style: small,
          ),
        if (payables && canApprove && !locked && _over(l))
          DashCheckboxField(
            key: ValueKey('receive-accept-over-${l.id}'),
            value: _accepted.contains(l.id),
            label: t('inventory.purchasing.acceptOver'),
            onChanged: (v) => setState(
              () => v ? _accepted.add(l.id) : _accepted.remove(l.id),
            ),
          ),
      ];
    }

    String ordered(PurchaseOrderLine l) =>
        '${f.fmtNumber(l.quantityOrdered)} ${poUnitWord(t, l.purchaseUnit)}';

    if (DashBreakpoints.isPhone(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          for (final l in po.lines)
            DashCard(
              key: ValueKey('receive-line-${l.id}'),
              padding: const EdgeInsets.all(Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: [
                  name(l),
                  FactGrid(
                    facts: [
                      (
                        t('inventory.purchasing.qtyOrdered'),
                        FactGrid.text(context, ordered(l)),
                      ),
                      (
                        t('inventory.purchasing.remaining'),
                        FactGrid.text(context, f.fmtNumber(_open(l))),
                      ),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.sm,
                    children: [
                      Expanded(
                        child: DashFormField<String>(
                          label: t('inventory.purchasing.receiving'),
                          builder: (context, _) => qty(l),
                        ),
                      ),
                      Expanded(
                        child: DashFormField<String>(
                          label: t('inventory.purchasing.invoiceTotal'),
                          builder: (context, _) => total(l),
                        ),
                      ),
                    ],
                  ),
                  ...under(l),
                ],
              ),
            ),
        ],
      );
    }
    return DashSheetTable(
      key: const ValueKey('receive-lines'),
      compact: true,
      columns: [
        DashSheetColumn(t('inventory.catalog.name'), minWidth: 140),
        DashSheetColumn(t('inventory.purchasing.qtyOrdered'), figures: true),
        DashSheetColumn(
          t('inventory.purchasing.alreadyReceived'),
          figures: true,
        ),
        DashSheetColumn(t('inventory.purchasing.remaining'), figures: true),
        DashSheetColumn(
          t('inventory.purchasing.receiving'),
          figures: true,
          width: 170,
        ),
        DashSheetColumn(
          t('inventory.purchasing.invoiceTotal'),
          figures: true,
          width: 170,
        ),
      ],
      rows: [
        for (final l in po.lines)
          DashSheetRow([
            name(l),
            ordered(l),
            f.fmtNumber(l.quantityReceived),
            f.fmtNumber(_open(l)),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [qty(l), ...under(l)],
            ),
            total(l),
          ]),
      ],
    );
  }
}
