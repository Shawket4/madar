/// What accounting writes through the one export pipeline (web `exports.ts`):
/// the journal, the ledger and the statements. The rows are the server's;
/// nothing here adds a figure up. Money is piastres.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';

import 'accounting_format.dart';
import 'statement_words.dart';

String _span(DashFormat f, String from, String to) =>
    '${f.fmtDate(from)} – ${f.fmtDate(to)}';

ExcelColumn<R> _col<R>(
  String header,
  Object? Function(R r) get,
  double width, {
  ExcelColumnType type = ExcelColumnType.text,
  bool total = false,
}) => ExcelColumn<R>(
  header: header,
  accessor: get,
  type: type,
  width: width,
  total: total,
);

ExcelColumn<R> _money<R>(
  String header,
  Object? Function(R r) get, {
  bool total = false,
}) => _col(header, get, 16, type: ExcelColumnType.money, total: total);

ExcelConfig _book<R>(
  String filename,
  String title,
  String subtitle,
  List<R> rows,
  List<ExcelColumn<R>> columns, {
  String? logoUrl,
  bool totals = false,
}) => ExcelConfig(
  filename: filename,
  logoUrl: logoUrl,
  sheets: [
    ExcelSheet<R>(
      name: title,
      title: title,
      subtitle: subtitle,
      rows: rows,
      columns: columns,
      totals: totals,
    ),
  ],
);

ExcelConfig journalExcel(
  Translator t,
  DashFormat f,
  List<JournalExportRow> rows, {
  required String from,
  required String to,
  String? logoUrl,
}) => _book<JournalExportRow>(
  'Madar-Journal',
  t.a('accounting.journal.title', 'Journal'),
  _span(f, from, to),
  rows,
  logoUrl: logoUrl,
  totals: true,
  [
    _col(
      t.a('accounting.common.date', 'Date'),
      (r) => r.date,
      14,
      type: ExcelColumnType.date,
    ),
    _col(
      t.a('accounting.journal.col.ref', 'Entry'),
      (r) => r.entryRef ?? '',
      12,
    ),
    _col(
      t.a('accounting.journal.col.kind', 'Kind'),
      (r) => kindLabel(t, r.kind),
      14,
    ),
    _col(
      t.a('accounting.common.source', 'Source'),
      (r) => r.sourceType == null ? '' : sourceLabel(t, r.sourceType!),
      18,
    ),
    _col(
      t.a('accounting.common.reference', 'Reference'),
      (r) => r.sourceRef ?? '',
      18,
    ),
    _col(t.a('accounting.common.memo', 'Memo'), (r) => r.memo ?? '', 28),
    _col(t.a('accounting.common.code', 'Code'), (r) => r.accountCode, 10),
    _col(t.a('accounting.common.account', 'Account'), (r) => r.accountName, 26),
    _col(
      t.a('accounting.common.branch', 'Branch'),
      (r) => r.branchName ?? '',
      18,
    ),
    _col(
      t.a('accounting.common.supplier', 'Supplier'),
      (r) => r.supplierName ?? '',
      20,
    ),
    _col(
      t.a('accounting.journal.col.label', 'Label'),
      (r) => r.label ?? '',
      22,
    ),
    _money(
      t.a('accounting.common.debit', 'Debit'),
      (r) => r.debit,
      total: true,
    ),
    _money(
      t.a('accounting.common.credit', 'Credit'),
      (r) => r.credit,
      total: true,
    ),
  ],
);

