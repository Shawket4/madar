// The menu under category headings (owner, 2026-12-04).
//
// A grid that shows more than one category at once (the Sell screen's "All")
// shows each category's items as a block under a small heading with the
// category's name.
//
// The ORDER is the core's, never this file's. The core lists the menu by
// category in the manager's order, then A to Z in the till's language, with
// the items whose category holds no place (none, deleted, switched off) at the
// end (madar-shared's rule, madar-core `menu::in_menu_order`). This file only
// reads that list from the top and starts a new heading where the category
// changes. It does not sort, and it does not move an item.
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// One block of the menu: a run of items under one heading.
@immutable
class MenuSection {
  const MenuSection({
    required this.categoryId,
    required this.title,
    required this.items,
  });

  /// The category the block is headed by; null for the block of items whose
  /// category is not on the menu.
  final String? categoryId;

  /// The heading: the category's name as the till shows it.
  final String title;

  /// The block's items, in the order the core listed them.
  final List<MenuItemView> items;
}

/// [items] (already in the core's order) cut into the blocks they come in.
///
/// A block is headed by a category the till shows (an active one of
/// [categories], the same test the category chips and boxes use); the items
/// whose category it does not show share one block headed [otherTitle]. A new
/// block starts wherever the heading changes from the item before, so the
/// blocks are exactly the runs of the list as given.
List<MenuSection> menuSections({
  required List<MenuItemView> items,
  required List<CategoryView> categories,
  required String otherTitle,
}) {
  final shown = {
    for (final c in categories)
      if (c.isActive) c.id: c.name,
  };
  final sections = <MenuSection>[];
  String? openId;
  var open = <MenuItemView>[];
  for (final item in items) {
    final id = shown.containsKey(item.categoryId) ? item.categoryId : null;
    if (sections.isEmpty || id != openId) {
      openId = id;
      open = <MenuItemView>[];
      sections.add(
        MenuSection(
          categoryId: id,
          title: id == null ? otherTitle : shown[id]!,
          items: open,
        ),
      );
    }
    open.add(item);
  }
  return sections;
}

/// Where the items whose category the till does not show are opened from, when
/// the menu is a page of categories: no category's id.
const String kOtherItems = 'other-items';

/// The items on sale whose category the till does not show (none, deleted or
/// switched off), by the rule [menuSections] heads them with.
List<MenuItemView> otherItems(
  List<MenuItemView> items,
  List<CategoryView> categories,
) {
  final shown = {
    for (final c in categories)
      if (c.isActive) c.id,
  };
  return [
    for (final i in items)
      if (i.isActive && !shown.contains(i.categoryId)) i,
  ];
}

/// The small heading over a block of the menu: the category's name in the
/// design system's section label.
class MenuSectionHeading extends StatelessWidget {
  const MenuSectionHeading({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(header: true, child: MadarSectionHeader(text: title));
  }
}

/// A scrolling tile grid in blocks, each under its [MenuSectionHeading]. The
/// tiles keep the grid they have without headings ([gridDelegate]): a block
/// is that grid, started again on a fresh row under its heading.
class SectionedMenuGrid extends StatelessWidget {
  const SectionedMenuGrid({
    required this.sections,
    required this.gridDelegate,
    required this.tileBuilder,
    required this.padding,
    this.storageKey,
    super.key,
  });

  final List<MenuSection> sections;
  final SliverGridDelegate gridDelegate;
  final Widget Function(MenuItemView item) tileBuilder;

  /// Around the whole grid, as the plain grid has it.
  final EdgeInsetsGeometry padding;

  /// Keeps the scroll position, as the plain grid's key does.
  final PageStorageKey<String>? storageKey;

  /// Between a block's last row and the next heading.
  static const double gapAbove = Space.lg;

  /// Between a heading and its first row.
  static const double gapBelow = Space.sm;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      key: storageKey,
      slivers: [
        SliverPadding(
          padding: padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              for (final (i, section) in sections.indexed) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: i == 0 ? 0 : gapAbove,
                      bottom: gapBelow,
                    ),
                    child: MenuSectionHeading(
                      key: ValueKey('menu-heading-${section.categoryId}'),
                      title: section.title,
                    ),
                  ),
                ),
                SliverGrid.builder(
                  gridDelegate: gridDelegate,
                  itemCount: section.items.length,
                  itemBuilder: (context, j) => tileBuilder(section.items[j]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
