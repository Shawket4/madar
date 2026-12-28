/// A report table's columns, said once: the table shows and sorts by the
/// value, and the file carries it (the web's `frame/columns.tsx`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

/// What the file carries where the screen's reading doesn't suit it (minutes
/// shown as "2h 05m").
class ReportFileCell<R> {
  const ReportFileCell({required this.value, this.header, this.type});

  final String? header;
  final Object? Function(R row) value;
  final ExcelColumnType? type;
}

class ReportColumn<R> {
  const ReportColumn(
    this.id,
    this.header,
    this.value, {
    this.type = ExcelColumnType.text,
    this.text,
    this.cell,
    this.total = false,
    this.title = false,
    this.strong = false,
    this.file,
    this.fileOnly = false,
    this.width,
    this.minWidth,
    this.flex,
  });

  final String id;
  final String header;

  /// The raw figure: piastres, a count, a 0..1 ratio, an ISO instant
  /// ([ExcelColumnType.dateTime]), a calendar day ([ExcelColumnType.date]),
  /// words. Null = not known.
  final Object? Function(R row) value;

  /// Decides how it reads on screen and in the file.
  final ExcelColumnType type;

  /// Its words on screen, when the type's own reading doesn't say it.
  final String Function(R row)? text;

  /// A cell of its own (a badge, a link). The file keeps [value].
  final Widget Function(BuildContext context, R row)? cell;

  /// Added up in the file's totals row.
  final bool total;

  /// Heads the row's card on a phone.
  final bool title;

  /// The figure the row is about.
  final bool strong;
  final ReportFileCell<R>? file;

  /// In the file alone: the table has no room for it.
  final bool fileOnly;

  /// The file's column width.
  final double? width;
  final double? minWidth;
  final int? flex;

  /// What the file carries for [row]. Read inside the class, where `R` is
  /// known: rows typed more loosely than the columns (`(String, dynamic)`
  /// beside `(String, int)`) threw when a sheet called [value] from outside.
  Object? fileValue(Object? row) => (file?.value ?? value)(row as R);

  bool get numeric => switch (type) {
    ExcelColumnType.money ||
    ExcelColumnType.moneyRaw ||
    ExcelColumnType.number ||
    ExcelColumnType.integer ||
    ExcelColumnType.percent ||
    ExcelColumnType.quantity => true,
    _ => false,
  };

  String read(DashFormat f, R row) {
    if (text case final own?) return own(row);
    final v = value(row);
    if (v == null || v == '') return '—';
    return switch (type) {
      ExcelColumnType.money => f.fmtMoney(v as num),
      ExcelColumnType.percent => f.fmtPercent(v as num),
      ExcelColumnType.number ||
      ExcelColumnType.integer ||
      ExcelColumnType.quantity => f.fmtNumber(v as num),
      ExcelColumnType.date => fmtBusinessDay(f, v as String),
      ExcelColumnType.dateTime => f.fmtDateTime(v),
      _ => '$v',
    };
  }
}

/// `fmtDate` of a calendar day ("2026-09-18"), which no zone may move.
String fmtBusinessDay(DashFormat f, String ymd) {
  final day = DateTime.tryParse(ymd.length >= 10 ? ymd.substring(0, 10) : ymd);
  if (day == null) return ymd;
  return f.fmtDate(
    isoString(wallClock(f.timezone, day.year, day.month - 1, day.day, 12)),
  );
}

/// The key of one cell of a report's table.
ValueKey<String> reportCellKey(Object row, String column) =>
    ValueKey('cell:$row:$column');

/// A cell of words, or of a figure, in the table's own style.
class _PlainCell extends StatelessWidget {
  const _PlainCell(this.text, {required this.figure});

  final String text;
  final bool figure;

  @override
  Widget build(BuildContext context) => figure
      ? Text(dashFigure(text), maxLines: 1, softWrap: false)
      : MadarClippedText(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          // Free text reads in its own direction.
          textDirection: dashTextDirectionOf(text),
        );
}

