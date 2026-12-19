/// `/reports/purchasing`: six reports over what was bought. Purchases
/// (receipts net of returns, by supplier, branch and item), Open orders and
/// backorders, Supplier performance (on time, fill rate, lead time), Price
/// differences (bill against order and receipt), Match exceptions and Input
/// VAT; plus the ledger export for the accountant.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        InputVatRow,
        LedgerRow,
        MatchExceptions,
        OpenPoRow,
        PpvRow,
        PurchaseReportRow,
        SupplierPerformanceRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../purchasing/purchasing_data.dart' show poReference;
import '../../shared/inventory_data.dart';
import '../../shared/inventory_export.dart';
import '../payables_format.dart';
import '../payables_logic.dart';

/// `ReportQuery`: the period and the filters every report takes.
typedef ReportKey = ({
  String orgId,
  String? from,
  String? to,
  String? branchId,
  String? supplierId,
});

final purchasesReportProvider = FutureProvider.autoDispose
    .family<List<PurchaseReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportPurchases(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

final openPosReportProvider = FutureProvider.autoDispose
    .family<List<OpenPoRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportOpenPos(
            orgId: k.orgId,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

final performanceReportProvider = FutureProvider.autoDispose
    .family<List<SupplierPerformanceRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportSupplierPerformance(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

final ppvReportProvider = FutureProvider.autoDispose
    .family<List<PpvRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportPpv(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

final matchExceptionsProvider = FutureProvider.autoDispose
    .family<MatchExceptions, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportMatchExceptions(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

final inputVatReportProvider = FutureProvider.autoDispose
    .family<List<InputVatRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
      return ref
          .watch(apiProvider)
          .payables
          .reportInputVat(
            orgId: k.orgId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
            supplierId: k.supplierId,
          );
    });

enum PurchasingReport {
  bySupplier,
  openPos,
  performance,
  ppv,
  matchExceptions,
  inputVat,
}

class PurchasingReportsPage extends ConsumerStatefulWidget {
  const PurchasingReportsPage({super.key});

  @override
  ConsumerState<PurchasingReportsPage> createState() =>
      _PurchasingReportsPageState();
}

class _PurchasingReportsPageState extends ConsumerState<PurchasingReportsPage>
    with DashRememberedState {
  PurchasingReport _report = PurchasingReport.bySupplier;
  String? _from;
  String? _to;
  bool _exporting = false;

  @override
  String get memoryKey => 'reports.purchasing';

  @override
  Map<String, Object?> get rememberedValues => {'report': _report.name};

  @override
  void restoreRemembered(DashMemo m) {
    _report = m.enumOr(
      'report',
      PurchasingReport.values,
      PurchasingReport.bySupplier,
    );
  }

  String _label(Translator t, PurchasingReport r) => switch (r) {
    PurchasingReport.bySupplier => t('payables.reports.bySupplier'),
    PurchasingReport.openPos => t('payables.reports.openPos'),
    PurchasingReport.performance => t('payables.reports.performance'),
    PurchasingReport.ppv => t('payables.reports.ppv'),
    PurchasingReport.matchExceptions => t('payables.reports.matchExceptions'),
    PurchasingReport.inputVat => t('payables.reports.inputVat'),
  };

  /// The accountant's file: one row per document and payment, written by the
  /// app's one export writer.
  Future<void> _ledger(String orgId, String from, String to) async {
    final t = ref.read(tProvider);
    setState(() => _exporting = true);
    try {
      final rows = await ref
          .read(apiProvider)
          .payables
          .getPayablesLedger(orgId: orgId, from: from, to: to);
      if (!mounted) return;
      ExcelColumn<LedgerRow> col(
        String h,
        Object? Function(LedgerRow r) v,
        ExcelColumnType type,
        double w,
      ) => ExcelColumn<LedgerRow>(header: h, accessor: v, type: type, width: w);
      await inventoryExportExcel(
        context,
        ref,
        ExcelConfig(
          filename: 'Madar-Payables-Ledger',
          sheets: [
            ExcelSheet<LedgerRow>(
              name: t('payables.action.exportLedger'),
              title: t('payables.action.exportLedger'),
              subtitle: '$from – $to',
              rows: rows,
              columns: [
                col(
                  t('payables.col.date'),
                  (r) => r.date,
                  ExcelColumnType.date,
                  14,
                ),
                col(
                  t('payables.col.supplier'),
                  (r) => r.supplierName,
                  ExcelColumnType.text,
                  26,
                ),
                col('', (r) => r.supplierTaxId ?? '', ExcelColumnType.text, 18),
                col(
                  t('payables.col.document'),
                  (r) => ledgerKindLabel(t, r.kind),
                  ExcelColumnType.text,
                  18,
                ),
                col(
                  t('payables.col.ref'),
                  (r) => r.ref,
                  ExcelColumnType.text,
                  12,
                ),
                col(
                  t('payables.col.invoice'),
                  (r) => r.supplierNumber ?? '',
                  ExcelColumnType.text,
                  14,
                ),
                col(
                  t('payables.col.place'),
                  (r) => r.branchName ?? '',
                  ExcelColumnType.text,
                  18,
                ),
                col(
                  t('payables.field.subtotal'),
                  (r) => r.subtotal,
                  ExcelColumnType.money,
                  16,
                ),
                col(
                  t('payables.field.vat'),
                  (r) => r.vat,
                  ExcelColumnType.money,
                  14,
                ),
                col(
                  t('payables.col.debit'),
                  (r) => r.debit,
                  ExcelColumnType.money,
                  16,
                ),
                col(
                  t('payables.col.credit'),
                  (r) => r.credit,
                  ExcelColumnType.money,
                  16,
                ),
              ],
            ),
          ],
        ),
      );
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return DashPageScaffold(
        title: t('payables.reports.title'),
        body: DashEmptyState(icon: 'boxes', title: t('inventory.pickOrg')),
      );
    }
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final today = context.dashFormats.today();
    final from = _from ?? ymd(DateTime(today.year, today.month, 1));
    final to = _to ?? ymd(today);
    final key = (
      orgId: orgId,
      from: from,
      to: to,
      branchId: branchId,
      supplierId: null,
    );
    final canLedger = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingStatementsRead)),
    );

    return DashPageScaffold(
      title: t('payables.reports.title'),
      actions: [
        if (canLedger)
          DashButton(
            key: const ValueKey('purchasing-ledger'),
            label: t('payables.action.exportLedger'),
            icon: 'download',
            variant: DashButtonVariant.outline,
            loading: _exporting,
            onPressed: () => _ledger(orgId, from, to),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Wrap(
            spacing: Space.md,
            runSpacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              DashSegmentedControl<PurchasingReport>(
                key: const ValueKey('purchasing-report-pick'),
                options: [
                  for (final r in PurchasingReport.values)
                    DashOption(value: r, label: _label(t, r)),
                ],
                value: _report,
                onChanged: (r) => setState(() => _report = r),
              ),
              if (_report != PurchasingReport.openPos)
                DashDateRangeField(
                  key: const ValueKey('purchasing-range'),
                  from: parseYmd(from),
                  to: parseYmd(to),
                  fromLabel: t('payables.field.from'),
                  toLabel: t('payables.field.to'),
                  onChanged: (a, b) => setState(() {
                    if (a != null) _from = ymd(a);
                    if (b != null) _to = ymd(b);
                  }),
                ),
            ],
          ),
          switch (_report) {
            PurchasingReport.bySupplier => _BySupplier(rk: key, f: f, t: t),
            PurchasingReport.openPos => _OpenPos(rk: key, f: f, t: t),
            PurchasingReport.performance => _Performance(rk: key, f: f, t: t),
            PurchasingReport.ppv => _Ppv(rk: key, f: f, t: t),
            PurchasingReport.matchExceptions => _Exceptions(
              rk: key,
              f: f,
              t: t,
            ),
            PurchasingReport.inputVat => _InputVat(rk: key, f: f, t: t),
          },
        ],
      ),
    );
  }
}

