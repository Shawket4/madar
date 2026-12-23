/// Stock & purchasing ▸ Staff drinks: what a branch gave away as staff drinks.
///
/// The pool is a per-branch, per-DAY thing: it resets at the branch's own
/// local midnight, so there is no 30-day allowance, and what is left is the
/// LAST day of the period's. The money and the list cover the whole period,
/// which is how you find last Tuesday's overspend.
///
/// "Over allowance" is deliberately the loudest figure when it is not zero.
/// Going over is allowed by design: a till that refuses a manager a coffee
/// gets worked around, and a worked-around till records nothing. The only
/// control on it is that somebody sees it afterwards.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show StaffDrink;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/frame.dart';
import '../shared/report_rules.dart';
import 'staff_drink_money.dart';
import 'staff_drinks_reads.dart';
import 'staff_drinks_table.dart';

class StaffDrinksTab extends ConsumerWidget {
  const StaffDrinksTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final scope = ref.watch(currentScopeProvider);
    // A drink rung on a sale links to that sale, for someone who may read
    // orders: a click must never end in a refusal.
    final canOpenOrders = ref.watch(
      authzProvider.select((a) => a.can(Cap.ordersRead)),
    );
    final canSetUp = ref.watch(
      authzProvider.select(
        (a) => a.canAny(const [Cap.orgSettingsRead, Cap.orgSettingsEdit]),
      ),
    );
    final orders = canOpenOrders
        ? ref.watch(areaOpenersProvider.select((o) => o.orderSheet))
        : null;
    final keys = staffDrinksKeys(f, scope);
    if (keys == null) {
      return DashPickBranch(
        title: t('staffPool.pickBranch'),
        hint: t('staffPool.pickBranchBody'),
      );
    }
    final pool = ref.watch(staffPoolTodayProvider(keys.today));
    // All three are asked at once; the drinks do not wait for the pool.
    final drinks = ref.watch(staffDrinksProvider(keys.drinks));
    // Same query as the list, so the strip and the rows always describe the
    // same drinks.
    final summary = ref.watch(staffDrinksSummaryProvider(keys.drinks));
    if (pool.awaitingFirst) return const DashSkeleton(height: 256);
    if (pool.failed) {
      return DashErrorState(
        retryLabel: t('common.retry'),
        retrying: pool.isLoading,
        onRetry: () => ref.invalidate(staffPoolTodayProvider(keys.today)),
      );
    }
    final day = pool.value;
    if (day != null && !day.enabled) {
      return DashEmptyState(
        icon: 'cup-soda',
        title: t('staffPool.reportOff'),
        description: t('staffPool.reportOffBody'),
        action: canSetUp
            ? DashButton(
                label: t('staffPool.setUp'),
                variant: DashButtonVariant.outline,
                onPressed: () => context.go('/offers?tab=staff-drinks'),
              )
            : null,
      );
    }

    final s = summary.value;
    final over = s?.overspent ?? 0;
    final mismatches = s?.compMismatches ?? 0;
    final figures = [
      // Losing the totals must not read as "the totals are zero".
      ...figuresOf(
        [
          countFigure('drinks', t('staffPool.sumDrinks'), s?.quantity ?? 0),
          moneyFigure('comp', t('staffPool.sumComp'), s?.compMinor ?? 0),
          moneyFigure('extras', t('staffPool.sumExtras'), s?.extrasMinor ?? 0),
          moneyFigure('cost', t('staffPool.sumCost'), s?.costMinor ?? 0),
          // Loud only when there is something to be loud about: a permanently
          // red zero teaches people to stop reading it.
          DashLedgerItem(
            key: 'over',
            label: t('staffPool.sumOver'),
            value: over,
            format: DashStatFormat.number,
            tone: over > 0 ? DashTone.danger : DashTone.neutral,
            hint: over > 0 ? t('staffPool.statOverHint') : null,
          ),
        ],
        loading: summary.awaitingFirst,
        failed: s == null && !summary.awaitingFirst,
      ),
      countFigure(
        'left',
        t('staffPool.leftOn', args: {'date': f.fmtDate(scope.to)}),
        day?.remaining ?? 0,
        hint: t(
          'staffPool.givenOf',
          args: {
            'used': f.fmtNumber(day?.used ?? 0),
            'allowance': f.fmtNumber(day?.allowance ?? 0),
          },
        ),
      ),
      if (mismatches > 0)
        DashLedgerItem(
          key: 'mismatch',
          label: t('staffPool.sumMismatches'),
          value: mismatches,
          format: DashStatFormat.number,
          tone: DashTone.warning,
        ),
    ];
    final rows = drinks.value ?? const <StaffDrink>[];
    final title = t.reportTab('staffDrinks', 'Staff drinks');
    final quiet = DashType.small.copyWith(color: c.textSecondary);

    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, staffDrinkColumns(t, f), rows)],
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
        ),
        DashLedgerStrip(items: figures),
        if (summary.failed)
          Wrap(
            key: const ValueKey('staff-summary-failed'),
            spacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                t('staffPool.summaryFailed'),
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
              DashButton(
                label: t('common.retry'),
                variant: DashButtonVariant.link,
                size: DashButtonSize.compact,
                loading: summary.isLoading,
                onPressed: () =>
                    ref.invalidate(staffDrinksSummaryProvider(keys.drinks)),
              ),
            ],
          ),
        if (s != null && s.unpriced > 0)
          Text(t('staffPool.sumUnpriced', count: s.unpriced), style: quiet),
        ReportTable<StaffDrink>(
          read: ReportRows.of(
            drinks,
            (rows) => rows,
            onRetry: () => ref.invalidate(staffDrinksProvider(keys.drinks)),
          ),
          cols: staffDrinkColumns(
            t,
            f,
            showDate: keys.drinks.from != keys.drinks.to,
            onOpenOrder: orders == null
                ? null
                : (id) => unawaited(orders.open(context, id)),
            onOrderIntent: orders == null ? null : (id) => orders.warm(ref, id),
          ),
          rowKey: (d) => d.id,
          emptyTitle: t('staffPool.drinksEmpty'),
        ),
        if (rows.any((d) => staffDrinkMoney(d) is StaffDrinkUnpriced))
          // The dash needs its reason on the page, not only in a tooltip.
          Text(t('staffPool.unpricedNote'), style: quiet),
      ],
    );
  }
}
