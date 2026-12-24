/// Edit a draft bill, or write a debit note (the same form). A new bill
/// starts from the supplier's orders instead (`new_bill_dialog.dart`). An
/// order's line keeps its item: only its quantity, total and VAT are what the
/// invoice says. Saving makes (or changes) a DRAFT; the sheet posts it.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CreateSupplierDoc,
        DocKind,
        DocStatus,
        OrgIngredient,
        Supplier,
        SupplierDocFull,
        UpdateSupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../purchasing/supplier_form.dart' show FieldPair;
import '../shared/inventory_data.dart';
import 'doc_form.dart';
import 'payables_data.dart';
import 'payables_logic.dart';
import 'term_select.dart';

/// What a debit note starts from: the bill it is against, or only a supplier
/// ([billId] null).
typedef NoteAgainst = ({String? billId, String supplierId, String? branchId});

/// Opens [doc] (a draft bill or debit note) to edit, or a new debit note
/// ([against]). The saved document, null when closed without saving.
Future<SupplierDocFull?> showDocDialog(
  BuildContext context, {
  required String orgId,
  SupplierDocFull? doc,
  NoteAgainst? against,
}) => DashDialog.show<SupplierDocFull>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => DocDialog(orgId: orgId, doc: doc, against: against),
);

class DocDialog extends ConsumerStatefulWidget {
  const DocDialog({required this.orgId, this.doc, this.against, super.key});

  final String orgId;
  final SupplierDocFull? doc;
  final NoteAgainst? against;

  @override
  ConsumerState<DocDialog> createState() => _DocDialogState();
}

class _DocDialogState extends ConsumerState<DocDialog> {
  static const String _onAccount = '';

  /// One `client_ref` per new note across tries.
  final _keys = AttemptKeys();
  late final SupplierDocFull? _doc = widget.doc;
  late final bool _bill = _doc != null && _doc.kind != DocKind.debitNote;
  late String? _supplierId = _doc?.supplierId ?? widget.against?.supplierId;
  late String _number = _doc?.supplierNumber ?? '';
  late String? _date = _doc?.docDate;
  late String _term = termOf(_doc);
  late String _applies =
      _doc?.appliesToDocId ?? widget.against?.billId ?? _onAccount;

  /// A debit note for a bill follows that bill's branch.
  late bool _branchPicked = _doc != null || widget.against?.branchId != null;
  late String? _branchId = _doc != null
      ? _doc.branchId
      : widget.against?.branchId;
  late final List<DocLineDraft> _lines = [
    for (final l in _doc?.lines ?? const []) DocLineDraft.from(l),
  ];
  bool _busy = false;
  String? _refusal;

  @override
  void initState() {
    super.initState();
    if (_lines.isEmpty && !_bill) _lines.add(DocLineDraft.item());
  }

