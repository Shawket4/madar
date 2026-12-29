/// Stock & purchasing ▸ what was bought, from whom, how well they deliver,
/// what is still to come, and (with Suppliers and payables) how the bills
/// match.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart' hide Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/frame.dart';
import 'stock_reads.dart';

/// Purchases: by supplier, and (with payables) each month, place and item.
class PurchasesTab extends ConsumerWidget {
  const PurchasesTab({required this.at, required this.ask, super.key});

  final StockKey at;
  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final full = ref.watch(payablesOnProvider);
    final ReportRows<SupplierTotal> totals;
    final ReportRows<PurchaseReportRow>? lines;
    if (full) {
      final q = ref.watch(purchasesProvider(ask));
      void retry() => ref.invalidate(purchasesProvider(ask));
      totals = ReportRows.of(q, supplierTotals, onRetry: retry);
      lines = ReportRows.of(
        q,
        (List<PurchaseReportRow> rows) => rows,
        onRetry: retry,
      );
    } else {
      totals = ReportRows.of(
        ref.watch(supplierSpendProvider(at)),
        olderTotals,
        onRetry: () => ref.invalidate(supplierSpendProvider(at)),
      );
      lines = null;
    }
    final unknown = t('reports.stock.noSupplier');
    final received = t('payables.reports.received');
    final returned = t('payables.reports.returned');
    final net = t('payables.reports.net');
    final byMoney = <ReportColumn<SupplierTotal>>[
      ReportColumn(
        'supplier',
        t.nSupplier,
        (r) => r.supplier ?? unknown,
        title: true,
      ),
      if (full) ...[
        ReportColumn(
          'received',
          received,
          (r) => r.received,
          type: ExcelColumnType.money,
          total: true,
        ),
        ReportColumn(
          'returned',
          returned,
          (r) => r.returned,
          type: ExcelColumnType.money,
          total: true,
        ),
      ],
      ReportColumn(
        'net',
        net,
        (r) => r.net,
        type: ExcelColumnType.money,
        total: true,
        strong: true,
      ),
    ];
    final each = <ReportColumn<PurchaseReportRow>>[
      ReportColumn('item', t.nItem, (r) => r.itemName, title: true),
      ReportColumn('month', t('payables.col.month'), (r) => r.month),
      ReportColumn('supplier', t.nSupplier, (r) => r.supplierName ?? unknown),
      ReportColumn('branch', t('payables.col.place'), (r) => r.branchName),
      ReportColumn(
        'received',
        received,
        (r) => r.qtyReceived,
        type: ExcelColumnType.quantity,
      ),
      ReportColumn(
        'returned',
        returned,
        (r) => r.qtyReturned,
        type: ExcelColumnType.quantity,
      ),
      ReportColumn(
        'net',
        net,
        (r) => r.valueNet,
        type: ExcelColumnType.money,
        total: true,
        strong: true,
      ),
    ];
    final names = [
      t('reports.stock.bySupplier'),
      t('reports.stock.everyPurchase'),
    ];
    int sum(int? Function(SupplierTotal r) of) =>
        totals.rows.fold(0, (s, r) => s + (of(r) ?? 0));
    final empty = t('reports.stock.noPurchases');
    return ReportStack(
      children: [
        ReportExport(
          title: t.reportTab('purchases'),
          sheets: (_) => [
            sheetOf(names[0], byMoney, totals.rows),
            if (lines != null) sheetOf(names[1], each, lines.rows),
          ],
          sheetNames: lines == null ? const [] : names,
          rowCount: lines == null ? totals.rows.length : lines.rows.length,
          enabled: totals.rows.isNotEmpty,
        ),
        DashFigures(
          items: figuresOf(
            [
              moneyFigure(
                'net',
                t('reports.stock.netPurchases'),
                sum((r) => r.net),
              ),
              if (full) ...[
                moneyFigure('received', received, sum((r) => r.received)),
                moneyFigure('returned', returned, sum((r) => r.returned)),
              ],
            ],
            loading: totals.loading,
            failed: totals.failed,
          ),
        ),
        ReportNote(t('payables.reports.netOfReturns')),
        ReportTableCard<SupplierTotal>(
          title: names[0],
          read: totals,
          cols: byMoney,
          rowKey: (r) => r.id,
          emptyTitle: empty,
        ),
        // Nothing more to say about none, and an error is said once.
        if (lines != null && lines.rows.isNotEmpty)
          ReportTableCard<PurchaseReportRow>(
            title: names[1],
            read: lines,
            cols: each,
            // The server groups by month, supplier, branch and item: unique.
            rowKey: (r) =>
                '${r.month}-${r.supplierId}-${r.orgIngredientId}-${r.branchId}',
            emptyTitle: empty,
          ),
      ],
    );
  }
}

