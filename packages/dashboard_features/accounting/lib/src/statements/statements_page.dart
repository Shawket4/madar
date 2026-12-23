/// `/accounting/statements` (web `statements-page.tsx`): the trial balance,
/// profit and loss, the balance sheet and VAT as tabs, for the top bar's
/// branch and period. The server works every figure out; the page lays them
/// out, says how far the books are posted, and exports. The tab, the
/// comparison and the by-branch split are in the address.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BalanceSheet, ProfitLoss, TrialBalance, VatSummary;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/accounting_data.dart';
import '../shared/accounting_export.dart';
import '../shared/accounting_exports.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';
import '../shared/page_parts.dart';
import '../shared/statement_words.dart';

const Map<String, String> statementTabs = {
  'trial': 'Trial balance',
  'pl': 'Profit and loss',
  'bs': 'Balance sheet',
  'vat': 'VAT',
};

class StatementsPage extends ConsumerWidget {
  const StatementsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('accounting.statements.title', 'Financial statements'),
      view: (context, ref, orgId, settings) {
        final asked = context.pageParam('tab');
        final tab = statementTabs.containsKey(asked) ? asked! : 'trial';
        final days = ref.watch(scopeDaysProvider);
        final branchId = ref.watch(
          currentScopeProvider.select((s) => s.branchId),
        );
        final period = (
          orgId: orgId,
          from: days.from,
          to: days.to,
          branchId: branchId,
        );

        AccountingView view<T>({
          required FutureProvider<T> provider,
          required ExcelConfig Function(
            Translator t,
            DashFormat f,
            T report,
            String? logoUrl,
          )
          file,
          required String? Function(T report) through,
          required Widget Function(T report) table,
          List<Widget> filters = const [],
        }) {
          final read = ref.watch(provider);
          final report = read.value;
          return AccountingView(
            description: t.a(
              'accounting.statements.subtitle',
              'The books as they stand, for the branch and period in the top bar.',
            ),
            tabs: DashTabs<String>(
              value: tab,
              onChange: (v) =>
                  context.setPageParams({'tab': v == 'trial' ? null : v}),
              items: [
                for (final MapEntry(key: k, value: en) in statementTabs.entries)
                  DashTab(
                    value: k,
                    label: t.a('accounting.statements.tabs.$k', en),
                  ),
              ],
            ),
            exportButton: DashExportButton(
              key: const ValueKey('statement-export'),
              enabled: report != null,
              onExport: (_) => accountingExportRead(
                context,
                ref,
                (t, f, logoUrl) async => file(t, f, report as T, logoUrl),
              ),
            ),
            filters: filters,
            child: ReadOf<T>(
              read: read,
              retry: () => ref.invalidate(provider),
              builder: (r) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [
                  StatementNote(
                    allBranches: branchId == null,
                    through: through(r),
                    asOf: tab == 'bs' ? days.asOf : null,
                  ),
                  table(r),
                ],
              ),
            ),
          );
        }

