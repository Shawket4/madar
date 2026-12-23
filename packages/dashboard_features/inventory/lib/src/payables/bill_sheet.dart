/// A document's sheet (`showBillSheet`): a bill, a debit note or an opening
/// balance with its lines, installments and what is set against it, and for
/// a bill the three-way match panel ([MatchPanel]): what was ordered, what
/// arrived and what the supplier billed, with a sentence for everything that
/// differs. The buttons follow the document's state and the person's
/// capabilities: Edit and Cancel draft, Post (or Approve and post), Put on
/// hold, Reverse, Add debit note.
///
/// A posted bill is never edited: fix it with a debit note, or reverse it.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BillControl,
        DocKind,
        DocMatch,
        DocMatchLine,
        DocStatus,
        HoldRequest,
        PostDocRequest,
        PutAllocations,
        ReverseRequest,
        SupplierDocFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_parts.dart' show FactGrid;
import '../shared/reason_dialog.dart';
import 'allocations_dialog.dart';
import 'bill_dialog.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

/// Opens the sheet on the document [docId].
Future<void> showBillSheet(BuildContext context, {required String docId}) =>
    showDashSidePanel<void>(
      context,
      width: 640,
      builder: (_) => BillSheet(docId: docId),
    );

class BillSheet extends ConsumerStatefulWidget {
  const BillSheet({required this.docId, super.key});

  final String docId;

  @override
  ConsumerState<BillSheet> createState() => _BillSheetState();
}

class _BillSheetState extends ConsumerState<BillSheet> {
  bool _busy = false;

  /// "Jan 1 (15 days)": the due date and, for a bill, the days it is given.
  static String _dueText(Translator t, DashFormat f, SupplierDocFull d) {
    final due = d.dueDate;
    if (due == null) return '—';
    final date = f.fmtDate(due);
    if (d.kind != DocKind.bill) return date;
    final days = t(
      'payables.daysCount',
      args: {'count': daysBetween(d.docDate, due)},
    );
    return '$date $days';
  }

