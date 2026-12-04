// Combined categories on the Sell screen: a selling shortcut. One more entry
// of the category row (a box in Fast mode, a chip in Standard) that opens
// every item of its member categories, category by category, each under a
// small heading. The real categories keep their own entries.
//
// What the row holds, its order, what a combined category opens and when it
// is hidden are the CORE's answers (madar-shared's `combined` rule; pinned by
// its vectors and by madar-core's `combined` tests). These scenes pin what
// the screen does with them: where the entries stand, what a tap opens, the
// headings, that a tile sells as it does anywhere else, and that a shop with
// none sees the screen it always had.
//
// `MADAR_RENDER=true` writes `build/render/combined-<mode>-<device>-<lang>.png`.
part of 'sell_render_test.dart';

/// "Drinks" (Cold, then Hot: the manager's order, not the menu's) and
/// "Everything" (all three), as the core lays them out over the harness menu.
List<CombinedCategoryView> _combinedScene({bool ar = false}) => [
  CombinedCategoryView(
    id: 'k-drinks',
    name: ar ? 'مشروبات' : 'Drinks',
    itemCount: 8,
    imageSource: 'matched',
    imageCatalogKey: 'drinks',
    sections: [
      CombinedSectionView(
        categoryId: 'cold',
        name: ar ? 'مشروبات باردة' : 'Cold',
        itemIds: const ['iced-latte', 'lemonade'],
      ),
      CombinedSectionView(
        categoryId: 'hot',
        name: ar ? 'مشروبات ساخنة' : 'Hot',
        itemIds: const [
          'espresso',
          'latte',
          'flat',
          'mocha',
          'cappuccino',
          'americano',
        ],
      ),
    ],
  ),
  CombinedCategoryView(
    id: 'k-food',
    name: ar ? 'مأكولات ومخبوزات' : 'Food and bakes',
    itemCount: 4,
    imageSource: 'none',
    sections: [
      CombinedSectionView(
        categoryId: 'food',
        name: ar ? 'مأكولات' : 'Food',
        itemIds: const ['cake', 'croissant', 'sandwich', 'salad'],
      ),
    ],
  ),
];

Finder _combinedHeading(String categoryId) =>
    find.byKey(ValueKey('combined-heading-$categoryId'));

