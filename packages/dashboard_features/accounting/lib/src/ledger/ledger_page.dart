/// `/accounting/ledger`: the general ledger of one account. Pick the account
/// (grouped by type), the period and optionally a branch: an opening row,
/// every line with its running balance, the totals and the closing balance.
/// A line opens its entry's sheet; the page exports as a spreadsheet.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show GeneralLedger, GeneralLedgerLine, LedgerExportRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../journal/entry_sheet.dart';
import '../shared/account_picker.dart';
import '../shared/accounting_data.dart';
import '../shared/accounting_export.dart';
import '../shared/accounting_format.dart';
import '../shared/accounting_widgets.dart';

final ledgerAccountProvider = cellProvider<String?>(null);
final ledgerFromProvider = cellProvider<String?>(null);
final ledgerToProvider = cellProvider<String?>(null);
final ledgerBranchProvider = cellProvider<String?>(null);
final ledgerExportingProvider = cellProvider<bool>(false);

/// One table row: the opening row, a line, or the closing row.
class LedgerRow {
  const LedgerRow.opening(this.balance) : line = null, closing = false;
  const LedgerRow.closing(this.balance) : line = null, closing = true;
  LedgerRow.line(GeneralLedgerLine l)
    : line = l,
      balance = l.balance,
      closing = false;

  final GeneralLedgerLine? line;
  final int balance;
  final bool closing;
}

/// The rows of [g]: opening, its lines, closing.
List<LedgerRow> ledgerRows(GeneralLedger g) => [
  LedgerRow.opening(g.openingBalance),
  for (final l in g.lines) LedgerRow.line(l),
  LedgerRow.closing(g.closingBalance),
];

class LedgerPage extends ConsumerWidget {
  const LedgerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return AccountingPage(
      title: t.a('nav.accLedger', 'General ledger'),
      view: (context, ref, orgId, settings) => (
        tabs: null,
        actions: <Widget>[
          DashExportButton(
            key: const ValueKey('ledger-export'),
            loading: ref.watch(ledgerExportingProvider),
            onExport: (_) => _export(context, ref, orgId),
          ),
        ],
        body: LedgerBody(orgId: orgId, postedThrough: settings.postedThrough),
      ),
    );
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    String orgId,
  ) async {
    final t = ref.read(tProvider);
    final range = ledgerRange(
      ref.read(ledgerFromProvider),
      ref.read(ledgerToProvider),
      context.dashFormats.today(),
    );
    ref.read(ledgerExportingProvider.notifier).set(true);
    try {
      final rows = await ref
          .read(apiProvider)
          .accounting
          .exportGeneralLedger(
            orgId: orgId,
            from: range.from,
            to: range.to,
            branchId: ref.read(ledgerBranchProvider),
            accountId: ref.read(ledgerAccountProvider),
          );
      if (!context.mounted) return;
      await accountingExportExcel(
        context,
        ref,
        ledgerExcel(
          t,
          rows,
          from: range.from,
          to: range.to,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
        ),
      );
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      ref.read(ledgerExportingProvider.notifier).set(false);
    }
  }
}

/// The period the filters show: this month to today unless picked.
({String from, String to}) ledgerRange(
  String? from,
  String? to,
  DateTime today,
) => (from: from ?? monthStart(today), to: to ?? ymd(today));