  /// Runs one step of the document (the server decides if it may), then
  /// refreshes everything payables shows.
  Future<bool> _act(
    Future<Object?> Function() call,
    String doneKey, {
    bool close = false,
  }) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await call();
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return true;
      DashToast.success(context, t(doneKey));
      setState(() => _busy = false);
      if (close) Navigator.of(context).pop();
      return true;
    } on Object catch (e) {
      if (!mounted) return false;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
      return false;
    }
  }

  Future<bool> _post(SupplierDocFull d, {required bool approve}) => _act(
    () => ref
        .read(apiProvider)
        .payables
        .postSupplierDoc(
          id: d.id,
          body: PostDocRequest(approve: approve ? true : null),
        ),
    'payables.toast.posted',
  );

  Future<void> _cancelDraft(SupplierDocFull d) async {
    final t = ref.read(tProvider);
    final sure = await dashConfirm(
      context,
      title: t('payables.confirm.cancelDraft', args: {'name': d.ref}),
      text: t('payables.confirm.cancelDraftBody'),
      verb: t('payables.action.cancelDraft'),
      danger: true,
    );
    if (!sure || !mounted) return;
    await _act(
      () => ref.read(apiProvider).payables.cancelSupplierDoc(id: d.id),
      'payables.toast.saved',
      close: true,
    );
  }

  /// On hold, or off it, with an optional note.
  Future<void> _hold(SupplierDocFull d) async {
    final t = ref.read(tProvider);
    final words = d.onHold
        ? t('payables.action.releaseHold')
        : t('payables.action.putOnHold');
    await showReasonDialog(
      context,
      title: words,
      label: t('payables.field.note'),
      confirmLabel: words,
      onConfirm: (note) => _act(
        () => ref
            .read(apiProvider)
            .payables
            .holdSupplierDoc(
              id: d.id,
              body: HoldRequest(
                onHold: !d.onHold,
                note: note.isEmpty ? null : note,
              ),
            ),
        'payables.toast.saved',
      ),
    );
  }

  /// The statement keeps the reason.
  Future<void> _reverse(SupplierDocFull d) async {
    final t = ref.read(tProvider);
    await showReasonDialog(
      context,
      title: t('payables.confirm.reverseTitle', args: {'ref': d.ref}),
      description: t('payables.confirm.reverseDoc'),
      label: t('payables.field.reason'),
      confirmLabel: t('payables.action.reverse'),
      required: true,
      destructive: true,
      onConfirm: (reason) => _act(
        () => ref
            .read(apiProvider)
            .payables
            .reverseSupplierDoc(id: d.id, body: ReverseRequest(reason: reason)),
        'payables.toast.reversed',
      ),
    );
  }

  /// A debit note against this bill; the new note takes this sheet's place.
  Future<void> _addDebitNote(SupplierDocFull d) async {
    final nav = Navigator.of(context);
    final under = Navigator.of(context, rootNavigator: true).context;
    final note = await showDocDialog(
      context,
      orgId: d.orgId,
      against: (
        billId: d.id,
        supplierId: d.supplierId,
        branchId: d.branchId,
      ),
    );
    if (note == null || !mounted) return;
    nav.pop();
    if (under.mounted) await showBillSheet(under, docId: note.id);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final async = ref.watch(supplierDocProvider(widget.docId));
    final d = async.value;
    if (d == null) {
      return DashSurface(
        title: t('payables.title'),
        body: async.hasError && !async.isLoading
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () =>
                    ref.invalidate(supplierDocProvider(widget.docId)),
                retrying: async.isLoading,
              )
            : const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [
                  DashSkeleton(height: Space.xxl),
                  DashSkeleton(height: Space.xxl * 4),
                ],
              ),
      );
    }

    final authz = ref.watch(authzProvider);
    final canCreate = authz.can(Cap.purchasingBillsCreate);
    final canPost = authz.can(Cap.purchasingBillsPost);
    final isBill = d.kind == DocKind.bill;
    final isDraft = d.status == DocStatus.draft;
    final isPosted = d.status == DocStatus.posted;
    // Only a bill with order lines has anything to match.
    final hasMatch =
        isBill && d.lines.any((l) => l.purchaseOrderLineId != null);
    final matchAsync = hasMatch ? ref.watch(docMatchProvider(d.id)) : null;
    final match = matchAsync?.value;
    final matchFailed = matchAsync?.failedFirst ?? false;
    // Never post before knowing whether the bill needs an approver.
    final matchPending = hasMatch && match == null;
    final mode = match == null
        ? PostMode.post
        : postMode(
            blocksPosting: match.blocksPosting,
            canApprove: match.canApprove,
          );
    final c = context.madarColors;

    final facts = <(String, Widget)>[
      (
        isBill ? t('payables.field.billDate') : t('payables.field.date'),
        Text(f.fmtDate(d.docDate)),
      ),
      (t('payables.field.dueDate'), Text(_dueText(t, f, d))),
      if (d.deliveredTo.isNotEmpty)
        (t('payables.col.deliveredTo'), Text(d.deliveredTo.join(', '))),
      if (d.branchName != null)
        (t('payables.field.branch'), Text(d.branchName!)),
      if (d.etaUuid != null)
        (
          t('payables.field.etaUuid'),
          Text(d.etaUuid!, textDirection: TextDirection.ltr),
        ),
    ];

    return DashSurface(
      title: d.ref,
      titleTrailing: Wrap(
        spacing: Space.xs,
        children: [
          DocStatePill(status: d.status, payState: d.payState, t: t),
          if (d.onHold) OnHoldPill(t: t),
        ],
      ),
      description: [
        d.supplierName,
        if (d.supplierNumber != null)
          t(
            'payables.statement.supplierInvoice',
            args: {'number': d.supplierNumber},
          ),
        if (d.purchaseOrders.isNotEmpty)
          t(
            'payables.fromOrders',
            args: {'refs': docSubLine(t, d.purchaseOrders, const [])},
          ),
        if (d.reversesRef != null)
          t('payables.statement.reversalOf', args: {'ref': d.reversesRef}),
      ].join(' · '),
      wrapActions: true,
      actions: [
        if (isDraft && canCreate)
          DashButton(
            key: const ValueKey('bill-cancel-draft'),
            label: t('payables.action.cancelDraft'),
            variant: DashButtonVariant.outlineDanger,
            onPressed: _busy ? null : () => _cancelDraft(d),
          ),
        if (isDraft && canCreate)
          DashButton(
            key: const ValueKey('bill-edit'),
            label: t('common.edit'),
            variant: DashButtonVariant.outline,
            onPressed: _busy
                ? null
                : () => showDocDialog(context, orgId: d.orgId, doc: d),
          ),
        if (isPosted && isBill && canCreate)
          DashButton(
            key: const ValueKey('bill-add-debit-note'),
            label: t('payables.action.addDebitNote'),
            variant: DashButtonVariant.outline,
            onPressed: _busy ? null : () => _addDebitNote(d),
          ),
        if (isPosted &&
            canPost &&
            d.residual > 0 &&
            (d.kind == DocKind.debitNote ||
                (d.kind == DocKind.opening && d.total < 0)))
          DashButton(
            key: const ValueKey('bill-edit-allocations'),
            label: t('payables.action.editAllocations'),
            variant: DashButtonVariant.outline,
            onPressed: _busy
                ? null
                : () => showAllocationsDialog(
                    context,
                    orgId: d.orgId,
                    supplierId: d.supplierId,
                    title: d.ref,
                    capacity: d.total.abs(),
                    current: d.allocations,
                    countsAlready: true,
                    save: (set) => ref
                        .read(apiProvider)
                        .payables
                        .putDocAllocations(
                          id: d.id,
                          body: PutAllocations(allocations: set),
                        ),
                  ),
          ),
        if (isPosted && d.kind != DocKind.debitNote && canPost)
          DashButton(
            key: const ValueKey('bill-hold'),
            label: d.onHold
                ? t('payables.action.releaseHold')
                : t('payables.action.putOnHold'),
            variant: DashButtonVariant.outline,
            onPressed: _busy ? null : () => _hold(d),
          ),
        if (isPosted && canPost)
          DashButton(
            key: const ValueKey('bill-reverse'),
            label: t('payables.action.reverse'),
            variant: DashButtonVariant.outlineDanger,
            onPressed: _busy ? null : () => _reverse(d),
          ),
        if (isDraft && canPost)
          DashButton(
            key: const ValueKey('bill-post'),
            label: mode == PostMode.approve
                ? t('payables.action.approveAndPost')
                : t('payables.action.post'),
            loading: _busy,
            onPressed: mode == PostMode.blocked || matchPending
                ? null
                : () => _post(d, approve: mode == PostMode.approve),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          FactGrid(facts: facts),
          if (hasMatch && match != null)
            MatchPanel(
              key: const ValueKey('bill-match'),
              match: match,
              supplierName: d.supplierName,
              supplierNumber: d.supplierNumber,
              showNeedsApproval: isDraft && mode == PostMode.blocked,
            ),
          if (matchFailed)
            DashErrorState(
              title: t('payables.match.failed'),
              message: errorMessage(matchAsync!.error, t),
              onRetry: () => ref.invalidate(docMatchProvider(d.id)),
              retrying: matchAsync.isLoading,
            ),
          _LinesSection(doc: d, f: f, t: t),
          if (d.installments.isNotEmpty)
            _InstallmentsSection(doc: d, f: f, t: t),
          if (d.allocations.isNotEmpty) _AllocationsSection(doc: d, f: f, t: t),
          DashCard(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            child: Column(
              children: [
                DashSummaryLine(
                  label: t('payables.field.subtotal'),
                  value: f.fmtMoney(d.subtotal),
                ),
                DashSummaryLine(
                  label: t('payables.field.vat'),
                  value: f.fmtMoney(d.vat),
                ),
                Divider(height: 1, color: c.hairline),
                DashSummaryLine(
                  label: isBill
                      ? t('payables.field.billTotal')
                      : t('payables.field.total'),
                  value: f.fmtMoney(d.total),
                  emphasis: true,
                ),
              ],
            ),
          ),
          if (d.note != null && d.note!.isNotEmpty)
            Text(
              d.note!,
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          if (isPosted && d.kind != DocKind.opening)
            Text(
              t(
                isBill
                    ? 'payables.postedFinal'
                    : 'payables.postedNoteFinal',
              ),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
    );
  }
}

// ── The match panel ────────────────────────────────────────────────────────

/// The three-way match: per order line, Ordered, Received and Billed side by
/// side (quantity, price per unit, line total), then a sentence for every
/// difference. Warnings never block by themselves; the organisation's rule
/// decides whether posting needs an approver.
class MatchPanel extends ConsumerWidget {
  const MatchPanel({
    required this.match,
    required this.supplierName,
    this.supplierNumber,
    this.showNeedsApproval = false,
    super.key,
  });

  final DocMatch match;
  final String supplierName;
  final String? supplierNumber;

  /// Posting is blocked until an approver does it: say so.
  final bool showNeedsApproval;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final number = supplierNumber ?? '';

    final docLevel = <MatchSentence>[
      for (final w in match.warnings)
        ?warningSentence(
          f,
          w,
          control: match.billControl,
          supplier: supplierName,
          number: number,
        ),
    ];
    final duplicate = docLevel.any((s) => s.key == 'payables.match.duplicate');
    if (number.isNotEmpty && !duplicate) {
      docLevel.add(
        MatchSentence('payables.match.numberUnused', {
          'number': number,
          'supplier': supplierName,
        }, warn: false),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Semantics(
          header: true,
          child: Text(
            t('payables.match.title'),
            style: DashType.sectionTitle.copyWith(color: c.textPrimary),
          ),
        ),
        if (match.lines.isEmpty)
          Text(
            t('payables.match.noPoLines'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        for (final line in match.lines)
          _MatchLineCard(
            key: ValueKey('match-line-${line.docLineId}'),
            line: line,
            control: match.billControl,
            supplierName: supplierName,
            f: f,
            t: t,
          ),
        if (docLevel.isNotEmpty)
          DashCard(
            padding: const EdgeInsets.all(Space.md),
            child: _Sentences(
              key: const ValueKey('match-doc-sentences'),
              sentences: docLevel,
              t: t,
            ),
          ),
        if (showNeedsApproval)
          Text(
            t('payables.match.needsApproval'),
            key: const ValueKey('match-needs-approval'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          )
        else if (!match.matchBlocks)
          Text(
            t('payables.match.advisory'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}

class _MatchLineCard extends StatelessWidget {
  const _MatchLineCard({
    required this.line,
    required this.control,
    required this.supplierName,
    required this.f,
    required this.t,
    super.key,
  });

  final DocMatchLine line;
  final BillControl control;
  final String supplierName;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final sentences = lineSentences(
      f,
      line,
      control: control,
      supplier: supplierName,
    );
    TextStyle head() => DashType.small.copyWith(color: c.textSecondary);
    Widget cell(String text, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Text(
        text,
        textAlign: TextAlign.end,
        style: (strong ? DashType.monoMedium : DashType.mono).copyWith(
          color: c.textPrimary,
        ),
      ),
    );
    Widget label(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Text(text, style: DashType.body.copyWith(color: c.textSecondary)),
    );
    Widget header(String text) => Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Text(text, textAlign: TextAlign.end, style: head()),
    );
    String qty(num n) => fmtQty(f, n);
    String price(num? p) => p == null ? '—' : fmtUnitPrice(f, p);
    String total(int? v) => v == null ? '—' : f.fmtMoney(v);

    return DashCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(
            line.itemName,
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            textDirection: dashTextDirectionOf(line.itemName),
          ),
          Table(
            columnWidths: const {
              0: FlexColumnWidth(1.2),
              1: FlexColumnWidth(),
              2: FlexColumnWidth(),
              3: FlexColumnWidth(),
            },
            children: [
              TableRow(
                children: [
                  const SizedBox.shrink(),
                  header(t('payables.match.ordered')),
                  header(t('payables.match.received')),
                  header(t('payables.match.billed')),
                ],
              ),
              TableRow(
                children: [
                  label(t('payables.match.quantity')),
                  cell(qty(line.orderedQty)),
                  cell(qty(line.receivedQty)),
                  cell(qty(line.billedQty)),
                ],
              ),
              TableRow(
                children: [
                  label(
                    t(
                      'payables.match.pricePer',
                      args: {'unit': line.purchaseUnit},
                    ),
                  ),
                  cell(price(line.poUnitPrice)),
                  cell(price(line.receiptUnitPrice)),
                  cell(price(line.billUnitPrice)),
                ],
              ),
              TableRow(
                children: [
                  label(t('payables.match.lineTotal')),
                  cell(total(line.poLineTotal), strong: true),
                  cell(total(line.receiptLineTotal), strong: true),
                  cell(total(line.billLineTotal), strong: true),
                ],
              ),
            ],
          ),
          Divider(height: 1, color: c.hairline),
          _Sentences(
            key: ValueKey('match-sentences-${line.docLineId}'),
            sentences: sentences,
            t: t,
          ),
        ],
      ),
    );
  }
}

class _Sentences extends StatelessWidget {
  const _Sentences({required this.sentences, required this.t, super.key});

  final List<MatchSentence> sentences;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        for (final s in sentences)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: DashIcon(
                  s.warn ? 'alert-triangle' : 'check-circle-2',
                  size: IconSize.sm,
                  color: s.warn ? c.warning : c.success,
                ),
              ),
              Expanded(
                child: Text(
                  s.text(t),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

// ── Sections ───────────────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: DashType.sectionTitle.copyWith(
        color: context.madarColors.textPrimary,
      ),
    ),
  );
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.left, required this.right, this.sub});

  final String left;
  final String right;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  left,
                  style: DashType.body.copyWith(color: c.textPrimary),
                  textDirection: dashTextDirectionOf(left),
                ),
                if (sub != null)
                  Text(
                    sub!,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          ),
          Text(right, style: DashType.mono.copyWith(color: c.textPrimary)),
        ],
      ),
    );
  }
}