DashColumn<R> _text<R>(
  String id,
  String label,
  String Function(R r) v, {
  double w = 140,
}) => DashColumn<R>(id: id, label: label, text: v, minWidth: w);

DashColumn<R> _num<R>(
  String id,
  String label,
  String Function(R r) v,
  num Function(R r) sort, {
  double w = 120,
}) => DashColumn<R>(
  id: id,
  label: label,
  text: v,
  sortValue: sort,
  numeric: true,
  minWidth: w,
);

class _BySupplier extends ConsumerWidget {
  const _BySupplier({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(purchasesReportProvider(rk));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          t('payables.reports.netOfReturns'),
          style: DashType.small.copyWith(
            color: context.madarColors.textSecondary,
          ),
        ),
        DashDataTable<PurchaseReportRow>(
          key: const ValueKey('report-by-supplier'),
          columns: [
            _text('month', t('payables.col.month'), (r) => r.month, w: 100),
            _text(
              'supplier',
              t('payables.col.supplier'),
              (r) => r.supplierName ?? '—',
            ),
            _text('branch', t('payables.col.place'), (r) => r.branchName),
            _text('item', t('payables.col.item'), (r) => r.itemName, w: 180),
            _num(
              'received',
              t('payables.reports.received'),
              (r) => '${fmtQty(f, r.qtyReceived)} ${r.unit}',
              (r) => r.qtyReceived,
            ),
            _num(
              'returned',
              t('payables.reports.returned'),
              (r) => '${fmtQty(f, r.qtyReturned)} ${r.unit}',
              (r) => r.qtyReturned,
            ),
            _num(
              'net',
              t('payables.reports.net'),
              (r) => f.fmtMoney(r.valueNet),
              (r) => r.valueNet,
              w: 140,
            ),
          ],
          rows: async.value ?? const [],
          rowKey: (r) =>
              '${r.month}|${r.supplierId}|${r.branchId}|${r.orgIngredientId}',
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(purchasesReportProvider(rk)),
          retrying: async.isLoading,
          searchPlaceholder: t('common.search'),
          empty: DashEmptyState(
            icon: 'receipt',
            title: t('payables.empty.rows'),
          ),
        ),
      ],
    );
  }
}