        switch (tab) {
          case 'pl':
            final compare = context.pageParam('compare') != null;
            final from = context.pageParam('cfrom') ?? yearBefore(days.from);
            final to = context.pageParam('cto') ?? yearBefore(days.to);
            // By branch splits a consolidated report: with one branch picked
            // it has nothing to split.
            final split =
                context.pageParam('byBranch') != null && branchId == null;
            return view<ProfitLoss>(
              provider: profitLossProvider((
                orgId: orgId,
                from: days.from,
                to: days.to,
                branchId: branchId,
                compareFrom: compare ? from : null,
                compareTo: compare ? to : null,
                byBranch: split,
              )),
              file: (t, f, r, logo) => profitLossExcel(t, f, r, logoUrl: logo),
              through: (r) => r.postedThrough,
              table: (r) => ProfitLossTable(report: r),
              filters: [
                DashCheckChip(
                  key: const ValueKey('pl-compare'),
                  label: t.a('accounting.pl.compare', 'Compare with'),
                  value: compare,
                  onChanged: (v) =>
                      context.setPageParams({'compare': v ? 'true' : null}),
                ),
                if (compare)
                  for (final (key, value, k, en) in [
                    (
                      'cfrom',
                      from,
                      'accounting.pl.compareFrom',
                      'Comparison from',
                    ),
                    ('cto', to, 'accounting.pl.compareTo', 'Comparison to'),
                  ])
                    SizedBox(
                      width: Space.xxl * 5,
                      child: DashDateField(
                        key: ValueKey('pl-$key'),
                        value: parseYmd(value),
                        semanticLabel: t.a(k, en),
                        onChanged: (d) => context.setPageParams({key: ymd(d)}),
                      ),
                    ),
                if (branchId == null)
                  DashCheckChip(
                    key: const ValueKey('pl-by-branch'),
                    label: t.a('accounting.pl.byBranch', 'By branch'),
                    value: split,
                    onChanged: (v) =>
                        context.setPageParams({'byBranch': v ? 'true' : null}),
                  ),
              ],
            );
          case 'bs':
            return view<BalanceSheet>(
              provider: balanceSheetProvider((
                orgId: orgId,
                asOf: days.asOf,
                branchId: branchId,
              )),
              file: (t, f, r, logo) =>
                  balanceSheetExcel(t, f, r, logoUrl: logo),
              through: (r) => r.postedThrough,
              table: (r) => BalanceSheetTable(report: r),
            );
          case 'vat':
            return view<VatSummary>(
              provider: vatSummaryProvider(period),
              file: (t, f, r, logo) => vatExcel(t, f, r, logoUrl: logo),
              through: (_) => settings.postedThrough,
              table: (r) => VatTable(report: r),
            );
          default:
            return view<TrialBalance>(
              provider: trialBalanceProvider(period),
              file: (t, f, r, logo) =>
                  trialBalanceExcel(t, f, r, logoUrl: logo),
              through: (r) => r.postedThrough,
              table: (r) => TrialBalanceTable(report: r),
            );
        }
      },
    );
  }
}

/// "As of ..." on the balance sheet, "Consolidated" when no branch is picked
/// in the top bar, then "Books posted through ...".
class StatementNote extends ConsumerWidget {
  const StatementNote({
    required this.allBranches,
    required this.through,
    this.asOf,
    super.key,
  });

  final bool allBranches;
  final String? through;
  final String? asOf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final posted = postedThrough(t, f, through);
    return Wrap(
      spacing: Space.lg,
      runSpacing: Space.xs,
      children: [
        for (final (key, line) in [
          if (asOf != null)
            (
              'statement-as-of',
              '${t.a('accounting.bs.asOfLabel', 'As of')} ${f.fmtDate(asOf)}',
            ),
          if (allBranches)
            (
              'statement-consolidated',
              '${t.a('accounting.common.consolidated', 'Consolidated')} · '
                  '${t.a('accounting.common.allBranches', 'All branches')}',
            ),
          if (posted != null) ('posted-through', posted),
        ])
          Text(
            key: ValueKey(key),
            line,
            style: DashType.small.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
      ],
    );
  }
}

/// A quiet "Balanced", or the one thing worth a second look: the figures
/// disagree. One branch alone rarely balances (stock it sent to another
/// branch has its other side there), so that is explained, never called a
/// fault.
class BalancedCheck extends ConsumerWidget {
  const BalancedCheck({
    required this.balanced,
    required this.oneBranch,
    super.key,
  });

