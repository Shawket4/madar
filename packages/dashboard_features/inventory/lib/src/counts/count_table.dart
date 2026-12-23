/// The count's table (the editor and the variance report): the kit's
/// [DashSheetTable] with the count's column widths and cells.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show Bidi;

import '../shared/inventory_labels.dart';
import 'counts_data.dart';

/// Column widths (cell padding included).
abstract final class CountWidths {
  /// The ingredient column's floor before the table scrolls sideways.
  static const double name = Space.xxl * 7;
  static const double book = Space.xxl * 5;

  /// `w-28` input plus padding.
  static const double input = Space.xxl * 4 + Space.lg;
  static const double figure = Space.xxl * 4;
  static const double value = Space.xxl * 4 + Space.sm;

  /// `w-44` select plus padding.
  static const double reason = Space.xxl * 6 + Space.sm;

  /// The variance report's read-only columns (they fit its 896 wide
  /// dialog).
  static const double reportBook = Space.xxl * 4 + Space.sm;
  static const double reportFigure = Space.xxl * 3 + Space.sm;
  static const double reportReason = Space.xxl * 4 + Space.lg;
}

/// The count table's column: figures sit at the end.
DashSheetColumn countColumn(String label, {double? width, bool end = false}) =>
    DashSheetColumn(
      label,
      figures: end,
      width: width,
      minWidth: CountWidths.name,
    );

/// A figure cell: mono, tabular, isolated like the web's `<bdi>` (its
/// first strong letter decides: money in Arabic reads right-to-left, a bare
/// figure left-to-right).
class CountFigure extends StatelessWidget {
  const CountFigure(this.text, {this.color, super.key});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textDirection: Bidi.startsWithRtl(text)
        ? TextDirection.rtl
        : TextDirection.ltr,
    maxLines: 1,
    style: DashType.mono.copyWith(
      color: color ?? context.madarColors.textPrimary,
    ),
  );
}

/// A difference's colour: danger below zero, success above, else none.
Color? countDifferenceColor(MadarColors c, num? diff) => diff == null
    ? null
    : diff < 0
    ? DashTone.danger.foreground(c)
    : diff > 0
    ? DashTone.success.foreground(c)
    : null;

/// The ingredient cell: the name, its pills, the category under it.
class CountNameCell extends StatelessWidget {
  const CountNameCell({
    required this.name,
    required this.category,
    this.pills = const [],
    super.key,
  });

  final String name;
  final String category;
  final List<Widget> pills;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs / 2,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              name,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            ...pills,
          ],
        ),
        Text(category, style: DashType.small.copyWith(color: c.textSecondary)),
      ],
    );
  }
}

/// Book stock with its unit, and "was X at start" when it moved since the
/// count opened.
class CountBookCell extends ConsumerWidget {
  const CountBookCell({
    required this.book,
    required this.opening,
    required this.unit,
    super.key,
  });

  final num book;
  final num opening;
  final String unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        CountFigure(qtyWithUnit(f, book, unit)),
        if (movedSinceStart(book, opening))
          Text(
            t(
              'inventory.stocktakes.atStart',
              args: {'qty': ltr(f.fmtNumber(opening))},
            ),
            textAlign: TextAlign.end,
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
      ],
    );
  }
}
