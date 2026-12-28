/// The opening balance dialog: what the business already owed a supplier on
/// the day it started using payables (a figure we owe; a negative one means
/// the supplier owes us). Saved as a draft; the sheet posts it.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreateSupplierDoc,
        DocKind,
        DocLineInput,
        SupplierDocFull,
        UpdateSupplierDoc;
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
  SupplierDocFull? doc,
}) => DashDialog.show<bool>(
  context,
  builder: (_) => OpeningBalanceDialog(orgId: orgId, doc: doc),
);

class OpeningBalanceDialog extends ConsumerStatefulWidget {
  const OpeningBalanceDialog({required this.orgId, this.doc, super.key});

  final String orgId;

  /// A draft being edited.
  final SupplierDocFull? doc;

  @override
  ConsumerState<OpeningBalanceDialog> createState() =>
      _OpeningBalanceDialogState();
}

class _OpeningBalanceDialogState extends ConsumerState<OpeningBalanceDialog> {
  final _keys = AttemptKeys();
  late final SupplierDocFull? _doc = widget.doc;
  late String? _supplierId = _doc?.supplierId;
  late String? _branchId = _doc?.branchId;
  late String? _date = _doc?.docDate;
  late int? _total = _doc?.total;
  late String _note = _doc?.note ?? '';
  bool _busy = false;
  String? _refusal;
  late bool _branchPicked = _doc != null;

  /// The branch tag in force: the person's pick, else the default for them.
  String? _effBranch() {
    if (_branchPicked) return _branchId;
    return defaultBranchTag(
      orgWide: isOrgWide(ref.read(authzProvider)),
      scopeBranchId: ref.read(currentScopeProvider).branchId,
      branchIds: [
        for (final b in ref.read(activeBranchesProvider) ?? const []) b.id,
      ],
    );
  }

  bool get _valid => _supplierId != null && (_total ?? 0) != 0;

  Future<void> _save(String date) async {
    if (!_valid) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final doc = _doc;
    final note = _note.trim().isEmpty ? null : _note.trim();
    final act = {
      'org': widget.orgId,
      'supplier': _supplierId,
      'branch': _effBranch(),
      'date': date,
      'total': _total,
      'note': _note.trim(),
    };
    setState(() => _busy = true);
    try {
      if (doc != null) {
        await api.updateSupplierDoc(
          id: doc.id,
          body: UpdateSupplierDoc(
            branchId: _effBranch(),
            docDate: date,
            total: _total,
            note: note,
            // Central is a null branch: sent, or the old branch stays.
            explicitNulls: {if (_effBranch() == null) 'branch_id'},
          ),
        );
      } else {
        await api.createSupplierDoc(
          orgId: widget.orgId,
          body: CreateSupplierDoc(
            kind: DocKind.opening,
            supplierId: _supplierId!,
            branchId: _effBranch(),
            docDate: date,
            lines: const <DocLineInput>[],
            total: _total,
            note: note,
            clientRef: _keys.keyFor(act),
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('payables.toast.saved'));
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _refusal = errorMessage(e, t);
      });
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final date = _date ?? ymd(context.dashFormats.today());
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final branches = ref.watch(activeBranchesProvider) ?? const [];

    return DashDialog(
      title: _doc == null
          ? t('payables.action.openingBalance')
          : t('payables.action.editDoc', args: {'ref': _doc.ref}),
      description: t('payables.field.openingHint'),
      actions: DashDialogActions(
        label: t('payables.action.saveDraft'),
        busy: _busy,
        onSave: _valid ? () => _save(date) : null,
      ),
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
          enabled: _doc == null,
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
                options: branchTagOptions(
                  t,
                  branches,
                  orgWide: isOrgWide(ref.watch(authzProvider)),
                ),
                value: _effBranch(),
                onChanged: (v) => setState(() {
                  _branchId = v;
                  _branchPicked = true;
                }),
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
        DialogRefusal(_refusal),
      ],
    );
  }
}
