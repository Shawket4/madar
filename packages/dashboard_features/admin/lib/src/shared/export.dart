/// The admin pages' one way to save a file: "Generating…", then what became of
/// it, with the shop's logo on it.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> exportSheets(
  BuildContext context,
  WidgetRef ref, {
  required String filename,
  required List<AnyExcelSheet> sheets,
  DashExportPick pick = const DashExportPick(),
}) async {
  final t = ref.read(tProvider);
  final config = ExcelConfig(
    filename: filename,
    logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
    sheets: sheets,
  );
  final toast = DashToast.loading(context, t('excel.generating'));
  final outcome = await ref.read(exporterProvider).exportFile(config, pick);
  toast.update(
    outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
    outcome.message(t),
  );
}
