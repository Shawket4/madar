/// The staff drinks of the period, one row each, newest first (REP-SPL-015…
/// 020, `features/staff-pool/staff-drinks-table.tsx`).
///
/// The note is the reason this table exists: there is no "who is this for"
/// field anywhere in the pool, by design, so the note wraps in full. The
/// money columns read the server's verdict; a drink rung before staff drinks
/// were priced has no figures (a dash and a footnote, never 0), and a till
/// that claimed another comp is marked and says both figures.
library;

import 'package:dashboard_api/dashboard_api.dart' show StaffDrink;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_shared.dart';
import 'staff_drink_money.dart';
import 'staff_drink_order_sheet.dart' show warmStaffDrinkOrder;

/// "Latte · Large × 2": the size when sized, the quantity when more than one.
String staffDrinkItemText(StaffDrink d) {
  final size = d.sizeLabel;
  final label = size != null && size.isNotEmpty
      ? '${d.itemName} · $size'
      : d.itemName;
  return d.quantity > 1 ? '$label × ${d.quantity}' : label;
}

/// The columns, said once for the table and the file. [onOpenOrder] and
/// [showDate] (more than one business day on screen) are the table's.
List<ReportColumn<StaffDrink>> staffDrinkColumns(
  Translator t,
  DashFormat f, {
  bool showDate = false,
  ValueChanged<String>? onOpenOrder,
  ValueChanged<String>? onOrderIntent,
}) {
  final unpricedHint = t('staffPool.unpricedHint');
  final over = t('staffPool.colOver');
  // The size is part of the item's identity here: a large and a single are
  // different costs out of the same pool.
  String item(StaffDrink d) => switch (d.sizeLabel) {
    final size? when size.isNotEmpty => '${d.itemName} · $size',
    _ => d.itemName,
  };
  int? priced(StaffDrink d, int Function(StaffDrinkPriced m) of) =>
      switch (staffDrinkMoney(d)) {
        final StaffDrinkPriced m => of(m),
        StaffDrinkUnpriced() => null,
      };
  return [
    // The business day, not the clock date: a drink poured at 1am belongs to
    // the day the branch is still working through.
    ReportColumn(
      'time',
      t('staffPool.colTime'),
      (d) => d.recordedAt,
      type: ExcelColumnType.dateTime,
      minWidth: showDate ? 208 : 104,
      text: (d) {
        final at = f.fmtTime(d.recordedAt.toIso8601String());
        return showDate ? '${fmtBusinessDate(f, d.businessDate)} · $at' : at;
      },
    ),
    ReportColumn(
      'day',
      t('reports.tills.businessDate'),
      (d) => d.businessDate,
      type: ExcelColumnType.date,
      fileOnly: true,
    ),
    ReportColumn(
      'item',
      t.nItem,
      item,
      title: true,
      minWidth: 176,
      text: staffDrinkItemText,
      cell: (context, d) {
        final text = Text(staffDrinkItemText(d));
        final orderId = d.orderId;
        // A record-only drink has no sale behind it: nothing to open.
        if (onOpenOrder == null || orderId == null) return text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            text,
            _OrderLink(
              label: t('staffPool.viewOrder'),
              onTap: () => onOpenOrder(orderId),
              onIntent: () => onOrderIntent?.call(orderId),
            ),
          ],
        );
      },
    ),
    ReportColumn(
      'quantity',
      t('staffPool.sumDrinks'),
      (d) => d.quantity,
      type: ExcelColumnType.integer,
      total: true,
      fileOnly: true,
    ),
    ReportColumn(
      'note',
      t('staffPool.colNote'),
      (d) => d.note,
      width: 40,
      flex: 3,
      minWidth: 176,
      cell: (context, d) {
        final money = staffDrinkMoney(d);
        final c = context.madarColors;
        // The first strong character decides the note's direction.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            Text(
              d.note,
              textDirection: dashTextDirectionOf(d.note),
              style: DashType.body.copyWith(color: c.textPrimary),
            ),
            if (money is StaffDrinkPriced && money.tillSaid != null)
              Text(
                t(
                  'staffPool.compMismatch',
                  args: {
                    'reported': f.fmtMoney(money.tillSaid),
                    'server': f.fmtMoney(money.comp),
                  },
                ),
                key: const Key('comp-mismatch'),
                style: DashType.small.copyWith(
                  color: DashTone.warning.foreground(c),
                ),
              ),
          ],
        );
      },
    ),
    ReportColumn(
      'comp',
      t('staffPool.colComp'),
      (d) => priced(d, (m) => m.comp),
      type: ExcelColumnType.money,
      total: true,
      // Room for the "Till differs" pill.
      minWidth: 120,
      cell: (context, d) => switch (staffDrinkMoney(d)) {
        StaffDrinkUnpriced() => _Unpriced(hint: unpricedHint),
        final StaffDrinkPriced m => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            Text(dashFigure(f.fmtMoney(m.comp))),
            if (m.tillSaid != null)
              DashStatusPill(
                label: t('staffPool.compMismatchBadge'),
                tone: DashTone.warning,
                small: true,
              ),
          ],
        ),
      },
    ),
    ReportColumn(
      'extras',
      t('staffPool.colExtras'),
      (d) => priced(d, (m) => m.extras),
      type: ExcelColumnType.money,
      total: true,
      minWidth: 136,
      cell: (context, d) => switch (staffDrinkMoney(d)) {
        StaffDrinkUnpriced() => _Unpriced(hint: unpricedHint),
        final StaffDrinkPriced m => Text(dashFigure(f.fmtMoney(m.extras))),
      },
    ),
    ReportColumn(
      'cost',
      t('staffPool.colCost'),
      (d) => d.costMinor,
      type: ExcelColumnType.money,
      total: true,
      minWidth: 104,
    ),
    ReportColumn(
      'overspent',
      over,
      (d) => d.overspent ? over : null,
      minWidth: 152,
      cell: (context, d) => d.overspent
          ? _OverBadge(replay: d.overspentOnReplay)
          : const SizedBox.shrink(),
    ),
  ];
}

