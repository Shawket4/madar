/// Profit ▸ Menu profitability, the margin ledger: every size of every item
/// ranked by what it puts in the till, with its KPIs, the margin target, the
/// cost basis, the class and flag filters and the flags' actions. The basis,
/// the view and the filters live in the address.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/report_shared.dart' show ReportAsync;
import 'profit_reads.dart';
import '../frame/frame.dart';
import 'quadrant.dart';

/// The page's own 288 px popovers (`w-72`).
const double finPopoverWidth = 288;

/// How much of the item sales has a known cost: the margin is only about that
/// part, and with none of it there is no margin to show.
enum CostedShare { all, some, none }

CostedShare costedShareOf(LedgerTotals? t) =>
    t == null || t.revenueCostUnknown <= 0
    ? CostedShare.all
    : t.revenueCostUnknown >= t.revenue
    ? CostedShare.none
    : CostedShare.some;

class ProfitabilityTab extends ConsumerStatefulWidget {
  const ProfitabilityTab({required this.query, super.key});

  /// `basis` (`current`), `view` (`quadrant`), `cls`, `flagged` (`true`).
  final ReportQuery query;

  @override
  ConsumerState<ProfitabilityTab> createState() => _ProfitabilityTabState();
}

class _ProfitabilityTabState extends ConsumerState<ProfitabilityTab> {
  bool get _current => widget.query['basis'] == 'current';
  bool get _quadrant => widget.query['view'] == 'quadrant';
  String? get _class => widget.query.oneOf('cls', finClasses);
  bool get _flagged => widget.query['flagged'] == 'true';

  void _set(Map<String, String?> patch) => widget.query.set(context, patch);

  /// Decisions in flight (`createDecision.isPending`): every flag's
  /// buttons wait.
  int _pending = 0;

  CreateDecisionRequest _decision(
    MarginLedgerRow r,
    Signal s,
    String action,
    String? branchId,
  ) => CreateDecisionRequest(
    branchId: branchId,
    menuItemId: r.menuItemId,
    sizeLabel: r.sizeLabel,
    signalKind: s.kind,
    action: action,
    detail: s.params,
    explicitNulls: const {'branch_id'},
  );