/// The table's columns; their cells are keyed by [rowKey] when given.
List<DashColumn<R>> tableColumns<R>(
  DashFormat f,
  List<ReportColumn<R>> cols, {
  Object Function(R row)? rowKey,
}) => [
  for (final c in cols)
    if (!c.fileOnly)
      DashColumn<R>(
        id: c.id,
        label: c.header,
        numeric: c.numeric,
        hideable: !c.title,
        phone: c.title ? DashPhoneRole.title : DashPhoneRole.auto,
        flex: c.flex ?? (c.title ? 2 : 1),
        minWidth:
            c.minWidth ??
            switch (c.type) {
              ExcelColumnType.money => 144,
              ExcelColumnType.dateTime => 176,
              ExcelColumnType.integer || ExcelColumnType.percent => 96,
              _ => c.title ? 160 : 120,
            },
        // What a search matches: the value itself, never its formatted words.
        text: (r) => _searched(c.value(r)),
        // Null is "not known": those rows sink either way.
        sortValue: (r) => switch (c.value(r)) {
          final num n => n,
          final DateTime at => at.millisecondsSinceEpoch,
          final String s when s.isNotEmpty => s.toLowerCase(),
          _ => null,
        },
        sortable: true,
        figure: c.numeric ? (r) => c.read(f, r) : null,
        cell: (context, r) => KeyedSubtree(
          key: rowKey == null ? null : reportCellKey(rowKey(r), c.id),
          child: switch (c.cell) {
            final own? => own(context, r),
            _ when c.title || c.strong => ReportStrong(
              c.read(f, r),
              mono: c.numeric,
            ),
            _ => _PlainCell(c.read(f, r), figure: c.numeric),
          },
        ),
      ),
];

String _searched(Object? value) => switch (value) {
  null => '',
  final DateTime at => at.toIso8601String(),
  final other => '$other'.replaceAll(_marks, ''),
};

/// The row's name, or the figure it is about.
class ReportStrong extends StatelessWidget {
  const ReportStrong(this.text, {this.mono = false, super.key});

  final String text;
  final bool mono;

  @override
  Widget build(BuildContext context) => Text(
    mono ? dashFigure(text) : text,
    style: (mono ? DashType.monoStrong : DashType.bodyMedium).copyWith(
      color: context.madarColors.textPrimary,
    ),
  );
}

double _fileWidth(ExcelColumnType type) => switch (type) {
  ExcelColumnType.money => 16,
  ExcelColumnType.dateTime => 20,
  ExcelColumnType.text => 24,
  _ => 14,
};

/// Invisible direction marks some formatters add: a file holds plain text.
final RegExp _marks = RegExp('[\u2066-\u2069\u200e\u200f]');

/// One sheet of a report's file, from the same columns.
ExcelSheet<R> sheetOf<R>(
  String name,
  List<ReportColumn<R>> cols,
  List<R> rows, {
  String? subtitle,
  List<ExcelStat> stats = const [],
}) => ExcelSheet<R>(
  name: name.length > 31 ? name.substring(0, 31) : name,
  title: name,
  subtitle: subtitle,
  stats: stats,
  rows: rows,
  totals: cols.any((c) => c.total),
  columns: [
    for (final c in cols)
      ExcelColumn<R>(
        header: c.file?.header ?? c.header,
        accessor: (r) {
          final v = c.fileValue(r);
          return v is String ? v.replaceAll(_marks, '') : v;
        },
        // A calendar day goes as it came: as a date it would be read as an
        // instant and could move a day.
        type: switch (c.file?.type ?? c.type) {
          ExcelColumnType.date => ExcelColumnType.text,
          final type => type,
        },
        width: c.width ?? _fileWidth(c.file?.type ?? c.type),
        total: c.total,
      ),
  ],
);
