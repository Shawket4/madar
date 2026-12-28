/// Sales ▸ Items: what sold, items and add-ons, each ranked. Items carry a
/// picture and category, units, item sales, share, today's menu price and the
/// average extra; sortable, searchable, filtered by category.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        AddonSalesRow,
        AssetGroupRefReadyGroupRef,
        BranchSalesReport,
        CategorySales,
        CombinedItemSalesRow,
        ItemSales,
        MenuItemFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_shared.dart';
import 'addon_choice.dart';
import '../frame/frame.dart';
import 'sales_reads.dart';
import 'rank_table.dart';

DashEmptyState _noData(Translator t) =>
    DashEmptyState(title: t('analytics.noData'), framed: false);

// ── Items ─────────────────────────────────────────────────────────────────

/// One line of the Items table: the combined units sold (the tab's own read,
/// `items-combined`, combos included) with what the period's sales report
/// says of the item sold on its own (revenue, units, category, what was paid
/// on top of the size's price) and the menu's picture and price. Every figure
/// is one a current read returns; none is estimated.
@immutable
class OpsItemRow {
  const OpsItemRow({
    required this.id,
    required this.rank,
    required this.name,
    required this.names,
    required this.category,
    required this.imageUrl,
    required this.quantity,
    required this.revenue,
    required this.share,
    required this.priceMin,
    required this.priceMax,
    required this.avgExtra,
  });

  final String id;

  /// 1-based, by units sold (the read's order).
  final int rank;
  final String name;

  /// Every name it was sold under in the period, for search.
  final List<String> names;

  /// The category's shown name: the sales report's, else the menu's category
  /// as the report names it; null when neither has one.
  final String? category;
  final String? imageUrl;

  /// Units sold, combos included.
  final int quantity;

  /// Revenue of the item sold on its own (the sales report's); null ("—",
  /// never 0) when the report does not list the item.
  final int? revenue;

  /// [revenue] over the table's revenue, 0..1; null with [revenue].
  final double? share;

  /// The menu's price today (piastres): the cheapest and dearest active
  /// size (equal for a one-size item); null when the menu does not list it.
  final int? priceMin;
  final int? priceMax;

  /// Per unit sold on its own, what was paid on top of the menu price of
  /// the size bought (add-ons, swaps, optional fields; before discounts),
  /// piastres: the sales report's `extras_total` over `quantity_sold`.
  /// Null when the report does not list the item or predates the field.
  final int? avgExtra;
}

/// `n / d` rounded half away from zero (the server's `avg_extra` rule).
int opsRoundedDiv(int n, int d) {
  final q = (2 * n.abs() + d) ~/ (2 * d);
  return n < 0 ? -q : q;
}

/// An item's menu price range today: its active sizes (`all_sizes`, which
/// keeps a one-size item's `one_size` row; else the legacy `sizes`), else
/// its base price.
(int, int) opsMenuPriceRange(MenuItemFull m) {
  final sizes = [
    for (final s in m.allSizes ?? m.sizes)
      if (s.isActive) s.priceOverride,
  ];
  if (sizes.isEmpty) return (m.basePrice, m.basePrice);
  sizes.sort();
  return (sizes.first, sizes.last);
}

/// The menu's picture of an item: a ready asset group's tile, else the legacy
/// address (`menuImageUrl`).
String? opsMenuImageUrl(MenuItemFull? m) {
  final image = m?.image;
  if (image is AssetGroupRefReadyGroupRef) {
    final v = image.value.variants;
    final url = (v.tile ?? v.thumb ?? v.full)?.url;
    if (url != null && url.isNotEmpty) return url;
  }
  final legacy = m?.imageUrl;
  return legacy == null || legacy.isEmpty ? null : legacy;
}

