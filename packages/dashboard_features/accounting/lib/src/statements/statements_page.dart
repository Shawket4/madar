/// `/accounting/statements`: the financial statements on one page, as tabs:
/// the trial balance, profit and loss (with a comparison period and a split
/// by branch), the balance sheet and VAT by month. Each says how far the
/// books are posted.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BalanceSheet,
        BsRow,
        PlBranchAmount,
        PlSection,
        ProfitLoss,
        TrialBalance,
        VatSummary;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/accounting_data.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';

const List<String> statementTabs = ['tb', 'pl', 'bs', 'vat'];

final statementTabProvider = cellProvider<String>('tb');
final statementFromProvider = cellProvider<String?>(null);
final statementToProvider = cellProvider<String?>(null);
final statementAsOfProvider = cellProvider<String?>(null);
final statementBranchProvider = cellProvider<String?>(null);
final statementCompareProvider = cellProvider<bool>(false);
final statementByBranchProvider = cellProvider<bool>(false);

class StatementsPage extends ConsumerWidget {
  const StatementsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('nav.accStatements', 'Financial statements'),
      view: (context, ref, orgId, settings) {
        final tab = ref.watch(statementTabProvider);
        return (
          tabs: DashPageTabs<String>(
            tabs: [
              for (final s in statementTabs)
                DashTab<String>(
                  value: s,
                  label: t.a('accounting.statements.tabs.$s', switch (s) {
                    'tb' => 'Trial balance',
                    'pl' => 'Profit and loss',
                    'bs' => 'Balance sheet',
                    _ => 'VAT',
                  }),
                ),
            ],
            value: tab,
            onChanged: (v) => ref.read(statementTabProvider.notifier).set(v),
          ),
          actions: const <Widget>[],
          body: StatementBody(
            orgId: orgId,
            tab: tab,
            fallbackThrough: settings.postedThrough,
          ),
        );
      },
    );
  }
}

/// The filters of a tab, then its statement.
class StatementBody extends ConsumerWidget {
  const StatementBody({
    required this.orgId,
    required this.tab,
    required this.fallbackThrough,
    super.key,
  });

  final String orgId;
  final String tab;
  final String? fallbackThrough;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final today = context.dashFormats.today();
    final from = ref.watch(statementFromProvider) ?? monthStart(today);
    final to = ref.watch(statementToProvider) ?? ymd(today);
    final asOf = ref.watch(statementAsOfProvider) ?? ymd(today);
    final branchId = ref.watch(statementBranchProvider);
    final compare = ref.watch(statementCompareProvider);
    final byBranch = ref.watch(statementByBranchProvider);
    final branches = ref.watch(activeBranchesProvider) ?? const [];