class _LinesSection extends StatelessWidget {
  const _LinesSection({required this.doc, required this.f, required this.t});

  final SupplierDocFull doc;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    if (doc.lines.isEmpty) return const SizedBox.shrink();
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(t('payables.bill.lines')),
        for (final l in doc.lines) ...[
          _KeyValueRow(
            left:
                l.itemName ??
                l.description ??
                (l.expenseCategory == null
                    ? '—'
                    : t(
                        'payables.category.${l.expenseCategory}',
                        defaultValue: l.expenseCategory!,
                      )),
            sub:
                '${fmtQty(f, l.quantity)}'
                '${l.purchaseUnit == null ? '' : ' ${l.purchaseUnit}'}'
                '${l.vat != 0 ? ' · ${t('payables.field.vat')} ${f.fmtMoney(l.vat)}' : ''}',
            right: f.fmtMoney(l.lineTotal),
          ),
          Divider(height: 1, color: c.hairline),
        ],
      ],
    );
  }
}

class _InstallmentsSection extends StatelessWidget {
  const _InstallmentsSection({
    required this.doc,
    required this.f,
    required this.t,
  });

  final SupplierDocFull doc;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(t('payables.bill.installments')),
        for (final i in doc.installments) ...[
          _KeyValueRow(
            left: t('payables.bill.installmentN', args: {'seq': i.seq}),
            sub:
                '${f.fmtDate(i.dueDate)} · '
                '${t('payables.col.open')} ${f.fmtMoney(i.residual)}',
            right: f.fmtMoney(i.amount),
          ),
          Divider(height: 1, color: c.hairline),
        ],
      ],
    );
  }
}

class _AllocationsSection extends StatelessWidget {
  const _AllocationsSection({
    required this.doc,
    required this.f,
    required this.t,
  });

  final SupplierDocFull doc;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(t('payables.bill.allocations')),
        for (final a in doc.allocations) ...[
          _KeyValueRow(
            left: '${a.fromRef} → ${a.toRef}',
            sub: f.fmtDate(a.allocatedOn),
            right: f.fmtMoney(a.amount),
          ),
          Divider(height: 1, color: c.hairline),
        ],
      ],
    );
  }
}
