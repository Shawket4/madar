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
import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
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

class StatementTab extends ConsumerStatefulWidget {
  const StatementTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<StatementTab> createState() => _StatementTabState();
}

class _StatementTabState extends ConsumerState<StatementTab> {
  String? _supplierId;
  String? _from;
  String? _to;
  String? _branchId;
  bool _exporting = false;

  /// The PDF in Arabic, whatever language the dashboard is in: the supplier's
  /// copy.
  Future<void> _exportArabicPdf(SupplierStatement s) async {
    final t = ref.read(tProvider);
    final logo = exportLogoUrl(ref.read(publicBrandProvider).value);
    final exporter = DashExporter(
      exports: ref.read(exportGatewayProvider),
      files: ref.read(fileGatewayProvider),
      pdf: ref.read(pdfGatewayProvider),
      exportFormat: DashExportFormat.pdf,
      format: ref.read(formatProvider).copyWith(lang: 'ar'),
      t: Translator(ref.read(stringsProvider), 'ar'),
      clock: ref.read(clockProvider),
    );
    final config = statementExcel(
      Translator(ref.read(stringsProvider), 'ar'),
      s,
      logoUrl: logo,
    );
    setState(() => _exporting = true);
    final toast = DashToast.loading(context, t('excel.generating'));
    final outcome = await exporter.exportFile(config);
    toast.update(
      outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
      outcome.message(t),
    );
    if (mounted) setState(() => _exporting = false);
  }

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
    setState(() => _exporting = true);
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
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final today = context.dashFormats.today();
    final from = _from ?? ymd(DateTime(today.year, today.month, 1));
    final to = _to ?? ymd(today);
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final sid = _supplierId;
    final key = sid == null
        ? null
        : (supplierId: sid, from: from, to: to, branchId: _branchId);
    final async = key == null
        ? null
        : ref.watch(supplierStatementProvider(key));
    final s = async?.value;

    final filters = Wrap(
      spacing: Space.md,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        SizedBox(
          width: 240,
          child: DashSelectField<String>(
            key: const ValueKey('statement-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            options: [
              for (final x in suppliers.value ?? const [])
                DashOption(value: x.id, label: x.name),
            ],
            value: _supplierId,
            onChanged: (v) => setState(() => _supplierId = v),
          ),
        ),
        DashDateRangeField(
          key: const ValueKey('statement-range'),
          from: parseYmd(from),
          to: parseYmd(to),
          fromLabel: t('payables.field.from'),
          toLabel: t('payables.field.to'),
          onChanged: (a, b) => setState(() {
            if (a != null) _from = ymd(a);
            if (b != null) _to = ymd(b);
          }),
        ),
        SizedBox(
          width: 220,
          child: DashSelectField<String?>(
            key: const ValueKey('statement-place'),
            label: t('payables.col.place'),
            options: [
              DashOption<String?>(
                value: null,
                label: t('payables.statement.allPlaces'),
              ),
              for (final b in branches)
                DashOption<String?>(value: b.id, label: b.name),
            ],
            value: _branchId,
            onChanged: (v) => setState(() => _branchId = v),
          ),
        ),
        if (s != null) ...[
          DashExportButton(
            key: const ValueKey('statement-export'),
            loading: _exporting,
            enabled: true,
            onExport: (_) async {
              setState(() => _exporting = true);
              await inventoryExportExcel(
                context,
                ref,
                statementExcel(
                  t,
                  s,
                  logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
                ),
              );
              if (mounted) setState(() => _exporting = false);
            },
          ),
          DashButton(
            key: const ValueKey('statement-export-pdf-ar'),
            label: t('payables.action.exportPdf'),
            icon: 'download',
            variant: DashButtonVariant.outline,
            loading: _exporting,
            onPressed: () => _exportArabicPdf(s),
          ),
          DashButton(
            key: const ValueKey('statement-send'),
            label: t('payables.action.sendToSupplier'),
            icon: 'send',
            variant: DashButtonVariant.outline,
            loading: _exporting,
            onPressed: () => _sendToSupplier(s),
          ),
        ],
      ],
    );

    Widget body;
    if (key == null) {
      body = DashEmptyState(
        icon: 'file-text',
        title: t('payables.statement.pickSupplier'),
      );
    } else if (s == null) {
      body = async!.hasError && !async.isLoading
          ? DashErrorState(
              message: errorMessage(async.error, t),
              onRetry: () => ref.invalidate(supplierStatementProvider(key)),
              retrying: async.isLoading,
            )
          : const DashSkeleton(height: Space.xxl * 6);
    } else {
      body = _StatementBody(s: s, f: f, t: t);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [filters, body],
    );
  }
}