    final filters = Wrap(
      spacing: Space.md,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        if (tab == 'bs')
          SizedBox(
            width: 200,
            child: DashFormField<DateTime>(
              label: t.a('accounting.statements.asOf', 'As of'),
              value: parseYmd(asOf),
              builder: (context, invalid) => DashDateField(
                key: const ValueKey('statement-as-of'),
                value: parseYmd(asOf),
                semanticLabel: t.a('accounting.statements.asOf', 'As of'),
                onChanged: (d) =>
                    ref.read(statementAsOfProvider.notifier).set(ymd(d)),
              ),
            ),
          )
        else
          DashDateRangeField(
            key: const ValueKey('statement-range'),
            from: parseYmd(from),
            to: parseYmd(to),
            fromLabel: t.a('common.from', 'From'),
            toLabel: t.a('common.to', 'To'),
            onChanged: (a, b) {
              if (a != null) {
                ref.read(statementFromProvider.notifier).set(ymd(a));
              }
              if (b != null) {
                ref.read(statementToProvider.notifier).set(ymd(b));
              }
            },
          ),
        if (branches.length > 1)
          SizedBox(
            width: 220,
            child: DashSelectField<String?>(
              key: const ValueKey('statement-branch'),
              label: t.a('accounting.common.branch', 'Branch'),
              options: [
                DashOption<String?>(
                  value: null,
                  label: t.a('accounting.common.consolidated', 'Consolidated'),
                ),
                for (final b in branches)
                  DashOption<String?>(value: b.id, label: b.name),
              ],
              value: branchId,
              onChanged: (v) =>
                  ref.read(statementBranchProvider.notifier).set(v),
            ),
          ),
        if (tab == 'pl') ...[
          DashCheckChip(
            key: const ValueKey('pl-compare'),
            label: t.a(
              'accounting.statements.compare',
              'Compare with the previous period',
            ),
            value: compare,
            onChanged: (v) =>
                ref.read(statementCompareProvider.notifier).set(v),
          ),
          if (branchId == null && branches.length > 1)
            DashCheckChip(
              key: const ValueKey('pl-by-branch'),
              label: t.a('accounting.statements.byBranch', 'By branch'),
              value: byBranch,
              onChanged: (v) =>
                  ref.read(statementByBranchProvider.notifier).set(v),
            ),
        ],
      ],
    );

    Widget statement;
    switch (tab) {
      case 'pl':
        final prev = previousPeriod(from, to);
        statement = _Read<ProfitLoss>(
          read: ref.watch(
            profitLossProvider((
              orgId: orgId,
              from: from,
              to: to,
              branchId: branchId,
              compareFrom: compare ? prev.from : null,
              compareTo: compare ? prev.to : null,
              byBranch: byBranch && branchId == null,
            )),
          ),
          retry: () => ref.invalidate(profitLossProvider),
          builder: (r) => _Statement(
            through: r.postedThrough ?? fallbackThrough,
            child: ProfitLossTable(report: r),
          ),
        );
      case 'bs':
        statement = _Read<BalanceSheet>(
          read: ref.watch(
            balanceSheetProvider((
              orgId: orgId,
              asOf: asOf,
              branchId: branchId,
            )),
          ),
          retry: () => ref.invalidate(balanceSheetProvider),
          builder: (r) => _Statement(
            through: r.postedThrough ?? fallbackThrough,
            child: BalanceSheetTable(report: r),
          ),
        );
      case 'vat':
        statement = _Read<VatSummary>(
          read: ref.watch(
            vatSummaryProvider((
              orgId: orgId,
              from: from,
              to: to,
              branchId: branchId,
            )),
          ),
          retry: () => ref.invalidate(vatSummaryProvider),
          builder: (r) => _Statement(
            through: fallbackThrough,
            child: VatTable(report: r),
          ),
        );
      default:
        statement = _Read<TrialBalance>(
          read: ref.watch(
            trialBalanceProvider((
              orgId: orgId,
              from: from,
              to: to,
              branchId: branchId,
            )),
          ),
          retry: () => ref.invalidate(trialBalanceProvider),
          builder: (r) => _Statement(
            through: r.postedThrough ?? fallbackThrough,
            child: TrialBalanceTable(report: r),
          ),
        );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [filters, statement],
    );
  }
}

/// A read as a statement shows it: skeleton, failure with Retry, or the
/// statement.
class _Read<T> extends ConsumerWidget {
  const _Read({required this.read, required this.retry, required this.builder});

  final AsyncValue<T> read;
  final VoidCallback retry;
  final Widget Function(T report) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = read.value;
    if (v != null) return builder(v);
    if (read.hasError && !read.isLoading) {
      return DashErrorState(
        message: errorMessage(read.error, ref.watch(tProvider)),
        onRetry: retry,
      );
    }
    return const DashSkeleton(height: Space.xxl * 6);
  }
}

class _Statement extends StatelessWidget {
  const _Statement({required this.through, required this.child});

  final String? through;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [PostedThroughLine(through), child],
  );
}

FigCell _money(DashFormat f, int v, {bool dashZero = false}) => FigCell(
  dashZero && v == 0 ? '—' : f.fmtMoney(v),
  negative: v < 0,
  muted: dashZero && v == 0,
);

// ── Trial balance ──────────────────────────────────────────────────────────

class TrialBalanceTable extends ConsumerWidget {
  const TrialBalanceTable({required this.report, super.key});

