/// `/staff/payroll` (the web's `dawam/payroll-page.tsx`, TEAM-PAY rows): one
/// run for the whole business, from the live preview to paid; the pay lists
/// and the CSV; the older months still to settle; and the lists behind it
/// (pay lines, salary and expense advances) at the top bar's branch. Each
/// tab shows by its own right. What waits is decided in Requests. Every
/// figure is the server's; `payroll_data.dart` lays the reads out.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/page_gate.dart';
import '../shared/page_query.dart';
import '../shared/refresh_button.dart';
import '../shared/refresh_toast.dart';
import '../shared/rules_banner.dart';
import '../shared/setup_data.dart';
import '../shared/staff_query.dart';
import '../shared/team_format.dart';
import 'money_dialogs.dart';
import 'money_errors.dart';
import 'payroll_data.dart';
import 'payroll_exports.dart';
import 'payroll_logic.dart';
import 'payroll_steps.dart';
import 'payroll_tabs.dart';
import 'payslip_dialog.dart';

/// The state the page keeps in the address: the tab, and an older month
/// opened from its banner or History (absent = this one).
const payrollQuery = ['tab', 'month'];

class PayrollPage extends ConsumerWidget {
  const PayrollPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = payrollTabsOf(ref.watch(authzProvider));
    final tab = payrollTabOf(context.pageQuery['tab'], tabs);
    return TeamPageGate(
      allowed: (a) => payrollTabsOf(a).isNotEmpty,
      titleKey: 'dawam.payroll',
      whoKey: 'dawam.payrollNoAccess',
      child: DashPageScope(
        branch: isPayList(tab),
        dates: false,
        child: tab == null
            ? const SizedBox.shrink()
            : _PayrollBody(tab: tab, tabs: tabs),
      ),
    );
  }
}

/// Fixed web heights (`Skeleton h-40` under a tab).
class PayrollMetrics {
  static const double tabSkeleton = Space.xxl * 5;
}

class _PayrollBody extends ConsumerStatefulWidget {
  const _PayrollBody({required this.tab, required this.tabs});

  final PayrollTab tab;
  final List<PayrollTab> tabs;

  @override
  ConsumerState<_PayrollBody> createState() => _PayrollBodyState();
}