/// The workbook of the ledger's rows, worded by [t].
ExcelConfig ledgerExcel(
  Translator t,
  List<LedgerExportRow> rows, {
  required String from,
  required String to,
  String? logoUrl,
}) {
  ExcelColumn<LedgerExportRow> col(
    String header,
    Object? Function(LedgerExportRow r) v,
    ExcelColumnType type,
    double width,
  ) => ExcelColumn<LedgerExportRow>(
    header: header,
    accessor: v,
    type: type,
    width: width,
  );
  return ExcelConfig(
    filename: 'Madar-General-Ledger',
    logoUrl: logoUrl,
    sheets: [
      ExcelSheet<LedgerExportRow>(
        name: t.a('nav.accLedger', 'General ledger'),
        title: t.a('nav.accLedger', 'General ledger'),
        subtitle: '$from – $to',
        rows: rows,
        columns: [
          col(
            t.a('accounting.common.code', 'Code'),
            (r) => r.accountCode,
            ExcelColumnType.text,
            10,
          ),
          col(
            t.a('accounting.common.account', 'Account'),
            (r) => r.accountName,
            ExcelColumnType.text,
            30,
          ),
          col(
            t.a('accounting.common.date', 'Date'),
            (r) => r.date,
            ExcelColumnType.date,
            14,
          ),
          col(
            t.a('accounting.common.reference', 'Reference'),
            (r) => r.entryRef ?? '',
            ExcelColumnType.text,
            14,
          ),
          col(
            t.a('accounting.common.source', 'Source'),
            (r) => r.sourceRef ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.journal.col.label', 'Label'),
            (r) => r.label ?? '',
            ExcelColumnType.text,
            24,
          ),
          col(
            t.a('accounting.common.branch', 'Branch'),
            (r) => r.branchName ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.common.supplier', 'Supplier'),
            (r) => r.supplierName ?? '',
            ExcelColumnType.text,
            20,
          ),
          col(
            t.a('accounting.common.debit', 'Debit'),
            (r) => r.debit,
            ExcelColumnType.money,
            16,
          ),
          col(
            t.a('accounting.common.credit', 'Credit'),
            (r) => r.credit,
            ExcelColumnType.money,
            16,
          ),
          col(
            t.a('accounting.common.balance', 'Balance'),
            (r) => r.balance,
            ExcelColumnType.money,
            16,
          ),
        ],
      ),
    ],
  );
}

class LedgerBody extends ConsumerWidget {
  const LedgerBody({
    required this.orgId,
    required this.postedThrough,
    super.key,
  });

  final String orgId;
  final String? postedThrough;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final accountId = ref.watch(ledgerAccountProvider);
    final range = ledgerRange(
      ref.watch(ledgerFromProvider),
      ref.watch(ledgerToProvider),
      context.dashFormats.today(),
    );
    final branchId = ref.watch(ledgerBranchProvider);
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final accounts = ref.watch(accountsProvider(orgId));

    final filters = Wrap(
      spacing: Space.md,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        SizedBox(
          width: 300,
          child: AccountPicker(
            accounts: accounts.value ?? const [],
            value: accountId,
            label: t.a('accounting.common.account', 'Account'),
            onChanged: (a) =>
                ref.read(ledgerAccountProvider.notifier).set(a?.id),
          ),
        ),
        DashDateRangeField(
          key: const ValueKey('ledger-range'),
          from: parseYmd(range.from),
          to: parseYmd(range.to),
          fromLabel: t.a('common.from', 'From'),
          toLabel: t.a('common.to', 'To'),
          onChanged: (a, b) {
            if (a != null) ref.read(ledgerFromProvider.notifier).set(ymd(a));
            if (b != null) ref.read(ledgerToProvider.notifier).set(ymd(b));
          },
        ),
        if (branches.length > 1)
          SizedBox(
            width: 220,
            child: DashSelectField<String?>(
              key: const ValueKey('ledger-branch'),
              label: t.a('accounting.common.branch', 'Branch'),
              options: [
                DashOption<String?>(
                  value: null,
                  label: t.a('accounting.common.allBranches', 'All branches'),
                ),
                for (final b in branches)
                  DashOption<String?>(value: b.id, label: b.name),
              ],
              value: branchId,
              onChanged: (v) => ref.read(ledgerBranchProvider.notifier).set(v),
            ),
          ),
      ],
    );

    Widget body;
    if (accountId == null) {
      body = DashEmptyState(
        key: const ValueKey('ledger-pick'),
        icon: 'book-text',
        title: t.a(
          'accounting.ledger.pick',
          'Pick an account to see its ledger.',
        ),
      );
    } else {
      final key = (
        orgId: orgId,
        accountId: accountId,
        from: range.from,
        to: range.to,
        branchId: branchId,
      );
      final async = ref.watch(generalLedgerProvider(key));
      final g = async.value;
      if (g == null) {
        body = async.hasError && !async.isLoading
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () => ref.invalidate(generalLedgerProvider(key)),
                retrying: async.isLoading,
              )
            : const DashSkeleton(height: Space.xxl * 6);
      } else {
        body = _LedgerTable(ledger: g, f: f, t: t);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [filters, PostedThroughLine(postedThrough), body],
    );
  }
}

class _LedgerTable extends StatelessWidget {
  const _LedgerTable({required this.ledger, required this.f, required this.t});

