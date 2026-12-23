/// The accountant's ledger as a file of the Export panel: one row per
/// posting, the server's rows written by the app's one export writer.
library;

import 'package:dashboard_api/dashboard_api.dart' show LedgerRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_export.dart';
import 'payables_format.dart';

DashExportFile ledgerExportFile(
  BuildContext context,
  WidgetRef ref, {
  required String orgId,
  required String from,
  required String to,
  String? branchId,
}) => DashExportFile(
  key: 'ledger',
  label: ref.watch(tProvider)('payables.action.exportLedger'),
  onExport: (_) => _export(context, ref, orgId, from, to, branchId),
);

Future<void> _export(
  BuildContext context,
  WidgetRef ref,
  String orgId,
  String from,
  String to,
  String? branchId,
) async {
  final t = ref.read(tProvider);
  ExcelColumn<LedgerRow> money(String header, int Function(LedgerRow r) get) =>
      xcol(header, get, type: ExcelColumnType.money);
  try {
    final rows = await ref
        .read(apiProvider)
        .payables
        .getPayablesLedger(
          orgId: orgId,
          from: from,
          to: to,
          branchId: branchId,
        );
    if (!context.mounted) return;
    await exportRows<LedgerRow>(
      context,
      ref,
      filename: 'Madar-Payables-Ledger',
      title: t('payables.action.exportLedger'),
      subtitle: '$from – $to',
      rows: rows,
      columns: [
        xcol(
          t('payables.col.date'),
          (r) => r.date,
          type: ExcelColumnType.date,
          width: 14,
        ),
        xcol(t('payables.col.supplier'), (r) => r.supplierName, width: 24),
        xcol(
          t('payables.statement.taxId'),
          (r) => r.supplierTaxId ?? '',
          width: 20,
        ),
        xcol(
          t('payables.col.document'),
          (r) => ledgerKindLabel(t, r.kind),
          width: 18,
        ),
        xcol(t('payables.col.ref'), (r) => r.ref, width: 12),
        xcol(
          t('payables.col.invoice'),
          (r) => r.supplierNumber ?? '',
          width: 14,
        ),
        xcol(t('payables.col.place'), (r) => r.branchName ?? '', width: 18),
        xcol(
          t('payables.col.method'),
          (r) => r.method == null ? '' : methodLabel(t, r.method!),
          width: 18,
        ),
        money(t('payables.field.subtotal'), (r) => r.subtotal),
        money(t('payables.field.vat'), (r) => r.vat),
        money(t('payables.col.debit'), (r) => r.debit),
        money(t('payables.col.credit'), (r) => r.credit),
        xcol(t('payables.field.note'), (r) => r.note ?? '', width: 28),
      ],
    );
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, errorMessage(e, t));
  }
}
