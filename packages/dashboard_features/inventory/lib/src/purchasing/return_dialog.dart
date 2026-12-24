/// The New return dialog (web `return-dialog.tsx`): pick an order (unless it
/// is given), pick the delivery the goods came in, say how many of each line
/// go back, why, and whether the supplier credits them or replaces them.
///
/// Each line is capped at what that delivery brought minus what earlier
/// returns already took, and costs what that delivery cost (the server reads
/// the cost from the receipt line). The return is filed at the order's own
/// place. Opened from the Returns tab and from an order's detail.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreateReturnRequest,
        GoodsReceipt,
        GoodsReceiptLine,
        OrgIngredient,
        PurchaseOrder,
        ReturnLineInput;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import 'purchasing_d2_data.dart';
import 'purchasing_data.dart';
import 'purchasing_widgets.dart';

/// Opens the dialog. [poId] fixes the order (from its detail); otherwise the
/// person picks one of the received or partly received orders of [branchId]
/// (null or the all-branches sentinel: of every place). True once a return
/// was filed (inventory invalidated, toast shown).
Future<bool?> showReturnDialog(
  BuildContext context, {
  String? branchId,
  String? poId,
}) => DashDialog.show<bool>(
  context,
  width: DashMetrics.dialogWide,
  builder: (_) => ReturnDialog(branchId: branchId, poId: poId),
);

class ReturnDialog extends ConsumerStatefulWidget {
  const ReturnDialog({this.branchId, this.poId, super.key});

  final String? branchId;
  final String? poId;

  @override
  ConsumerState<ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends ConsumerState<ReturnDialog> {
  /// One `client_ref` per return across tries (sweep T4).
  final _keys = AttemptKeys();
  String? _poId;
  String? _receiptId;

  /// Typed quantity per receipt line id.
  final Map<String, String> _qty = {};
  String _reason = '';
  bool _forCredit = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _poId = widget.poId;
  }

  /// The delivery picked; the only one is picked for the person.
  GoodsReceipt? _delivery(List<GoodsReceipt> deliveries) {
    for (final d in deliveries) {
      if (d.id == _receiptId) return d;
    }
    return deliveries.length == 1 ? deliveries.single : null;
  }

  /// The return as typed.
  Map<String, Object?> get _act => {
    'po': _poId,
    'delivery': _receiptId,
    'credit': _forCredit,
    'reason': _reason.trim(),
    'quantities': _qty,
  };

  /// The quantity typed for [l].
  double _asked(GoodsReceiptLine l) {
    final v = parseInputNumber(_qty[l.id] ?? '');
    return v.isFinite && v > 0 ? v : 0;
  }

  List<(GoodsReceiptLine, double)> _picked(GoodsReceipt? d) => [
    if (d != null)
      for (final l in d.lines)
        if (_asked(l) > 0) (l, _asked(l)),
  ];

  void _setQty(GoodsReceiptLine l, String v) {
    final n = parseInputNumber(v);
    final max = returnableQty(l);
    setState(
      () => _qty[l.id] = n.isFinite && n > max ? jsNumberString(max) : v,
    );
  }