  Future<void> _post(CreateDecisionRequest body, String orgId) async {
    setState(() => _pending++);
    try {
      await ref
          .read(apiProvider)
          .insights
          .createDecision(orgId: orgId, body: body);
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  /// Where a flag's Fix goes.
  static String _fixPath(MarginLedgerRow r, Signal s) => s.link == 'pricing'
      ? '/menu/pricing'
      : '/menu/items/${r.menuItemId}${s.link == 'studio_recipe' ? '?tab=recipe' : ''}';

  /// REP-FIN-030 Fix: record `acted` without waiting, then go fix it.
  void _fix(MarginLedgerRow r, Signal s, Scope scope) {
    if (ref.read(authzProvider).can(Cap.menuItemsEdit)) {
      final bus = ref.read(realtimeBusProvider);
      _post(
        _decision(r, s, 'acted', scope.branchId),
        scope.orgId!,
      ).then((_) => invalidateInsights(bus), onError: (Object _) {});
    }
    final to = _fixPath(r, s);
    // The item's Back returns here, filters and all (`DashListMemory`).
    if (to.startsWith('/menu/items/')) ref.dashOpenedFrom(context, to);
    context.go(to);
  }

  /// REP-FIN-031…033 Dismiss / Snooze: the server suppresses the flag.
  Future<void> _decide(
    MarginLedgerRow r,
    Signal s,
    String action,
    Scope scope,
  ) async {
    final bus = ref.read(realtimeBusProvider);
    final t = ref.read(tProvider);
    try {
      await _post(_decision(r, s, action, scope.branchId), scope.orgId!);
      invalidateInsights(bus);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final scope = ref.watch(currentScopeProvider);
    final key = scope.finLedger(current: _current);
    final q = ref.watch(finLedgerProvider(key));
    final report = q.value;
    final totals = report?.totals;
    final loading = q.awaitingFirst;
    final failed = q.failed;
    final gap = totals?.belowTargetGap ?? 0;
    final costed = costedShareOf(totals);
    final unknown = report?.rowsCostUnknown ?? 0;
    final all = report?.rows ?? const <MarginLedgerRow>[];
    final rows = finFilterRows(all, klass: _class, flaggedOnly: _flagged);
    final cols = _columns(context, report, scope);
    final title = t.reportTab('profitability');
    void retry() => ref.invalidate(finLedgerProvider(key));

    final marginShare = totals?.marginPct == null
        ? null
        : f.fmtPercent(totals!.marginPct! / 100);
    final strip = [
      DashLedgerItem(
        key: 'revenue',
        label: t.nItemSales,
        value: totals?.revenue ?? 0,
        format: DashStatFormat.money,
        trend: finTrend(totals?.revenue, totals?.prevRevenue),
        loading: loading,
      ),
      if (costed == CostedShare.none)
        DashLedgerItem(
          key: 'margin',
          label: t('insights.profitability.grossMargin'),
          valueText: '—',
          tone: DashTone.success,
          loading: loading,
        )
      else
        DashLedgerItem(
          key: 'margin',
          label: t('insights.profitability.grossMargin'),
          value: totals?.marginKnown ?? 0,
          format: DashStatFormat.money,
          tone: DashTone.success,
          trend: finTrend(totals?.marginKnown, totals?.prevMarginKnown),
          hint: marginShare == null
              ? null
              : costed == CostedShare.all
              ? t(
                  'insights.profitability.shareOfRevenue',
                  args: {'pct': marginShare},
                )
              : t(
                  'insights.profitability.shareOfCosted',
                  args: {
                    'pct': marginShare,
                    'amount': f.fmtMoney(
                      totals!.revenue - totals.revenueCostUnknown,
                    ),
                  },
                ),
          loading: loading,
        ),
      DashLedgerItem(
        key: 'gap',
        label: t('insights.profitability.belowTargetGap'),
        value: gap,
        format: DashStatFormat.money,
        tone: gap > 0 ? DashTone.warning : DashTone.neutral,
        loading: loading,
      ),
    ];

    final controls = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.lg,
      runSpacing: Space.sm,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            DashSegmentedControl<bool>(
              key: const ValueKey('fin-view'),
              semanticLabel: t('insights.profitability.view'),
              value: _quadrant,
              onChanged: (v) => _set({'view': v ? 'quadrant' : null}),
              options: [
                DashOption(
                  value: false,
                  label: t('insights.profitability.viewTable'),
                ),
                DashOption(
                  value: true,
                  label: t('insights.profitability.viewQuadrant'),
                ),
              ],
            ),
            DashSegmentedControl<bool>(
              key: const ValueKey('fin-basis'),
              semanticLabel: t('insights.profitability.basis'),
              value: _current,
              onChanged: (v) => _set({'basis': v ? 'current' : null}),
              onIntent: (v) =>
                  ref.warm(finLedgerProvider(scope.finLedger(current: v))),
              options: [
                DashOption(
                  value: false,
                  label: t('insights.profitability.basisSnapshot'),
                ),
                DashOption(
                  value: true,
                  label: t('insights.profitability.basisCurrent'),
                ),
              ],
            ),
          ],
        ),
        if (report != null)
          FinTargetEditor(
            orgId: scope.orgId!,
            branchId: scope.branchId,
            targetPct: report.targetPct,
            targetSource: report.targetSource,
          )
        else if (loading)
          const DashSkeleton(width: 176, height: Space.xl - Space.xs),
      ],
    );

