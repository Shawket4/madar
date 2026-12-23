/// Sales ▸ Combos & deals (C6): each combo and each deal as its own line: how
/// many sold, in how many orders, what they took, what the same items would
/// have rung at separately, the saving that gave away, the cost and the
/// margin.
///
/// Item sales already include the combo parts at their share (the split in
/// C6), so this is the one report that reads a combo as a combo. What they
/// took is before the order discount, the same basis as item sales; voids are
/// out and refunds are netted by the server.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show BundlesRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/columns.dart';
import '../frame/names.dart';
import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../frame/report_table.dart';
import '../frame/wire_rates.dart';
import '../shared/report_shared.dart';
import 'combos_reads.dart';
import 'mix_dialog.dart';

class SalesCombosTab extends ConsumerWidget {
  const SalesCombosTab({required this.kind, required this.onKind, super.key});

  final BundleKind kind;
  final ValueChanged<BundleKind> onKind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final combo = kind == BundleKind.combo;
    final query = bundlesQuery(f, scope, kind);
    final q = ref.watch(bundlesReportProvider(query));
    final read = ReportRows.of(
      q,
      (r) => r.rows,
      onRetry: () => ref.invalidate(bundlesReportProvider(query)),
    );
    final rows = read.rows;
    final totals = q.value?.totals;
    String name(BundlesRow r) =>
        translatedName(r.name, r.nameTranslations, t.lang);

    final kindName = combo
        ? t('reports.bundles.combos')
        : t('reports.bundles.deals');
    final sold = combo
        ? t('reports.bundles.col.sold')
        : t('reports.bundles.col.applied');
    final saving = t('reports.bundles.col.saving');
    final margin = t('reports.bundles.col.margin');

    final cols = <ReportColumn<BundlesRow>>[
      ReportColumn(
        'name',
        combo ? t('reports.bundles.col.combo') : t('reports.bundles.col.deal'),
        name,
        title: true,
        width: 30,
      ),
      ReportColumn(
        'sold',
        sold,
        (r) => r.sold,
        type: ExcelColumnType.integer,
        total: true,
      ),
      // Not totalled: one order can hold several combos or deals, so the rows
      // overlap.
      ReportColumn(
        'orders',
        t.nOrders,
        (r) => r.orders,
        type: ExcelColumnType.integer,
      ),
      ReportColumn(
        'revenue',
        t.nItemSales,
        (r) => r.revenue,
        type: ExcelColumnType.money,
        total: true,
        strong: true,
      ),
      ReportColumn(
        'list',
        t('reports.bundles.col.listValue'),
        (r) => r.listValue,
        type: ExcelColumnType.money,
        total: true,
      ),
      ReportColumn(
        'saving',
        saving,
        (r) => r.saving,
        type: ExcelColumnType.money,
        total: true,
      ),
      // A cost partly unknown is a floor.
      ReportColumn(
        'cost',
        t('reports.bundles.col.cost'),
        (r) => r.cost,
        type: ExcelColumnType.money,
        total: true,
        text: (r) => '${r.costMissing ? '≥ ' : ''}${f.fmtMoney(r.cost)}',
      ),
      ReportColumn(
        'margin',
        margin,
        (r) => r.costMissing ? null : rateOfWire(r.margin),
        type: ExcelColumnType.percent,
      ),
    ];

    // A row with an unknown cost makes the total cost a floor, not a figure:
    // no margin, as on the rows.
    final marginText =
        totals != null && totals.revenue > 0 && !rows.any((r) => r.costMissing)
        ? fmtRateWire(f, (totals.revenue - totals.cost) / totals.revenue)
        : '—';

    return ReportStack(
      children: [
        ReportExport(
          title: kindName,
          sheets: (_) => [sheetOf(kindName, cols, rows)],
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashSegmentedControl<BundleKind>(
            key: const ValueKey('combos-kind'),
            semanticLabel: t.reportTab('combos', 'Combos & deals'),
            value: kind,
            onChanged: onKind,
            onIntent: (k) =>
                ref.warm(bundlesReportProvider(bundlesQuery(f, scope, k))),
            options: [
              DashOption(
                value: BundleKind.combo,
                label: t('reports.bundles.combos'),
              ),
              DashOption(
                value: BundleKind.deal,
                label: t('reports.bundles.deals'),
              ),
            ],
          ),
        ),
        DashLedgerStrip(
          items: figuresOf(
            [
              countFigure('sold', sold, totals?.sold ?? 0),
              moneyFigure('revenue', t.nItemSales, totals?.revenue ?? 0),
              moneyFigure('saving', saving, totals?.saving ?? 0),
              DashLedgerItem(
                key: 'margin',
                label: margin,
                valueText: marginText,
              ),
            ],
            loading: read.loading,
            failed: read.failed,
          ),
        ),
        ReportNote(t('reports.bundles.subtitle')),
        ReportTable<BundlesRow>(
          read: read,
          cols: cols,
          rowKey: (r) => '${r.kind}:${r.id}',
          emptyIcon: 'layers',
          emptyTitle: combo
              ? t('reports.bundles.emptyCombos')
              : t('reports.bundles.emptyDeals'),
          emptyHint: t('reports.bundles.emptyHint'),
          onRowIntent: combo
              ? (r) => ref.warm(comboMixProvider(query.mixOf(r.id)))
              : null,
          onRowTap: combo
              ? (r) => unawaited(
                  showDashDialog<void>(
                    context,
                    width: BundlesMixDialog.width,
                    builder: (_) => BundlesMixDialog(
                      name: name(r),
                      query: query.mixOf(r.id),
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