/// The Items table's rows, in rank order.
List<OpsItemRow> opsItemRows({
  required List<CombinedItemSalesRow> items,
  required BranchSalesReport? sales,
  required List<MenuItemFull>? menu,
  required String lang,
}) {
  // The report, by item. An item renamed mid-window is listed once per
  // name: its figures are summed (an extra only when every row has one).
  final sold = <String, _Sold>{};
  // Category names by id, for items the report does not list.
  final categoryName = <String, String>{};
  for (final cat in sales?.byCategory ?? const <CategorySales>[]) {
    final name = cat.categoryName == null
        ? null
        : translatedName(cat.categoryName!, cat.categoryNameTranslations, lang);
    final id = cat.categoryId;
    if (id != null && name != null) categoryName[id] = name;
    for (final ItemSales it in cat.items) {
      final prev = sold[it.menuItemId];
      final extras = it.extrasTotal;
      sold[it.menuItemId] = (
        revenue: (prev?.revenue ?? 0) + it.revenue,
        units: (prev?.units ?? 0) + it.quantitySold,
        extras: prev != null && prev.extras == null
            ? null
            : (extras == null ? null : (prev?.extras ?? 0) + extras),
        category: prev?.category ?? name,
      );
    }
  }
  final byId = {for (final m in menu ?? const <MenuItemFull>[]) m.id: m};
  // The items read, by item, for the same reason; the first name is the one
  // that sold most.
  final byItem = groupBy(items, (r) => r.itemId);
  final units = byItem.map(
    (id, rows) => MapEntry(id, rows.map((r) => r.totalQty).sum),
  );
  final merged = [for (final rows in byItem.values) rows.first];
  mergeSort(
    merged,
    compare: (a, b) => units[b.itemId]!.compareTo(units[a.itemId]!),
  );
  final total = byItem.keys.fold<int>(
    0,
    (s, id) => s + (sold[id]?.revenue ?? 0),
  );
  return [
    for (final (i, r) in merged.indexed)
      () {
        final s = sold[r.itemId];
        final revenue = s?.revenue;
        final soldAlone = s?.units ?? 0;
        final extras = s?.extras;
        final m = byId[r.itemId];
        final price = m == null ? null : opsMenuPriceRange(m);
        return OpsItemRow(
          id: r.itemId,
          rank: i + 1,
          name: translatedName(r.itemName, r.itemNameTranslations, lang),
          names: [
            for (final x in byItem[r.itemId]!)
              translatedName(x.itemName, x.itemNameTranslations, lang),
          ],
          category: s?.category ?? categoryName[m?.categoryId],
          imageUrl: opsMenuImageUrl(m),
          quantity: units[r.itemId]!,
          revenue: revenue,
          share: revenue == null ? null : (total > 0 ? revenue / total : 0),
          priceMin: price?.$1,
          priceMax: price?.$2,
          avgExtra: extras != null && soldAlone > 0
              ? opsRoundedDiv(extras, soldAlone)
              : null,
        );
      }(),
  ];
}

typedef _Sold = ({int revenue, int units, int? extras, String? category});

/// A price range in the app's money format: one price, or "min–max" with
/// the currency said once, placed where `fmtMoney` puts it
/// (`EGP 55.00–75.00` / `55.00–75.00 ج.م`, the figures one LTR run); "—"
/// with none.
String opsPriceRangeText(DashFormat f, int? min, int? max) {
  if (min == null || max == null) return '—';
  if (min == max) return f.fmtMoney(min);
  String bare(int v) =>
      f.fmtMoney(v, currency: false).replaceAll(RegExp('[\u2066\u2069]'), '');
  final range = '${bare(min)}–${bare(max)}';
  return f.isArabic
      ? '${ltr(range)} ${f.currencyLabel()}'
      : '${f.currencyLabel()} $range';
}

const String _allCategories = '__all__';

class SalesItemsTab extends ConsumerStatefulWidget {
  const SalesItemsTab({super.key});

  @override
  ConsumerState<SalesItemsTab> createState() => _SalesItemsTabState();
}