  final TrialBalance report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final tot = report.totals;
    final balanced =
        tot.periodDebit == tot.periodCredit &&
        tot.closingDebit == tot.closingCredit &&
        tot.openingDebit == tot.openingCredit;
    String h(String k, String en) => t.a(k, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        FigureTable(
          minWidth: 880,
          headers: [
            h('accounting.common.account', 'Account'),
            '${h('accounting.common.opening', 'Opening balance')} · ${h('accounting.common.debit', 'Debit')}',
            '${h('accounting.common.opening', 'Opening balance')} · ${h('accounting.common.credit', 'Credit')}',
            '${h('accounting.statements.period', 'Period')} · ${h('accounting.common.debit', 'Debit')}',
            '${h('accounting.statements.period', 'Period')} · ${h('accounting.common.credit', 'Credit')}',
            '${h('accounting.common.closing', 'Closing balance')} · ${h('accounting.common.debit', 'Debit')}',
            '${h('accounting.common.closing', 'Closing balance')} · ${h('accounting.common.credit', 'Credit')}',
          ],
          rows: [
            for (final r in report.rows)
              FigRow([
                FigCell('${r.code} · ${r.name}'),
                _money(f, r.openingDebit, dashZero: true),
                _money(f, r.openingCredit, dashZero: true),
                _money(f, r.periodDebit, dashZero: true),
                _money(f, r.periodCredit, dashZero: true),
                _money(f, r.closingDebit, dashZero: true),
                _money(f, r.closingCredit, dashZero: true),
              ], rowKey: ValueKey('tb-row-${r.code}')),
            FigRow(
              [
                FigCell(h('accounting.common.total', 'Total')),
                _money(f, tot.openingDebit),
                _money(f, tot.openingCredit),
                _money(f, tot.periodDebit),
                _money(f, tot.periodCredit),
                _money(f, tot.closingDebit),
                _money(f, tot.closingCredit),
              ],
              style: FigStyle.total,
              rowKey: const ValueKey('tb-totals'),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: balanced
              ? StatusPill(
                  key: const ValueKey('tb-balanced'),
                  h('accounting.statements.tbBalanced', 'Debits equal credits'),
                  DashTone.success,
                )
              : StatusPill(
                  key: const ValueKey('tb-unbalanced'),
                  h(
                    'accounting.statements.tbUnbalanced',
                    'Debits and credits differ',
                  ),
                  DashTone.danger,
                ),
        ),
      ],
    );
  }
}

// ── Profit and loss ────────────────────────────────────────────────────────

/// The order the sections read in, with where the profit lines fall.
const List<String> plOrder = [
  'revenue',
  'cost_of_sales',
  'operating_expenses',
  'other_income',
  'other_expenses',
];

String plSectionWords(Translator t, String key) =>
    t.a('accounting.statements.pl.$key', switch (key) {
      'revenue' => 'Revenue',
      'cost_of_sales' => 'Cost of sales',
      'operating_expenses' => 'Operating expenses',
      'other_income' => 'Other income',
      _ => 'Other expenses',
    });

class ProfitLossTable extends ConsumerWidget {
  const ProfitLossTable({required this.report, super.key});

  final ProfitLoss report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    final comparing = r.compareFrom != null;
    final branches = r.branches ?? const [];
    final splitting = branches.isNotEmpty;

    List<FigCell> figures(
      int amount,
      int? compareAmount, {
      Map<String, int>? perBranch,
    }) => [
      _money(f, amount),
      if (comparing) ...[
        compareAmount == null
            ? const FigCell('—', muted: true)
            : _money(f, compareAmount),
        compareAmount == null
            ? const FigCell('—', muted: true)
            : _money(f, amount - compareAmount),
      ],
      if (splitting)
        for (final b in branches)
          perBranch == null
              ? const FigCell('—', muted: true)
              : _money(f, perBranch[b.branchId] ?? 0),
    ];

    PlSection? find(String key) {
      for (final s in r.sections) {
        if (s.key.value == key) return s;
      }
      return null;
    }

