/// Tills ▸ Sessions: one row per till session, the drawer reconciliation a
/// manager reads at the end of a day: what the float was, what cash went
/// through, what the teller counted, and where it disagrees with the system.
/// A row opens that till's report, the same one the Tills page opens.
///
/// The columns add up on purpose: opening + cash from sales + pay-ins −
/// pay-outs − drops + adjustments is the expected figure, so a difference is
/// always traceable to a line before it.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show TillSessionRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import 'tills_lib.dart';
import 'tills_parts.dart';

/// The sessions' columns, for the table and the file.
List<ReportColumn<TillSessionRow>> sessionColumns(Translator t, DashFormat f) {
  ReportColumn<TillSessionRow> money(
    String id,
    String header,
    int? Function(TillSessionRow r) of, {
    bool strong = false,
  }) => ReportColumn(
    id,
    header,
    of,
    type: ExcelColumnType.money,
    strong: strong,
  );
  return [
    ReportColumn(
      'business_date',
      t('reports.tills.businessDate'),
      (r) => r.businessDate,
      type: ExcelColumnType.date,
      title: true,
    ),
    ReportColumn('branch_name', t.nBranch, (r) => r.branchName),
    ReportColumn(
      'branch_code',
      t('reports.tills.branchRef'),
      (r) => r.branchCode,
    ),
    ReportColumn('teller_name', t.nTeller, (r) => r.tellerName, minWidth: 144),
    ReportColumn(
      'opened_at',
      t('reports.tills.openedAt'),
      (r) => r.openedAt,
      type: ExcelColumnType.dateTime,
    ),
    money(
      'opening_cash',
      t('reports.tills.openingAmount'),
      (r) => r.openingCash,
    ),
    money(
      'net_cash_payment',
      t('reports.tills.netCash'),
      (r) => r.netCashPayment,
    ),
    money('pay_ins', t('reports.tills.payIns'), (r) => r.payIns),
    money('pay_outs', t('reports.tills.payOuts'), (r) => r.payOuts),
    money('cash_drops', t('reports.tills.cashDrops'), (r) => r.cashDrops),
    // Corrections that name no pay-in, pay-out or drop. Signed, and part of
    // the add-up: without them Expected cannot be reached from the lines
    // before it.
    ReportColumn(
      'cash_adjustments',
      t('reports.tills.adjustments'),
      (r) => r.cashAdjustments,
      type: ExcelColumnType.money,
      text: (r) => f.fmtMoneySigned(r.cashAdjustments),
    ),
    money('closing_cash_system', t.nExpected, (r) => r.closingCashSystem),
    money('closing_cash_declared', t.nCounted, (r) => r.closingCashDeclared),
    ReportColumn(
      'cash_discrepancy',
      t.nDifference,
      (r) => r.cashDiscrepancy,
      type: ExcelColumnType.money,
      cell: (_, r) => TillVariance(value: r.cashDiscrepancy),
    ),
    ReportColumn(
      'orders_count',
      t.nOrders,
      (r) => r.ordersCount,
      type: ExcelColumnType.integer,
    ),
    money('net_sales', t.nSales, (r) => r.netSales, strong: true),
    ReportColumn(
      'closed_at',
      t('reports.tills.closedAt'),
      (r) => r.closedAt,
      type: ExcelColumnType.dateTime,
      minWidth: 264,
      cell: (_, r) => _ClosedAt(row: r),
    ),
    ReportColumn(
      'status',
      t('reports.tills.status'),
      (r) => tillStatusLabel(t, r),
      fileOnly: true,
    ),
  ];
}

class TillSessionsTab extends ConsumerWidget {
  const TillSessionsTab({required this.load, super.key});

  final TillRows load;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final opener = ref.watch(areaOpenersProvider.select((o) => o.tillReport));
    final rows = load.rows;
    final cols = sessionColumns(t, f);
    final title = t.reportTab('sessions', 'Sessions');
    int off(bool Function(int d) test) =>
        rows.where((r) => test(r.cashDiscrepancy ?? 0)).length;
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, rows)],
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
        ),
        DashLedgerStrip(
          items: figuresOf(
            [
              countFigure('sessions', title, rows.length),
              moneyFigure(
                'sales',
                t.nSales,
                rows.fold<int>(0, (s, r) => s + r.netSales),
              ),
              moneyFigure(
                'difference',
                t.nDifference,
                rows.fold<int>(0, (s, r) => s + (r.cashDiscrepancy ?? 0)),
                hint: t(
                  'reports.tills.shortOver',
                  args: {
                    'short': off((d) => d < 0),
                    'over': off((d) => d > 0),
                  },
                  defaultValue: '{{short}} short, {{over}} over',
                ),
              ),
            ],
            loading: load.loading,
            failed: load.failed,
          ),
        ),
        ReportTable<TillSessionRow>(
          read: load,
          cols: cols,
          rowKey: (r) => r.tillId,
          searchPlaceholder: t('reports.tills.search'),
          emptyTitle: t('reports.tills.empty'),
          onRowTap: opener == null
              ? null
              : (r) => unawaited(opener.open(context, r.tillId)),
          onRowIntent: opener == null
              ? null
              : (r) => opener.warm(ref, r.tillId),
        ),
      ],
    );
  }
}

/// When it closed, or that it is still open; a force close says so: no count
/// stands behind it, which is why Counted and Difference are blank.
class _ClosedAt extends ConsumerWidget {
  const _ClosedAt({required this.row});

  final TillSessionRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final closed = row.closedAt;
    if (isOpen(row) || closed == null) {
      return DashStatusPill(
        small: true,
        label: t('reports.tills.stillOpen'),
        tone: DashTone.accent,
      );
    }
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          ref.watch(formatProvider).fmtDateTime(closed),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(color: context.madarColors.textPrimary),
        ),
        if (isForceClosed(row))
          DashStatusPill(
            small: true,
            label: t('reports.tills.forceClosed'),
            tone: DashTone.warning,
          ),
      ],
    );
  }
}

/// A variance figure: "—" when unknown; zero unsigned; short in a
/// destructive tint with a true minus, over in a warning tint with a plus.
/// The tint is never the only carrier: the sign says which, and so does a
/// word for a screen reader ("Short" / "Over").
class TillVariance extends ConsumerWidget {
  const TillVariance({required this.value, super.key});

  final int? value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final v = value;
    if (v == null) return const Text('—', maxLines: 1);
    final shown = dashFigure(f.fmtMoneySigned(v));
    if (v == 0) return Text(shown, maxLines: 1, softWrap: false);
    final short = v < 0;
    // Pulled halfway to the foreground: the raw tokens are too light to read
    // at this size.
    final tone = Color.lerp(short ? c.danger : c.warning, c.textPrimary, 0.5);
    final word = short ? t('tills.short') : t('tills.over');
    return Semantics(
      label: '$word ${f.fmtMoneySigned(v)}',
      excludeSemantics: true,
      child: Text(
        shown,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(color: tone, fontWeight: FontWeight.w500),
      ),
    );
  }
}
