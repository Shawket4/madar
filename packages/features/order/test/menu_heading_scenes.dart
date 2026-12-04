// The menu under category headings (owner, 2026-12-04): a grid that shows
// more than one category at once (Standard's "All") shows each category's
// items as a block under a small heading with the category's name. One
// category alone, and a search, stay the plain grid.
//
// The fake bridge hands the menu over the way the core does: by category in
// the manager's order, then A to Z, the items whose category holds no place
// last (madar-core `menu::in_menu_order`). The screen adds only the headings.
//
// `MADAR_RENDER=true` writes `build/render/menu-headed-<scene>-<device>-<lang>.png`.
part of 'sell_render_test.dart';

MenuItemView _menuItem(String id, String name, String? cat) => MenuItemView(
  kind: 'item',
  id: id,
  name: name,
  categoryId: cat,
  basePriceMinor: 4500,
  isActive: true,
  allowedAddonIds: const [],
  sizes: const [],
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

CategoryView _menuCategory(
  String id,
  String name,
  int order, {
  bool on = true,
}) => CategoryView(
  id: id,
  name: name,
  isActive: on,
  displayOrder: order,
  imageSource: 'none',
);

/// A till whose menu is the one a scene gives it.
class _MenuBridge extends _FakeBridge {
  _MenuBridge({required this.items, super.rtl});

  List<MenuItemView> items;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #listMenuItems) {
      menuReads++;
      return Future<List<MenuItemView>>.value(items);
    }
    return super.noSuchMethod(invocation);
  }
}

/// A shop's menu as the core lists it: Food first (the manager's order),
/// then Hot, then Cold; Seasonal is switched off, so its drink and the gift
/// card (no category) come last, A to Z between them.
_MenuBridge _shopMenu({bool rtl = false}) {
  String t(String en, String ar) => rtl ? ar : en;
  return _MenuBridge(
      rtl: rtl,
      items: rtl
          ? [
              // Arabic names, A to Z by the Arabic the till shows.
              _menuItem('toast', 'توست', 'food'),
              _menuItem('salad', 'سلطة', 'food'),
              _menuItem('americano', 'أمريكانو', 'hot'),
              _menuItem('tea', 'شاي', 'hot'),
              _menuItem('coffee', 'قهوة', 'hot'),
              _menuItem('latte', 'لاتيه', 'hot'),
              _menuItem('juice', 'عصير برتقال', 'cold'),
              _menuItem('iced', 'قهوة مثلجة', 'cold'),
              _menuItem('gift', 'بطاقة هدية', null),
              _menuItem('pumpkin', 'لاتيه اليقطين', 'seasonal'),
            ]
          : [
              _menuItem('salad', 'Caesar salad', 'food'),
              _menuItem('toast', 'Toast', 'food'),
              _menuItem('americano', 'Americano', 'hot'),
              _menuItem('coffee', 'Coffee', 'hot'),
              _menuItem('latte', 'Latte', 'hot'),
              _menuItem('tea', 'Tea', 'hot'),
              _menuItem('iced', 'Iced coffee', 'cold'),
              _menuItem('juice', 'Orange juice', 'cold'),
              _menuItem('gift', 'Gift card', null),
              _menuItem('pumpkin', 'Pumpkin latte', 'seasonal'),
            ],
    )
    ..carts[null] = []
    ..categories = [
      _menuCategory('seasonal', t('Seasonal', 'موسمي'), -1, on: false),
      _menuCategory('food', t('Food', 'مأكولات'), 0),
      _menuCategory('hot', t('Hot', 'مشروبات ساخنة'), 1),
      _menuCategory('cold', t('Cold', 'مشروبات باردة'), 2),
    ];
}

/// The menu's own scroller (the tile grid, not the chip strip).
Finder _menuScroller() => find.descendant(
  of: find.byType(MenuGrid),
  matching: find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  ),
);

/// Scrolls the menu until [target] is built and on screen: with a heading
/// over every category, the end of the menu is further down than a tile
/// grid alone put it.
Future<void> _scrollMenuTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: _menuScroller().first,
  );
  await _settle(tester);
}

