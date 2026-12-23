import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../data_text.dart';
import '../foundation/l10n.dart';
import '../foundation/press.dart';
import '../foundation/tokens.dart';

/// One column of a [DashSheetTable].
@immutable
class DashSheetColumn {
  const DashSheetColumn(
    this.label, {
    this.figures = false,
    this.width,
    this.minWidth = 80,
  });

  final String label;

  /// Money and counts: Plex Mono, at the end.
  final bool figures;

  /// A fixed width; else words share what is left, and figures take their own.
  final double? width;
  final double minWidth;
}

/// What a row of a [DashSheetTable] is.
enum DashSheetRowKind {
  line,

  /// A heading over the lines under it.
  group,

  /// Opening, closing, a total.
  total,
}

/// One row. A cell is a String (drawn as its column says) or a Widget (a
/// field); null is empty. A group may give its first cell alone.
@immutable
class DashSheetRow {
  const DashSheetRow(
    this.cells, {
    this.kind = DashSheetRowKind.line,
    this.indent = false,
    this.tone,
    this.onTap,
    this.semanticLabel,
    this.key,
  });

  const DashSheetRow.total(this.cells, {this.key})
    : kind = DashSheetRowKind.total,
      indent = false,
      tone = null,
      onTap = null,
      semanticLabel = null;

  const DashSheetRow.group(String title, {this.key})
    : cells = const [],
      kind = DashSheetRowKind.group,
      indent = false,
      tone = null,
      onTap = null,
      semanticLabel = title;

  final List<Object?> cells;
  final DashSheetRowKind kind;

  /// Under a heading.
  final bool indent;

  /// A light wash of the tone over the whole row: a flagged line of a count.
  /// The words in the row still say what is wrong.
  final DashTone? tone;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final LocalKey? key;
}

/// A table that isn't a list of records: a statement with opening and total
/// rows, an order's lines, figures typed row by row. Drawn like the record
/// table: the same card, header and row lines. It scrolls sideways when it
/// doesn't fit. [compact]: in a dialog, a panel or a card (shorter rows that
/// may wrap). [bare]: the card around it is there already.
class DashSheetTable extends StatelessWidget {
  const DashSheetTable({
    required this.columns,
    required this.rows,
    this.compact = false,
    this.bare = false,
    this.semanticLabel,
    super.key,
  });

  final List<DashSheetColumn> columns;
  final List<DashSheetRow> rows;
  final bool compact;
  final bool bare;
  final String? semanticLabel;

  double get _cell => compact ? Space.sm : Space.md;
  double get _edge => compact ? Space.md : Space.card;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    var floor = 0.0;
    for (final col in columns) {
      floor += col.width ?? col.minWidth;
    }
    final table = LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxWidth < floor;
        final width = tight ? floor : constraints.maxWidth;
        final body = Semantics(
          container: true,
          explicitChildNodes: true,
          label: semanticLabel,
          child: Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            columnWidths: {
              for (final (i, col) in columns.indexed)
                i: col.width != null
                    ? FixedColumnWidth(col.width!)
                    : col.figures
                    ? MaxColumnWidth(
                        FixedColumnWidth(col.minWidth),
                        const IntrinsicColumnWidth(),
                      )
                    : MaxColumnWidth(
                        FixedColumnWidth(col.minWidth),
                        const FlexColumnWidth(),
                      ),
            },
            children: [
              _header(context, c),
              for (final (i, r) in rows.indexed)
                _row(context, c, r, last: i == rows.length - 1),
            ],
          ),
        );
        if (constraints.maxWidth.isInfinite) {
          return SizedBox(width: floor, child: body);
        }
        // Wider than the page: it slides, and never squeezes a figure.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: IntrinsicWidth(child: body),
          ),
        );
      },
    );
    if (bare) return table;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(
          compact ? Radii.control : Radii.card,
        ),
        border: Border.all(color: c.hairline),
      ),
      child: table,
    );
  }

  EdgeInsetsGeometry _pad(int i, {bool indent = false}) =>
      EdgeInsetsDirectional.only(
        start: i == 0 ? _edge + (indent ? Space.md : 0) : _cell,
        end: i == columns.length - 1 ? _edge : _cell,
        top: compact ? Space.xs + DashMetrics.hair : Space.sm,
        bottom: compact ? Space.xs + DashMetrics.hair : Space.sm,
      );

  TableRow _header(BuildContext context, MadarColors c) => TableRow(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: c.hairline)),
    ),
    children: [
      for (final (i, col) in columns.indexed)
        Container(
          constraints: BoxConstraints(
            minHeight: compact ? 36 : DashMetrics.tableHeader,
          ),
          padding: _pad(i),
          alignment: col.figures
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Semantics(
            header: true,
            label: col.label,
            excludeSemantics: true,
            child: Text(
              col.label.toUpperCase(),
              maxLines: 1,
              softWrap: false,
              style: DashType.tableHeader.copyWith(color: c.textSecondary),
            ),
          ),
        ),
    ],
  );

  TableRow _row(
    BuildContext context,
    MadarColors c,
    DashSheetRow r, {
    required bool last,
  }) {
    final strong = r.kind != DashSheetRowKind.line;
    final group = r.kind == DashSheetRowKind.group;
    final cells = group && r.cells.isEmpty
        ? <Object?>[r.semanticLabel]
        : r.cells;
    return TableRow(
      key: r.key,
      decoration: BoxDecoration(
        color: strong
            ? c.muted.withValues(alpha: 0.4)
            : r.tone?.solid(c).withValues(alpha: 0.08),
        border: last ? null : Border(bottom: BorderSide(color: c.hairline)),
      ),
      children: [
        for (final (i, col) in columns.indexed)
          _tappable(
            context,
            r,
            first: i == 0,
            child: Container(
              constraints: BoxConstraints(
                minHeight: r.onTap != null || !compact
                    ? (compact ? DashMetrics.target : DashMetrics.tableRow)
                    : 40,
              ),
              padding: _pad(i, indent: r.indent),
              alignment: col.figures
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: _content(
                c,
                col,
                i < cells.length ? cells[i] : null,
                strong: strong,
                group: group,
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(
    MadarColors c,
    DashSheetColumn col,
    Object? cell, {
    required bool strong,
    required bool group,
  }) {
    if (cell == null) return const SizedBox.shrink();
    final style =
        (col.figures
                ? (strong ? DashType.monoStrong : DashType.mono)
                : group
                ? DashType.bodyMedium
                : strong
                ? DashType.bodyStrong
                : DashType.body)
            .copyWith(color: c.textPrimary);
    if (cell is Widget) {
      return DefaultTextStyle.merge(style: style, child: cell);
    }
    final v = '$cell';
    return col.figures
        ? Text(
            v,
            softWrap: false,
            textDirection: dashFigureDirection(v),
            style: style,
          )
        : DashDataText(v, style: style);
  }

  /// A row that opens: its first cell is the button a keyboard and a screen
  /// reader find, the whole row takes the tap.
  Widget _tappable(
    BuildContext context,
    DashSheetRow r, {
    required bool first,
    required Widget child,
  }) {
    final tap = r.onTap;
    if (tap == null) return child;
    if (first) {
      final label = r.semanticLabel ?? r.cells.whereType<String>().firstOrNull;
      return DashPressable(
        onTap: tap,
        pressScale: false,
        semanticLabel: label,
        builder: (context, s) => DecoratedBox(
          decoration: BoxDecoration(
            color: s.highlighted || s.focused
                ? context.madarColors.hover.withValues(alpha: 0.5)
                : null,
          ),
          child: child,
        ),
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: tap,
        child: child,
      ),
    );
  }
}
