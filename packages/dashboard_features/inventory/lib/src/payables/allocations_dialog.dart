/// "Change what it is set against": the open bills with what a payment (or a
/// debit note / negative opening) sets against each, prefilled with what it
/// holds now. The server REPLACES the whole set. What the lines do not use
/// stays on account.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AllocationInput, AllocationView;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payables_data.dart';
import 'payment_dialog.dart' show OpenBillsTable;
import 'payables_logic.dart';

/// Opens the editor. [save] sends the new set (`putPaymentAllocations` or
/// `putDocAllocations`); [countsAlready] is true for a posted payment or
/// credit. True once saved.
Future<bool?> showAllocationsDialog(
  BuildContext context, {
  required String orgId,
  required String supplierId,
  required String title,
  required int capacity,
  required List<AllocationView> current,
  required bool countsAlready,
  required Future<Object?> Function(List<AllocationInput> set) save,
}) => showDashDialog<bool>(
  context,
  width: 680,
  builder: (_) => AllocationsDialog(
    orgId: orgId,
    supplierId: supplierId,
    title: title,
    capacity: capacity,
    current: current,
    countsAlready: countsAlready,
    save: save,
  ),
);

class AllocationsDialog extends ConsumerStatefulWidget {
  const AllocationsDialog({
    required this.orgId,
    required this.supplierId,
    required this.title,
    required this.capacity,
    required this.current,
    required this.countsAlready,
    required this.save,
    super.key,
  });

  final String orgId;
  final String supplierId;
  final String title;
  final int capacity;
  final List<AllocationView> current;
  final bool countsAlready;
  final Future<Object?> Function(List<AllocationInput> set) save;

  @override
  ConsumerState<AllocationsDialog> createState() => _AllocationsDialogState();
}

class _AllocationsDialogState extends ConsumerState<AllocationsDialog> {
  final Map<String, int> _edits = {};
  bool _busy = false;

  List<CurrentAllocation> get _current => [
    for (final a in widget.current)
      if (a.releasedOn == null)
        (
          installmentId: a.installmentId,
          docId: a.toDocId,
          ref: a.toRef,
          dueDate: a.allocatedOn,
          amount: a.amount,
        ),
  ];

  Future<void> _submit(List<AllocationRow> rows) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await widget.save([
        for (final a in allocationsPayload(rows))
          AllocationInput(installmentId: a.installmentId, amount: a.amount),
      ]);
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('payables.toast.saved'));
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
    final f = ref.watch(formatProvider);
    final today = context.dashFormats.today();
    final due = ref.watch(
      payablesDueProvider((
        orgId: widget.orgId,
        until: addDays(ymd(today), 3650),
        supplierId: widget.supplierId,
        branchId: null,
      )),
    );
    final open = [
      for (final g in due.value?.groups ?? const [])
        for (final l in g.lines)
          if (l.residual > 0)
            OpenLine(
              installmentId: l.installmentId,
              docId: l.docId,
              ref: l.ref,
              dueDate: l.dueDate,
              residual: l.residual,
            ),
    ];
    final lines = editableLines(
      open: open,
      current: _current,
      countsAlready: widget.countsAlready,
    );
    final prev = allocationEditPreview(
      lines: lines,
      current: _current,
      capacity: widget.capacity,
      edits: _edits,
    );
    return DashSurface(
      title: t('payables.action.editAllocations'),
      description: '${widget.title} · ${f.fmtMoney(widget.capacity)}',
      body: OpenBillsTable(
        key: const ValueKey('alloc-preview'),
        rows: prev.rows,
        onAccount: prev.onAccount,
        over: prev.over,
        loading: due.awaitingFirst,
        f: f,
        t: t,
        onEdit: (id, v) => setState(() {
          if (v == null) {
            _edits.remove(id);
          } else {
            _edits[id] = v;
          }
        }),
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('alloc-save'),
          label: t('common.save'),
          loading: _busy,
          onPressed: due.hasValue && !prev.over ? () => _submit(prev.rows) : null,
        ),
      ],
    );
  }
}
