/// What the factory pages share about being pages: the open tab in the
/// address, opening an order with its way back, and a list as a file.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

const Set<String> _scopeKeys = {'branchId', 'preset', 'from', 'to'};

extension FactoryPageUrl on BuildContext {
  /// The query value [key] of the open page, or null.
  String? pageParam(String key) {
    final v = GoRouterState.of(this).uri.queryParameters[key];
    return v == null || v.isEmpty ? null : v;
  }

  /// Changes the open page's query in place; a null value goes.
  void setPageParams(Map<String, String?> changes) {
    final uri = GoRouterState.of(this).uri;
    final q = Map<String, String>.of(uri.queryParameters);
    changes.forEach((k, v) => v == null ? q.remove(k) : q[k] = v);
    GoRouter.of(
      this,
    ).go(Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString());
  }

  /// [path] with the scope kept.
  String scopedTo(String path) {
    final now = GoRouter.of(this).routerDelegate.currentConfiguration.uri;
    final q = {
      for (final e in now.queryParameters.entries)
        if (_scopeKeys.contains(e.key)) e.key: e.value,
    };
    return Uri(path: path, queryParameters: q.isEmpty ? null : q).toString();
  }
}

String productionOrderPath(String id) => '/factory/orders/$id';

/// Opens an order's page; its Back returns here.
void openProductionOrder(BuildContext context, WidgetRef ref, String id) {
  final to = context.scopedTo(productionOrderPath(id));
  ref.dashOpenedFrom(context, to);
  GoRouter.of(context).go(to);
}

/// A list as a one-sheet file, with the web's toasts.
Future<void> exportFactoryRows<T>(
  BuildContext context,
  WidgetRef ref, {
  required String filename,
  required String title,
  required List<T> rows,
  required List<ExcelColumn<T>> columns,
  bool totals = false,
}) async {
  final t = ref.read(tProvider);
  if (rows.isEmpty) {
    DashToast.error(context, const ExportNothing().message(t));
    return;
  }
  final toast = DashToast.loading(context, t('excel.generating'));
  final outcome = await ref
      .read(exporterProvider)
      .exportFile(
        ExcelConfig(
          filename: filename,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
          sheets: [
            ExcelSheet<T>(
              name: title,
              title: title,
              rows: rows,
              columns: columns,
              totals: totals,
            ),
          ],
        ),
      );
  toast.update(
    outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
    outcome.message(t),
  );
}
