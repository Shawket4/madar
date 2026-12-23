/// The spreadsheet export every accounting page shares: `exportFile`
/// with the web's toasts.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `exportFile(config)` with the web's toasts: nothing to export → "Nothing
/// to export"; else "Gathering data…" that turns into "Exported N rows" or
/// "Export failed".
Future<void> accountingExportExcel(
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

/// Reads the rows of an export and writes them: "Gathering data…" from the
/// first click, and the failure in words.
Future<void> accountingExportRead(
  BuildContext context,
  WidgetRef ref,
  Future<ExcelConfig> Function(Translator t, DashFormat f, String? logoUrl)
  config,
) async {
  final t = ref.read(tProvider);
  final ExcelConfig book;
  try {
    book = await config(
      t,
      ref.read(formatProvider),
      exportLogoUrl(ref.read(publicBrandProvider).value),
    );
  } on Object catch (e) {
    if (context.mounted) DashToast.error(context, errorMessage(e, t));
    return;
  }
  if (context.mounted) await accountingExportExcel(context, ref, book);
}
