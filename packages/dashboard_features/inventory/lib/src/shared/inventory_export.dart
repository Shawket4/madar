/// The spreadsheet export every inventory page shares (INV-ALL-012/013):
/// `exportFile` with the web's toasts.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `exportFile(config)` with the web's toasts (INV-ALL-013): nothing →
/// "Nothing to export"; else "Gathering data…" that turns into "Exported N
/// rows" or "Export failed".
Future<void> inventoryExportExcel(
  BuildContext context,
  WidgetRef ref,
  ExcelConfig config,
) async {
  final t = ref.read(tProvider);
  if (config.sheets.every((s) => s.size == 0)) {
    DashToast.error(context, const ExportNothing().message(t));
    return;
  }
  final toast = DashToast.loading(context, t('excel.generating'));
  final outcome = await ref.read(exporterProvider).exportFile(config);
  toast.update(
    outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
    outcome.message(t),
  );
}

/// One column of a list's file.
ExcelColumn<T> xcol<T>(
  String header,
  Object? Function(T row) get, {
  ExcelColumnType type = ExcelColumnType.text,
  double width = 16,
  bool total = false,
  String? key,
}) => ExcelColumn<T>(
  key: key,
  header: header,
  accessor: get,
  type: type,
  width: width,
  total: total,
);

/// A list as a one-sheet file, with the shop's logo.
Future<void> exportRows<T>(
  BuildContext context,
  WidgetRef ref, {
  required String filename,
  required String title,
  required List<T> rows,
  required List<ExcelColumn<T>> columns,
  String? subtitle,
  bool totals = false,
  ({String key, List<String> values})? notInTotals,
}) => inventoryExportExcel(
  context,
  ref,
  ExcelConfig(
    filename: filename,
    logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
    sheets: [
      ExcelSheet<T>(
        name: title,
        title: title,
        subtitle: subtitle,
        rows: rows,
        columns: columns,
        totals: totals,
        notInTotals: notInTotals,
      ),
    ],
  ),
);