    Map<String, int> branchTotals(PlSection s) {
      final m = <String, int>{};
      for (final row in s.rows) {
        for (final b in row.byBranch ?? const <PlBranchAmount>[]) {
          m[b.branchId] = (m[b.branchId] ?? 0) + b.amount;
        }
      }
      return m;
    }

    final sectionTotals = <String, Map<String, int>>{
      for (final s in r.sections) s.key.value: branchTotals(s),
    };
    // ACC-Q: per-branch profit lines are worked out here from the section
    // totals (income positive, costs positive); the server sends them
    // only for the whole business.
    Map<String, int> combine(List<(String, int)> parts) {
      final m = <String, int>{};
      for (final b in branches) {
        var v = 0;
        for (final (k, sign) in parts) {
          v += sign * (sectionTotals[k]?[b.branchId] ?? 0);
        }
        m[b.branchId] = v;
      }
      return m;
    }

    FigRow profit(
      String key,
      String english,
      int amount,
      int? compareAmount,
      Map<String, int> per,
    ) => FigRow(
      [
        FigCell(t.a('accounting.statements.pl.$key', english)),
        ...figures(amount, compareAmount, perBranch: per),
      ],
      style: FigStyle.total,
      rowKey: ValueKey('pl-$key'),
    );

    List<FigRow> section(String key) {
      final s = find(key);
      if (s == null) return const [];
      return [
        FigRow([FigCell(plSectionWords(t, key))], style: FigStyle.heading),
        for (final row in s.rows)
          FigRow([
            FigCell(row.name),
            ...figures(
              row.amount,
              row.compareAmount,
              perBranch: {
                for (final b in row.byBranch ?? const <PlBranchAmount>[])
                  b.branchId: b.amount,
              },
            ),
          ], indent: true),
        FigRow([
          FigCell(
            '${t.a('accounting.common.total', 'Total')} · ${plSectionWords(t, key)}',
          ),
          ...figures(s.total, s.compareTotal, perBranch: sectionTotals[key]),
        ], style: FigStyle.subtotal),
      ];
    }

    final headers = [
      t.a('accounting.common.account', 'Account'),
      t.a('accounting.statements.thisPeriod', 'This period'),
      if (comparing) ...[
        t.a('accounting.statements.previousPeriod', 'Previous period'),
        t.a('accounting.statements.change', 'Change'),
      ],
      if (splitting)
        for (final b in branches) b.branchName,
    ];

    final gross = combine([('revenue', 1), ('cost_of_sales', -1)]);
    final operating = combine([
      ('revenue', 1),
      ('cost_of_sales', -1),
      ('operating_expenses', -1),
    ]);
    final net = combine([
      ('revenue', 1),
      ('cost_of_sales', -1),
      ('operating_expenses', -1),
      ('other_income', 1),
      ('other_expenses', -1),
    ]);

    return FigureTable(
      minWidth:
          560 +
          (comparing ? 240 : 0) +
          (splitting ? 140.0 * branches.length : 0),
      headers: headers,
      rows: [
        ...section('revenue'),
        profit(
          'netSales',
          'Net sales',
          r.netSales,
          r.compareNetSales,
          sectionTotals['revenue'] ?? const {},
        ),
        ...section('cost_of_sales'),
        profit(
          'grossProfit',
          'Gross profit',
          r.grossProfit,
          r.compareGrossProfit,
          gross,
        ),
        ...section('operating_expenses'),
        profit(
          'operatingProfit',
          'Operating profit',
          r.operatingProfit,
          r.compareOperatingProfit,
          operating,
        ),
        ...section('other_income'),
        ...section('other_expenses'),
        profit('netProfit', 'Net profit', r.netProfit, r.compareNetProfit, net),
      ],
    );
  }
}

// ── Balance sheet ──────────────────────────────────────────────────────────

class BalanceSheetTable extends ConsumerWidget {
  const BalanceSheetTable({required this.report, super.key});

