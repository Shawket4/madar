/// The small tables inside dialogs and drawers (ingredients against figures),
/// where the page-level data table is too much: a header row and rows of
/// widgets on flexible columns, hairlines between.
library;

import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

/// One column: its words, its share of the width and whether it holds figures
/// (aligned to the end).
class MiniColumn {
  const MiniColumn(this.label, {this.flex = 1, this.numeric = false});

  final String label;
  final double flex;
  final bool numeric;
}

class MiniTable extends StatelessWidget {
  const MiniTable({required this.columns, required this.rows, super.key});

  final List<MiniColumn> columns;

  /// One widget per column in each row.
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    Widget cell(MiniColumn col, Widget child) => Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.xs,
        vertical: Space.sm,
      ),
      child: Align(
        alignment: col.numeric
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: child,
      ),
    );
    final border = BorderSide(color: c.hairline);
    return Table(
      columnWidths: {
        for (final (i, col) in columns.indexed) i: FlexColumnWidth(col.flex),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(border: Border(bottom: border)),
          children: [
            for (final col in columns)
              cell(
                col,
                Text(
                  col.label,
                  style: DashType.small.copyWith(color: c.textMuted),
                ),
              ),
          ],
        ),
        for (final r in rows)
          TableRow(
            decoration: BoxDecoration(border: Border(bottom: border)),
            children: [
              for (final (i, col) in columns.indexed) cell(col, r[i]),
            ],
          ),
      ],
    );
  }
}