  Future<void> _submit({
    required String branchId,
    required String? supplierId,
    required GoodsReceipt delivery,
  }) async {
    if (_qty.values.any(dashAmountRefused)) {
      DashToast.error(context, ref.read(tProvider)('inputs.unreadable'));
      return;
    }
    final picked = _picked(delivery);
    if (picked.isEmpty) return;
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final reason = _reason.trim().isEmpty ? null : _reason.trim();
    final lines = [
      for (final (l, q) in picked)
        ReturnLineInput(
          orgIngredientId: l.orgIngredientId,
          quantity: q,
          receiptLineId: l.id,
        ),
    ];
    final api = ref.read(apiProvider).purchasing;
    final act = _act;
    setState(() => _busy = true);
    try {
      await _keys.save(
        act,
        () => CreateReturnRequest(
          purchaseOrderId: _poId,
          supplierId: supplierId,
          forCredit: _forCredit,
          reason: reason,
          lines: lines,
          clientRef: _keys.keyFor(act),
          explicitNulls: {
            if (supplierId == null) 'supplier_id',
            if (reason == null) 'reason',
          },
        ),
        (body) => api.createReturn(branchId: branchId, body: body),
      );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('inventory.purchasing.newReturn'));
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, codedErrorText(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final org = ref.watch(orgIdProvider);
    final catalog = org == null
        ? const <OrgIngredient>[]
        : ref.watch(inventoryCatalogProvider(org)).value ?? const [];
    String unitOf(String ingredientId) {
      for (final i in catalog) {
        if (i.id == ingredientId) {
          return poUnitWord(t, i.unit);
        }
      }
      return '';
    }

    // ── The order ──
    final scope = widget.branchId ?? allBranchesId;
    final fixed = widget.poId;
    final ordersKey = (branchId: scope, status: null);
    final orders = fixed == null
        ? ref.watch(purchaseOrdersProvider(ordersKey))
        : null;
    final pickable = [
      for (final o in orders?.value ?? const <PurchaseOrder>[])
        if (returnablePoStatuses.contains(o.status)) o,
    ];
    final fixedRead = fixed == null
        ? null
        : ref.watch(purchaseOrderProvider(fixed));
    final fixedFull = fixedRead?.value;
    PurchaseOrder? chosen;
    for (final o in pickable) {
      if (o.id == _poId) chosen = o;
    }
    final String? poBranch = chosen?.branchId ?? fixedFull?.branchId;
    final String? poSupplierId = chosen?.supplierId ?? fixedFull?.supplierId;
    final String? poSupplier = chosen?.supplierName ?? fixedFull?.supplierName;
    final allBranches = scope == allBranchesId;

    // ── The delivery ──
    final receipts = _poId == null
        ? null
        : ref.watch(poReceiptsProvider(_poId!));
    final deliveries = deliveriesOf(receipts?.value);
    final delivery = _delivery(deliveries);
    final picked = _picked(delivery);
    final totalValue = picked.fold<int>(
      0,
      (sum, p) => sum + returnValueOf(p.$1, p.$2),
    );
    final totalQty = picked.fold<double>(0, (s, p) => s + p.$2);
    final qtyWord = picked.length == 1
        ? '${f.fmtNumber(totalQty)} ${unitOf(picked.single.$1.orgIngredientId)}'
              .trim()
        : '${picked.length} ${t('inventory.purchasing.items')}';

    // Typed while more could still go back; a return with no answer yet took
    // that itself, and goes out again as it was.
    final overCap =
        !_keys.unanswered(_act) &&
        picked.any((p) => p.$2 > returnableQty(p.$1));
    final canSubmit =
        poBranch != null &&
        delivery != null &&
        picked.isNotEmpty &&
        !overCap &&
        !_busy;

    Widget field(String label, Widget child) =>
        DashFormField<String>(label: label, builder: (context, _) => child);

    String orderLabel(PurchaseOrder o) => [
      poReference(id: o.id, reference: o.reference),
      if (o.supplierName != null) o.supplierName!,
      if (allBranches && o.branchName != null) o.branchName!,
    ].join(' · ');

    String deliveryLabel(GoodsReceipt d) => [
      f.fmtDate(d.receivedAt),
      if (d.deliveryNoteRef != null && d.deliveryNoteRef!.isNotEmpty)
        d.deliveryNoteRef!,
      '${d.lines.length} ${t('inventory.purchasing.items')}',
    ].join(' · ');

    return DashDialog(
      title: poSupplier == null
          ? t('inventory.purchasing.newReturn')
          : t('inventory.purchasing.returnTo', args: {'supplier': poSupplier}),
      description: t('inventory.purchasing.returns'),
      actions: DashDialogActions(
        label: picked.isEmpty
            ? t('inventory.purchasing.return')
            : t('inventory.purchasing.returnQty', args: {'qty': qtyWord}),
        busy: _busy,
        onSave: canSubmit
            ? () => _submit(
                branchId: poBranch,
                supplierId: poSupplierId,
                delivery: delivery,
              )
            : null,
      ),
      children: [
        if (fixed == null)
          field(
            t('inventory.purchasing.returnOrder'),
            DashSelect<String>(
              key: const ValueKey('return-order'),
              options: [
                for (final o in pickable)
                  DashOption(value: o.id, label: orderLabel(o)),
              ],
              value: _poId,
              onChanged: (id) => setState(() {
                _poId = id;
                _receiptId = null;
                _qty.clear();
              }),
              placeholder: pickable.isEmpty && (orders?.hasValue ?? false)
                  ? t('inventory.purchasing.returnNoOrders')
                  : t('inventory.purchasing.returnOrder'),
              semanticLabel: t('inventory.purchasing.returnOrder'),
              searchable: true,
              searchPlaceholder: t('common.search'),
              emptyText: t('common.noResults'),
            ),
          ),
        if (orders?.failedFirst ?? false)
          DashErrorState(
            message: errorMessage(orders!.error, t),
            retrying: orders.isLoading,
            onRetry: () => ref.invalidate(purchaseOrdersProvider(ordersKey)),
          ),
        if (fixedRead?.failedFirst ?? false)
          DashErrorState(
            message: errorMessage(fixedRead!.error, t),
            retrying: fixedRead.isLoading,
            onRetry: () => ref.invalidate(purchaseOrderProvider(fixed!)),
          ),
        if (_poId != null)
          field(
            t('inventory.purchasing.returnDelivery'),
            DashSelect<String>(
              key: const ValueKey('return-delivery'),
              options: [
                for (final d in deliveries)
                  DashOption(value: d.id, label: deliveryLabel(d)),
              ],
              value: delivery?.id,
              onChanged: (id) => setState(() {
                _receiptId = id;
                _qty.clear();
              }),
              placeholder: deliveries.isEmpty && (receipts?.hasValue ?? false)
                  ? t('inventory.purchasing.returnNoDeliveries')
                  : t('inventory.purchasing.returnDelivery'),
              semanticLabel: t('inventory.purchasing.returnDelivery'),
            ),
          ),
        if (receipts?.failedFirst ?? false)
          DashErrorState(
            message: errorMessage(receipts!.error, t),
            retrying: receipts.isLoading,
            onRetry: () => ref.invalidate(poReceiptsProvider(_poId!)),
          ),
        if (delivery != null) ...[
          Text(
            t(
              'inventory.purchasing.fromDeliveryOf',
              args: {'date': f.fmtDate(delivery.receivedAt)},
            ),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
          for (final l in delivery.lines)
            _ReturnLine(
              key: ValueKey('return-line-${l.id}'),
              line: l,
              unit: unitOf(l.orgIngredientId),
              value: _qty[l.id] ?? '',
              onChanged: (v) => _setQty(l, v),
            ),
          DashFormField<String>(
            label: t('inventory.purchasing.reason'),
            optionalText: '(${t('common.optional')})',
            builder: (context, _) => DashTextInput(
              key: const ValueKey('return-reason'),
              value: _reason,
              onChanged: (v) => setState(() => _reason = v),
              semanticLabel: t('inventory.purchasing.reason'),
            ),
          ),
          _Outcome(
            key: const ValueKey('return-for-credit'),
            selected: _forCredit,
            title: t('inventory.purchasing.forCredit'),
            hint: t(
              'inventory.purchasing.forCreditHint',
              args: {'amount': f.fmtMoney(totalValue)},
            ),
            onTap: () => setState(() => _forCredit = true),
          ),
          _Outcome(
            key: const ValueKey('return-for-replacement'),
            selected: !_forCredit,
            title: t('inventory.purchasing.forReplacement'),
            hint: t('inventory.purchasing.forReplacementHint'),
            onTap: () => setState(() => _forCredit = false),
          ),
        ],
      ],
    );
  }
}

/// One delivery line: its name, what can still go back and what that costs
/// (the delivery's own unit cost), and the quantity box.
class _ReturnLine extends ConsumerWidget {
  const _ReturnLine({
    required this.line,
    required this.unit,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final GoodsReceiptLine line;
  final String unit;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final max = returnableQty(line);
    final cost = lineUnitCost(line);
    return Container(
      padding: const EdgeInsets.all(Space.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                MadarClippedText(
                  line.ingredientName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: dashTextDirectionOf(line.ingredientName),
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                Text(
                  t(
                    'inventory.purchasing.canReturnUpTo',
                    args: {
                      'qty': '${f.fmtNumber(max)} $unit'.trim(),
                      'cost': cost == null
                          ? '—'
                          : f.fmtMoney(cost, maxFractionDigits: 6),
                    },
                  ),
                  key: ValueKey('return-max-${line.id}'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          SizedBox(
            width: Space.xxl * 3,
            child: PoNumberInput(
              key: ValueKey('return-qty-${line.id}'),
              value: value,
              onChanged: onChanged,
              semanticLabel: t('inventory.purchasing.returnQuantity'),
              placeholder: '0',
              enabled: max > 0,
            ),
          ),
        ],
      ),
    );
  }
}

/// One of the two outcomes, a radio-like card.
class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.selected,
    required this.title,
    required this.hint,
    required this.onTap,
    super.key,
  });

  final bool selected;
  final String title;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      selected: selected,
      semanticLabel: title,
      builder: (context, s) => Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(
            color: selected ? c.textPrimary : c.hairline,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          spacing: Space.sm,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DashIcon(
              selected ? 'check-circle' : 'circle',
              size: IconSize.sm,
              color: selected ? c.textPrimary : c.textSecondary,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                  Text(
                    hint,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