class _StatementBody extends StatelessWidget {
  const _StatementBody({required this.s, required this.f, required this.t});

  final SupplierStatement s;
  final DashFormat f;
  final Translator t;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final totals = statementTotals(
      openingBalance: s.openingBalance,
      totalDebit: s.totalDebit,
      totalCredit: s.totalCredit,
      closingBalance: s.closingBalance,
    );
    Widget cell(
      String text, {
      bool end = false,
      bool strong = false,
      bool mono = true,
    }) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.sm,
      ),
      child: Text(
        text,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style:
            (strong
                    ? DashType.monoMedium
                    : mono
                    ? DashType.mono
                    : DashType.body)
                .copyWith(color: c.textPrimary),
      ),
    );
    Widget head(String text, {bool end = false, String? hint}) => Padding(
      padding: const EdgeInsets.all(Space.sm),
      child: Column(
        crossAxisAlignment: end
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Text(text, style: DashType.small.copyWith(color: c.textPrimary)),
          if (hint != null)
            Text(hint, style: DashType.small.copyWith(color: c.textSecondary)),
        ],
      ),
    );
    String money(int v) => f.fmtMoney(v, currency: false);

    final rows = <TableRow>[
      TableRow(
        children: [
          head(t('payables.col.date')),
          head(t('payables.col.document')),
          head(t('payables.col.deliveredTo')),
          head(
            t('payables.col.debit'),
            end: true,
            hint: t('payables.col.debitHint'),
          ),
          head(
            t('payables.col.credit'),
            end: true,
            hint: t('payables.col.creditHint'),
          ),
          head(
            t('payables.col.balance'),
            end: true,
            hint: t('payables.col.balanceHint'),
          ),
        ],
      ),
      TableRow(
        key: const ValueKey('statement-opening'),
        children: [
          cell(f.fmtDate(s.from)),
          cell(t('payables.statement.openingRow'), mono: false),
          cell('—'),
          cell(''),
          cell(''),
          cell(money(s.openingBalance), end: true),
        ],
      ),
      for (final l in s.lines)
        TableRow(
          children: [
            cell(f.fmtDate(l.date)),
            cell(statementDocText(t, l), mono: false),
            cell(
              l.deliveredTo.isEmpty ? '—' : l.deliveredTo.join(', '),
              mono: false,
            ),
            cell(l.debit == 0 ? '' : money(l.debit), end: true),
            cell(l.credit == 0 ? '' : money(l.credit), end: true),
            cell(money(l.balance), end: true),
          ],
        ),
      TableRow(
        key: const ValueKey('statement-totals'),
        children: [
          cell(''),
          cell(t('payables.statement.totalsRow'), strong: true, mono: false),
          cell(''),
          cell(money(s.totalDebit), end: true, strong: true),
          cell(money(s.totalCredit), end: true, strong: true),
          cell(f.fmtMoney(s.closingBalance), end: true, strong: true),
        ],
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Text(
          '${s.supplierName} · ${f.fmtDate(s.from)} – ${f.fmtDate(s.to)}'
          '${s.supplierTaxId == null ? '' : ' · ${t('payables.statement.taxId')} ${s.supplierTaxId}'}',
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        DashCard(
          padding: EdgeInsets.zero,
          clip: true,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 900),
              child: Table(
                columnWidths: const {
                  0: FixedColumnWidth(110),
                  1: FlexColumnWidth(3),
                  2: FlexColumnWidth(1.4),
                  3: FixedColumnWidth(130),
                  4: FixedColumnWidth(130),
                  5: FixedColumnWidth(140),
                },
                border: TableBorder(
                  horizontalInside: BorderSide(color: c.hairline),
                ),
                children: rows,
              ),
            ),
          ),
        ),
        Text(
          t('payables.statement.formula', args: formulaArgs(f, totals)),
          key: const ValueKey('statement-formula'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}