void _combinedCategoriesMain() {
  _FakeBridge scene({bool rtl = false}) => _FakeBridge(rtl: rtl)
    ..art = {'drinks': _cupArt}
    ..combined = _combinedScene(ar: rtl);

  /// The ids of the row's boxes, in reading order (row by row).
  List<String> boxOrder(WidgetTester tester) {
    final boxes =
        find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.contains('-box-'),
            )
            .evaluate()
            .toList()
          ..sort((a, b) {
            final ra = tester.getRect(find.byWidget(a.widget));
            final rb = tester.getRect(find.byWidget(b.widget));
            final dy = ra.top.compareTo(rb.top);
            return dy != 0 ? dy : ra.left.compareTo(rb.left);
          });
    return [for (final e in boxes) (e.widget.key! as ValueKey<String>).value];
  }

  group('Fast mode', () {
    testWidgets('a combined category is a box among the boxes, first, and the '
        'real categories keep theirs', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: scene(),
        layout: SellLayout.fast,
      );
      await _loadPictures(tester);
      expect(boxOrder(tester), [
        'combined-box-k-drinks',
        'combined-box-k-food',
        'category-box-hot',
        'category-box-cold',
        'category-box-food',
      ]);
      // Its name, how many items it opens, its picture.
      final drinks = find.byKey(const ValueKey('combined-box-k-drinks'));
      expect(
        find.descendant(of: drinks, matching: find.text('Drinks')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: drinks,
          matching: find.text('8 ${coreWord('order.items')}'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: drinks,
          matching: find.byKey(const ValueKey('category-art')),
        ),
        findsOneWidget,
      );
      // No picture: the monogram, as a category without one.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('combined-box-k-food')),
          matching: find.byKey(const ValueKey('category-monogram')),
        ),
        findsOneWidget,
      );
      await _capture(tester, 'combined-fast-ipad-en');
    });

    testWidgets('it opens every item of its categories, under a heading per '
        "category in the manager's order; back returns to the boxes", (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: scene(),
        layout: SellLayout.fast,
      );
      await tester.tap(find.byKey(const ValueKey('combined-box-k-drinks')));
      await _settle(tester);
      // Not a folder: the items themselves, no boxes.
      expect(find.byKey(const ValueKey('category-box-hot')), findsNothing);
      // The bar says which one is open and how many items it holds.
      expect(find.text('Drinks'), findsOneWidget);
      expect(find.text('8 ${coreWord('order.items')}'), findsOneWidget);
      // Cold stands before Hot, each with its heading and its count.
      expect(_combinedHeading('cold'), findsOneWidget);
      expect(_combinedHeading('hot'), findsOneWidget);
      expect(
        tester.getTopLeft(_combinedHeading('cold')).dy,
        lessThan(tester.getTopLeft(_combinedHeading('hot')).dy),
      );
      expect(
        find.descendant(
          of: _combinedHeading('cold'),
          matching: find.text('2 ${coreWord('order.items')}'),
        ),
        findsOneWidget,
      );
      // Cold's two items sit between the two headings; Hot's start under its.
      final iced = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is SellTile && w.item.id == 'iced-latte',
        ),
      );
      expect(
        iced.top,
        greaterThan(tester.getRect(_combinedHeading('cold')).bottom),
      );
      expect(
        iced.bottom,
        lessThan(tester.getRect(_combinedHeading('hot')).top),
      );
      final espresso = tester.getRect(
        find.byWidgetPredicate((w) => w is SellTile && w.item.id == 'espresso'),
      );
      expect(
        espresso.top,
        greaterThan(tester.getRect(_combinedHeading('hot')).bottom),
      );
      // Food is not in it.
      expect(find.text('Club sandwich'), findsNothing);
      await _capture(tester, 'combined-fast-open-ipad-en');

      await tester.tap(find.byKey(const ValueKey('category-back')));
      await _settle(tester);
      expect(find.byType(SellTile), findsNothing);
      expect(
        find.byKey(const ValueKey('combined-box-k-drinks')),
        findsOneWidget,
      );
    });

    testWidgets('a tile in it sells as it does in its own category', (
      tester,
    ) async {
      final bridge = scene();
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      await tester.tap(find.byKey(const ValueKey('combined-box-k-drinks')));
      await _settle(tester);
      final before = bridge.carts[null]?.length ?? 0;
      await tester.tap(
        find.byWidgetPredicate((w) => w is SellTile && w.item.id == 'lemonade'),
      );
      await _settle(tester);
      final cart = bridge.carts[null] ?? const <CartLineView>[];
      expect(cart.length, before + 1);
      expect(cart.last.itemId, 'lemonade');
      expect(tester.takeException(), isNull);
    });

    testWidgets('one a sync took away is no longer open: the boxes again', (
      tester,
    ) async {
      final bridge = scene();
      final container = await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: bridge,
        layout: SellLayout.fast,
      );
      await tester.tap(find.byKey(const ValueKey('combined-box-k-drinks')));
      await _settle(tester);
      expect(_combinedHeading('cold'), findsOneWidget);
      // The manager deleted it (or hid it at this branch); the feed brought
      // the news and the catalogue was read again.
      bridge.combined = [_combinedScene().last];
      container.read(catalogTickProvider.notifier).bump();
      await _settle(tester);
      expect(_combinedHeading('cold'), findsNothing);
      expect(find.byKey(const ValueKey('combined-box-k-drinks')), findsNothing);
      expect(find.byKey(const ValueKey('combined-box-k-food')), findsOneWidget);
      expect(find.byKey(const ValueKey('category-box-hot')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Standard', () {
    Finder chip(String key) => find.byKey(ValueKey(key));

    testWidgets('a combined category is a chip in the strip: after All, '
        'before the categories', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: scene(),
      );
      final chips = [
        chip('combined-chip-k-drinks'),
        chip('combined-chip-k-food'),
        chip('category-chip-hot'),
        chip('category-chip-cold'),
        chip('category-chip-food'),
      ];
      for (final c in chips) {
        expect(c, findsOneWidget);
      }
      final all = find.widgetWithText(MadarChip, coreWord('order.all'));
      var left = tester.getRect(all).left;
      for (final c in chips) {
        final x = tester.getRect(c).left;
        expect(x, greaterThan(left));
        left = x;
      }
      // At rest every item is on show, with no heading.
      expect(find.byType(SellTile), findsWidgets);
      expect(_combinedHeading('cold'), findsNothing);
      await _capture(tester, 'combined-standard-ipad-en');
    });

    testWidgets('its chip opens the headed page; All and a category chip '
        'leave it', (tester) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: scene(),
      );
      await tester.tap(chip('combined-chip-k-drinks'));
      await _settle(tester);
      expect(
        tester.widget<MadarChip>(chip('combined-chip-k-drinks')).selected,
        isTrue,
      );
      expect(_combinedHeading('cold'), findsOneWidget);
      expect(_combinedHeading('hot'), findsOneWidget);
      expect(find.text('Iced latte'), findsOneWidget);
      expect(find.text('Club sandwich'), findsNothing);
      await _capture(tester, 'combined-standard-open-ipad-en');

      // A real category's chip: its own grid, no heading.
      await tester.tap(chip('category-chip-food'));
      await _settle(tester);
      expect(_combinedHeading('cold'), findsNothing);
      expect(find.text('Club sandwich'), findsOneWidget);
      expect(find.text('Iced latte'), findsNothing);

      await tester.tap(chip('combined-chip-k-food'));
      await _settle(tester);
      expect(_combinedHeading('food'), findsOneWidget);
      await tester.tap(find.widgetWithText(MadarChip, coreWord('order.all')));
      await _settle(tester);
      expect(_combinedHeading('food'), findsNothing);
      expect(find.text('Iced latte'), findsOneWidget);
      // All puts a heading over every category: Food is further down.
      await _scrollMenuTo(tester, find.text('Club sandwich'));
      expect(find.text('Club sandwich'), findsOneWidget);
    });

    testWidgets('search still finds every item, with no heading', (
      tester,
    ) async {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        bridge: scene(),
      );
      await tester.tap(chip('combined-chip-k-drinks'));
      await _settle(tester);
      await tester.tap(
        find.byWidgetPredicate(
          (x) => x is MadarGlyphTile && x.glyph == MadarGlyph.search,
        ),
      );
      await _settle(tester);
      await tester.enterText(
        find.descendant(
          of: find.byWidgetPredicate(
            (x) => x is MadarField && x.kind == MadarFieldKind.search,
          ),
          matching: find.byType(EditableText),
        ),
        'club',
      );
      await _settle(tester);
      // Food is not in "Drinks"; search reaches it all the same.
      expect(find.text('Club sandwich'), findsOneWidget);
      expect(_combinedHeading('cold'), findsNothing);
    });
  });

  testWidgets('a phone: the chip strip carries them too', (tester) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: scene(),
    );
    expect(
      find.byKey(const ValueKey('combined-chip-k-drinks')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('combined-chip-k-drinks')));
    await _settle(tester);
    expect(_combinedHeading('cold'), findsOneWidget);
    await _capture(tester, 'combined-standard-open-phone-en');
  });

  testWidgets('Arabic: the headings and the name read right to left', (
    tester,
  ) async {
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipadPortrait,
      bridge: scene(rtl: true),
      layout: SellLayout.fast,
    );
    await _loadPictures(tester);
    await _capture(tester, 'combined-fast-ipadp-ar');
    await tester.tap(find.byKey(const ValueKey('combined-box-k-drinks')));
    await _settle(tester);
    expect(find.text('مشروبات'), findsOneWidget);
    expect(_combinedHeading('cold'), findsOneWidget);
    // The heading's words start at the right edge.
    final heading = tester.getRect(_combinedHeading('cold'));
    final words = tester.getRect(
      find
          .descendant(
            of: _combinedHeading('cold'),
            matching: find.byType(RichText),
          )
          .first,
    );
    expect(words.right, closeTo(heading.right, 1));
    await _capture(tester, 'combined-fast-open-ipadp-ar');
  });

  testWidgets('a shop with none: the row is the categories, as it always was', (
    tester,
  ) async {
    for (final layout in SellLayout.values) {
      await _mount(
        tester,
        screen: const TakeawaySellScreen(),
        size: _ipad,
        layout: layout,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('combined-'),
        ),
        findsNothing,
      );
      if (layout == SellLayout.fast) {
        expect(boxOrder(tester), [
          'category-box-hot',
          'category-box-cold',
          'category-box-food',
        ]);
      } else {
        expect(find.byKey(const ValueKey('category-chip-hot')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