  final GeneralLedger ledger;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final rows = ledgerRows(ledger);
    final c = context.madarColors;
    Widget bold(Widget w) => w;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashDataTable<LedgerRow>(
          key: const ValueKey('ledger-table'),
          framed: true,
          hideViewOptions: true,
          columns: [
            DashColumn<LedgerRow>(
              id: 'date',
              label: t.a('accounting.common.date', 'Date'),
              text: (r) => r.line?.date ?? '',
              cell: (context, r) => Text(
                r.line == null
                    ? (r.closing
                          ? t.a('accounting.common.closing', 'Closing balance')
                          : t.a('accounting.common.opening', 'Opening balance'))
                    : f.fmtDate(r.line!.date),
                style: DashType.body.copyWith(
                  color: c.textPrimary,
                  fontWeight: r.line == null ? FontWeight.w600 : null,
                ),
              ),
              searchable: false,
              minWidth: 150,
            ),
            DashColumn<LedgerRow>(
              id: 'ref',
              label: t.a('accounting.common.reference', 'Reference'),
              text: (r) => r.line?.entryRef ?? '',
              cell: (context, r) => Text(
                r.line?.entryRef ?? '',
                style: DashType.mono.copyWith(color: c.textPrimary),
                textDirection: TextDirection.ltr,
              ),
              minWidth: 96,
            ),
            DashColumn<LedgerRow>(
              id: 'what',
              label: t.a('accounting.journal.col.entry', 'Entry'),
              text: (r) => r.line?.memo ?? '',
              cell: (context, r) => MadarClippedText(
                [
                  if (r.line?.label != null) r.line!.label!,
                  if (r.line?.memo != null) r.line!.memo!,
                  if (r.line?.sourceRef != null) r.line!.sourceRef!,
                  if (r.line?.branchName != null) r.line!.branchName!,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              phone: DashPhoneRole.title,
              minWidth: 220,
            ),
            DashColumn<LedgerRow>(
              id: 'debit',
              label: t.a('accounting.common.debit', 'Debit'),
              text: (r) => '${r.line?.debit ?? 0}',
              cell: (context, r) => r.line == null
                  ? const SizedBox.shrink()
                  : MoneyFigure(r.line!.debit, dashZero: true),
              numeric: true,
              searchable: false,
              minWidth: 120,
            ),
            DashColumn<LedgerRow>(
              id: 'credit',
              label: t.a('accounting.common.credit', 'Credit'),
              text: (r) => '${r.line?.credit ?? 0}',
              cell: (context, r) => r.line == null
                  ? const SizedBox.shrink()
                  : MoneyFigure(r.line!.credit, dashZero: true),
              numeric: true,
              searchable: false,
              minWidth: 120,
            ),
            DashColumn<LedgerRow>(
              id: 'balance',
              label: t.a('accounting.common.balance', 'Balance'),
              text: (r) => '${r.balance}',
              cell: (context, r) =>
                  bold(MoneyFigure(r.balance, bold: r.line == null)),
              numeric: true,
              searchable: false,
              minWidth: 130,
            ),
          ],
          rows: rows,
          rowKey: (r) => r.line?.entryId == null
              ? (r.closing ? 'closing' : 'opening')
              : '${r.line!.entryId}-${r.line!.debit}-${r.line!.credit}-${r.line!.date}',
          rowTappable: (r) => r.line != null,
          onRowTap: (r) => showEntrySheet(context, entryId: r.line!.entryId),
          empty: DashEmptyState(
            title: t.a(
              'accounting.ledger.empty',
              'No movements in this period.',
            ),
          ),
        ),
        DashCard(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.lg,
            vertical: Space.sm,
          ),
          child: Column(
            children: [
              DashSummaryLine(
                key: const ValueKey('ledger-total-debit'),
                label: t.a('accounting.ledger.totalDebit', 'Total debit'),
                value: f.fmtMoney(ledger.totalDebit),
              ),
              DashSummaryLine(
                key: const ValueKey('ledger-total-credit'),
                label: t.a('accounting.ledger.totalCredit', 'Total credit'),
                value: f.fmtMoney(ledger.totalCredit),
              ),
              Divider(height: 1, color: c.borderLight),
              DashSummaryLine(
                key: const ValueKey('ledger-closing'),
                label: t.a('accounting.common.closing', 'Closing balance'),
                value: f.fmtMoney(ledger.closingBalance),
                emphasis: true,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