    return ReportStack(
      children: [
        // One report for the whole period: the rows on screen, already
        // narrowed by the filters, are what the file says.
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, rows)],
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
        ),
        controls,
        DashFigures(items: [for (final i in strip) opsKpi(i, failed: failed)]),
        ReportNote(t('insights.profitability.itemSalesNote')),
        if (unknown > 0)
          Row(
            key: const ValueKey('fin-cost-unknown'),
            spacing: Space.xs + DashMetrics.hair,
            children: [
              DashIcon('info', size: IconSize.sm, color: c.textSecondary),
              Flexible(
                child: Text(
                  t('insights.profitability.costUnknownNote', count: unknown),
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              ),
            ],
          ),
        // The quadrant reads the WHOLE ledger, not the filtered rows: its
        // lines belong to the full classified set, and the filters live in
        // the table's toolbar.
        if (!_quadrant)
          DashDataTable<MarginLedgerRow>(
            key: const ValueKey('fin-ledger'),
            rows: rows,
            rowKey: (r) => '${r.menuItemId}-${r.sizeLabel}',
            loading: loading,
            retrying: q.isLoading,
            errorMessage: failed ? errorMessage(q.error, t) : null,
            onRetry: retry,
            toolbar: _toolbar(context),
            empty: DashEmptyState(
              title: all.isEmpty
                  ? t('insights.profitability.noRows')
                  : _class != null
                  ? t('common.noResults')
                  : t('insights.profitability.noFlags'),
            ),
            columns: tableColumns(f, cols),
          )
        else if (loading)
          const DashSkeleton(height: finQuadrantHeight)
        else if (failed)
          DashErrorState(
            message: errorMessage(q.error, t),
            retrying: q.isLoading,
            retryLabel: t('common.retry'),
            onRetry: retry,
          )
        else if (all.any((r) => r.class_ != null))
          FinQuadrantView(rows: all)
        else
          DashEmptyState(
            title: all.any((r) => r.quantitySold > 0)
                ? t('insights.quadrant.noCosts')
                : t('insights.profitability.noRows'),
          ),
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final flaggedLabel = t('insights.profitability.flaggedOnly');
    return Wrap(
      spacing: Space.md,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashSelect<String>(
          key: const ValueKey('fin-class-filter'),
          expand: false,
          minWidth: 144,
          semanticLabel: t('insights.class.all'),
          value: _class ?? '',
          active: _class != null,
          onChanged: (v) => _set({'cls': v}),
          options: [
            DashOption(value: '', label: t('insights.class.all')),
            for (final k in finClasses)
              DashOption(value: k, label: t('insights.class.$k')),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DashSwitch(
              key: const ValueKey('fin-flagged-only'),
              value: _flagged,
              semanticLabel: flaggedLabel,
              onChanged: (v) => _set({'flagged': v ? 'true' : null}),
            ),
            Text(
              flaggedLabel,
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          ],
        ),
      ],
    );
  }

  List<ReportColumn<MarginLedgerRow>> _columns(
    BuildContext context,
    MarginLedgerReport? report,
    Scope scope,
  ) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final danger = DashTone.danger.foreground(c);
    final warning = DashTone.warning.foreground(c);
    Widget fig(String s, Color? color) => Text(
      dashFigure(s),
      maxLines: 1,
      softWrap: false,
      style: DashType.mono.copyWith(color: color ?? c.textPrimary),
    );
    double? ratio(double? pct) => pct == null ? null : pct / 100;
    String pct(double? v) => v == null ? '—' : f.fmtPercent(v / 100);
    return [
      ReportColumn(
        'item',
        t.nItem,
        (r) => r.itemName,
        title: true,
        width: 28,
        flex: 4,
        minWidth: 210,
        cell: (context, r) => FinItemCell(row: r),
      ),
      ReportColumn(
        'size',
        t('insights.columns.size'),
        (r) => r.sizeLabel == 'one_size' ? null : r.sizeLabel,
        fileOnly: true,
      ),
      ReportColumn(
        'class',
        t('insights.columns.class'),
        (r) => r.class_ == null ? null : t('insights.class.${r.class_}'),
        fileOnly: true,
      ),
      ReportColumn(
        'sold',
        t('insights.columns.sold'),
        (r) => r.quantitySold,
        type: ExcelColumnType.number,
        flex: 2,
        minWidth: 96,
        cell: (context, r) => FinSoldCell(row: r),
      ),
      ReportColumn(
        'revenue',
        t.nItemSales,
        (r) => r.revenue,
        type: ExcelColumnType.money,
        flex: 3,
        minWidth: 150,
      ),
      ReportColumn(
        'cost',
        t('insights.columns.cost'),
        (r) => r.cost,
        type: ExcelColumnType.money,
        flex: 3,
        minWidth: 150,
      ),
      ReportColumn(
        'margin',
        t('insights.columns.margin'),
        (r) => r.margin,
        type: ExcelColumnType.money,
        flex: 3,
        minWidth: 150,
        cell: (context, r) => fig(
          f.fmtMoney(r.margin),
          r.margin != null && r.margin! < 0 ? danger : null,
        ),
      ),
      ReportColumn(
        'marginPct',
        t('insights.columns.marginPct'),
        (r) => ratio(r.marginPct),
        type: ExcelColumnType.percent,
        flex: 3,
        minWidth: 120,
        cell: (context, r) => fig(
          pct(r.marginPct),
          r.marginPct != null &&
                  report != null &&
                  r.marginPct! < report.targetPct
              ? warning
              : null,
        ),
      ),
      ReportColumn(
        'share',
        t('insights.columns.share'),
        (r) => ratio(r.marginSharePct),
        type: ExcelColumnType.percent,
        flex: 3,
        minWidth: 110,
      ),
      ReportColumn(
        'flags',
        t('insights.columns.flags'),
        (r) => r.flags.isEmpty
            ? null
            : r.flags
                  .map((s) => finSignalLabel(t, s.kind, params: s.params))
                  .join(', '),
        width: 30,
        flex: 3,
        minWidth: 130,
        cell: (context, r) => r.flags.isEmpty
            ? const SizedBox.shrink()
            : Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final s in r.flags)
                    FinFlagChip(
                      key: ValueKey(
                        'flag-${r.menuItemId}-${r.sizeLabel}-${s.kind}',
                      ),
                      signal: s,
                      canAct: ref.watch(
                        authzProvider.select((a) => a.can(Cap.menuItemsEdit)),
                      ),
                      busy: _pending > 0,
                      onFix: () => _fix(r, s, scope),
                      fixTo: _fixPath(r, s),
                      onDecide: (action) => _decide(r, s, action, scope),
                    ),
                ],
              ),
      ),
    ];
  }
}