Finder _heading(String? categoryId) =>
    find.byKey(ValueKey('menu-heading-$categoryId'));

Finder _tileOf(String name) => find.widgetWithText(SellTile, name);

/// The headings on screen, top to bottom, as the words they show.
List<String> _headingsShown(WidgetTester tester) {
  final shown = tester
      .widgetList<MenuSectionHeading>(find.byType(MenuSectionHeading))
      .toList();
  double top(MenuSectionHeading h) => tester.getTopLeft(find.byWidget(h)).dy;
  shown.sort((a, b) => top(a).compareTo(top(b)));
  return [for (final h in shown) h.title];
}

/// Every tile of [names] sits below [categoryId]'s heading, and above the
/// heading that follows it ([next], when there is one on screen).
void _expectBlock(
  WidgetTester tester,
  String? categoryId,
  List<String> names, {
  String? next,
  bool hasNext = false,
}) {
  final head = tester.getRect(_heading(categoryId));
  for (final name in names) {
    final tile = tester.getRect(_tileOf(name));
    expect(
      tile.top,
      greaterThanOrEqualTo(head.bottom),
      reason: '$name is under its heading',
    );
    if (hasNext) {
      expect(
        tile.bottom,
        lessThanOrEqualTo(tester.getRect(_heading(next)).top),
        reason: '$name is above the next heading',
      );
    }
  }
}