class _OpenPos extends ConsumerWidget {
  const _OpenPos({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(openPosReportProvider(rk));
    return DashDataTable<OpenPoRow>(
      key: const ValueKey('report-open-pos'),
      columns: [
        _text(
          'ref',
          t('payables.col.ref'),
          (r) => poReference(id: r.purchaseOrderId, reference: r.reference),
          w: 110,
        ),
        _text(
          'supplier',
          t('payables.col.supplier'),
          (r) => r.supplierName ?? '—',
        ),
        _text('branch', t('payables.col.place'), (r) => r.branchName),
        _text('item', t('payables.col.item'), (r) => r.itemName, w: 180),
        DashColumn<OpenPoRow>(
          id: 'expected',
          label: t('payables.reports.expected'),
          text: (r) => r.expectedAt == null
              ? '—'
              : '${f.fmtDate(r.expectedAt)}${r.late_ ? ' · ${t('payables.reports.late_')}' : ''}',
          minWidth: 150,
        ),
        _num(
          'ordered',
          t('payables.match.ordered'),
          (r) => fmtQty(f, r.ordered),
          (r) => r.ordered,
          w: 100,
        ),
        _num(
          'received',
          t('payables.reports.received'),
          (r) => fmtQty(f, r.received),
          (r) => r.received,
          w: 100,
        ),
        _num(
          'remaining',
          t('payables.reports.remaining'),
          (r) => '${fmtQty(f, r.remaining)} ${r.purchaseUnit}',
          (r) => r.remaining,
        ),
        _num(
          'value',
          t('payables.reports.remainingValue'),
          (r) => f.fmtMoney(r.remainingValue),
          (r) => r.remainingValue,
          w: 140,
        ),
      ],
      rows: async.value ?? const [],
      rowKey: (r) => r.purchaseOrderLineId,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(openPosReportProvider(rk)),
      retrying: async.isLoading,
      searchPlaceholder: t('common.search'),
      empty: DashEmptyState(icon: 'truck', title: t('payables.empty.rows')),
    );
  }
}

class _Performance extends ConsumerWidget {
  const _Performance({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(performanceReportProvider(rk));
    String bp(int? v) => v == null ? '—' : fmtBp(f, v, digits: 1);
    return DashDataTable<SupplierPerformanceRow>(
      key: const ValueKey('report-performance'),
      columns: [
        _text(
          'supplier',
          t('payables.col.supplier'),
          (r) => r.supplierName,
          w: 200,
        ),
        _num(
          'orders',
          t('payables.reports.orders'),
          (r) => '${r.orders}',
          (r) => r.orders,
          w: 100,
        ),
        _num(
          'on_time',
          t('payables.reports.onTimeRate'),
          (r) => bp(r.onTimeBp),
          (r) => r.onTimeBp ?? -1,
        ),
        _num(
          'fill',
          t('payables.reports.fillRate'),
          (r) => bp(r.fillBp),
          (r) => r.fillBp ?? -1,
        ),
        _num(
          'lead',
          t('payables.reports.avgLeadDays'),
          (r) => r.avgLeadDays == null
              ? '—'
              : f.fmtNumber(
                  r.avgLeadDays,
                  const NumberOptions(maximumFractionDigits: 1),
                ),
          (r) => r.avgLeadDays ?? -1,
          w: 160,
        ),
      ],
      rows: async.value ?? const [],
      rowKey: (r) => r.supplierId,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(performanceReportProvider(rk)),
      retrying: async.isLoading,
      empty: DashEmptyState(icon: 'users', title: t('payables.empty.rows')),
    );
  }
}

class _Ppv extends ConsumerWidget {
  const _Ppv({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ppvReportProvider(rk));
    return DashDataTable<PpvRow>(
      key: const ValueKey('report-ppv'),
      columns: [
        _text('ref', t('payables.col.ref'), (r) => r.ref, w: 100),
        _text('supplier', t('payables.col.supplier'), (r) => r.supplierName),
        _text('item', t('payables.col.item'), (r) => r.itemName, w: 180),
        _num(
          'qty',
          t('payables.field.quantity'),
          (r) => '${fmtQty(f, r.quantity)} ${r.purchaseUnit}',
          (r) => r.quantity,
        ),
        _num(
          'po',
          t('payables.match.ordered'),
          (r) => fmtUnitPrice(f, r.poUnitPrice),
          (r) => r.poUnitPrice,
        ),
        _num(
          'rcpt',
          t('payables.match.received'),
          (r) => r.receiptUnitPrice == null
              ? '—'
              : fmtUnitPrice(f, r.receiptUnitPrice!),
          (r) => r.receiptUnitPrice ?? 0,
        ),
        _num(
          'bill',
          t('payables.match.billed'),
          (r) => fmtUnitPrice(f, r.billUnitPrice),
          (r) => r.billUnitPrice,
        ),
        _num(
          'var',
          t('payables.reports.variance'),
          (r) => f.fmtMoney(r.variance, signed: true),
          (r) => r.variance,
          w: 140,
        ),
      ],
      rows: async.value ?? const [],
      rowKey: (r) => '${r.docId}|${r.purchaseOrderLineId}',
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(ppvReportProvider(rk)),
      retrying: async.isLoading,
      searchPlaceholder: t('common.search'),
      empty: DashEmptyState(icon: 'scale', title: t('payables.empty.rows')),
    );
  }
}

class _Exceptions extends ConsumerWidget {
  const _Exceptions({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(matchExceptionsProvider(rk));
    final data = async.value;
    final c = context.madarColors;
    if (data == null) {
      return async.hasError && !async.isLoading
          ? DashErrorState(
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(matchExceptionsProvider(rk)),
            )
          : const DashSkeleton(height: Space.xxl * 5);
    }
    Widget section(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Text(
          title,
          style: DashType.sectionTitle.copyWith(color: c.textPrimary),
        ),
        if (rows.isEmpty)
          Text(
            t('payables.empty.rows'),
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        else
          ...rows,
      ],
    );
    Widget line(String a, String b) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(a, style: DashType.body.copyWith(color: c.textPrimary)),
          ),
          Text(b, style: DashType.mono.copyWith(color: c.textPrimary)),
        ],
      ),
    );
    return Column(
      key: const ValueKey('report-match-exceptions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        section(t('payables.reports.billsWithWarnings'), [
          for (final w in data.warnedBills)
            line('${w.ref} · ${w.supplierName}', '${w.warnings.length}'),
        ]),
        section(t('payables.reports.receivedNotBilled'), [
          for (final r in data.receivedNotBilled)
            line(
              '${poReference(id: r.purchaseOrderId, reference: r.reference)} · ${r.itemName} · ${fmtQty(f, r.qtyToBill)} ${r.purchaseUnit}',
              f.fmtMoney(r.value),
            ),
        ]),
        section(t('payables.reports.billedNotReceived'), [
          for (final r in data.billedNotReceived)
            line(
              '${r.ref} · ${r.itemName}',
              '${fmtQty(f, r.billedQty)} / ${fmtQty(f, r.receivedQty)}',
            ),
        ]),
      ],
    );
  }
}