/// REP-FIN-017 the item: name (cut at 224), size badge unless `one_size`
/// (the stored label as is), class chip, "Off menu".
class FinItemCell extends ConsumerWidget {
  const FinItemCell({required this.row, super.key});

  final MarginLedgerRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 224),
          child: MadarClippedText(
            row.itemName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
        ),
        if (row.sizeLabel != 'one_size')
          DashBadge(row.sizeLabel, outline: true),
        if (row.class_ != null && finClasses.contains(row.class_))
          DashPressable(
            key: ValueKey('class-${row.menuItemId}-${row.sizeLabel}'),
            isButton: false,
            pressScale: false,
            tooltip: t(
              'insights.class.tooltip',
              args: {'popularity': _jsNum(row.popularityPct ?? 0)},
            ),
            // Quiet chip; only Dog's words are muted (web CLASS_META).
            builder: (context, s) => Container(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.sm,
                vertical: DashMetrics.hair,
              ),
              decoration: BoxDecoration(
                color: c.surfaceAlt,
                borderRadius: BorderRadius.circular(Radii.pill),
              ),
              child: Text(
                t('insights.class.${row.class_}'),
                style: DashType.smallMedium.copyWith(
                  color: row.class_ == 'dog' ? c.textSecondary : c.textPrimary,
                ),
              ),
            ),
          ),
        if (!row.onMenu) DashBadge(t('insights.profitability.offMenu')),
      ],
    );
  }
}

