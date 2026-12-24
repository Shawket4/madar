// Combined categories on the Sell screen: a selling shortcut (POS only).
//
// A combined category is one more entry of the category row (a box in Fast
// mode, a chip in Standard) that opens every item of several categories,
// category by category under a small heading. Which ones this till shows,
// their order, what each contains and where they stand in the row are the
// core's answers (madar-shared's `combined` rule over the local rows):
// `OrderState.combinedCategories` and `OrderState.categoryRow`. This file only
// draws the page one opens; the row's entries are drawn in sell_screen.dart.
part of 'sell_screen.dart';

/// The category row's entry kinds, as the core names them.
const String kRowCombined = 'combined';

/// The tile grid's columns and tile height for a menu column [width] wide
/// (gutters included): a category's grid (`_Catalog`'s `delegateFor`, which
/// this restates), for each section of a combined category. The size matrix
/// holds the two to the same tile width.
SliverGridDelegate _sellGridDelegate(
  MadarLayout layout,
  double width,
  TextScaler textScaler,
) {
  final usable = width - layout.gutter * 2;
  final columns = sellGridColumns(
    usable,
    compact: layout.isTablet && usable < Responsive.sellGridCompact,
  );
  final tileWidth = (usable - kSellTileGap * (columns - 1)) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    // Height from the width AND the text scale: a larger type setting
    // grows the card instead of clipping its second line.
    mainAxisExtent: sellTileExtent(tileWidth, textScaler),
    mainAxisSpacing: kSellTileGap,
    crossAxisSpacing: kSellTileGap,
  );
}

/// What a combined category opens: every item of its member categories, laid
/// out category by category in the manager's order, each under a small
/// heading that is the category's name. The sections and their items are the
/// core's (madar-shared's rule); this draws them with the catalog's own tiles
/// and grid, in one scroll.
class _CombinedCatalog extends ConsumerWidget {
  const _CombinedCatalog({
    required this.tableId,
    required this.combinedId,
    required this.onItemTap,
    required this.onItemLongPress,
  });

  final String? tableId;
  final String combinedId;
  final void Function(MenuItemView item, Offset origin) onItemTap;
  final ValueChanged<MenuItemView> onItemLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final notifier = ref.read(orderProvider.notifier);
    final colors = context.madarColors;
    final layout = MadarLayout.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final currency = ref.watch(orderProvider.select((s) => s.currency));
    final combined = ref.watch(
      orderProvider.select((s) => s.combinedById(combinedId)),
    );
    final items = ref.watch(orderProvider.select((s) => s.menuItems));
    final cartLines = ref.watch(cartProvider(tableId).select((c) => c.lines));
    final sections = combined?.sections ?? const <CombinedSectionView>[];
    final byId = {for (final i in items) i.id: i};
    int inCart(String id) =>
        cartLines.where((l) => l.itemId == id).fold(0, (n, l) => n + l.qty);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final itemsWord = bridge.tr(key: 'order.items');
    return LayoutBuilder(
      builder: (context, box) {
        final delegate = _sellGridDelegate(layout, box.maxWidth, textScaler);
        return CustomScrollView(
          key: PageStorageKey('sell-combined-$combinedId'),
          slivers: [
            for (final (n, section) in sections.indexed) ...[
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  layout.gutter,
                  n == 0 ? layout.gutter : Space.sm,
                  layout.gutter,
                  Space.sm,
                ),
                sliver: SliverToBoxAdapter(
                  child: MadarSectionHeader(
                    key: ValueKey('combined-heading-${section.categoryId}'),
                    text: section.name,
                    trailing: Text(
                      '${section.itemIds.length} $itemsWord',
                      style: MadarType.bodySm.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  layout.gutter,
                  0,
                  layout.gutter,
                  layout.gutter,
                ),
                sliver: SliverGrid.builder(
                  gridDelegate: delegate,
                  itemCount: section.itemIds.length,
                  itemBuilder: (context, i) {
                    final item = byId[section.itemIds[i]];
                    if (item == null) return const SizedBox.shrink();
                    return SellTile(
                      item: item,
                      currency: currency,
                      inCart: inCart(item.id),
                      accent: hexColor(
                        notifier.categoryStyle(section.name, dark: dark).accent,
                      ),
                      badge: !kEdition && item.kind == 'combo'
                          ? bridge.tr(key: 'combo.badge')
                          : null,
                      onTap: (origin) => onItemTap(item, origin),
                      onLongPress: () => onItemLongPress(item),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
