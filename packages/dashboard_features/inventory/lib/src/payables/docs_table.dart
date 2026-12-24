/// Bills and debit notes as a table, on Bills & payments and on a supplier's
/// own page; and the ways a document starts.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DocKind, DocStatus, DueSchedule, SupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/page_parts.dart';
import 'bill_dialog.dart';
import 'bill_sheet.dart';
import 'new_bill_dialog.dart';
import 'payables_data.dart';
import 'payables_format.dart';

/// Every open instalment, however far off.
DueKey allDueKey(String orgId, {String? supplierId}) =>
    (orgId: orgId, until: '2099-12-31', supplierId: supplierId, branchId: null);

/// Bill to the day its next unpaid instalment falls due (a bill's own due
/// date is its last one).
Map<String, String> nextDueOf(DueSchedule? due) {
  final next = <String, String>{};
  for (final g in due?.groups ?? const []) {
    for (final l in g.lines) {
      if (l.residual <= 0) continue;
      final at = next[l.docId];
      if (at == null || l.dueDate.compareTo(at) < 0) next[l.docId] = l.dueDate;
    }
  }
  return next;
}

/// New bill, then what it asks for: the saved draft's sheet, or the order the
/// goods still need.
Future<void> startNewBill(
  BuildContext context,
  WidgetRef ref, {
  required String orgId,
  String? supplierId,
  String? orderId,
}) async {
  final made = await showNewBillDialog(
    context,
    orgId: orgId,
    supplierId: supplierId,
    orderId: orderId,
  );
  if (made == null || !context.mounted) return;
  switch (made) {
    case NewBillSaved(:final doc):
      await showBillSheet(context, docId: doc.id);
    case NewBillNeedsOrder(:final supplierId):
      ref.openRecord(context, '/inventory/purchasing', {'newFor': supplierId});
  }
}

/// New debit note, then its sheet.
Future<void> startNewDebitNote(
  BuildContext context, {
  required String orgId,
}) async {
  final made = await showDocDialog(context, orgId: orgId);
  if (made != null && context.mounted) {
    await showBillSheet(context, docId: made.id);
  }
}

/// The table's page: which rows, and how to turn it. Null: all of them are
/// here.
typedef DocsPaging = ({
  int page,
  int? total,
  ValueChanged<int> onPage,
  ValueChanged<int> onIntent,
});

class DocsTable extends ConsumerWidget {
  const DocsTable({
    required this.orgId,
    required this.docsKey,
    required this.empty,
    this.withSupplier = true,
    this.paging,
    super.key,
  });

  final String orgId;
  final DocsKey docsKey;

  /// Shown when nothing was filtered out.
  final Widget? empty;
  final bool withSupplier;
  final DocsPaging? paging;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(supplierDocsProvider(docsKey));
    final notes = docsKey.kind == DocKind.debitNote;
    // The next unpaid instalment, for who may see payments: the list itself
    // only carries a bill's last date.
    final seesDue =
        !notes &&
        ref.watch(
          authzProvider.select((a) => a.can(Cap.purchasingPaymentsRead)),
        );
    final dueKey = allDueKey(orgId, supplierId: docsKey.supplierId);
    final dues = seesDue ? ref.watch(payablesDueProvider(dueKey)) : null;
    final next = nextDueOf(dues?.value);
    // Without that read the next day is not known: a dash, never the last one.
    final unknown = dues != null && !dues.hasValue;
    String due(SupplierDoc d) {
      final at = unknown ? null : next[d.id] ?? d.dueDate;
      return at == null ? '—' : f.fmtDate(at);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        if (dues != null && unknown && dues.hasError)
          Wrap(
            key: const ValueKey('docs-due-failed'),
            spacing: Space.md,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  '${t('payables.col.due')}: ${t('common.loadFailed')}',
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              ),
              DashButton(
                label: t('common.retry'),
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                loading: dues.isLoading,
                onPressed: () => ref.invalidate(payablesDueProvider(dueKey)),
              ),
            ],
          ),
        DashDataTable<SupplierDoc>(
          key: const ValueKey('docs-table'),
          columns: [
            DashColumn(
              id: 'ref',
              label: t('payables.col.ref'),
              text: (d) => d.ref,
              cell: (context, d) => TwoLineCell(d.ref, docRowSub(t, d)),
              phone: DashPhoneRole.title,
              minWidth: 170,
            ),
            if (withSupplier)
              DashColumn(
                id: 'supplier',
                label: t('payables.col.supplier'),
                text: (d) => d.supplierName,
                minWidth: 160,
              ),
            DashColumn(
              id: 'invoice',
              label: t('payables.col.invoice'),
              text: (d) => d.supplierNumber ?? '—',
              cell: (context, d) => MadarClippedText(
                d.supplierNumber ?? '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
              minWidth: 96,
            ),
            DashColumn(
              id: 'due',
              label: t('payables.col.due'),
              text: due,
              numeric: true,
              minWidth: 120,
            ),
            DashColumn(
              id: 'total',
              label: t('payables.col.total'),
              text: (d) => f.fmtMoney(d.total),
              numeric: true,
              minWidth: 130,
            ),
            DashColumn(
              id: 'open',
              label: notes
                  ? t('payables.col.onAccount')
                  : t('payables.col.open'),
              text: (d) =>
                  d.status == DocStatus.posted ? f.fmtMoney(d.residual) : '—',
              numeric: true,
              minWidth: 130,
            ),
            DashColumn(
              id: 'status',
              label: t('payables.col.status'),
              text: (d) => docStatusLabel(t, d.status),
              cell: (context, d) => d.status == DocStatus.posted && d.onHold
                  ? OnHoldPill(t: t)
                  : DocStatePill(status: d.status, payState: d.payState, t: t),
              minWidth: 150,
            ),
          ],
          rows: async.value?.items ?? const [],
          rowKey: (d) => d.id,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(supplierDocsProvider(docsKey)),
          retrying: async.isLoading,
          onRowTap: (d) => showBillSheet(context, docId: d.id),
          onRowIntent: (d) => ref.warm(supplierDocProvider(d.id)),
          pageIndex: paging?.page,
          total: paging?.total,
          onPageChanged: paging?.onPage,
          onPageIntent: paging?.onIntent,
          empty: empty,
        ),
      ],
    );
  }
}