class _SalesItemsTabState extends ConsumerState<SalesItemsTab> {
  String _query = '';
  String _category = _allCategories;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final lang = ref.watch(localeProvider);
    final c = context.madarColors;
    final scope = ref.watch(currentScopeProvider);
    final items = ref.watch(opsItemsProvider(scope.opsRange));
    final addons = ref.watch(opsAddonsProvider(scope.opsRange));
    // The Overview's read (same key, so one cache): revenue and category.
    final salesKey = scope.opsSales(
      excludeItemsParam(ref.watch(excludedItemsProvider(scope.orgId))),
    );
    final sales = ref.watch(opsSalesProvider(salesKey));
    // Pictures and menu prices: the table never waits for them, nor fails
    // with them.
    final org = scope.orgId;
    final menu = org == null ? null : ref.watch(opsMenuFullProvider(org));
    final strong = DashType.monoStrong.copyWith(color: c.textPrimary);
    final figures = DashType.mono.copyWith(color: c.textPrimary);

    final all = opsItemRows(
      items: items.value ?? const [],
      sales: sales.value,
      menu: menu?.value,
      lang: lang,
    );
    final categories = {
      for (final r in all)
        if (r.category != null) r.category!,
    }.toList()..sort();
    final category = categories.contains(_category)
        ? _category
        : _allCategories;
    final q = _query.trim().toLowerCase();
    final rows = [
      for (final r in all)
        if ((category == _allCategories || r.category == category) &&
            (q.isEmpty || r.names.any((n) => n.toLowerCase().contains(q))))
          r,
    ];
    final topShare = all.fold<double>(
      0,
      (m, r) => (r.share ?? 0) > m ? r.share! : m,
    );
    final itemsFailed = items.failed || sales.failed;
    final itemsLoading = items.awaitingFirst || sales.awaitingFirst;
    void retryItems() {
      if (items.failed) ref.invalidate(opsItemsProvider(scope.opsRange));
      if (sales.failed) ref.invalidate(opsSalesProvider(salesKey));
    }

    final sold = t('reports.operations.ranked.sold');
    final share = t('reports.operations.ranked.share');
    final itemsTitle = t.reportTab('items');
    final addonsTitle = t('reports.sales.addons');

    // The tables are top-N cuts: the file asks again for the most the
    // endpoints give, so it is the period, not the leaderboard.
    Future<List<AnyExcelSheet>> sheets(DashExportPick pick) async {
      final api = ref.read(exportApiProvider).reports;
      final (from, to) = (DateTime.parse(scope.from), DateTime.parse(scope.to));
      final id = scope.scopeBranchId;
      final both = await Future.wait<List<Object>>([
        api.branchCombinedItemSales(
          branchId: id,
          from: from,
          to: to,
          limit: reportExportLimit,
        ),
        api.branchAddonSales(
          branchId: id,
          from: from,
          to: to,
          limit: reportExportLimit,
        ),
      ]);
      return [
        sheetOf<OpsItemRow>(
          itemsTitle,
          [
            ReportColumn('name', t.nItem, (r) => r.name, width: 32),
            ReportColumn('category', t.nCategory, (r) => r.category),
            ReportColumn(
              'sold',
              sold,
              (r) => r.quantity,
              type: ExcelColumnType.number,
              total: true,
            ),
            ReportColumn(
              'sales',
              t.nItemSales,
              (r) => r.revenue,
              type: ExcelColumnType.money,
              total: true,
            ),
            ReportColumn(
              'share',
              share,
              (r) => r.share,
              type: ExcelColumnType.percent,
            ),
          ],
          opsItemRows(
            items: both[0].cast<CombinedItemSalesRow>(),
            sales: sales.value,
            menu: menu?.value,
            lang: lang,
          ),
        ),
        sheetOf<AddonSalesRow>(addonsTitle, [
          ReportColumn(
            'name',
            t('reports.operations.ranked.addon'),
            (r) => translatedName(r.addonName, r.addonNameTranslations, lang),
            width: 32,
          ),
          ReportColumn(
            'choice',
            t('reports.choices.choice'),
            (r) => opsChoiceLabel(t, r, lang),
          ),
          ReportColumn(
            'amount',
            t('reports.choices.amount'),
            (r) => opsDoseExportText(r, lang),
            width: 18,
          ),
          ReportColumn(
            'sold',
            sold,
            (r) => r.quantitySold,
            type: ExcelColumnType.number,
            total: true,
          ),
          ReportColumn(
            'sales',
            t.nItemSales,
            (r) => r.revenue,
            type: ExcelColumnType.money,
            total: true,
          ),
        ], both[1].cast<AddonSalesRow>()),
      ];
    }