ExcelConfig ledgerExcel(
  Translator t,
  DashFormat f,
  List<LedgerExportRow> rows, {
  required String from,
  required String to,
  String? logoUrl,
}) => _book<LedgerExportRow>(
  'Madar-General-Ledger',
  t.a('accounting.ledger.title', 'General ledger'),
  _span(f, from, to),
  rows,
  logoUrl: logoUrl,
  [
    _col(t.a('accounting.common.code', 'Code'), (r) => r.accountCode, 10),
    _col(t.a('accounting.common.account', 'Account'), (r) => r.accountName, 26),
    _col(
      t.a('accounting.common.date', 'Date'),
      (r) => r.date,
      14,
      type: ExcelColumnType.date,
    ),
    _col(
      t.a('accounting.journal.col.ref', 'Entry'),
      (r) => r.entryRef ?? '',
      12,
    ),
    _col(
      t.a('accounting.common.reference', 'Reference'),
      (r) => r.sourceRef ?? '',
      18,
    ),
    _col(
      t.a('accounting.journal.col.label', 'Label'),
      (r) => r.label ?? '',
      22,
    ),
    _col(
      t.a('accounting.common.branch', 'Branch'),
      (r) => r.branchName ?? '',
      18,
    ),
    _col(
      t.a('accounting.common.supplier', 'Supplier'),
      (r) => r.supplierName ?? '',
      20,
    ),
    _money(t.a('accounting.common.debit', 'Debit'), (r) => r.debit),
    _money(t.a('accounting.common.credit', 'Credit'), (r) => r.credit),
    _money(t.a('accounting.common.balance', 'Balance'), (r) => r.balance),
  ],
);

typedef _Tb = ({String code, String name, List<int> figures});

ExcelConfig trialBalanceExcel(
  Translator t,
  DashFormat f,
  TrialBalance tb, {
  String? logoUrl,
}) {
  final tot = tb.totals;
  final rows = <_Tb>[
    for (final g in trialBalanceGroups(tb))
      for (final r in g.rows)
        (
          code: r.code,
          name: r.name,
          figures: [
            r.openingDebit,
            r.openingCredit,
            r.periodDebit,
            r.periodCredit,
            r.closingDebit,
            r.closingCredit,
          ],
        ),
    (
      code: '',
      name: t.a('accounting.common.total', 'Total'),
      figures: [
        tot.openingDebit,
        tot.openingCredit,
        tot.periodDebit,
        tot.periodCredit,
        tot.closingDebit,
        tot.closingCredit,
      ],
    ),
  ];
  return _book<_Tb>(
    'Madar-Trial-Balance',
    t.a('accounting.statements.tabs.trial', 'Trial balance'),
    _span(f, tb.from, tb.to),
    rows,
    logoUrl: logoUrl,
    [
      _col(t.a('accounting.common.code', 'Code'), (r) => r.code, 10),
      _col(t.a('accounting.common.account', 'Account'), (r) => r.name, 28),
      for (final (i, h) in trialBalanceHeads(t).indexed)
        _money(h, (r) => r.figures[i]),
    ],
  );
}

typedef _Line = ({
  String section,
  String code,
  String name,
  int amount,
  int? compare,

  /// An account's amount at each branch; the totals have none.
  List<PlBranchAmount>? byBranch,
});

List<ExcelColumn<_Line>> _lineColumns(
  Translator t, {
  required bool compare,
  List<PlBranch> branches = const [],
}) => [
  _col(t.a('accounting.statements.section', 'Section'), (r) => r.section, 24),
  _col(t.a('accounting.common.code', 'Code'), (r) => r.code, 10),
  _col(t.a('accounting.common.account', 'Account'), (r) => r.name, 30),
  _money(t.a('accounting.statements.amount', 'Amount'), (r) => r.amount),
  if (compare)
    _money(
      t.a('accounting.statements.compare', 'Comparison'),
      (r) => r.compare,
    ),
  for (final b in branches)
    _money(
      b.branchName,
      (r) => r.byBranch
          ?.where((x) => x.branchId == b.branchId)
          .firstOrNull
          ?.amount,
    ),
];