  Future<void> _save(String date, String? branchId) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final started = [
      for (final l in _lines)
        if (l.started) l,
    ];
    final lines = [for (final l in started) l.toInput(t)];
    final number = _number.trim().isEmpty ? null : _number.trim();
    final applies = _applies == _onAccount ? null : _applies;
    setState(() {
      _busy = true;
      _refusal = null;
    });
    try {
      final SupplierDocFull saved;
      if (_doc != null) {
        final term = _bill ? termBody(_term, termOf(_doc)) : null;
        saved = await api.updateSupplierDoc(
          id: _doc.id,
          body: UpdateSupplierDoc(
            supplierId: _supplierId,
            branchId: branchId,
            supplierNumber: number,
            docDate: date,
            paymentTermId: term?.termId,
            singlePayment: term?.single,
            appliesToDocId: _bill ? null : applies,
            lines: lines,
            explicitNulls: {
              if (branchId == null) 'branch_id',
              if (number == null) 'supplier_number',
              if (!_bill && applies == null) 'applies_to_doc_id',
              ...?term?.nulls,
            },
          ),
        );
      } else {
        final act = {
          'org': widget.orgId,
          'supplier': _supplierId,
          'branch': branchId,
          'number': number,
          'date': date,
          'applies': applies,
          'lines': [for (final l in started) l.act],
        };
        saved = await api.createSupplierDoc(
          orgId: widget.orgId,
          body: CreateSupplierDoc(
            kind: DocKind.debitNote,
            supplierId: _supplierId!,
            branchId: branchId,
            supplierNumber: number,
            docDate: date,
            appliesToDocId: applies,
            lines: lines,
            clientRef: _keys.keyFor(act),
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      if (!_bill || termTaken(_term, saved)) {
        DashToast.success(context, t('payables.toast.saved'));
      } else {
        DashToast.warning(context, t('payables.toast.termKept'));
      }
      Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (!mounted) return;
      // Said in the dialog too, which stays open to fix it.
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
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ??
        const <Supplier>[];
    final catalog =
        ref.watch(inventoryCatalogProvider(widget.orgId)).value ??
        const <OrgIngredient>[];
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final orgWide = isOrgWide(ref.watch(authzProvider));
    final branchId = _branchPicked
        ? _branchId
        : defaultBranchTag(
            orgWide: orgWide,
            scopeBranchId: ref.watch(
              currentScopeProvider.select((s) => s.branchId),
            ),
            branchIds: [for (final b in branches) b.id],
          );
    final date = _date ?? ymd(context.dashFormats.today());
    final supplierId = _supplierId;
    final bills = _bill || supplierId == null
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
              limit: payablesAll,
              offset: 0,
            )),
          );
    final started = _lines.where((l) => l.started);
    final ready =
        supplierId != null &&
        started.isNotEmpty &&
        started.every((l) => l.ready);
    final totals = draftTotals(_lines);
    final supplierTerm = suppliers
        .where((s) => s.id == supplierId)
        .firstOrNull
        ?.paymentTermId;

    return DashDialog(
      title: _doc != null
          ? t('payables.action.editDoc', args: {'ref': _doc.ref})
          : t('payables.action.newDebitNote'),
      description: t('payables.draftHint'),
      actions: DashDialogActions(
        label: t('payables.action.saveDraft'),
        busy: _busy,
        onSave: ready ? () => _save(date, branchId) : null,
      ),
      children: [
        FieldPair(
          DashSelectField<String>(
            key: const ValueKey('doc-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            enabled: _doc == null,
            options: [
              for (final s in suppliers)
                if (s.isActive || s.id == supplierId)
                  DashOption(value: s.id, label: s.name),
            ],
            value: supplierId,
            onChanged: (v) => setState(() {
              _supplierId = v;
              _applies = _onAccount;
            }),
          ),
          DashTextField(
            key: const ValueKey('doc-number'),
            label: t('payables.field.supplierNumber'),
            value: _number,
            textDirection: TextDirection.ltr,
            onChanged: (v) => setState(() => _number = v),
          ),
        ),
        FieldPair(
          DashDateFormField(
            key: const ValueKey('doc-date'),
            label: _bill
                ? t('payables.field.billDate')
                : t('payables.field.docDate'),
            value: parseYmd(date),
            onChanged: (d) => setState(() => _date = ymd(d)),
          ),
          BranchTagField(
            branches: branches,
            orgWide: orgWide,
            value: branchId,
            onChanged: (v) => setState(() {
              _branchId = v;
              _branchPicked = true;
            }),
          ),
        ),
        if (_bill)
          TermSelect(
            orgId: widget.orgId,
            value: _term,
            onChanged: (v) => setState(() => _term = v),
            inherited: supplierTerm == null
                ? null
                : (id: supplierTerm, fromOrder: false),
          )
        else
          DashSelectField<String>(
            key: const ValueKey('doc-applies'),
            label: t('payables.field.appliesTo'),
            enabled: supplierId != null,
            options: [
              DashOption(
                value: _onAccount,
                label: t('payables.pay.onAccountOnly'),
              ),
              for (final b in bills?.value?.items ?? const [])
                DashOption(
                  value: b.id,
                  label: '${b.ref} · ${f.fmtMoney(b.residual)}',
                ),
            ],
            value: _applies,
            onChanged: (v) => setState(() => _applies = v),
          ),
        DocLinesEditor(
          lines: _lines,
          items: catalog,
          t: t,
          addsItems: !_bill,
          onChanged: () => setState(() {}),
        ),
        Container(
          padding: const EdgeInsets.only(top: Space.sm),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.hairline)),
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
                label: _bill
                    ? t('payables.field.billTotal')
                    : t('payables.field.docTotal'),
                value: f.fmtMoney(totals.total),
                emphasis: true,
              ),
            ],
          ),
        ),
        if (_refusal != null) DialogRefusal(_refusal),
      ],
    );
  }
}
