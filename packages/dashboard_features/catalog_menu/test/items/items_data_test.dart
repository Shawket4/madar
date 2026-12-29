// The items page's browser-side rules (items_data.dart) as plain functions.
import 'package:dashboard_api/dashboard_api.dart' show Category;
import 'package:dashboard_catalog_menu/src/items/items_data.dart';
import 'package:design_system/design_system.dart' show foldForSearch;
import 'package:flutter_test/flutter_test.dart';

final DateTime _t0 = DateTime.utc(2026, 1, 1);

Category _cat(String id, String name) => Category(
  id: id,
  orgId: 'org',
  name: name,
  nameTranslations: const {},
  displayOrder: 0,
  isActive: true,
  createdAt: _t0,
  updatedAt: _t0,
);

void main() {
  test('foldForSearch: case, Latin accents, Arabic tashkeel, trim', () {
    expect(foldForSearch('  Caffè LATTE '), 'caffe latte');
    expect(foldForSearch('Frappé'), 'frappe');
    expect(foldForSearch('قَهْوَة'), 'قهوه');
  });

  test('searchRows folds both sides; blank keeps all', () {
    final rows = ['Caffè Latte', 'Cortado'];
    expect(searchRows(rows, 'CAFFE', (r) => r), ['Caffè Latte']);
    expect(searchRows(rows, 'caffè', (r) => r), ['Caffè Latte']);
    expect(searchRows(rows, '  ', (r) => r), rows);
  });

  test('formatRate: fraction to percent, four places at most', () {
    expect(formatRate(0.14), '14%');
    expect(formatRate(0.125), '12.5%');
    expect(formatRate(0.123456), '12.3456%');
  });

  test('hasRecipeParam', () {
    expect(hasRecipeParam(RecipeFilter.all), isNull);
    expect(hasRecipeParam(RecipeFilter.missing), isFalse);
    expect(hasRecipeParam(RecipeFilter.has), isTrue);
  });

  test(
    'pasteRowError: name, then price, then category (English, any case)',
    () {
      final cats = [_cat('hot', 'Hot Coffee')];
      expect(
        pasteRowError({'name': ' ', 'base_price': 'x'}, cats),
        'menu.grid.nameRequired',
      );
      expect(
        pasteRowError({'name': 'A', 'base_price': 'x'}, cats),
        'menu.grid.priceInvalid',
      );
      expect(
        pasteRowError({'name': 'A', 'base_price': '-1'}, cats),
        'menu.grid.priceInvalid',
      );
      expect(
        pasteRowError({'name': 'A', 'base_price': '45', 'category': 'x'}, cats),
        'menu.grid.categoryUnknown',
      );
      expect(
        pasteRowError({
          'name': 'A',
          'base_price': '45',
          'category': ' hot coffee ',
        }, cats),
        isNull,
      );
      expect(pasteCategoryId({'category': 'HOT COFFEE'}, cats), 'hot');
      expect(pastePricePiastres({'base_price': '12.345'}), 1235);
    },
  );

  // FDASH-W2-5 (the web's WEB-20): a price is read as the number fields read
  // it: grouping commas ("1,250.00", as Excel copies what it displays) and
  // Arabic digits; `parseFloat` stopped at the comma (EGP 1.00).
  test('pasted prices: grouped and Arabic digits; what is not a price is '
      'refused', () {
    expect(pastePricePiastres({'base_price': '1,250.00'}), 125000);
    expect(pastePricePiastres({'base_price': '١٢٥'}), 12500);
    expect(pastePricePiastres({'base_price': '١٬٢٥٠٫٥٠'}), 125050);
    expect(pastePricePiastres({'base_price': ' 12.5 '}), 1250);
    expect(pastePricePiastres({'base_price': '0'}), 0);
    // Review N1: a decimal comma is a decimal point.
    expect(pastePricePiastres({'base_price': '12,5'}), 1250);
    expect(pastePricePiastres({'base_price': '0,50'}), 50);
    final cats = [_cat('hot', 'Hot Coffee')];
    for (final bad in ['', 'abc', '-1', '12abc', '1.2.3', '45 EGP']) {
      expect(
        pasteRowError({
          'name': 'A',
          'base_price': bad,
          'category': 'Hot Coffee',
        }, cats),
        'menu.grid.priceInvalid',
        reason: bad,
      );
    }
    expect(
      pasteRowError({
        'name': 'A',
        'base_price': '1,250.00',
        'category': 'Hot Coffee',
      }, cats),
      isNull,
    );
  });

  test('runBulk: four at a time, a failure never stops the rest', () async {
    var inFlight = 0, most = 0;
    final r = await runBulk<int>([1, 2, 3, 4, 5, 6], (n) async {
      inFlight++;
      most = most < inFlight ? inFlight : most;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      inFlight--;
      if (n.isEven) throw StateError('no');
    });
    expect(most, 4);
    expect(r.ok.toSet(), {1, 3, 5});
    expect(r.failed.toSet(), {2, 4, 6});
  });
}
