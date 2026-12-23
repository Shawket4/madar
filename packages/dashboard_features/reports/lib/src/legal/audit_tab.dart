/// One audit tab (`features/reports/legal/audit-tab.tsx`, REP-LEG-013…027,
/// 038): every Legal tab but Tax is the same report shape — a total plus a
/// reason and an issuer breakdown — so one widget renders all nine.
///
/// Top to bottom: a small Export menu at the end side, the KPI strip, then
/// the breakdown cards (two a row from 1024 px wide, one below; History and
/// Discounted sales span the row; By kind follows them in order).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AuditReport, DeductionOverrideEvent;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../shared/report_shared.dart' show ReportAsync;
import 'audit_cards.dart';
import 'legal_providers.dart';
import 'legal_sheets.dart';
import 'legal_words.dart';

/// Whether an audit has nothing to show (no report, or no event and no
/// history, `aud:154,163`).
bool auditIsEmpty(AuditReport? d) =>
    d == null || (d.totalCount == 0 && (d.history ?? const []).isEmpty);

class LegalAuditTab extends ConsumerWidget {
  const LegalAuditTab({required this.tab, required this.query, super.key});

  final LegalTab tab;
  final LegalQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = (tab, query);
    final q = ref.watch(legalAuditProvider(key));
    if (q.failed) {
      // The error stays (its Retry spinning) while a retry runs.
      return DashErrorState(
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(legalAuditProvider(key)),
      );
    }
    final d = q.value;
    final loading = q.awaitingFirst;
    final amount = tab.amount;
    final history = d?.history ?? const <DeductionOverrideEvent>[];
    final empty = auditIsEmpty(d);
    final kpis = [
      DashLedgerItem(
        key: 'count',
        label: t('reports.legal.eventCount'),
        icon: 'list-checks',
        tone: DashTone.accent,
        value: d?.totalCount ?? 0,
        format: DashStatFormat.number,
        loading: loading,
      ),
      if (amount != AuditAmount.none)
        DashLedgerItem(
          key: 'amount',
          label: amount == AuditAmount.points
              ? t('reports.legal.eventPoints')
              : t('reports.legal.eventAmount'),
          icon: 'coins',
          tone: DashTone.warning,
          value: d?.totalAmountMinor ?? 0,
          format: amount == AuditAmount.points
              ? DashStatFormat.number
              : DashStatFormat.money,
          loading: loading,
        ),
    ];
    final Widget content;
    if (loading) {
      content = const _AuditGrid(
        items: [
          (DashSkeleton(height: 224, radius: Radii.card), false),
          (DashSkeleton(height: 224, radius: Radii.card), false),
        ],
      );
    } else if (empty) {
      content = DashEmptyState(title: t('reports.legal.empty'));
    } else {
      final report = d!;
      content = _AuditGrid(
        items: [
          if (report.totalCount > 0) ...[
            (
              BreakdownCard(
                icon: 'list-checks',
                title: t(tab.reasonLabelKey),
                rows: [
                  for (final r in report.byReason)
                    (
                      label: auditReasonText(t, r),
                      count: r.count,
                      amount: r.amountMinor,
                    ),
                ],
                amount: amount,
              ),
              false,
            ),
            (
              BreakdownCard(
                icon: 'user-round',
                title: t('reports.legal.byIssuer'),
                rows: [
                  for (final r in report.byIssuer)
                    (label: r.label, count: r.count, amount: r.amountMinor),
                ],
                amount: amount,
              ),
              false,
            ),
          ],
          if (history.isNotEmpty) (HistoryCard(events: history), true),
          if (report.byKind case final byKind?)
            (
              BreakdownCard(
                icon: 'tag',
                title: t('reports.legal.byKind'),
                rows: [
                  for (final r in byKind)
                    (
                      label: discountKindLabel(t, r.label),
                      count: r.count,
                      amount: r.amountMinor,
                    ),
                ],
                amount: amount,
              ),
              false,
            ),
          if (report.entries case final entries? when entries.isNotEmpty)
            (DiscountEntriesCard(entries: entries), true),
        ],
      );
    }
    final title = t(tab.labelKey);
    final by = t(tab.reasonLabelKey);
    final byIssuer = t('reports.legal.byIssuer');
    final past = t('reports.legal.history');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          enabled: !empty,
          sheetNames: [by, byIssuer, if (history.isNotEmpty) past],
          sheets: (_) => [
            sheetOf(
              by,
              auditColumns(t, by, amount),
              [
                for (final r in d!.byReason)
                  (
                    label: auditReasonText(t, r),
                    count: r.count,
                    amount: r.amountMinor,
                  ),
              ],
              subtitle: title,
              stats: [
                for (final k in kpis)
                  ExcelStat(
                    label: k.label,
                    // A pill holds pounds; the figure is in piastres.
                    value: k.format == DashStatFormat.money
                        ? (k.value ?? 0) / 100
                        : k.value ?? 0,
                    type: k.format == DashStatFormat.money ? 'money' : 'number',
                  ),
              ],
            ),
            sheetOf(byIssuer, auditColumns(t, byIssuer, amount), [
              for (final r in d.byIssuer)
                (label: r.label, count: r.count, amount: r.amountMinor),
            ], subtitle: title),
            if (history.isNotEmpty)
              sheetOf(past, historyColumns(t), history, subtitle: title),
          ],
        ),
        DashFigures(items: kpis),
        content,
      ],
    );
  }
}

/// The cards' grid: in order, two to a row from 1024 px wide (cards in a
/// row share a height), one to a row below; a full-width item ends the row
/// it would share and takes one of its own (CSS grid's flow, `aud:166`).
class _AuditGrid extends StatelessWidget {
  const _AuditGrid({required this.items});

  /// Each card and whether it spans the row.
  final List<(Widget, bool)> items;

  @override
  Widget build(BuildContext context) {
    final two = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    if (!two) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [for (final (w, _) in items) w],
      );
    }
    final rows = <Widget>[];
    var pending = <Widget>[];
    void flush() {
      if (pending.isEmpty) return;
      final pair = pending;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [
              for (final w in pair) Expanded(child: w),
              for (var k = pair.length; k < 2; k++)
                const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      );
      pending = [];
    }

    for (final (w, full) in items) {
      if (full) {
        flush();
        rows.add(w);
      } else {
        pending.add(w);
        if (pending.length == 2) flush();
      }
    }
    flush();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: rows,
    );
  }
}