/// How well each supplier delivers.
class SuppliersTab extends ConsumerWidget {
  const SuppliersTab({required this.at, required this.ask, super.key});

  final StockKey at;
  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final full = ref.watch(payablesOnProvider);
    ReportColumn<SupplierLine> rate(
      String id,
      String header,
      int? Function(SupplierLine r) of,
    ) => ReportColumn(
      id,
      header,
      (r) => switch (of(r)) {
        null => null,
        final bp => bp / 10000,
      },
      type: ExcelColumnType.percent,
    );
    return ReportTableTab<SupplierLine>(
      title: t.reportTab('suppliers'),
      read: full
          ? ReportRows.of(
              ref.watch(supplierPerformanceProvider(ask)),
              supplierLines,
              onRetry: () => ref.invalidate(supplierPerformanceProvider(ask)),
            )
          : ReportRows.of(
              ref.watch(leadTimeProvider(at)),
              olderLines,
              onRetry: () => ref.invalidate(leadTimeProvider(at)),
            ),
      note: t('reports.stock.leadNote'),
      cols: [
        ReportColumn('supplier', t.nSupplier, (r) => r.name, title: true),
        ReportColumn(
          'orders',
          t('payables.reports.orders'),
          (r) => r.orders,
          type: ExcelColumnType.integer,
          total: true,
        ),
        if (full) ...[
          rate('ontime', t('payables.reports.onTimeRate'), (r) => r.onTimeBp),
          rate('fill', t('payables.reports.fillRate'), (r) => r.fillBp),
        ],
        ReportColumn(
          'lead',
          t('payables.reports.avgLeadDays'),
          (r) => r.leadDays,
          type: ExcelColumnType.number,
          minWidth: 160,
          text: (r) =>
              r.leadDays == null ? '—' : fmtNum(f, r.leadDays, maxDp: 1),
        ),
      ],
      rowKey: (r) => r.id,
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// What was ordered and hasn't come.
class OpenOrdersTab extends ConsumerWidget {
  const OpenOrdersTab({required this.ask, super.key});

  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    // The report is part of Suppliers and payables; without it the orders
    // themselves are on Purchasing.
    if (!ref.watch(payablesOnProvider)) {
      return DashEmptyState(
        icon: 'truck',
        title: t('reports.stock.ordersOnPurchasing'),
        action: DashButton(
          label: t('reports.stock.openPurchasing'),
          variant: DashButtonVariant.outline,
          onPressed: () => context.go('/inventory/purchasing'),
        ),
      );
    }
    final value = t('payables.reports.remainingValue');
    final late = t('payables.reports.late');
    String refOf(OpenPoRow r) =>
        r.reference ??
        (r.purchaseOrderId.length > 8
            ? r.purchaseOrderId.substring(0, 8)
            : r.purchaseOrderId);
    return ReportTableTab<OpenPoRow>(
      title: t.reportTab('openOrders'),
      read: ReportRows.of(
        ref.watch(openOrdersProvider(ask)),
        (List<OpenPoRow> rows) => rows,
        onRetry: () => ref.invalidate(openOrdersProvider(ask)),
      ),
      figures: (rows) => [
        moneyFigure(
          'value',
          value,
          rows.fold<int>(0, (s, r) => s + r.remainingValue),
        ),
        countFigure(
          'orders',
          t('payables.reports.orders'),
          {for (final r in rows) r.purchaseOrderId}.length,
        ),
        countFigure(
          'late',
          late,
          {
            for (final r in rows)
              if (r.late_) r.purchaseOrderId,
          }.length,
        ),
      ],
      cols: [
        ReportColumn('po', t('payables.col.ref'), refOf, title: true),
        ReportColumn('supplier', t.nSupplier, (r) => r.supplierName),
        ReportColumn('branch', t('payables.col.place'), (r) => r.branchName),
        ReportColumn('item', t.nItem, (r) => r.itemName),
        ReportColumn(
          'expected',
          t('payables.reports.expected'),
          (r) => r.expectedAt,
          type: ExcelColumnType.date,
          minWidth: 168,
          text: (r) => r.expectedAt == null
              ? '—'
              : '${fmtBusinessDay(f, r.expectedAt!)}${r.late_ ? ' · $late' : ''}',
        ),
        ReportColumn(
          'remaining',
          t('payables.reports.remaining'),
          (r) => r.remaining,
          type: ExcelColumnType.quantity,
          text: (r) =>
              '${f.fmtNumber(r.remaining)} ${f.fmtUnit(r.purchaseUnit)}',
        ),
        ReportColumn(
          'unit',
          t('inventory.catalog.unit'),
          (r) => f.fmtUnit(r.purchaseUnit),
          fileOnly: true,
        ),
        ReportColumn(
          'value',
          value,
          (r) => r.remainingValue,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
        ),
      ],
      rowKey: (r) => r.purchaseOrderLineId,
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// What the bills charged against what the orders agreed.
class DifferencesTab extends ConsumerWidget {
  const DifferencesTab({required this.ask, super.key});

  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    ReportColumn<PpvRow> unit(
      String id,
      String header,
      double Function(PpvRow r) of,
    ) => ReportColumn(
      id,
      header,
      of,
      type: ExcelColumnType.money,
      text: (r) => f.fmtMoney(of(r), fractionDigits: 2, maxFractionDigits: 6),
    );
    return ReportTableTab<PpvRow>(
      title: t.reportTab('differences'),
      read: ReportRows.of(
        ref.watch(differencesProvider(ask)),
        (List<PpvRow> rows) => rows,
        onRetry: () => ref.invalidate(differencesProvider(ask)),
      ),
      note: t('reports.stock.differencesNote'),
      figures: (rows) => [
        moneyFigure(
          'difference',
          t.nDifference,
          rows.fold<int>(0, (s, r) => s + r.variance),
        ),
      ],
      cols: [
        ReportColumn('ref', t('payables.col.ref'), (r) => r.ref, title: true),
        ReportColumn('supplier', t.nSupplier, (r) => r.supplierName),
        ReportColumn('item', t.nItem, (r) => r.itemName),
        unit('po', t('payables.match.ordered'), (r) => r.poUnitPrice),
        unit('bill', t('payables.match.billed'), (r) => r.billUnitPrice),
        ReportColumn(
          'difference',
          t.nDifference,
          (r) => r.variance,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
          text: (r) => f.fmtMoneySigned(r.variance),
        ),
      ],
      rowKey: (r) =>
          '${r.docId}-${r.purchaseOrderLineId}-${r.quantity}-${r.billUnitPrice}',
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// Match exceptions are three lists; they read as one table of rows with a
/// kind.
typedef ExceptionRow = ({
  String id,
  String kind,
  String ref,
  String who,
  String detail,
});

List<ExceptionRow> exceptionRows(
  Translator t,
  DashFormat f,
  MatchExceptions data,
) => [
  for (final b in data.warnedBills)
    (
      id: 'w-${b.docId}',
      kind: t('payables.reports.billsWithWarnings'),
      ref: b.ref,
      who: b.supplierName,
      detail: [
        for (final w in b.warnings) warningWords(t, f, w, b.supplierName),
      ].join(' '),
    ),
  for (final r in data.receivedNotBilled)
    (
      id: 'r-${r.purchaseOrderLineId}',
      kind: t('payables.reports.receivedNotBilled'),
      ref: r.reference ?? '',
      who: r.supplierName ?? '',
      detail:
          '${r.itemName}: ${f.fmtNumber(r.qtyToBill)} · ${f.fmtMoney(r.value)}',
    ),
  for (final r in data.billedNotReceived)
    (
      id: 'b-${r.docId}-${r.purchaseOrderLineId}',
      kind: t('payables.reports.billedNotReceived'),
      ref: r.ref,
      who: '',
      detail:
          '${r.itemName}: ${f.fmtNumber(r.billedQty)} / '
          '${f.fmtNumber(r.receivedQty)}',
    ),
];

/// A bill's warning as a sentence.
String warningWords(
  Translator t,
  DashFormat f,
  MatchWarning w,
  String supplier,
) {
  String bp(int v, int digits) => '${fmtNum(f, v / 100, maxDp: digits)}%';
  return switch (w) {
    MatchWarningPriceOff() => t(
      'payables.match.price'
      '${w.diffBp >= 0 ? 'Above' : 'Below'}'
      '${w.against == PriceAgainst.receipt ? 'Receipt' : 'Order'}',
      args: {
        'pct': bp(w.diffBp.abs(), 1),
        'tol': bp(w.toleranceBp, 2),
        'amount': f.fmtMoney(w.amount.abs()),
      },
    ),
    MatchWarningQtyOver() => t(
      w.base == BillControl.received
          ? 'payables.match.qtyOverReceived'
          : 'payables.match.qtyOverOrdered',
      args: {
        'over': f.fmtNumber(w.overQty),
        'billed': f.fmtNumber(w.billedQty),
        'base': f.fmtNumber(w.baseQty),
      },
    ),
    MatchWarningDuplicateNumber() => t(
      'payables.match.duplicateNumber',
      args: {'supplier': supplier, 'ref': w.otherRef},
    ),
    // A newer server's word this build doesn't know.
    _ => '',
  };
}

/// Bills with warnings, goods without a bill, bills without goods.
class ExceptionsTab extends ConsumerWidget {
  const ExceptionsTab({required this.ask, super.key});

  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    return ReportTableTab<ExceptionRow>(
      title: t.reportTab('exceptions'),
      read: ReportRows.of(
        ref.watch(exceptionsProvider(ask)),
        (MatchExceptions data) => exceptionRows(t, f, data),
        onRetry: () => ref.invalidate(exceptionsProvider(ask)),
      ),
      cols: [
        ReportColumn(
          'kind',
          t('reports.stock.exception'),
          (r) => r.kind,
          minWidth: 176,
        ),
        ReportColumn('ref', t('payables.col.ref'), (r) => r.ref, title: true),
        ReportColumn('supplier', t.nSupplier, (r) => r.who),
        ReportColumn(
          'detail',
          t('reports.stock.details'),
          (r) => r.detail,
          width: 48,
          minWidth: 280,
          flex: 3,
          cell: (_, r) => Text(r.detail),
        ),
      ],
      rowKey: (r) => r.id,
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}

/// The VAT the bills carried.
class InputVatTab extends ConsumerWidget {
  const InputVatTab({required this.ask, super.key});

  final PurchasingKey ask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final vat = t('payables.field.vat');
    return ReportTableTab<InputVatRow>(
      title: t.reportTab('inputVat'),
      read: ReportRows.of(
        ref.watch(inputVatProvider(ask)),
        (List<InputVatRow> rows) => rows,
        onRetry: () => ref.invalidate(inputVatProvider(ask)),
      ),
      figures: (rows) => [
        moneyFigure('vat', vat, rows.fold<int>(0, (s, r) => s + r.vat)),
      ],
      cols: [
        ReportColumn(
          'month',
          t('payables.col.month'),
          (r) => r.month,
          title: true,
        ),
        ReportColumn(
          'branch',
          t('payables.col.place'),
          (r) => r.branchName ?? t('payables.central'),
        ),
        ReportColumn(
          'bills',
          t('payables.reports.bills'),
          (r) => r.bills,
          type: ExcelColumnType.integer,
          total: true,
        ),
        ReportColumn(
          'subtotal',
          t('payables.field.subtotal'),
          (r) => r.subtotal,
          type: ExcelColumnType.money,
          total: true,
        ),
        ReportColumn(
          'vat',
          vat,
          (r) => r.vat,
          type: ExcelColumnType.money,
          total: true,
          strong: true,
        ),
        ReportColumn(
          'total',
          t('payables.col.total'),
          (r) => r.total,
          type: ExcelColumnType.money,
          total: true,
        ),
      ],
      // Grouped by month and branch: unique.
      rowKey: (r) => '${r.month}-${r.branchId}',
      emptyTitle: t('inventory.reports.noDataPeriod'),
    );
  }
}
