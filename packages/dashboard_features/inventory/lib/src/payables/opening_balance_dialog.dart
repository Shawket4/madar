/// The opening balance dialog: what the business already owed a supplier on
/// the day it started using payables (a figure we owe; a negative one means
/// the supplier owes us). Saved as a draft; the sheet posts it.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateSupplierDoc, DocKind, DocLineInput;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'doc_form.dart';
import 'payables_data.dart';
import 'payables_logic.dart';

Future<bool?> showOpeningBalanceDialog(
  BuildContext context, {
  required String orgId,
}) => showDashDialog<bool>(
  context,
  builder: (_) => OpeningBalanceDialog(orgId: orgId),
);

class OpeningBalanceDialog extends ConsumerStatefulWidget {
  const OpeningBalanceDialog({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<OpeningBalanceDialog> createState() =>
      _OpeningBalanceDialogState();
}

class _OpeningBalanceDialogState extends ConsumerState<OpeningBalanceDialog> {
  final _keys = AttemptKeys();
  String? _supplierId;
  String? _branchId;
  String? _date;
  int? _total;
  String _note = '';
  bool _busy = false;

  bool get _valid => _supplierId != null && (_total ?? 0) != 0;

  Future<void> _save(String date) async {
    if (!_valid) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final act = {
      'org': widget.orgId,
      'supplier': _supplierId,
      'branch': _branchId,
      'date': date,
      'total': _total,
      'note': _note.trim(),
    };
    setState(() => _busy = true);
    try {
      await api.createSupplierDoc(
        orgId: widget.orgId,
        body: CreateSupplierDoc(
          kind: DocKind.opening,
          supplierId: _supplierId!,
          branchId: _branchId,
          docDate: date,
          lines: const <DocLineInput>[],
          total: _total,
          note: _note.trim().isEmpty ? null : _note.trim(),
          clientRef: _keys.keyFor(act),
        ),
      );
      _keys.settle(act);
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
    final date = _date ?? ymd(context.dashFormats.today());
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final branches = ref.watch(activeBranchesProvider) ?? const [];

    return DashSurface(
      title: t('payables.action.openingBalance'),
      description: t('payables.field.openingHint'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('ob-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            requiredMark: true,
            options: [
              for (final s in activeSuppliers(suppliers.value ?? const []))
                DashOption(value: s.id, label: s.name),
            ],
            value: _supplierId,
            onChanged: (v) => setState(() => _supplierId = v),
          ),
          DashMoneyField(
            key: const ValueKey('ob-amount'),
            label: t('payables.field.openingAmount'),
            value: _total,
            allowEmpty: true,
            min: -1 << 40,
            onChanged: (v) => setState(() => _total = v),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('ob-date'),
                  label: t('payables.field.docDate'),
                  value: parseYmd(date),
                  onChanged: (d) => setState(() => _date = ymd(d)),
                ),
              ),
              Expanded(
                child: DashSelectField<String?>(
                  key: const ValueKey('ob-branch'),
                  label: t('payables.field.branch'),
                  options: branchTagOptions(t, branches),
                  value: _branchId,
                  onChanged: (v) => setState(() => _branchId = v),
                ),
              ),
            ],
          ),
          DashTextField(
            key: const ValueKey('ob-note'),
            label: t('payables.field.note'),
            value: _note,
            onChanged: (v) => setState(() => _note = v),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('ob-save'),
          label: t('payables.action.saveDraft'),
          loading: _busy,
          onPressed: _valid ? () => _save(date) : null,
        ),
      ],
    );
  }
}
