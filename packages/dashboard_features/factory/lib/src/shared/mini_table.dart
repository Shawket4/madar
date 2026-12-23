/// The small tables inside dialogs and pages (ingredients against figures):
/// the kit's sheet table, with a widget per cell.
library;

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';

/// One column: its words and whether it holds figures (at the end).
class MiniColumn {
  const MiniColumn(this.label, {this.numeric = false});

  final String label;
  final bool numeric;
}

class MiniTable extends StatelessWidget {
  const MiniTable({required this.columns, required this.rows, super.key});

  final List<MiniColumn> columns;

  /// One widget per column in each row.
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) => DashSheetTable(
    compact: true,
    columns: [
      for (final c in columns) DashSheetColumn(c.label, figures: c.numeric),
    ],
    rows: [for (final r in rows) DashSheetRow(r)],
  );
}