  final BalanceSheet report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    FigRow row(BsRow x) => FigRow([
      FigCell(x.code == null ? x.name : '${x.code} · ${x.name}'),
      _money(f, x.amount),
    ], indent: true);
    FigRow head(String k, String en) =>
        FigRow([FigCell(t.a(k, en))], style: FigStyle.heading);
    FigRow total(String k, String en, int v, Key key) => FigRow(
      [FigCell(t.a(k, en)), _money(f, v)],
      style: FigStyle.total,
      rowKey: key,
    );
    // The server lists the two earnings lines inside `equity` without an
    // account; they are shown once, from their own figures, in our words.
    final equity = [
      for (final x in r.equity)
        if (x.accountId != null) x,
    ];
    final balanced = r.balanced && r.totalAssets == r.totalLiabilitiesAndEquity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        FigureTable(
          minWidth: 420,
          headers: [
            t.a('accounting.common.account', 'Account'),
            f.fmtDate(r.asOf),
          ],
          rows: [
            head('accounting.statements.bs.assets', 'Assets'),
            for (final x in r.assets) row(x),
            total(
              'accounting.statements.bs.totalAssets',
              'Total assets',
              r.totalAssets,
              const ValueKey('bs-total-assets'),
            ),
            head('accounting.statements.bs.liabilities', 'Liabilities'),
            for (final x in r.liabilities) row(x),
            total(
              'accounting.statements.bs.totalLiabilities',
              'Total liabilities',
              r.totalLiabilities,
              const ValueKey('bs-total-liabilities'),
            ),
            head('accounting.statements.bs.equity', 'Equity'),
            for (final x in equity) row(x),
            FigRow(
              [
                FigCell(
                  t.a(
                    'accounting.statements.bs.currentYearEarnings',
                    'Current year earnings',
                  ),
                ),
                _money(f, r.currentYearEarnings),
              ],
              indent: true,
              rowKey: const ValueKey('bs-current-earnings'),
            ),
            FigRow(
              [
                FigCell(
                  t.a(
                    'accounting.statements.bs.priorYearsEarnings',
                    'Prior years earnings',
                  ),
                ),
                _money(f, r.priorYearsEarnings),
              ],
              indent: true,
              rowKey: const ValueKey('bs-prior-earnings'),
            ),
            total(
              'accounting.statements.bs.totalEquity',
              'Total equity',
              r.totalEquity,
              const ValueKey('bs-total-equity'),
            ),
            total(
              'accounting.statements.bs.totalLiabilitiesEquity',
              'Total liabilities and equity',
              r.totalLiabilitiesAndEquity,
              const ValueKey('bs-total-le'),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: balanced
              ? StatusPill(
                  key: const ValueKey('bs-balanced'),
                  t.a(
                    'accounting.statements.bs.balanced',
                    'Assets equal liabilities plus equity',
                  ),
                  DashTone.success,
                )
              : StatusPill(
                  key: const ValueKey('bs-unbalanced'),
                  t.a(
                    'accounting.statements.bs.unbalanced',
                    'The balance sheet does not balance',
                  ),
                  DashTone.danger,
                ),
        ),
      ],
    );
  }
}

// ── VAT ────────────────────────────────────────────────────────────────────

class VatTable extends ConsumerWidget {
  const VatTable({required this.report, super.key});

  final VatSummary report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    return FigureTable(
      minWidth: 520,
      headers: [
        t.a('accounting.statements.vat.month', 'Month'),
        t.a('accounting.statements.vat.output', 'VAT on sales'),
        t.a('accounting.statements.vat.input', 'VAT on purchases'),
        t.a('accounting.statements.vat.netDue', 'Net due'),
      ],
      rows: [
        for (final m in r.months)
          FigRow([
            FigCell(m.month),
            _money(f, m.outputVat),
            _money(f, m.inputVat),
            _money(f, m.netDue),
          ]),
        FigRow(
          [
            FigCell(t.a('accounting.common.total', 'Total')),
            _money(f, r.outputVat),
            _money(f, r.inputVat),
            _money(f, r.netDue),
          ],
          style: FigStyle.total,
          rowKey: const ValueKey('vat-total'),
        ),
      ],
    );
  }
}
