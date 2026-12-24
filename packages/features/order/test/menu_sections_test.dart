// The blocks the Sell screen's "All" grid is cut into: the runs of the
// core's list, each under the category the till shows for it. And what a
// search finds in it.
import 'package:feature_order/src/menu_sections.dart';
import 'package:feature_order/src/sell_screen.dart' show menuItemsMatching;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

MenuItemView _item(String id, String? cat) => MenuItemView(
  kind: 'item',
  id: id,
  name: id,
  categoryId: cat,
  basePriceMinor: 100,
  isActive: true,
  allowedAddonIds: const [],
  sizes: const [],
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

CategoryView _category(String id, {bool on = true}) => CategoryView(
  id: id,
  name: 'name of $id',
  isActive: on,
  displayOrder: 0,
  imageSource: 'none',
);

/// Each block as `category | heading | its items`, in order.
List<String> _cut(List<MenuItemView> items, List<CategoryView> categories) => [
  for (final s in menuSections(
    items: items,
    categories: categories,
    otherTitle: 'Other',
  ))
    '${s.categoryId} | ${s.title} | ${[for (final i in s.items) i.id].join(' ')}',
];

void main() {
  test('a search finds an Arabic name however it is typed', () {
    final menu = [_item('آيس لاتيه', null), _item('قهوة تركي', null)];
    List<String> found(String typed) => [
      for (final i in menuItemsMatching(menu, query: typed)) i.id,
    ];
    expect(found('آيس'), ['آيس لاتيه']);
    expect(found('ايس'), ['آيس لاتيه']);
    expect(found('قهوه تركى'), ['قهوة تركي']);
    expect(found('شاي'), isEmpty);
    expect(found(' '), hasLength(2));
  });

  test('a block per category, in the order the items come', () {
    expect(
      _cut(
        [_item('toast', 'food'), _item('salad', 'food'), _item('latte', 'hot')],
        // The categories' own order plays no part: the items' does.
        [_category('hot'), _category('food')],
      ),
      ['food | name of food | toast salad', 'hot | name of hot | latte'],
    );
  });

  test('what has no category on the menu shares one block', () {
    expect(
      _cut(
        [
          _item('latte', 'hot'),
          // No category, a category switched off, one the till never got.
          _item('gift', null),
          _item('pumpkin', 'seasonal'),
          _item('relic', 'deleted'),
        ],
        [_category('hot'), _category('seasonal', on: false)],
      ),
      ['hot | name of hot | latte', 'null | Other | gift pumpkin relic'],
    );
  });

  test('the list is never reordered: a block is a run of it', () {
    // The core never lists a menu like this; if a list ever came so, the
    // screen would show it as given rather than move an item.
    expect(
      _cut(
        [_item('a', 'hot'), _item('b', 'food'), _item('c', 'hot')],
        [_category('hot'), _category('food')],
      ),
      [
        'hot | name of hot | a',
        'food | name of food | b',
        'hot | name of hot | c',
      ],
    );
  });

  test('an empty menu has no block, and one category has one', () {
    expect(_cut([], [_category('hot')]), isEmpty);
    expect(_cut([_item('a', 'hot'), _item('b', 'hot')], [_category('hot')]), [
      'hot | name of hot | a b',
    ]);
    expect(_cut([_item('a', null), _item('b', null)], const []), [
      'null | Other | a b',
    ]);
  });
}
