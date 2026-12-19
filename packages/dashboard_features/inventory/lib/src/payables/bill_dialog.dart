/// The bill dialog: a new bill typed from the supplier's invoice, or a draft
/// being edited. Saving makes (or changes) a DRAFT; posting is the sheet's
/// button, so a bill can be checked against its orders first.
///
/// A line is typed as the invoice's own total before VAT: the unit price is
/// worked out by the server, never the other way round.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateSupplierDoc, DocKind, SupplierDocFull, UpdateSupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'doc_form.dart';
import 'payables_data.dart';
import 'payables_logic.dart';

/// Opens the dialog for [orgId]: a new bill, or [doc] (a draft) to edit; true
/// once saved.
Future<bool?> showBillDialog(
  BuildContext context, {
  required String orgId,
  SupplierDocFull? doc,
}) => showDashDialog<bool>(
  context,
  width: 640,
  builder: (_) => BillDialog(orgId: orgId, doc: doc),
);

class BillDialog extends ConsumerStatefulWidget {
  const BillDialog({required this.orgId, this.doc, super.key});

  final String orgId;
  final SupplierDocFull? doc;

  @override
  ConsumerState<BillDialog> createState() => _BillDialogState();
}

class _BillDialogState extends ConsumerState<BillDialog> {
  /// One `client_ref` per new bill across tries: a save whose answer never
  /// came is that bill, never a second one.
  final _keys = AttemptKeys();
  String? _supplierId;
  String? _branchId;
  String _number = '';
  String _note = '';
  String? _termId;
  late String _date;
  final List<DocLineDraft> _lines = [];
  bool _busy = false;
  String? _refusal;
  bool _branchPicked = false;
  bool _filled = false;

  bool get _editing => widget.doc != null;

  void _fill(String today) {
    if (_filled) return;
    _filled = true;
    final d = widget.doc;
    if (d == null) {
      _date = today;
      _lines.add(DocLineDraft());
      return;
    }
    _supplierId = d.supplierId;
    _branchId = d.branchId;
    _branchPicked = true;
    _number = d.supplierNumber ?? '';
    _note = d.note ?? '';
    _termId = d.paymentTermId;
    _date = d.docDate;
    _lines.addAll([for (final l in d.lines) DocLineDraft.from(l)]);
    if (_lines.isEmpty) _lines.add(DocLineDraft());
  }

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

  bool get _valid =>
      _supplierId != null &&
      _lines.every(
        (l) => l.valid || (l.subtotal == null && l.description.isEmpty),
      ) &&
      _lines.any((l) => l.valid);

  Future<void> _save() async {
    if (!_valid) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final lines = [
      for (final l in _lines)
        if (l.valid) l.toInput(),
    ];
    setState(() => _busy = true);
    try {
      if (_editing) {
        await api.updateSupplierDoc(
          id: widget.doc!.id,
          body: UpdateSupplierDoc(
            supplierId: _supplierId,
            branchId: _effBranch(),
            supplierNumber: _number.trim().isEmpty ? null : _number.trim(),
            docDate: _date,
            paymentTermId: _termId,
            lines: lines,
            note: _note.trim().isEmpty ? null : _note.trim(),
            explicitNulls: {
              if (_effBranch() == null) 'branch_id',
              if (_termId == null) 'payment_term_id',
              if (_number.trim().isEmpty) 'supplier_number',
              if (_note.trim().isEmpty) 'note',
            },
          ),
        );
      } else {
        final act = {
          'org': widget.orgId,
          'supplier': _supplierId,
          'branch': _effBranch(),
          'number': _number.trim(),
          'date': _date,
          'term': _termId,
          'lines': [
            for (final l in _lines)
              [
                l.itemId,
                l.category,
                l.description,
                l.qty,
                l.subtotal,
                l.vatPercent,
              ],
          ],
        };
        await api.createSupplierDoc(
          orgId: widget.orgId,
          body: CreateSupplierDoc(
            kind: DocKind.bill,
            supplierId: _supplierId!,
            branchId: _effBranch(),
            supplierNumber: _number.trim().isEmpty ? null : _number.trim(),
            docDate: _date,
            paymentTermId: _termId,
            lines: lines,
            note: _note.trim().isEmpty ? null : _note.trim(),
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
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    _fill(ymd(context.dashFormats.today()));
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final catalog = ref.watch(inventoryCatalogProvider(widget.orgId));
    final terms = ref.watch(paymentTermsProvider(widget.orgId));
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final totals = draftTotals(_lines);

    return DashSurface(
      title: _editing ? widget.doc!.ref : t('payables.action.createBill'),
      description: t('payables.tabs.bills'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('bill-supplier'),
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashTextField(
                  key: const ValueKey('bill-number'),
                  label: t('payables.field.supplierNumber'),
                  value: _number,
                  mono: true,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) => setState(() => _number = v),
                ),
              ),
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('bill-date'),
                  label: t('payables.field.billDate'),
                  value: parseYmd(_date),
                  onChanged: (d) => setState(() => _date = ymd(d)),
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashSelectField<String?>(
                  key: const ValueKey('bill-branch'),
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
              Expanded(
                child: DashSelectField<String?>(
                  key: const ValueKey('bill-term'),
                  label: t('payables.field.paymentTerm'),
                  options: [
                    DashOption<String?>(
                      value: null,
                      label: t('payables.field.noTerm'),
                    ),
                    for (final term in terms.value ?? const [])
                      if (term.isActive || term.id == _termId)
                        DashOption<String?>(value: term.id, label: term.name),
                  ],
                  value: _termId,
                  onChanged: (v) => setState(() => _termId = v),
                ),
              ),
            ],
          ),
          DocLinesEditor(
            lines: _lines,
            items: catalog.value ?? const [],
            t: t,
            keyPrefix: 'bill-line',
            onChanged: () => setState(() {}),
          ),
          DashTextField(
            key: const ValueKey('bill-note'),
            label: t('payables.field.note'),
            value: _note,
            onChanged: (v) => setState(() => _note = v),
          ),
          DialogRefusal(_refusal),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              children: [
                DashSummaryLine(
                  label: t('payables.field.subtotal'),
                  value: f.fmtMoney(totals.subtotal),
                ),
                DashSummaryLine(
                  label: t('payables.field.vat'),
                  value: f.fmtMoney(totals.vat),
                ),
                DashSummaryLine(
                  label: t('payables.field.billTotal'),
                  value: f.fmtMoney(totals.subtotal + totals.vat),
                  emphasis: true,
                ),
              ],
            ),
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
          key: const ValueKey('bill-save'),
          label: t('payables.action.saveDraft'),
          loading: _busy,
          onPressed: _valid ? _save : null,
        ),
      ],
    );
  }
}