    final toolbar = Padding(
      padding: tableToolbarPadding(context),
      child: Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DashSearchInput(
            key: const ValueKey('ops-items-search'),
            value: _query,
            width: DashBreakpoints.isPhone(context)
                ? double.infinity
                : DashMetrics.searchWidth,
            placeholder: t('common.search'),
            onChanged: (v) => setState(() => _query = v),
          ),
          if (categories.length > 1)
            DashSelect<String>(
              key: const ValueKey('ops-items-category'),
              expand: false,
              minWidth: 160,
              semanticLabel: t('common.category'),
              value: category,
              options: [
                DashOption(
                  value: _allCategories,
                  label: t('menu.allCategories'),
                ),
                for (final name in categories)
                  DashOption(value: name, label: name),
              ],
              onChanged: (v) => setState(() => _category = v),
            ),
        ],
      ),
    );

    final table = OpsRankTable<OpsItemRow>(
      key: const ValueKey('ops-items-table'),
      rows: rows,
      rowKey: (r) => r.id,
      loading: itemsLoading,
      empty: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xl),
        child: _noData(t),
      ),
      initialSort: (columnId: 'quantity', descending: true),
      sortedAscendingLabel: t('analytics.sortedAscending'),
      sortedDescendingLabel: t('analytics.sortedDescending'),
      lead: OpsRankColumn<OpsItemRow>(
        id: 'item',
        label: t.nItem,
        width: 280,
        sortValue: (r) => r.name.toLowerCase(),
        cell: (context, r) => _ItemCell(row: r),
      ),
      columns: [
        OpsRankColumn<OpsItemRow>(
          id: 'quantity',
          label: sold,
          width: 96,
          numeric: true,
          sortValue: (r) => r.quantity,
          cell: (context, r) =>
              Text(dashFigure(fmtNum(f, r.quantity)), style: figures),
        ),
        OpsRankColumn<OpsItemRow>(
          id: 'revenue',
          label: t.nItemSales,
          width: 168,
          numeric: true,
          sortValue: (r) => r.revenue,
          cell: (context, r) => Text(
            r.revenue == null ? '—' : dashFigure(f.fmtMoney(r.revenue!)),
            maxLines: 1,
            softWrap: false,
            style: strong,
          ),
        ),
        OpsRankColumn<OpsItemRow>(
          id: 'share',
          label: t('analytics.share'),
          width: 176,
          numeric: true,
          sortValue: (r) => r.share,
          cell: (context, r) => Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: OpsShareBar(
                  // Against the biggest share, so a long tail still reads.
                  fraction: topShare > 0 ? (r.share ?? 0) / topShare : 0,
                  color: opsChartColor(c, 0),
                ),
              ),
              SizedBox(
                width: Space.xxl + Space.md,
                child: Text(
                  r.share == null ? '—' : dashFigure(f.fmtPercent(r.share!)),
                  textAlign: TextAlign.end,
                  style: DashType.mono.copyWith(
                    fontSize: 12,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        OpsRankColumn<OpsItemRow>(
          id: 'price',
          label: t('common.price'),
          width: 184,
          numeric: true,
          sortValue: (r) => r.priceMin,
          cell: (context, r) => Text(
            r.priceMin == null
                ? '—'
                : dashFigure(opsPriceRangeText(f, r.priceMin, r.priceMax)),
            maxLines: 1,
            softWrap: false,
            style: figures,
          ),
        ),
        OpsRankColumn<OpsItemRow>(
          id: 'avg_extra',
          label: t('reports.operations.ranked.avgExtra'),
          width: 136,
          numeric: true,
          sortValue: (r) => r.avgExtra,
          cell: (context, r) => Text(
            r.avgExtra == null ? '—' : dashFigure(f.fmtMoney(r.avgExtra!)),
            maxLines: 1,
            softWrap: false,
            style: figures,
          ),
        ),
      ],
    );

    return ReportStack(
      children: [
        ReportExport(
          title: itemsTitle,
          sheets: sheets,
          sheetNames: [itemsTitle, addonsTitle],
          enabled: items.value != null && sales.value != null,
        ),
        TableCard(
          title: itemsTitle,
          failed: itemsFailed,
          loading: itemsLoading,
          retrying: items.isLoading || sales.isLoading,
          onRetry: retryItems,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [toolbar, table],
          ),
        ),
        TableCard(
          title: addonsTitle,
          failed: addons.failed,
          loading: addons.awaitingFirst,
          retrying: addons.isLoading,
          onRetry: () => ref.invalidate(opsAddonsProvider(scope.opsRange)),
          child: DashDataTable<AddonSalesRow>(
            key: const ValueKey('ops-addons-table'),
            framed: false,
            toolbarPadding: tableToolbarPadding(context),
            rows: opsGroupByChoice(t, addons.value ?? const [], lang),
            rowKey: opsAddonRowKey,
            loading: addons.awaitingFirst,
            empty: _noData(t),
            columns: [
              DashColumn<AddonSalesRow>(
                id: 'name',
                label: t('common.name'),
                phone: DashPhoneRole.title,
                flex: 3,
                text: (r) =>
                    translatedName(r.addonName, r.addonNameTranslations, lang),
                cell: (context, r) => MadarClippedText(
                  translatedName(r.addonName, r.addonNameTranslations, lang),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ),
              DashColumn<AddonSalesRow>(
                id: 'choice',
                label: t('reports.choices.choice'),
                flex: 2,
                text: (r) => opsChoiceLabel(t, r, lang),
              ),
              if (opsHasDose(addons.value ?? const []))
                DashColumn<AddonSalesRow>(
                  id: 'dose',
                  label: t('reports.choices.amount'),
                  numeric: true,
                  text: (r) => opsDoseText(f, r, lang),
                ),
              DashColumn<AddonSalesRow>(
                id: 'sold',
                label: sold,
                numeric: true,
                text: (r) => fmtNum(f, r.quantitySold),
              ),
              DashColumn<AddonSalesRow>(
                id: 'revenue',
                label: t.nItemSales,
                numeric: true,
                text: (r) => f.fmtMoney(r.revenue),
                figure: (r) => f.fmtMoney(r.revenue),
                cell: (context, r) =>
                    Text(dashFigure(f.fmtMoney(r.revenue)), style: strong),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A share as an inline bar in the revenue colour, growing from 0 when it
/// first shows (instant under reduced motion). Decorative: the % beside it
/// says the figure.
class OpsShareBar extends StatelessWidget {
  const OpsShareBar({required this.fraction, required this.color, super.key});

  /// 0..1 of the bar's track.
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return ExcludeSemantics(
      child: Container(
        height: DashMetrics.progress,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.muted,
          borderRadius: BorderRadius.circular(Radii.pill),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: fraction.clamp(0, 1).toDouble()),
            duration: DashMotion.of(context, DashMotion.slow),
            curve: DashMotion.ease,
            builder: (context, v, _) => FractionallySizedBox(
              widthFactor: v,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(Radii.pill),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rank, picture, name and category.
class _ItemCell extends StatelessWidget {
  const _ItemCell({required this.row});

  final OpsItemRow row;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    const size = Space.xxl;
    final glyph = Center(
      child: DashIcon('image', size: IconSize.sm, color: c.textSecondary),
    );
    final url = row.imageUrl;
    return Row(
      spacing: Space.sm,
      children: [
        SizedBox(
          width: Space.lg + Space.xs,
          child: Text(
            dashFigure('${row.rank}'),
            textAlign: TextAlign.end,
            style: DashType.mono.copyWith(fontSize: 12, color: c.textSecondary),
          ),
        ),
        Container(
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.muted,
            borderRadius: BorderRadius.circular(Radii.control),
          ),
          child: url == null
              ? glyph
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => glyph,
                ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              MadarClippedText(
                row.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              if (row.category != null)
                MadarClippedText(
                  row.category!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