  final bool balanced;
  final bool oneBranch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final (icon, color, words) = balanced
        ? (
            'check',
            c.textSecondary,
            t.a('accounting.statements.balanced', 'Balanced'),
          )
        : oneBranch
        ? (
            null,
            c.textSecondary,
            t.a(
              'accounting.statements.oneBranchOpen',
              "One branch on its own doesn't have to balance: stock moved to or from another branch has its other side there. Pick All branches to see the books balance.",
            ),
          )
        : (
            'triangle-alert',
            c.danger,
            t.a(
              'accounting.statements.notBalanced',
              'The figures do not balance. Tell Madar support.',
            ),
          );
    return Row(
      spacing: Space.xs,
      children: [
        if (icon != null) DashIcon(icon, size: Space.lg, color: color),
        Flexible(
          child: Text(words, style: DashType.small.copyWith(color: color)),
        ),
      ],
    );
  }
}

Widget _noMovement(Translator t) => DashEmptyState(
  icon: 'landmark',
  title: t.a('accounting.statements.noMovement', 'No entries in this period.'),
);

DashSheetColumn _accountColumn(Translator t) => DashSheetColumn(
  t.a('accounting.common.account', 'Account'),
  minWidth: Space.xxl * 6,
);

DashSheetColumn _figures(String label) =>
    DashSheetColumn(label, figures: true, minWidth: Space.xxl * 3 + Space.lg);

/// Opening, period and closing, each as debit and credit, by account type;
/// the server's totals under them.
class TrialBalanceTable extends ConsumerWidget {
  const TrialBalanceTable({required this.report, super.key});

  final TrialBalance report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    if (report.rows.isEmpty) return _noMovement(t);
    final s = report.totals;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSheetTable(
          key: const ValueKey('tb-table'),
          columns: [
            _accountColumn(t),
            for (final h in trialBalanceHeads(t)) _figures(h),
          ],
          rows: [
            for (final g in trialBalanceGroups(report)) ...[
              DashSheetRow.group(
                t.a('accounting.accountTypes.${g.type}', g.type),
              ),
              for (final r in g.rows)
                DashSheetRow([
                  '${r.code} ${r.name}',
                  side(f, r.openingDebit),
                  side(f, r.openingCredit),
                  side(f, r.periodDebit),
                  side(f, r.periodCredit),
                  side(f, r.closingDebit),
                  side(f, r.closingCredit),
                ], indent: true),
            ],
            DashSheetRow.total([
              t.a('accounting.common.total', 'Total'),
              f.fmtMoney(s.openingDebit),
              f.fmtMoney(s.openingCredit),
              f.fmtMoney(s.periodDebit),
              f.fmtMoney(s.periodCredit),
              f.fmtMoney(s.closingDebit),
              f.fmtMoney(s.closingCredit),
            ]),
          ],
        ),
        BalancedCheck(
          key: const ValueKey('tb-balanced'),
          balanced: totalsBalance(report),
          oneBranch: report.branchId != null,
        ),
      ],
    );
  }
}

/// The server's sections and running figures in the order a profit and loss
/// reads. Nothing is added up here: a loss is shown as sent.
class ProfitLossTable extends ConsumerWidget {
  const ProfitLossTable({required this.report, super.key});

  final ProfitLoss report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final compare = report.compareFrom != null;
    final branches = report.branches ?? const [];
    String money(int? n) => n == null ? '' : f.fmtMoney(n);

    List<Object?> total(String label, int amount, int? was) => [
      label,
      f.fmtMoney(amount),
      if (compare) money(was),
      for (final _ in branches) null,
    ];

