/// Legal › Tax (`features/reports/legal/tax-report-page.tsx`, REP-LEG-008…
/// 012): the VAT summary across the branches the caller may see. The report
/// carries the org's rate itself, so no org read is needed.
library;

import 'package:dashboard_api/dashboard_api.dart' show TaxReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../shared/report_shared.dart' show ReportAsync;
import 'legal_providers.dart';

/// VAT-registered: a rate today, or tax collected or refunded in the period
/// under an earlier one (`tax:42-43`).
bool isVatRegistered(TaxReport d) =>
    d.orgTaxRate > 0 || d.taxCollected > 0 || d.refundedTax > 0;

class LegalTaxTab extends ConsumerWidget {
  const LegalTaxTab({required this.query, super.key});

  final LegalQuery query;

  List<DashLedgerItem> _kpis(Translator t, TaxReport? d, bool loading) => [
    DashLedgerItem(
      key: 'taxable_sales',
      // The server's base WITHOUT the VAT in both tax modes (sweep WEB-U17).
      label: t('analytics.tax.taxableSalesNet'),
      icon: 'receipt',
      value: d?.taxableSalesNet ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
    DashLedgerItem(
      key: 'tax_collected',
      label: t('analytics.tax.taxCollected'),
      icon: 'percent',
      tone: DashTone.info,
      value: d?.taxCollected ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
    DashLedgerItem(
      key: 'refunded_tax',
      label: t('analytics.tax.refundedTax'),
      icon: 'ban',
      tone: DashTone.warning,
      value: d?.refundedTax ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
    DashLedgerItem(
      key: 'net_tax_due',
      label: t('analytics.tax.netTaxDue'),
      icon: 'landmark',
      tone: DashTone.accent,
      value: d?.netTaxDue ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
    DashLedgerItem(
      key: 'service_charge',
      label: t('analytics.tax.serviceCharge'),
      icon: 'coins',
      value: d?.serviceChargeAmount ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
    DashLedgerItem(
      key: 'net_revenue',
      label: t.nSales,
      icon: 'trending-up',
      value: d?.netRevenue ?? 0,
      format: DashStatFormat.money,
      loading: loading,
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final q = ref.watch(legalTaxProvider(query));
    if (q.failed) {
      // The error stays (its Retry spinning) while a retry runs.
      return DashErrorState(
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(legalTaxProvider(query)),
      );
    }
    final d = q.value;
    // The figures' own skeletons while the report loads (the VAT check needs
    // it).
    if (d == null) return DashFigures(items: _kpis(t, null, true));
    if (!isVatRegistered(d)) {
      return DashEmptyState(
        icon: 'landmark',
        title: t('reports.legal.noVat'),
        description: t('reports.legal.noVatHint'),
      );
    }
    final kpis = _kpis(t, d, false);
    final title = t('reports.legal.tabs.tax');
    final rate = t(
      'analytics.tax.rateNote',
      args: {'rate': f.fmtPercent(d.orgTaxRate)},
    );
    final cols = <ReportColumn<DashLedgerItem>>[
      ReportColumn('figure', t.nFigure, (k) => k.label),
      ReportColumn(
        'amount',
        t.nAmount,
        (k) => k.value ?? 0,
        type: ExcelColumnType.money,
      ),
    ];
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, kpis, subtitle: rate)],
        ),
        DashFigures(items: kpis),
        ReportNote(rate),
      ],
    );
  }
}
