/// "Bill from orders…": pick one supplier's purchase orders and the server
/// makes ONE draft bill from what is left to bill on them (each line at its
/// order's exact price). One bill covers one supplier; an order with nothing
/// left to bill is refused in words by the server.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BillFromOrders, PurchaseOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../purchasing/purchasing_data.dart';
import '../shared/inventory_data.dart';
import 'bill_sheet.dart';
import 'payables_data.dart';
import 'payables_logic.dart';

/// Orders in these states have, or may have, something received to bill.
const Set<String> _billableStatuses = {
  'ordered',
  'partially_received',
  'received',
};

/// Opens the dialog; the new draft opens in its sheet once saved.
Future<void> showBillFromOrdersDialog(
  BuildContext context, {
  required String orgId,
}) => showDashDialog<void>(
  context,
  width: 640,
  builder: (_) => BillFromOrdersDialog(orgId: orgId),
);

class BillFromOrdersDialog extends ConsumerStatefulWidget {
  const BillFromOrdersDialog({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<BillFromOrdersDialog> createState() =>
      _BillFromOrdersDialogState();
}

class _BillFromOrdersDialogState extends ConsumerState<BillFromOrdersDialog> {
  final _keys = AttemptKeys();
  String? _supplierId;
  final Set<String> _picked = {};
  String _number = '';
  String? _date;
  bool _busy = false;

  Future<void> _save(String date) async {
    if (_picked.isEmpty) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final nav = Navigator.of(context);
    final root = Navigator.of(context, rootNavigator: true).context;
    final ids = _picked.toList()..sort();
    final act = {
      'org': widget.orgId,
      'orders': ids,
      'number': _number.trim(),
      'date': date,
    };
    setState(() => _busy = true);
    try {
      final doc = await api.billFromOrders(
        orgId: widget.orgId,
        body: BillFromOrders(
          purchaseOrderIds: ids,
          supplierNumber: _number.trim().isEmpty ? null : _number.trim(),
          docDate: date,
          clientRef: _keys.keyFor(act),
        ),
      );
      _keys.settle(act);
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('payables.toast.saved'));
      nav.pop();
      if (root.mounted) await showBillSheet(root, docId: doc.id);
    } on Object catch (e) {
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
    final date = _date ?? ymd(context.dashFormats.today());
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final scopeBranch = ref.watch(
      currentScopeProvider.select((s) => s.scopeBranchId),
    );
    final orders = ref.watch(
      purchaseOrdersProvider((branchId: scopeBranch, status: null)),
    );
    final mine = <PurchaseOrder>[
      for (final o in orders.value ?? const <PurchaseOrder>[])
        if (o.supplierId == _supplierId && _billableStatuses.contains(o.status))
          o,
    ];

    return DashSurface(
      title: t('payables.action.billFromOrders'),
      description: t('payables.field.orders'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('bfo-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            requiredMark: true,
            options: [
              for (final s in activeSuppliers(suppliers.value ?? const []))
                DashOption(value: s.id, label: s.name),
            ],
            value: _supplierId,
            onChanged: (v) => setState(() {
              _supplierId = v;
              _picked.clear();
            }),
          ),
          if (_supplierId != null && orders.hasValue && mine.isEmpty)
            Text(
              t('payables.empty.rows'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          for (final o in mine)
            Row(
              key: ValueKey('bfo-order-${o.id}'),
              spacing: Space.sm,
              children: [
                DashCheckbox(
                  value: _picked.contains(o.id),
                  semanticLabel: poReference(id: o.id, reference: o.reference),
                  alignStart: true,
                  onChanged: (v) => setState(() {
                    if (v) {
                      _picked.add(o.id);
                    } else {
                      _picked.remove(o.id);
                    }
                  }),
                ),
                Expanded(
                  child: Text(
                    [
                      poReference(id: o.id, reference: o.reference),
                      if (o.branchName != null) o.branchName!,
                      f.fmtDate(o.createdAt),
                    ].join(' · '),
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                ),
              ],
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashTextField(
                  key: const ValueKey('bfo-number'),
                  label: t('payables.field.supplierNumber'),
                  value: _number,
                  mono: true,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) => setState(() => _number = v),
                ),
              ),
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('bfo-date'),
                  label: t('payables.field.billDate'),
                  value: parseYmd(date),
                  onChanged: (d) => setState(() => _date = ymd(d)),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('bfo-save'),
          label: t('payables.action.createBill'),
          loading: _busy,
          onPressed: _picked.isEmpty ? null : () => _save(date),
        ),
      ],
    );
  }
}