void _menuHeadingsMain() {
  for (final (device, size) in [('ipad', _ipad), ('phone', _phone)]) {
    testWidgets('All shows each category under its name · $device', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: size,
        bridge: _shopMenu(),
      );
      await _settle(tester);
      // The first blocks are on screen: Food, then Hot, in the manager's
      // order, each under its own name.
      expect(_headingsShown(tester).take(2), ['Food', 'Hot']);
      expect(find.text('FOOD'), findsOneWidget, reason: 'the section label');
      _expectBlock(
        tester,
        'food',
        ['Caesar salad', 'Toast'],
        next: 'hot',
        hasNext: true,
      );
      // A heading is the design system's section label, not a tile.
      expect(
        find.descendant(
          of: _heading('food'),
          matching: find.byType(MadarSectionHeader),
        ),
        findsOneWidget,
      );
      // A heading spans the grid: it starts where the first tile starts.
      expect(
        tester.getRect(_heading('food')).left,
        tester.getRect(_tileOf('Caesar salad')).left,
      );
      await _capture(tester, 'menu-headed-all-$device-en');

      // The rest of the menu is a scroll away: Cold, then what has no
      // category on the menu, under "Other".
      await _scrollMenuTo(tester, _tileOf('Pumpkin latte'));
      expect(_headingsShown(tester).last, coreWord('sell.other_items'));
      _expectBlock(tester, null, ['Gift card', 'Pumpkin latte']);
      // Seasonal is switched off: it heads nothing.
      expect(_heading('seasonal'), findsNothing);
      await _capture(tester, 'menu-headed-end-$device-en');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('every block, in the order the core listed the menu', (
    tester,
  ) async {
    // A window tall enough to hold the whole menu at once.
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: const Size(1194, 2400),
      bridge: _shopMenu(),
    );
    await _settle(tester);
    expect(_headingsShown(tester), [
      'Food',
      'Hot',
      'Cold',
      coreWord('sell.other_items'),
    ]);
    _expectBlock(
      tester,
      'food',
      ['Caesar salad', 'Toast'],
      next: 'hot',
      hasNext: true,
    );
    _expectBlock(
      tester,
      'hot',
      ['Americano', 'Coffee', 'Latte', 'Tea'],
      next: 'cold',
      hasNext: true,
    );
    _expectBlock(
      tester,
      'cold',
      ['Iced coffee', 'Orange juice'],
      // The block that follows is the one with no category.
      hasNext: true,
    );
    _expectBlock(tester, null, ['Gift card', 'Pumpkin latte']);
    // Inside a block the tiles keep the core's order, reading order.
    final hot = [
      for (final n in ['Americano', 'Coffee', 'Latte', 'Tea'])
        tester.getRect(_tileOf(n)),
    ];
    for (var i = 1; i < hot.length; i++) {
      final before = hot[i - 1];
      final after = hot[i];
      expect(
        after.top > before.top ||
            (after.top == before.top && after.left > before.left),
        isTrue,
        reason: 'tile $i follows tile ${i - 1}',
      );
    }
    expect(find.byType(SellTile), findsNWidgets(10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('one category, and a search, are the plain grid', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: _shopMenu(),
    );
    await _settle(tester);
    expect(find.byType(MenuSectionHeading), findsWidgets);

    // A category's chip: only its items, no heading.
    await tester.tap(find.widgetWithText(MadarChip, 'Hot'));
    await _settle(tester);
    expect(find.byType(MenuSectionHeading), findsNothing);
    expect(find.byType(SectionedMenuGrid), findsNothing);
    expect(find.byType(SellTile), findsNWidgets(4));

    // Back to All: the headings are back.
    await tester.tap(find.widgetWithText(MadarChip, coreWord('order.all')));
    await _settle(tester);
    expect(_headingsShown(tester).first, 'Food');

    // Searching keeps what it always showed: the matches, no headings.
    await tester.tap(find.byType(MadarGlyphTile).first);
    await _settle(tester);
    expect(find.byType(MenuSectionHeading), findsNothing);
    await tester.enterText(find.byType(EditableText).first, 'latte');
    await _settle(tester);
    expect(find.byType(MenuSectionHeading), findsNothing);
    expect(_tileOf('Latte'), findsOneWidget);
    expect(_tileOf('Pumpkin latte'), findsOneWidget);
    expect(find.byType(SellTile), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a menu of one category has no heading', (tester) async {
    final bridge =
        _MenuBridge(
            items: [
              _menuItem('americano', 'Americano', 'hot'),
              _menuItem('latte', 'Latte', 'hot'),
            ],
          )
          ..carts[null] = []
          ..categories = [_menuCategory('hot', 'Hot', 0)];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    expect(find.byType(SellTile), findsNWidgets(2));
    expect(find.byType(MenuSectionHeading), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tile under a heading still adds to the cart', (tester) async {
    final bridge = _shopMenu();
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await tester.tap(_tileOf('Toast'));
    await _settle(tester);
    expect(bridge.carts[null]!.map((l) => l.itemId), ['toast']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in Arabic the headings mirror and read Arabic', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: _shopMenu(rtl: true),
    );
    await _settle(tester);
    expect(_headingsShown(tester).take(2), ['مأكولات', 'مشروبات ساخنة']);
    // Mirrored: the heading and the block's first tile both start at the
    // grid's right edge.
    final head = tester.getRect(_heading('food'));
    final first = tester.getRect(_tileOf('توست'));
    final second = tester.getRect(_tileOf('سلطة'));
    expect(head.right, first.right);
    expect(first.left, greaterThan(second.left), reason: 'right to left');
    final label = tester.getRect(
      find.descendant(of: _heading('food'), matching: find.text('مأكولات')),
    );
    expect(label.right, head.right, reason: 'the words start on the right');
    await _capture(tester, 'menu-headed-all-ipad-ar');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fast mode opens one category at a time: no headings', (
    tester,
  ) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: _shopMenu(),
      layout: SellLayout.fast,
    );
    await _settle(tester);
    // The front page is the categories themselves.
    expect(find.byType(MenuSectionHeading), findsNothing);
    await tester.tap(find.byKey(const ValueKey('category-box-hot')));
    await _settle(tester);
    expect(find.byType(SellTile), findsNWidgets(4));
    expect(find.byType(MenuSectionHeading), findsNothing);
    await _capture(tester, 'menu-headed-fast-open-ipad-en');
    expect(tester.takeException(), isNull);
  });

  testWidgets('larger text: the headings grow with it and nothing spills', (
    tester,
  ) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: _shopMenu(),
      textScale: 1.6,
    );
    await _settle(tester);
    expect(_headingsShown(tester).first, 'Food');
    _expectBlock(tester, 'food', ['Caesar salad', 'Toast']);
    await _capture(tester, 'menu-headed-all-phone-en-x16');
    expect(tester.takeException(), isNull);
  });
}