class _PayrollBodyState extends ConsumerState<_PayrollBody>
    with StaffRefetchOnFocus {
  bool _exporting = false;

  String? get _month => context.pageQuery['month'];

  /// Opens an older month (null = back to this one) on the Payslips tab.
  void _openMonth(String? id) =>
      context.setPageQuery({'month': id, 'tab': PayrollTab.payslips.name});

  @override
  void refetchStale() => ref.read(staffRevisionsProvider.notifier).refetch();

  String _err(Object? e) =>
      dawamErrorMessage(e, ref.read(tProvider), ref.read(formatProvider));

  /// TEAM-PAY-006: confirm, then freeze the month.
  Future<void> _approve(PayrollShown s) async {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    final period = s.period;
    if (period == null) return;
    final ahead = daysStillToCome(period.endDate, teamTodayIsoOf(ref));
    final hint =
        '${t('dawamOps.approveTotals', args: {'people': s.totals.people, 'net': f.fmtMoney(s.totals.net)})} '
        '${t('dawam.approveHint')}';
    final ok = await dashConfirm(
      context,
      title: t('dawam.approveTitle'),
      text: ahead > 0
          ? '${t('dawam.approveDaysAhead', count: ahead)} $hint'
          : hint,
      verb: t('dawam.approve'),
    );
    if (!ok || !mounted) return;
    final staff = ref.read(staffRevisionsProvider.notifier);
    try {
      await ref.read(apiProvider).staff.generatePeriod(id: period.id);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, _err(e));
      return;
    }
    staff.invalidateStaff();
    if (mounted) DashToast.success(context, t('dawam.approved'));
  }

  /// TEAM-PAY-008 / TEAM-ALL-024: the pay lists workbook.
  Future<void> _exportLists(PayrollShown s, DashExportPick pick) async {
    final t = ref.read(tProvider);
    setState(() => _exporting = true);
    try {
      await runPayrollExcel(
        context,
        ref.read(exporterProvider),
        t,
        payListsConfig(
          t: t,
          f: ref.read(formatProvider),
          rows: s.rows,
          period: s.period,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
        ),
        pick,
      );
    } on Object catch (e) {
      if (mounted) DashToast.error(context, _err(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _openSlip(SlipRow r) => DashDialog.show<void>(
    context,
    builder: (_) => PayslipDialog(employeeId: r.employeeId, month: _month),
  );

  void _markPaid(PayrollShown s, SlipRow r) {
    final period = s.period;
    if (period == null) return;
    showMarkPaidDialog(
      context,
      periodId: period.id,
      person: MarkPaidPerson(
        employeeId: r.employeeId,
        name: r.name,
        payMethod: r.payMethod,
        net: r.netPiastres,
      ),
      first: s.paidByHand == 0,
      month: _month,
    );
  }

  /// "Bonuses & deductions", …: the tabs this person may open.
  DashTabs<String> _tabs(Translator t, String? branchId) => DashTabs(
    value: widget.tab.name,
    onChange: (v) => context.setPageQuery({'tab': v}),
    onIntent: (v) => switch (payrollTabOf(v, widget.tabs)) {
      PayrollTab.lines => ref.warm(payrollAdjustmentsProvider(branchId)),
      PayrollTab.advances => ref.warm(payrollAdvancesProvider(branchId)),
      PayrollTab.expenses => ref.warm(payrollExpensesProvider(branchId)),
      _ => ref.warm(payrollCurrentProvider),
    },
    items: [
      for (final x in widget.tabs)
        DashTab(
          value: x.name,
          label: t(switch (x) {
            PayrollTab.payslips => 'dawam.payslips',
            PayrollTab.lines => 'dawam.payLines',
            PayrollTab.advances => 'dawam.salaryAdvances',
            PayrollTab.expenses => 'dawam.expenseAdvances',
            PayrollTab.history => 'dawam.history',
          }),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((x) => x.branchId));
    final tabs = _tabs(t, branchId);
    final authz = ref.watch(authzProvider);
    Widget add(String key, VoidCallback onPressed) => DashButton(
      label: t(key),
      icon: 'plus',
      // The dialogs' pickers.
      onIntent: () => ref
        ..warm(setupActiveEmployeesProvider)
        ..warm(branchesProvider),
      onPressed: onPressed,
    );
    final (Widget? primary, Widget list) = switch (widget.tab) {
      PayrollTab.payslips => (null, const SizedBox.shrink()),
      PayrollTab.lines => (
        authz.canAny(const [Cap.hrAdjustmentsCreate, Cap.hrDeductionsCreate])
            ? add('dawam.addPayLine', () => showAdjustmentDialog(context))
            : null,
        PayLinesTab(branchId: branchId),
      ),
      PayrollTab.advances => (
        authz.can(Cap.hrAdvancesDecide)
            ? add('dawam.recordAdvance', () => showRecordAdvanceDialog(context))
            : null,
        AdvancesTab(branchId: branchId),
      ),
      PayrollTab.expenses => (
        authz.can(Cap.hrExpenseAdvancesLog)
            ? add('dawam.logExpense', () => showExpenseAdvanceDialog(context))
            : null,
        ExpensesTab(branchId: branchId),
      ),
      PayrollTab.history => (null, HistoryTab(onOpenMonth: _openMonth)),
    };
    if (widget.tab == PayrollTab.payslips) {
      return _payslips(
        context,
        t,
        tabs,
        canRun: authz.canEverywhere(Cap.hrPayrollRun),
      );
    }
    return DashListPage(
      title: t('dawam.payroll'),
      description: t(
        widget.tab == PayrollTab.expenses
            ? 'dawam.expenseNever'
            : 'dawam.payrollSubtitle',
      ),
      tabs: tabs,
      primary: primary,
      onRefresh: staffRefresh(ref),
      refreshing: anyFetching([
        switch (widget.tab) {
          PayrollTab.lines => ref.watch(payrollAdjustmentsProvider(branchId)),
          PayrollTab.advances => ref.watch(payrollAdvancesProvider(branchId)),
          PayrollTab.expenses => ref.watch(payrollExpensesProvider(branchId)),
          PayrollTab.payslips ||
          PayrollTab.history => ref.watch(payrollCurrentProvider),
        },
      ]),
      child: list,
    );
  }

  /// The run: this month's, or the older one opened.
  Widget _payslips(
    BuildContext context,
    Translator t,
    DashTabs<String> tabs, {
    required bool canRun,
  }) {
    final f = ref.watch(formatProvider);
    final month = _month;
    final s = ref.watch(payrollShownProvider(month));
    // A remembered month that is no longer offered: the current one.
    if (month != null && s.current != null && s.older == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.setPageQuery({'month': null});
      });
    }
    final period = s.period;
    final phase = s.phase;
    loadedBy(s.currentRead);
    final olderRead = s.older == null
        ? null
        : payrollOlderSlipsProvider(olderKey(s.older!));
    // TEAM-ALL-022: a failed background refresh toasts (never a retry).
    listenStaffRefreshFailure(ref, context, payrollCurrentProvider);
    if (olderRead != null) listenStaffRefreshFailure(ref, context, olderRead);
    listenStaffRefreshFailure(ref, context, payrollPeopleProvider);

    final settled = phase != PayPhase.open;
    return DashListPage(
      title: t('dawam.payroll'),
      description: period == null
          ? t('dawam.payrollSubtitle')
          : t(
              'dawam.periodLine',
              args: {
                'from': f.fmtDate(period.startDate),
                'to': f.fmtDate(period.endDate),
              },
            ),
      status: period == null
          ? null
          : DashStatusPill(tone: phaseTone(phase), label: t(phaseKey(phase))),
      onRefresh: staffRefresh(ref),
      refreshing: anyFetching([s.currentRead, s.shownRead]),
      tabs: tabs,
      // One main button: the run's own is approving it.
      primary: canRun && !settled && period != null
          ? DashButton(
              label: t('dawam.approve'),
              icon: 'badge-check',
              tooltip: s.missingCount > 0 ? t('dawamOps.approveBlocked') : null,
              onPressed: s.missingCount > 0 ? null : () => _approve(s),
            )
          : null,
      exportButton: settled
          ? DashExportButton(
              label: t('dawam.payLists'),
              loading: _exporting,
              // A PDF or CSV is one list (`payListsConfig`'s order).
              sheets: [
                DashExportSheet(t('dawam.pay_bank')),
                DashExportSheet(t('dawam.pay_wallet')),
                DashExportSheet(t('dawam.pay_cash')),
              ],
              onExport: (pick) => _exportLists(s, pick),
            )
          : null,
      more: [
        if (settled && period != null) ...[
          DashAct(
            label: t('dawam.csvMonth'),
            icon: 'file-down',
            run: () => savePayrollCsv(context, ref, period),
          ),
          // Paid too: a month that owed nobody anything is Paid at approval.
          if (canRun && s.paidByHand == 0)
            DashAct(
              label: t('dawam.reopen'),
              icon: 'rotate-ccw',
              run: () => showReopenDialog(context, periodId: period.id),
            ),
        ],
      ],
      figures: _Figures(s: s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if (ref.watch(rulesFirstProvider)) const RulesFirstBanner(),
          if (s.older != null)
            _Notice(
              tone: DashTone.neutral,
              title: t(
                'dawam.viewingOlder',
                args: {
                  'month': monthLabel(f, s.older!.startDate, s.older!.endDate),
                },
              ),
              action: DashButton(
                label: t('dawam.backToCurrent'),
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                onPressed: () => _openMonth(null),
              ),
            ),
          for (final u in s.unsettled)
            if (u.periodId != s.older?.id) _unsettledBanner(t, f, u),
          if (period != null)
            PayrollSteps(
              phase: phase,
              blockers: settled ? 0 : s.missingCount,
              paid: s.totals.paid,
              people: s.totals.people,
            ),
          if (!settled && s.missingCount > 0)
            _Notice(
              key: const ValueKey('payroll-salary-missing'),
              tone: DashTone.warning,
              title: t('dawam.salaryMissingTitle', count: s.missingCount),
              body: [
                if (s.missing.isNotEmpty)
                  '${s.missing.map((r) => r.name).join(t('common.listSeparator'))}.',
                t('dawam.salaryMissingHint'),
              ].join(' '),
              action: DashButton(
                label: t('dawamOps.setSalariesPeople'),
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                to: '/people',
                onPressed: () => context.go('/people'),
              ),
            ),
          _PayslipsTable(
            s: s,
            canRun: canRun,
            onOpen: _openSlip,
            onMarkPaid: (r) => _markPaid(s, r),
            onRetry: () => olderRead == null
                ? ref.invalidate(payrollCurrentProvider)
                : ref.invalidate(olderRead),
          ),
        ],
      ),
    );
  }

  /// TEAM-PAY-010: an older month not fully paid.
  Widget _unsettledBanner(Translator t, DashFormat f, Unsettled u) {
    final month = monthLabel(f, u.startsOn, u.endsOn);
    final what = u.status == 'draft'
        ? t('dawam.unsettledDraft')
        : u.paidCount == null
        ? t('dawam.unsettledApprovedNoCount')
        : t(
            'dawam.unsettledApproved',
            args: {'paid': u.paidCount, 'people': u.people},
          );
    final key = (id: u.periodId, draft: u.status == 'draft');
    return _Notice(
      key: ValueKey('payroll-unsettled-${u.periodId}'),
      tone: DashTone.warning,
      title: t('dawam.unsettledTitle', args: {'month': month}),
      body: '$what · ${f.fmtMoney(u.netTotalPiastres)}',
      action: DashButton(
        label: t('dawam.unsettledOpen'),
        variant: DashButtonVariant.outline,
        size: DashButtonSize.compact,
        onIntent: () => ref.warm(payrollOlderSlipsProvider(key)),
        onPressed: () => _openMonth(u.periodId),
      ),
    );
  }
}

/// A status or alert strip (`role="status"` / `role="alert"`): a title, a
/// line under it, an action at the end; wraps on a narrow screen.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.tone,
    required this.title,
    required this.action,
    this.body,
    super.key,
  });

  final DashTone tone;
  final String title;
  final String? body;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final neutral = tone == DashTone.neutral;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(Space.lg),
        decoration: BoxDecoration(
          color: neutral ? c.surfaceAlt : tone.wash(c),
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(
            color: neutral ? c.hairline : tone.solid(c).withValues(alpha: 0.4),
          ),
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.md,
          runSpacing: Space.sm,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                Text(
                  title,
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
                if (body != null)
                  Text(
                    body!,
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
            action,
          ],
        ),
      ),
    );
  }
}