ExcelConfig profitLossExcel(
  Translator t,
  DashFormat f,
  ProfitLoss pl, {
  String? logoUrl,
}) {
  final compare = pl.compareFrom != null;
  final rows = <_Line>[];
  void total(String label, int amount, int? was) => rows.add((
    section: label,
    code: '',
    name: '',
    amount: amount,
    compare: was,
    byBranch: null,
  ));
  for (final key in plOrder) {
    final figure = plTotal(pl, key);
    if (figure != null) {
      total(plTotalWords(t, key), figure.amount, figure.compare);
      continue;
    }
    final s = plSection(pl, key);
    if (s == null) continue;
    final label = plSectionWords(t, key);
    for (final r in s.rows) {
      rows.add((
        section: label,
        code: r.code,
        name: r.name,
        amount: r.amount,
        compare: r.compareAmount,
        byBranch: r.byBranch,
      ));
    }
    total(totalOf(t, label), s.total, s.compareTotal);
  }
  return _book<_Line>(
    'Madar-Profit-Loss',
    t.a('accounting.statements.tabs.pl', 'Profit and loss'),
    [
      _span(f, pl.from, pl.to),
      if (pl.compareFrom != null && pl.compareTo != null)
        _span(f, pl.compareFrom!, pl.compareTo!),
    ].join(' · '),
    rows,
    logoUrl: logoUrl,
    _lineColumns(t, compare: compare, branches: pl.branches ?? const []),
  );
}

ExcelConfig balanceSheetExcel(
  Translator t,
  DashFormat f,
  BalanceSheet bs, {
  String? logoUrl,
}) {
  final rows = <_Line>[];
  void add(String section, int amount, {String code = '', String name = ''}) =>
      rows.add((
        section: section,
        code: code,
        name: name,
        amount: amount,
        compare: null,
        byBranch: null,
      ));
  void group(String key, String en, List<BsRow> list, int total) {
    final label = t.a('accounting.bs.$key', en);
    for (final r in list) {
      add(label, r.amount, code: r.code ?? '', name: r.name);
    }
    if (key == 'equity') {
      add(label, bs.currentYearEarnings, name: currentEarningsWords(t));
      add(label, bs.priorYearsEarnings, name: priorEarningsWords(t));
    }
    add(totalOf(t, label), total);
  }

  group('assets', 'Assets', bs.assets, bs.totalAssets);
  group('liabilities', 'Liabilities', bs.liabilities, bs.totalLiabilities);
  // The two earnings lines also come inside `equity`, without an account.
  group('equity', 'Equity', equityAccounts(bs), bs.totalEquity);
  add(
    t.a(
      'accounting.bs.totalLiabilitiesAndEquity',
      'Total liabilities and equity',
    ),
    bs.totalLiabilitiesAndEquity,
  );
  return _book<_Line>(
    'Madar-Balance-Sheet',
    t.a('accounting.statements.tabs.bs', 'Balance sheet'),
    t.a(
      'accounting.bs.asOf',
      'As of {{date}}',
      args: {'date': f.fmtDate(bs.asOf)},
    ),
    rows,
    logoUrl: logoUrl,
    _lineColumns(t, compare: false),
  );
}

ExcelConfig vatExcel(
  Translator t,
  DashFormat f,
  VatSummary v, {
  String? logoUrl,
}) => _book<({String month, int output, int input, int net})>(
  'Madar-VAT',
  t.a('accounting.statements.tabs.vat', 'VAT'),
  _span(f, v.from, v.to),
  [
    for (final m in v.months)
      (month: m.month, output: m.outputVat, input: m.inputVat, net: m.netDue),
    (
      month: t.a('accounting.common.total', 'Total'),
      output: v.outputVat,
      input: v.inputVat,
      net: v.netDue,
    ),
  ],
  logoUrl: logoUrl,
  [
    _col(t.a('accounting.vat.month', 'Month'), (r) => r.month, 16),
    _money(t.a('accounting.vat.output', 'VAT output'), (r) => r.output),
    _money(t.a('accounting.vat.input', 'VAT input'), (r) => r.input),
    _money(t.a('accounting.vat.netDue', 'Net due'), (r) => r.net),
  ],
);