String _jsNum(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

/// REP-FIN-019 sold + the change vs the previous period.
class FinSoldCell extends ConsumerWidget {
  const FinSoldCell({required this.row, super.key});

  final MarginLedgerRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final delta = row.quantitySold - row.prevQuantity;
    final tone = (delta > 0 ? DashTone.success : DashTone.danger).foreground(c);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      textDirection: TextDirection.ltr,
      children: [
        Text(
          dashFigure(f.fmtNumber(row.quantitySold)),
          style: DashType.mono.copyWith(color: c.textPrimary),
        ),
        if (delta != 0)
          Tooltip(
            message: t('insights.profitability.vsPrev'),
            child: Row(
              key: ValueKey('sold-delta-${row.menuItemId}-${row.sizeLabel}'),
              mainAxisSize: MainAxisSize.min,
              children: [
                DashIcon(
                  delta > 0 ? 'arrow-up-right' : 'arrow-down-right',
                  size: 12,
                  color: tone,
                ),
                Text(
                  dashFigure(f.fmtNumber(delta.abs())),
                  style: DashType.mono.copyWith(fontSize: 12, color: tone),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// REP-FIN-029 a flag: its pill opens the reason and Fix / Dismiss /
/// Snooze, all disabled while any decision is in flight.
class FinFlagChip extends ConsumerWidget {
  const FinFlagChip({
    required this.signal,
    required this.canAct,
    required this.busy,
    required this.onFix,
    required this.onDecide,
    this.fixTo,
    super.key,
  });

  final Signal signal;

  /// May edit the menu; someone who may not reads the reason alone.
  final bool canAct;
  final bool busy;
  final VoidCallback onFix;
  final Future<void> Function(String action) onDecide;

  /// The page Fix opens, warmed on intent.
  final String? fixTo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final label = finSignalLabel(t, signal.kind, params: signal.params);
    return DashPopover(
      width: finPopoverWidth,
      anchor: (context, pc) => DashPressable(
        onTap: pc.toggle,
        semanticLabel: label,
        excludeChildSemantics: true,
        pressScale: false,
        builder: (context, s) => DashStatusPill(
          label: label,
          tone: finSignalTone(signal.kind),
          small: true,
        ),
      ),
      content: (context, pc) => _FlagCard(
        signal: signal,
        canAct: canAct,
        busy: busy,
        onFix: onFix,
        fixTo: fixTo,
        onDecide: (a) async {
          await onDecide(a);
          pc.close();
        },
      ),
    );
  }
}

class _FlagCard extends ConsumerWidget {
  const _FlagCard({
    required this.signal,
    required this.canAct,
    required this.busy,
    required this.onFix,
    required this.fixTo,
    required this.onDecide,
  });

  final Signal signal;
  final bool canAct;
  final bool busy;
  final VoidCallback onFix;
  final String? fixTo;
  final Future<void> Function(String action) onDecide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Text(
            finSignalReason(t, f, signal),
            style: DashType.body.copyWith(color: c.textPrimary, height: 1.6),
          ),
          if (canAct)
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                DashButton(
                  label: t('insights.actions.fix'),
                  icon: 'wrench',
                  size: DashButtonSize.compact,
                  onPressed: busy ? null : onFix,
                  to: fixTo,
                ),
                DashButton(
                  label: t('insights.actions.dismiss'),
                  icon: 'x',
                  size: DashButtonSize.compact,
                  variant: DashButtonVariant.outline,
                  onPressed: busy ? null : () => onDecide('dismissed'),
                ),
                DashButton(
                  label: t('insights.actions.snooze'),
                  icon: 'bell-off',
                  size: DashButtonSize.compact,
                  variant: DashButtonVariant.outline,
                  onPressed: busy ? null : () => onDecide('snoozed'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// REP-FIN-036…041 the target readout and its editor; the readout alone for
/// someone who may not move the target.
class FinTargetEditor extends ConsumerWidget {
  const FinTargetEditor({
    required this.orgId,
    required this.branchId,
    required this.targetPct,
    required this.targetSource,
    super.key,
  });

  final String orgId;

  /// The scoped branch; null = all branches (org default only).
  final String? branchId;
  final double targetPct;
  final String targetSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    // The shop's own target needs the right at every branch.
    final (canOrg, canBranch) = ref.watch(
      authzProvider.select(
        (a) => (
          a.canEverywhere(Cap.menuItemsEdit),
          branchId != null && a.can(Cap.menuItemsEdit),
        ),
      ),
    );
    final editable = canOrg || canBranch;
    final text = finTargetText(
      t,
      f,
      targetPct,
      targetSource,
      editable: editable,
    );
    if (!editable) {
      return Text(
        text,
        style: DashType.body.copyWith(color: context.madarColors.textSecondary),
      );
    }
    return DashPopover(
      width: finPopoverWidth,
      anchor: (context, pc) => DashPressable(
        key: const ValueKey('fin-target-trigger'),
        onTap: pc.toggle,
        onIntent: () => ref.warm(finTargetsProvider(orgId)),
        semanticLabel: text,
        excludeChildSemantics: true,
        pressScale: false,
        builder: (context, s) {
          final c = context.madarColors;
          final color = s.hovered ? c.textPrimary : c.textSecondary;
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: DashMetrics.target),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs + DashMetrics.hair,
              children: [
                DashIcon('target', size: IconSize.xs, color: color),
                Flexible(
                  child: Text(
                    text,
                    style: DashType.body.copyWith(
                      color: color,
                      decoration: TextDecoration.underline,
                      decorationStyle: TextDecorationStyle.dotted,
                      decorationColor: c.textSecondary.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
      content: (context, pc) => FinTargetForm(
        orgId: orgId,
        branchId: branchId,
        canOrg: canOrg,
        onSaved: pc.close,
      ),
    );
  }
}

/// The editor's card: seeded from the targets each time it opens.
class FinTargetForm extends ConsumerStatefulWidget {
  const FinTargetForm({
    required this.orgId,
    required this.branchId,
    required this.canOrg,
    required this.onSaved,
    super.key,
  });

  final String orgId;
  final String? branchId;

  /// May move the shop's own target, not only the branch's.
  final bool canOrg;
  final VoidCallback onSaved;

  @override
  ConsumerState<FinTargetForm> createState() => _FinTargetFormState();
}

class _FinTargetFormState extends ConsumerState<FinTargetForm> {
  String _org = '';
  String _branch = '';

  /// The targets the fields were last seeded from: a refetch re-seeds each
  /// field the person has not typed in (target-editor.tsx:51-56).
  MarginTargets? _seededFrom;
  bool _orgEdited = false;
  bool _branchEdited = false;
  bool _saving = false;

  void _seed(MarginTargets d) {
    _seededFrom = d;
    if (!_orgEdited) _org = _initialOrg(d);
    if (!_branchEdited) _branch = _initialBranch(d);
  }

  String _initialBranch(MarginTargets? d) {
    final id = widget.branchId;
    if (id == null) return '';
    for (final b in d?.branches ?? const <BranchTarget>[]) {
      if (b.branchId == id) return finPctString(b.targetPct);
    }
    return '';
  }

  Future<void> _save(MarginTargets? d) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final api = ref.read(apiProvider).insights;
    final orgDirty = _orgDirty(d);
    final branchDirty = _branchDirty(d);
    setState(() => _saving = true);
    var saved = false;
    try {
      if (orgDirty) {
        await api.putMarginTarget(
          orgId: widget.orgId,
          body: PutTargetRequest(targetPct: dashParseNumber(_org)!),
        );
        saved = true;
      }
      if (branchDirty) {
        await api.putMarginTarget(
          orgId: widget.orgId,
          body: PutTargetRequest(
            branchId: widget.branchId,
            targetPct: dashParseNumber(_branch)!,
          ),
        );
        saved = true;
      }
      invalidateInsights(bus);
      if (mounted) {
        DashToast.success(context, t('common.savedChanges'));
        widget.onSaved();
      }
    } on Object catch (e) {
      // A saved org default is shown even when the branch PUT then failed
      // (divergence REP-FIN-040).
      if (saved) invalidateInsights(bus);
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _initialOrg(MarginTargets? d) =>
      d?.orgDefaultPct == null ? '' : finPctString(d!.orgDefaultPct!);

  bool _orgDirty(MarginTargets? d) =>
      _org.trim().isNotEmpty && _org != _initialOrg(d);

  bool _branchDirty(MarginTargets? d) =>
      widget.branchId != null &&
      _branch.trim().isNotEmpty &&
      _branch != _initialBranch(d);

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final q = ref.watch(finTargetsProvider(widget.orgId));
    final d = q.value;
    if (d != null && !identical(d, _seededFrom)) _seed(d);
    final builtin = finPctString(d?.builtinDefaultPct ?? 60);
    final valid = finPctValid(_org) && finPctValid(_branch);
    final canSave = valid && (_orgDirty(d) || _branchDirty(d)) && !_saving;
    Widget field(
      String label,
      String value,
      String placeholder,
      ValueChanged<String> onChanged,
      Key key,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs + DashMetrics.hair,
      children: [
        Text(label, style: DashType.bodyMedium.copyWith(color: c.textPrimary)),
        DashTextInput(
          key: key,
          value: value,
          onChanged: onChanged,
          placeholder: placeholder,
          semanticLabel: label,
          invalid: !finPctValid(value),
          mono: true,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: dashAmountInput,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.lg,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Text(
                t('insights.target.title'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(
                t('insights.target.hint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          ),
          if (q.awaitingFirst)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                const DashSkeleton(height: DashMetrics.control),
                if (widget.branchId != null)
                  const DashSkeleton(height: DashMetrics.control),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.md,
              children: [
                if (widget.canOrg)
                  field(
                    t('insights.target.orgDefault'),
                    _org,
                    builtin,
                    (v) => setState(() {
                      _org = v;
                      _orgEdited = true;
                    }),
                    const ValueKey('fin-target-org'),
                  ),
                if (widget.branchId != null)
                  field(
                    t('insights.target.branchOverride'),
                    _branch,
                    _org.isNotEmpty ? _org : builtin,
                    (v) => setState(() {
                      _branch = v;
                      _branchEdited = true;
                    }),
                    const ValueKey('fin-target-branch'),
                  ),
              ],
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DashButton(
              key: const ValueKey('fin-target-save'),
              label: t('common.save'),
              size: DashButtonSize.compact,
              loading: _saving,
              onPressed: canSave ? () => _save(d) : null,
            ),
          ),
        ],
      ),
    );
  }
}
