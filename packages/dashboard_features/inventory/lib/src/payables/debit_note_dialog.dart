/// The debit note dialog: a note that lowers what is owed to a supplier
/// (goods returned, a price allowance). Against a bill, its total is set
/// against that bill's open installments, oldest due first, when it is
/// posted; the rest stays on account. Saving makes a draft; the sheet posts.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateSupplierDoc, DocKind, DocStatus, SupplierDocFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'doc_form.dart';
import 'payables_data.dart';
import 'payables_logic.dart';

/// Opens the dialog for [orgId]; [against] is the posted bill it is for
/// (supplier and branch follow it). True once saved.
Future<bool?> showDebitNoteDialog(
  BuildContext context, {
  required String orgId,
  SupplierDocFull? against,
}) => showDashDialog<bool>(
  context,
  width: 640,
  builder: (_) => DebitNoteDialog(orgId: orgId, against: against),
);

class DebitNoteDialog extends ConsumerStatefulWidget {
  const DebitNoteDialog({required this.orgId, this.against, super.key});

  final String orgId;
  final SupplierDocFull? against;

  @override
  ConsumerState<DebitNoteDialog> createState() => _DebitNoteDialogState();
}

class _DebitNoteDialogState extends ConsumerState<DebitNoteDialog> {
  final _keys = AttemptKeys();
  late String? _supplierId = widget.against?.supplierId;
  late String? _billId = widget.against?.id;
  String _note = '';
  String? _date;
  final List<DocLineDraft> _lines = [DocLineDraft()];
  bool _busy = false;
  String? _refusal;
  bool _branchPicked = false;

  String? _branchId;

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

  Future<void> _save(String date) async {
    if (!_valid) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final lines = [
      for (final l in _lines)
        if (l.valid) l.toInput(),
    ];
    final act = {
      'org': widget.orgId,
      'supplier': _supplierId,
      'bill': _billId,
      'date': date,
      'note': _note.trim(),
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
    setState(() => _busy = true);
    try {
      await api.createSupplierDoc(
        orgId: widget.orgId,
        body: CreateSupplierDoc(
          kind: DocKind.debitNote,
          supplierId: _supplierId!,
          branchId: widget.against != null
              ? widget.against!.branchId
              : _effBranch(),
          appliesToDocId: _billId,
          docDate: date,
          lines: lines,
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
    final date = _date ?? ymd(context.dashFormats.today());
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final catalog = ref.watch(inventoryCatalogProvider(widget.orgId));
    // The bills it can be set against: this supplier's posted ones.
    final supplierId = _supplierId;
    final bills = supplierId == null
        ? null
        : ref.watch(
            supplierDocsProvider((
              orgId: widget.orgId,
              kind: DocKind.bill,
              status: DocStatus.posted,
              supplierId: supplierId,
              branchId: null,
              payState: null,
              onHold: null,
              from: null,
              to: null,
              q: null,
              limit: 200,
              offset: 0,
            )),
          );
    final totals = draftTotals(_lines);
    final fixed = widget.against != null;

    return DashSurface(
      title: t('payables.action.newDebitNote'),
      description: widget.against?.ref ?? t('payables.tabs.debitNotes'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('dn-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            requiredMark: true,
            enabled: !fixed,
            options: [
              for (final s in activeSuppliers(suppliers.value ?? const []))
                DashOption(value: s.id, label: s.name),
            ],
            value: _supplierId,
            onChanged: (v) => setState(() {
              _supplierId = v;
              _billId = null;
            }),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                flex: 2,
                child: DashSelectField<String?>(
                  key: const ValueKey('dn-bill'),
                  label: t('payables.field.appliesTo'),
                  enabled: !fixed && supplierId != null,
                  options: [
                    DashOption<String?>(
                      value: null,
                      label: t('payables.field.noBill'),
                    ),
                    for (final b in bills?.value?.items ?? const [])
                      DashOption<String?>(
                        value: b.id,
                        label: b.supplierNumber == null
                            ? b.ref
                            : '${b.ref} · ${b.supplierNumber}',
                      ),
                  ],
                  value: _billId,
                  onChanged: (v) => setState(() => _billId = v),
                ),
              ),
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('dn-date'),
                  label: t('payables.field.docDate'),
                  value: parseYmd(date),
                  onChanged: (d) => setState(() => _date = ymd(d)),
                ),
              ),
            ],
          ),
          if (!fixed)
            DashSelectField<String?>(
              key: const ValueKey('dn-branch'),
              label: t('payables.field.branch'),
              options: branchTagOptions(
                t,
                ref.watch(activeBranchesProvider) ?? const [],
                orgWide: isOrgWide(ref.watch(authzProvider)),
              ),
              value: _effBranch(),
              onChanged: (v) => setState(() {
                _branchId = v;
                _branchPicked = true;
              }),
            ),
          DocLinesEditor(
            lines: _lines,
            items: catalog.value ?? const [],
            t: t,
            keyPrefix: 'dn-line',
            onChanged: () => setState(() {}),
          ),
          DashTextField(
            key: const ValueKey('dn-note'),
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
            child: DashSummaryLine(
              label: t('payables.field.docTotal'),
              value: f.fmtMoney(totals.subtotal + totals.vat),
              emphasis: true,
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
          key: const ValueKey('dn-save'),
          label: t('payables.action.saveDraft'),
          loading: _busy,
          onPressed: _valid ? () => _save(date) : null,
        ),
      ],
    );
  }
}