/// TEAM-PAY-012: Net pay · People · Deductions · Advances collected.
class _Figures extends ConsumerWidget {
  const _Figures({required this.s});

  final PayrollShown s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    // A failed load has no totals: a dash, never EGP 0.
    final failed = s.shownRead.failedFirst;
    DashLedgerItem item(
      String key,
      int n,
      String icon, {
      DashStatFormat format = DashStatFormat.money,
      String? hint,
    }) => DashLedgerItem(
      key: key,
      label: t(key),
      value: failed ? null : n,
      valueText: failed ? '—' : null,
      format: format,
      icon: icon,
      loading: s.loading,
      hint: hint,
    );
    return DashFigures(
      items: [
        item('dawam.totalNet', s.totals.net, 'circle-dollar-sign'),
        item(
          'dawam.people',
          s.totals.people,
          'users-round',
          format: DashStatFormat.number,
          hint: s.phase == PayPhase.open
              ? null
              : t(
                  'dawam.paidCount',
                  args: {'paid': s.totals.paid, 'people': s.totals.people},
                ),
        ),
        item('dawam.deductions', s.totals.deductions, 'receipt-text'),
        item('dawam.advancesCollected', s.totals.advances, 'hand-coins'),
      ],
    );
  }
}

/// TEAM-PAY-020 … -023: the payslips, unpaid first.
class _PayslipsTable extends ConsumerWidget {
  const _PayslipsTable({
    required this.s,
    required this.canRun,
    required this.onOpen,
    required this.onMarkPaid,
    required this.onRetry,
  });