/// "—" for a figure an old till never had; its reason on hover and to a
/// screen reader.
class _Unpriced extends StatelessWidget {
  const _Unpriced({required this.hint});

  final String hint;

  @override
  Widget build(BuildContext context) => MadarHoldHint(
    message: hint,
    child: Semantics(
      key: const Key('comp-unpriced'),
      label: hint,
      excludeSemantics: true,
      child: const Text('—'),
    ),
  );
}

/// The destructive "Over allowance" badge, with "· on recount" when the
/// server's recount, not the till, made it an overspend.
class _OverBadge extends ConsumerWidget {
  const _OverBadge({required this.replay});

  final bool replay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fg = DashTone.danger.foreground(c);
    final badge = Container(
      key: const Key('over-badge'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: DashMetrics.hair,
      ),
      decoration: BoxDecoration(
        color: DashTone.danger.wash(c),
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Text(
        t('staffPool.overBadge'),
        style: DashType.smallStrong.copyWith(color: fg),
        softWrap: false,
      ),
    );
    if (!replay) return badge;
    // "· on recount" rides under the badge rather than inside it, so the
    // column fits a desktop row without scrolling sideways.
    return MadarHoldHint(
      message: t('staffPool.overOnReplayHint'),
      semantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        spacing: DashMetrics.hair,
        children: [
          badge,
          Text(
            t('staffPool.overOnReplay'),
            style: DashType.small.copyWith(
              color: fg.withValues(alpha: 1 - Opacities.subtle),
            ),
          ),
        ],
      ),
    );
  }
}

/// "View order": a quiet link under the item, 44 tall to the finger.
class _OrderLink extends StatelessWidget {
  const _OrderLink({
    required this.label,
    required this.onTap,
    required this.onIntent,
  });

  final String label;
  final VoidCallback onTap;

  /// Warms the sale's read the sheet makes.
  final VoidCallback onIntent;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      onIntent: onIntent,
      semanticLabel: label,
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: DashMetrics.target),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          child: Text(
            label,
            style: DashType.small.copyWith(
              color: s.hovered || s.focused ? c.textPrimary : c.textSecondary,
              fontWeight: FontWeight.w400,
              decoration: TextDecoration.underline,
              decorationColor: c.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