class _InputVat extends ConsumerWidget {
  const _InputVat({required this.rk, required this.f, required this.t});

  final ReportKey rk;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(inputVatReportProvider(rk));
    return DashDataTable<InputVatRow>(
      key: const ValueKey('report-input-vat'),
      columns: [
        _text('month', t('payables.col.month'), (r) => r.month, w: 110),
        _text(
          'branch',
          t('payables.col.place'),
          (r) => r.branchName ?? t('payables.central'),
        ),
        _num(
          'bills',
          t('payables.reports.bills'),
          (r) => '${r.bills}',
          (r) => r.bills,
          w: 90,
        ),
        _num(
          'subtotal',
          t('payables.field.subtotal'),
          (r) => f.fmtMoney(r.subtotal),
          (r) => r.subtotal,
          w: 140,
        ),
        _num(
          'vat',
          t('payables.field.vat'),
          (r) => f.fmtMoney(r.vat),
          (r) => r.vat,
          w: 130,
        ),
        _num(
          'total',
          t('payables.col.total'),
          (r) => f.fmtMoney(r.total),
          (r) => r.total,
          w: 140,
        ),
      ],
      rows: async.value ?? const [],
      rowKey: (r) => '${r.month}|${r.branchId}',
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(inputVatReportProvider(rk)),
      retrying: async.isLoading,
      empty: DashEmptyState(icon: 'receipt', title: t('payables.empty.rows')),
    );
  }
}
