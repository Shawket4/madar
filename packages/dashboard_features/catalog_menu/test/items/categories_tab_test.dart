// The Categories tab, its reorder list and the category dialog
// (MENU-ITEMS-056..071, MENU-AREA-013) driven through the real shell.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_section.dart';
import 'package:dashboard_catalog_menu/src/items/categories_tab.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String _categories = '/categories';
const String _category = '/categories/{id}';
const String _order = '/categories/order';

const List<String> _seedOrder = [
  'hot',
  'iced',
  'tea',
  'juice',
  'bakery',
  'dessert',
  'breakfast',
];

Future<DashHarness> _open(
  WidgetTester tester, {
  Persona persona = Persona.owner,
  ({MockServer server, MockDb db})? seeded,
  String locale = 'en',
}) async {
  final h = await pumpItems(
    tester,
    persona: persona,
    seeded: seeded,
    locale: locale,
  );
  await openCategories(h);
  return h;
}

/// The row of the seeded category [key].
Finder _row(String key) => find.byKey(ValueKey('category-row-${category(key)}'));

Finder _inRow(String key, Finder f) =>
    find.descendant(of: _row(key), matching: f);

/// The list of categories (the combined ones have their own under it).
Finder get _list => find.byType(CategoryList);

void main() {
  testWidgets('MENU-ITEMS-056 a list, in the till\'s order', (tester) async {
    final h = await _open(tester);
    expect(lastCall(h, 'GET', _categories).query, {
      'org_id': [sabahOrg],
    });
    final tops = [
      for (final k in _seedOrder) tester.getTopLeft(_row(k)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(inPage(find.text(h.t('menu.categoriesSubtitle'))), findsOneWidget);
    // The combined ones are a section of this tab.
    expect(find.byType(CombinedSection), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-057 loading skeletons, then cards', (tester) async {
    final s = itemsServer();
    final gate = s.server.hold('GET', _categories);
    final h = await _open(tester, seeded: s);
    expect(
      find.descendant(
        of: page,
        matching: find.byType(DashSkeleton),
      ),
      findsWidgets,
    );
    expect(_list, findsNothing);
    gate.release();
    await h.settle();
    expect(_inRow('hot', find.text('Hot Coffee')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-057 empty: "No categories yet"', (tester) async {
    final s = itemsServer();
    for (final k in _seedOrder) {
      s.db[MenuTables.categories].update(category(k), {
        'deleted_at': '2026-09-01T09:00:00Z',
      });
    }
    await _open(tester, seeded: s);
    expect(inPage(find.text('No categories yet')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-057 (divergence) a failed read: words and Retry', (
    tester,
  ) async {
    final s = itemsServer();
    s.server.fail(
      'GET',
      _categories,
      MockResponse.error(500, 'boom'),
      times: null,
    );
    final h = await _open(tester, seeded: s);
    expect(inPage(find.text("Couldn't load this")), findsOneWidget);
    expect(inPage(find.text('No categories yet')), findsNothing);
    s.server.clearFailures();
    await h.tap(inPage(find.text('Retry')));
    expect(_inRow('hot', find.text('Hot Coffee')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-058 search: the name or the Arabic name', (
    tester,
  ) async {
    final h = await _open(tester, locale: 'ar');
    await search(h, 'مخبوزات');
    expect(_row('bakery'), findsOneWidget);
    expect(_row('hot'), findsNothing);
    await search(h, 'iced');
    expect(_inRow('iced', find.text('قهوة مثلجة')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-061 the switch on the row', (tester) async {
    final h = await _open(tester);
    await h.tap(_inRow('bakery', find.byType(DashSwitch)));
    expect(lastCall(h, 'PATCH', _category).body, {'is_active': false});
    await h.expectToast('Changes saved');
  });

  testWidgets('without the rights: to look, nothing to change or move', (
    tester,
  ) async {
    await _open(tester, persona: Persona.limited);
    expect(find.text('New category'), findsNothing);
    expect(_inRow('bakery', find.byType(DashMenu)), findsNothing);
    expect(_inRow('bakery', find.bySemanticsLabel('Move down')), findsNothing);
    expect(
      tester.widget<DashSwitch>(_inRow('bakery', find.byType(DashSwitch))).enabled,
      isFalse,
    );
  });

  testWidgets('MENU-ITEMS-062 New category opens the dialog', (tester) async {
    final h = await _open(tester);
    await h.tapText('New category');
    expect(inSurface(find.text('New category')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-063 actions: Edit, Delete', (tester) async {
    final h = await _open(tester);
    await openCardMenu(h, 'Bakery');
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await pickMenu(h, 'Edit');
    expect(inSurface(find.text('Edit category')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-064 delete: confirm, DELETE, items keep going', (
    tester,
  ) async {
    final s = itemsServer();
    final h = await _open(tester, seeded: s);
    await openCardMenu(h, 'Desserts');
    await pickMenu(h, 'Delete');
    expect(find.text('Delete "Desserts"?'), findsOneWidget);
    expect(
      find.text(
        'The category and its kitchen routing are removed. Its items '
        'stay on the menu without a category.',
      ),
      findsOneWidget,
    );
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text('Delete'),
      ),
    );
    expect(
      lastCall(h, 'DELETE', _category).path,
      '/categories/${category('dessert')}',
    );
    await h.expectToast('Changes saved');
    expect(inPage(find.text('Desserts')), findsNothing);
    expect(
      s.db[MenuTables.menuItems].find(item('fudge'))!['category_id'],
      isNull,
    );
  });

  testWidgets('MENU-ITEMS-067 move down: optimistic, the whole order saved', (
    tester,
  ) async {
    final s = itemsServer();
    final h = await _open(tester, seeded: s);
    await h.tap(_inRow('hot', find.bySemanticsLabel('Move down')));
    final call = lastCall(h, 'PUT', _order);
    expect(call.body, {
      'org_id': sabahOrg,
      'ordered_ids': [
        category('iced'),
        category('hot'),
        for (final k in _seedOrder.skip(2)) category(k),
      ],
    });
    await h.expectToast('Changes saved');
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: _list,
              matching: find.text('Iced Coffee'),
            ),
          )
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: _list,
                matching: find.text('Hot Coffee'),
              ),
            )
            .dy,
      ),
    );
  });

  testWidgets('MENU-ITEMS-067 by drag, with the handle', (tester) async {
    final h = await _open(tester);
    final handle = labelIn(_list, 'Drag Hot Coffee to reorder');
    final rowHeight = tester
        .getSize(_row('iced'))
        .height;
    final g = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveBy(Offset(0, rowHeight * 1.6));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveBy(Offset(0, rowHeight * 0.4));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await h.settle();
    final ids =
        (lastCall(h, 'PUT', _order).body! as Map)['ordered_ids'] as List;
    expect(ids.first, isNot(category('hot')));
    await h.flushTimers();
  });

  testWidgets('MENU-ITEMS-067 a failed save rolls back with the words', (
    tester,
  ) async {
    final s = itemsServer();
    final bad = MockResponse.badRequest(
      "ordered_ids must contain exactly the org's live categories",
    );
    s.server.fail('PUT', _order, bad);
    final h = await _open(tester, seeded: s);
    await h.tap(
      find.descendant(
        of: find
            .ancestor(of: find.text('Hot Coffee'), matching: find.byType(Row))
            .first,
        matching: find.bySemanticsLabel('Move down'),
      ),
    );
    await h.expectToast(h.refusalWords(bad));
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: _list,
              matching: find.text('Hot Coffee'),
            ),
          )
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: _list,
                matching: find.text('Iced Coffee'),
              ),
            )
            .dy,
      ),
    );
  });

  group('category dialog', () {
    testWidgets('MENU-ITEMS-068 titles, description, Cancel; reset per open', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tapText('New category');
      expect(
        inSurface(find.text('Categories group your menu items.')),
        findsOneWidget,
      );
      await h.enterText(labelIn(surface, 'Name'), 'Smoothies');
      await h.tap(inSurface(find.text('Cancel')));
      expect(find.byType(DashSurface), findsNothing);
      await h.tapText('New category');
      expect(
        tester
            .widget<EditableText>(
              find
                  .descendant(
                    of: labelIn(surface, 'Name'),
                    matching: find.byType(EditableText),
                  )
                  .first,
            )
            .controller
            .text,
        '',
      );
      await h.tap(inSurface(find.text('Cancel')));
      await openCardMenu(h, 'Bakery');
      await pickMenu(h, 'Edit');
      expect(inSurface(find.text('Edit category')), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find
                  .descendant(
                    of: labelIn(surface, 'Name (ع)'),
                    matching: find.byType(EditableText),
                  )
                  .first,
            )
            .controller
            .text,
        'مخبوزات',
      );
    });

    testWidgets('MENU-ITEMS-068 (re-seed) opened on a list older than 30 s: '
        'the fresh row shows; once edited, a refetch keeps the edit; Save '
        'sends the fresh name and the edit', (tester) async {
      final s = itemsServer();
      final h = await _open(tester, seeded: s);
      s.db[MenuTables.categories].update(category('bakery'), {
        'name': 'Bakery & Pastry',
        'name_translations': {'en': 'Bakery & Pastry', 'ar': 'مخبوزات ومعجنات'},
      });
      s.db.clock.advance(const Duration(seconds: 31));
      final gets = callsOf(h, 'GET', _categories).length;
      await openCardMenu(h, 'Bakery');
      await pickMenu(h, 'Edit');
      expect(callsOf(h, 'GET', _categories), hasLength(gets + 1));
      String text(String label) => tester
          .widget<EditableText>(
            find
                .descendant(
                  of: fieldIn(surface, label),
                  matching: find.byType(EditableText),
                )
                .first,
          )
          .controller
          .text;
      expect(text('Name'), 'Bakery & Pastry');
      expect(text('Name (ع)'), 'مخبوزات ومعجنات');

      await h.tap(switchIn(surface, 'Active'));
      s.db[MenuTables.categories].update(category('bakery'), {
        'name': 'Renamed elsewhere',
      });
      h.container.read(realtimeBusProvider).invalidate(const ['/categories']);
      await h.settle();
      expect(callsOf(h, 'GET', _categories), hasLength(gets + 2));
      expect(text('Name'), 'Bakery & Pastry');
      await h.tap(inSurface(find.text('Save')));
      expect(lastCall(h, 'PATCH', _category).body, {
        'is_active': false,
        'name': 'Bakery & Pastry',
        'name_translations': {'ar': 'مخبوزات ومعجنات'},
      });
      await h.flushTimers();
    });

    testWidgets('MENU-ITEMS-069 name required; Arabic optional', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tapText('New category');
      await h.tap(inSurface(find.text('Save')));
      expect(inSurface(find.text('This field is required')), findsOneWidget);
      expect(callsOf(h, 'POST', _categories), isEmpty);
      expect(labelIn(surface, 'Name (ع)'), findsWidgets);
    });

    testWidgets('MENU-ITEMS-070 / 071 create: no is_active, {ar} only when '
        'typed; toast; listed', (tester) async {
      final s = itemsServer();
      final h = await _open(tester, seeded: s);
      await h.tapText('New category');
      await h.enterText(labelIn(surface, 'Name'), 'Smoothies');
      await h.tap(switchIn(surface, 'Active'));
      await h.tap(inSurface(find.text('Save')));
      expect(lastCall(h, 'POST', _categories).body, {
        'name': 'Smoothies',
        'org_id': sabahOrg,
      });
      await h.expectToast('Changes saved');
      expect(find.byType(DashSurface), findsNothing);
      expect(inPage(find.text('Smoothies')), findsOneWidget);
      final row = s.db[MenuTables.categories].firstWhere(
        (c) => c['name'] == 'Smoothies',
      )!;
      expect(row['is_active'], isTrue, reason: 'created active anyway');
      await h.tapText('New category');
      await h.enterText(labelIn(surface, 'Name'), 'Bowls');
      await h.enterText(labelIn(surface, 'Name (ع)'), 'أطباق');
      await h.tap(inSurface(find.text('Save')));
      expect(lastCall(h, 'POST', _categories).body, {
        'name': 'Bowls',
        'name_translations': {'ar': 'أطباق'},
        'org_id': sabahOrg,
      });
      await h.flushTimers();
    });

    testWidgets('MENU-ITEMS-070 / 071 edit sends is_active; MENU-ITEMS-115 '
        'an emptied Arabic box omits translations', (tester) async {
      final h = await _open(tester);
      await openCardMenu(h, 'Bakery');
      await pickMenu(h, 'Edit');
      await h.enterText(labelIn(surface, 'Name (ع)'), '');
      await h.tap(switchIn(surface, 'Active'));
      await h.tap(inSurface(find.text('Save')));
      expect(lastCall(h, 'PATCH', _category).body, {
        'is_active': false,
        'name': 'Bakery',
      });
      await h.expectToast('Changes saved');
    });

    testWidgets('MENU-ITEMS-071 a refused save keeps the dialog', (
      tester,
    ) async {
      final s = itemsServer();
      s.server.fail(
        'POST',
        _categories,
        MockResponse.denied('menu.categories.create'),
      );
      final h = await _open(tester, seeded: s);
      await h.tapText('New category');
      await h.enterText(labelIn(surface, 'Name'), 'Smoothies');
      await h.tap(inSurface(find.text('Save')));
      await h.expectToast(
        h.refusalWords(MockResponse.denied('menu.categories.create')),
      );
      expect(inSurface(find.text('New category')), findsOneWidget);
    });

    testWidgets('MENU-AREA-013 Enter in the name submits', (tester) async {
      final h = await _open(tester);
      await h.tapText('New category');
      await typeAndSubmit(h, labelIn(surface, 'Name'), 'Smoothies');
      expect(lastCall(h, 'POST', _categories).body, {
        'name': 'Smoothies',
        'org_id': sabahOrg,
      });
      await h.flushTimers();
    });
  });
}