  final PayrollShown s;
  final bool canRun;
  final ValueChanged<SlipRow> onOpen;
  final ValueChanged<SlipRow> onMarkPaid;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final read = s.shownRead;
    if (read.failedFirst) {
      return DashErrorState(
        title: t('dawam.payrollLoadError'),
        message: dawamErrorMessage(read.error, t, f),
        retryLabel: t('common.retry'),
        retrying: read.isLoading,
        onRetry: onRetry,
      );
    }
    String money(int v) => f.fmtMoney(v);
    DashColumn<SlipRow> num(String id, String key, int Function(SlipRow) v) =>
        DashColumn<SlipRow>(
          id: id,
          label: t(key),
          numeric: true,
          hideable: false,
          text: (r) => money(v(r)),
        );
    return DashDataTable<SlipRow>(
      rows: s.rows,
      rowKey: (r) => r.employeeId,
      loading: s.loading,
      onRowTap: onOpen,
      empty: DashEmptyState(
        icon: 'banknote',
        title: t('dawam.noPayslips'),
        description: t('dawam.noPayslipsHint'),
      ),
      columns: [
        DashColumn<SlipRow>(
          id: 'name',
          label: t('staff.name'),
          phone: DashPhoneRole.title,
          text: (r) => r.name,
          cell: (context, r) => MadarClippedText(
            r.name,
            style: DashType.bodyStrong.copyWith(color: c.textPrimary),
            textDirection: dashTextDirectionOf(r.name),
            textAlign: startEdge(context),
          ),
        ),
        DashColumn<SlipRow>(
          id: 'base',
          label: t('dawam.salary'),
          numeric: true,
          hideable: false,
          text: (r) => r.salaryMissing
              ? t('dawam.notSet')
              : money(payslipLines(r, f).first.amount),
          figure: (r) =>
              r.salaryMissing ? '' : money(payslipLines(r, f).first.amount),
          cell: (context, r) => r.salaryMissing
              ? Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: DashStatusPill(
                    label: t('dawam.notSet'),
                    tone: DashTone.warning,
                    small: true,
                  ),
                )
              : Text(
                  money(payslipLines(r, f).first.amount),
                  style: DashType.mono.copyWith(color: c.textPrimary),
                ),
        ),
        num('ot', 'dawam.overtime', (r) => r.overtimePiastres),
        num('bonuses', 'dawam.bonuses', (r) => r.bonusesPiastres),
        num('deductions', 'dawam.deductions', (r) => -r.deductionsPiastres),
        num('advance', 'dawam.advance', (r) => -r.advancePiastres),
        DashColumn<SlipRow>(
          id: 'net',
          label: t('dawam.net'),
          numeric: true,
          hideable: false,
          minWidth: 160,
          text: (r) => money(r.netPiastres),
          figure: (r) => money(r.netPiastres),
          cell: (context, r) => Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.sm,
            children: [
              Text(
                money(r.netPiastres),
                style: DashType.mono.copyWith(
                  color: c.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (r.carryOutPiastres > 0)
                DashBadge(
                  t(
                    'dawam.carries',
                    args: {'amount': money(r.carryOutPiastres)},
                  ),
                  outline: true,
                ),
            ],
          ),
        ),
        DashColumn<SlipRow>(
          id: 'paid',
          label: t('dawam.paid'),
          hideable: false,
          text: (r) => r.paidMethod != null
              ? t('dawam.pay_${r.paidMethod}', defaultValue: r.paidMethod)
              : s.phase == PayPhase.open
              ? t('dawam.estimate')
              : '—',
          cell: (context, r) {
            if (r.paidMethod != null) {
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashStatusPill(
                  tone: DashTone.success,
                  small: true,
                  label: t(
                    'dawam.pay_${r.paidMethod}',
                    defaultValue: r.paidMethod,
                  ),
                ),
              );
            }
            if (s.phase == PayPhase.approved && canRun) {
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: DashButton(
                  label: t('dawam.markPaid'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => onMarkPaid(r),
                ),
              );
            }
            return Text(
              s.phase == PayPhase.open ? t('dawam.estimate') : '—',
              style: DashType.small.copyWith(color: c.textSecondary),
            );
          },
        ),
      ],
    );
  }
}