    final rows = <DashSheetRow>[];
    for (final key in plOrder) {
      final figure = plTotal(report, key);
      if (figure != null) {
        rows.add(
          DashSheetRow.total(
            total(plTotalWords(t, key), figure.amount, figure.compare),
          ),
        );
        continue;
      }
      final s = plSection(report, key);
      if (s == null) continue;
      final label = plSectionWords(t, key);
      rows
        ..add(DashSheetRow.group(label))
        ..addAll([
          for (final r in s.rows)
            DashSheetRow([
              '${r.code} ${r.name}',
              f.fmtMoney(r.amount),
              if (compare) money(r.compareAmount),
              for (final b in branches)
                money(
                  r.byBranch
                      ?.where((x) => x.branchId == b.branchId)
                      .firstOrNull
                      ?.amount,
                ),
            ], indent: true),
        ])
        ..add(
          DashSheetRow.total(total(totalOf(t, label), s.total, s.compareTotal)),
        );
    }
    return DashSheetTable(
      key: const ValueKey('pl-table'),
      columns: [
        _accountColumn(t),
        _figures(t.a('accounting.statements.amount', 'Amount')),
        if (compare)
          _figures(t.a('accounting.statements.compare', 'Comparison')),
        for (final b in branches) _figures(b.branchName),
      ],
      rows: rows,
    );
  }
}

/// Assets, liabilities and equity, with both earnings lines in equity.
class BalanceSheetTable extends ConsumerWidget {
  const BalanceSheetTable({required this.report, super.key});

  final BalanceSheet report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    DashSheetRow line(String name, int amount, {String? code}) => DashSheetRow([
      code == null ? name : '$code $name',
      f.fmtMoney(amount),
    ], indent: true);
    DashSheetRow total(String key, String en, int amount) =>
        DashSheetRow.total([t.a('accounting.bs.$key', en), f.fmtMoney(amount)]);
    DashSheetRow group(String key, String en) =>
        DashSheetRow.group(t.a('accounting.bs.$key', en));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSheetTable(
          key: const ValueKey('bs-table'),
          columns: [
            _accountColumn(t),
            _figures(t.a('accounting.statements.amount', 'Amount')),
          ],
          rows: [
            group('assets', 'Assets'),
            for (final x in r.assets) line(x.name, x.amount, code: x.code),
            total('totalAssets', 'Total assets', r.totalAssets),
            group('liabilities', 'Liabilities'),
            for (final x in r.liabilities) line(x.name, x.amount, code: x.code),
            total('totalLiabilities', 'Total liabilities', r.totalLiabilities),
            group('equity', 'Equity'),
            for (final x in equityAccounts(r))
              line(x.name, x.amount, code: x.code),
            line(currentEarningsWords(t), r.currentYearEarnings),
            line(priorEarningsWords(t), r.priorYearsEarnings),
            total('totalEquity', 'Total equity', r.totalEquity),
            total(
              'totalLiabilitiesAndEquity',
              'Total liabilities and equity',
              r.totalLiabilitiesAndEquity,
            ),
          ],
        ),
        BalancedCheck(
          key: const ValueKey('bs-balanced'),
          balanced: r.balanced,
          oneBranch: r.branchId != null,
        ),
      ],
    );
  }
}

/// One row a month: VAT charged on sales, VAT paid on purchases, and what is
/// due. The server's totals close it.
class VatTable extends ConsumerWidget {
  const VatTable({required this.report, super.key});

  final VatSummary report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    if (r.months.isEmpty) return _noMovement(t);
    return DashSheetTable(
      key: const ValueKey('vat-table'),
      columns: [
        DashSheetColumn(t.a('accounting.vat.month', 'Month')),
        _figures(t.a('accounting.vat.output', 'VAT output')),
        _figures(t.a('accounting.vat.input', 'VAT input')),
        _figures(t.a('accounting.vat.netDue', 'Net due')),
      ],
      rows: [
        for (final m in r.months)
          DashSheetRow([
            f.fmtPeriod('${m.month}-01', PeriodGranularity.monthly),
            f.fmtMoney(m.outputVat),
            f.fmtMoney(m.inputVat),
            f.fmtMoney(m.netDue),
          ]),
        DashSheetRow.total([
          t.a('accounting.common.total', 'Total'),
          f.fmtMoney(r.outputVat),
          f.fmtMoney(r.inputVat),
          f.fmtMoney(r.netDue),
        ]),
      ],
    );
  }
}
