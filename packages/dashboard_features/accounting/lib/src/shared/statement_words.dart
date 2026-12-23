/// The statements' words and the order they read in, for the page and the
/// file alike. Every figure is the server's.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BalanceSheet,
        BsRow,
        PlSection,
        ProfitLoss,
        TrialBalance,
        TrialBalanceRow;
import 'package:dashboard_core/dashboard_core.dart';

import '../accounts/accounts_logic.dart' show accountTypeOrder;
import 'accounting_format.dart';

/// "Total · Revenue".
String totalOf(Translator t, String label) =>
    '${t.a('accounting.common.total', 'Total')} · $label';

// ── Trial balance ──────────────────────────────────────────────────────────

/// The accounts with movement, by type in the chart's order.
List<({String type, List<TrialBalanceRow> rows})> trialBalanceGroups(
  TrialBalance tb,
) => [
  for (final type in accountTypeOrder)
    if (tb.rows.any((r) => r.type.value == type))
      (
        type: type,
        rows: [
          for (final r in tb.rows)
            if (r.type.value == type) r,
        ],
      ),
];

/// "Opening · Debit", ... : the six figure columns.
List<String> trialBalanceHeads(Translator t) => [
  for (final span in [
    t.a('accounting.statements.opening', 'Opening'),
    t.a('accounting.statements.period', 'Period'),
    t.a('accounting.common.closing', 'Closing balance'),
  ]) ...[
    '$span · ${t.a('accounting.common.debit', 'Debit')}',
    '$span · ${t.a('accounting.common.credit', 'Credit')}',
  ],
];

/// The trial balance's own totals agree; only compared here.
bool totalsBalance(TrialBalance tb) {
  final s = tb.totals;
  return s.openingDebit == s.openingCredit &&
      s.periodDebit == s.periodCredit &&
      s.closingDebit == s.closingCredit;
}

// ── Profit and loss ────────────────────────────────────────────────────────

/// The order a profit and loss reads in: sections, and the running figures.
const List<String> plOrder = [
  'revenue',
  'cost_of_sales',
  'gross_profit',
  'operating_expenses',
  'operating_profit',
  'other_income',
  'other_expenses',
  'net_profit',
];

String plSectionWords(Translator t, String key) =>
    t.a('accounting.pl.sections.$key', switch (key) {
      'revenue' => 'Revenue',
      'cost_of_sales' => 'Cost of sales',
      'operating_expenses' => 'Operating expenses',
      'other_income' => 'Other income',
      _ => 'Other expenses',
    });

String plTotalWords(Translator t, String key) =>
    t.a('accounting.pl.totals.$key', switch (key) {
      'gross_profit' => 'Gross profit',
      'operating_profit' => 'Operating profit',
      _ => 'Net profit',
    });

/// The running figure [key] with its comparison; null when [key] is a
/// section.
({int amount, int? compare})? plTotal(ProfitLoss pl, String key) =>
    switch (key) {
      'gross_profit' => (
        amount: pl.grossProfit,
        compare: pl.compareGrossProfit,
      ),
      'operating_profit' => (
        amount: pl.operatingProfit,
        compare: pl.compareOperatingProfit,
      ),
      'net_profit' => (amount: pl.netProfit, compare: pl.compareNetProfit),
      _ => null,
    };

PlSection? plSection(ProfitLoss pl, String key) {
  for (final s in pl.sections) {
    if (s.key.value == key) return s;
  }
  return null;
}

// ── Balance sheet ──────────────────────────────────────────────────────────

/// The server also lists the two earnings lines in `equity`, without an
/// account; they are shown from their own figures, in our words.
List<BsRow> equityAccounts(BalanceSheet bs) => [
  for (final r in bs.equity)
    if (r.accountId != null) r,
];

String currentEarningsWords(Translator t) =>
    t.a('accounting.bs.currentYearEarnings', 'Current year earnings');

String priorEarningsWords(Translator t) =>
    t.a('accounting.bs.priorYearsEarnings', "Prior years' earnings");
