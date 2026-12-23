/// The Statement tab: one supplier's account for a period, as the supplier
/// would send it: Date, Document, Delivered to, Debit (we owe less), Credit
/// (we owe more) and the running Balance, with the opening row, the totals
/// and the sentence that proves the closing balance. Export Excel / PDF in
/// the app's language, or the PDF in Arabic for the supplier.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show StatementLine, SupplierStatement;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../purchasing/purchasing_data.dart' show poReference;
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

/// "Bill BL-118 · PO-221 · invoice 5531", "Payment PY-40 · Bank transfer".
String statementDocText(Translator t, StatementLine l) {
  final parts = <String>[
    '${ledgerKindLabel(t, l.kind)} ${l.ref}',
    for (final po in l.purchaseOrders)
      poReference(id: po.id, reference: po.reference),
    if (l.supplierNumber != null)
      t(
        'payables.statement.supplierInvoice',
        args: {'number': l.supplierNumber},
      ),
    if (l.returnRef != null)
      t('payables.statement.fromReturn', args: {'ref': l.returnRef}),
    if (l.reversesRef != null)
      t('payables.statement.reversalOf', args: {'ref': l.reversesRef}),
    if (l.method != null) methodLabel(t, l.method!),
    if (l.reference != null && l.reference!.isNotEmpty) l.reference!,
    if (l.note != null && l.note!.isNotEmpty) l.note!,
  ];
  return parts.join(' · ');
}

/// The workbook (and the PDF) of a statement, worded by [t].
ExcelConfig statementExcel(
  Translator t,
  SupplierStatement s, {
  String? logoUrl,
}) {
  ExcelColumn<StatementLine> col(
    String header,
    Object? Function(StatementLine l) v,
    ExcelColumnType type,
    double width,
  ) => ExcelColumn<StatementLine>(
    header: header,
    accessor: v,
    type: type,
    width: width,
  );
  final totals = statementTotals(
    openingBalance: s.openingBalance,
    totalDebit: s.totalDebit,
    totalCredit: s.totalCredit,
    closingBalance: s.closingBalance,
  );
  return ExcelConfig(
    filename: 'Madar-Statement',
    logoUrl: logoUrl,
    sheets: [
      ExcelSheet<StatementLine>(
        name: t('payables.tabs.statement'),
        title: '${t('payables.statement.title')} · ${s.supplierName}',
        subtitle: '${s.from} – ${s.to}',
        rows: s.lines,
        stats: [
          ExcelStat(
            label: t('payables.statement.openingRow'),
            value: totals.opening / 100,
            type: 'money',
          ),
          ExcelStat(
            label: t('payables.col.debit'),
            value: totals.debit / 100,
            type: 'money',
          ),
          ExcelStat(
            label: t('payables.col.credit'),
            value: totals.credit / 100,
            type: 'money',
          ),
          ExcelStat(
            label: t('payables.col.balance'),
            value: totals.closing / 100,
            type: 'money',
          ),
        ],
        columns: [
          col(t('payables.col.date'), (l) => l.date, ExcelColumnType.date, 14),
          col(
            t('payables.col.document'),
            (l) => statementDocText(t, l),
            ExcelColumnType.text,
            48,
          ),
          col(
            t('payables.col.deliveredTo'),
            (l) => l.deliveredTo.join(', '),
            ExcelColumnType.text,
            24,
          ),
          col(
            t('payables.col.debit'),
            (l) => l.debit,
            ExcelColumnType.money,
            16,
          ),
          col(
            t('payables.col.credit'),
            (l) => l.credit,
            ExcelColumnType.money,
            16,
          ),
          col(
            t('payables.col.balance'),
            (l) => l.balance,
            ExcelColumnType.money,
            16,
          ),
        ],
      ),
    ],
  );
}

/// A supplier's statement over the top bar's period: every bill, payment and
/// credit with its running balance. The branch in the top bar narrows it to
/// what was delivered there.
class StatementTab extends ConsumerStatefulWidget {
  const StatementTab({
    required this.supplierId,
    required this.frame,
    super.key,
  });

  final String supplierId;
  final TabFrame frame;

  @override
  ConsumerState<StatementTab> createState() => _StatementTabState();
}

class _StatementTabState extends ConsumerState<StatementTab> {
  bool _sending = false;

  /// The Arabic PDF, shared with the system share sheet; saved when the
  /// platform cannot share.
  Future<void> _sendToSupplier(SupplierStatement s) async {
    final t = ref.read(tProvider);
    final ar = Translator(ref.read(stringsProvider), 'ar');
    final exporter = DashExporter(
      exports: ref.read(exportGatewayProvider),
      files: ref.read(fileGatewayProvider),
      pdf: ref.read(pdfGatewayProvider),
      exportFormat: DashExportFormat.pdf,
      format: ref.read(formatProvider).copyWith(lang: 'ar'),
      t: ar,
      clock: ref.read(clockProvider),
    );
    final files = ref.read(fileGatewayProvider);
    final printer = ref.read(pdfGatewayProvider);
    final config = statementExcel(
      ar,
      s,
      logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
    );
    setState(() => _sending = true);
    try {
      for (final doc in pdfParts(exporter.printDoc(config))) {
        final bytes = await printer.renderPdf(doc);
        final name = '${doc.filename}.pdf';
        try {
          await files.share(bytes, filename: name, mimeType: MimeTypes.pdf);
        } on Object {
          await files.saveBytes(bytes, filename: name, mimeType: MimeTypes.pdf);
        }
      }
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final days = ref.watch(scopeDaysProvider);
    final key = (
      supplierId: widget.supplierId,
      from: days.from,
      to: days.to,
      branchId: branchId,
    );
    final async = ref.watch(supplierStatementProvider(key));
    final s = async.value;
    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('statement-export'),
          rowCount: s?.lines.length,
          enabled: s != null,
          onExport: (_) => inventoryExportExcel(
            context,
            ref,
            statementExcel(
              t,
              s!,
              logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
            ),
          ),
        ),
        primary: DashButton(
          key: const ValueKey('statement-send'),
          label: t('payables.action.sendToSupplier'),
          icon: 'send',
          variant: DashButtonVariant.outline,
          loading: _sending,
          onPressed: s == null ? null : () => _sendToSupplier(s),
        ),
        child: async.failedFirst
            ? DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () => ref.invalidate(supplierStatementProvider(key)),
                retrying: async.isLoading,
              )
            : s == null
            ? const DashSkeleton(height: Space.xxl * 8, radius: Radii.card)
            : StatementTable(statement: s),
      ),
    );
  }
}

class StatementTable extends ConsumerWidget {
  const StatementTable({required this.statement, super.key});

  final SupplierStatement statement;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final s = statement;
    final totals = statementTotals(
      openingBalance: s.openingBalance,
      totalDebit: s.totalDebit,
      totalCredit: s.totalCredit,
      closingBalance: s.closingBalance,
    );
    String some(int v) => v == 0 ? '' : f.fmtMoney(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        if (s.supplierTaxId != null)
          Text(
            '${t('payables.statement.taxId')} ${s.supplierTaxId}',
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        DashSheetTable(
          key: const ValueKey('statement-table'),
          columns: [
            DashSheetColumn(t('payables.col.date'), minWidth: 110),
            DashSheetColumn(t('payables.col.document'), minWidth: 260),
            DashSheetColumn(t('payables.col.deliveredTo'), minWidth: 140),
            DashSheetColumn(
              '${t('payables.col.debit')} (${t('payables.col.debitHint')})',
              figures: true,
              minWidth: 120,
            ),
            DashSheetColumn(
              '${t('payables.col.credit')} (${t('payables.col.creditHint')})',
              figures: true,
              minWidth: 120,
            ),
            DashSheetColumn(
              t('payables.col.balance'),
              figures: true,
              minWidth: 120,
            ),
          ],
          rows: [
            DashSheetRow([
              f.fmtDate(s.from),
              t('payables.statement.openingRow'),
              null,
              null,
              null,
              f.fmtMoney(s.openingBalance),
            ], key: const ValueKey('statement-opening')),
            for (final l in s.lines)
              DashSheetRow([
                f.fmtDate(l.date),
                statementDocText(t, l),
                l.deliveredTo.join(', '),
                some(l.debit),
                some(l.credit),
                f.fmtMoney(l.balance),
              ]),
            DashSheetRow.total([
              null,
              t('payables.statement.totalsRow'),
              null,
              f.fmtMoney(totals.debit),
              f.fmtMoney(totals.credit),
              f.fmtMoney(totals.closing),
            ], key: const ValueKey('statement-totals')),
          ],
        ),
        Text(
          t('payables.statement.formula', args: formulaArgs(f, totals)),
          key: const ValueKey('statement-formula'),
          style: DashType.body.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}
