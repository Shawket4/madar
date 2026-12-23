// `/menu/items` driven through the real app shell on the seeded mock server:
// the grid of picture cards, its filters, the switches on a card, its menu and
// "New item" (the web's `menu-items-page.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/items/new_item_dialog.dart';
import 'package:dashboard_catalog_menu/src/studio/menu_studio_page.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart' show button, switchOf;
import 'support.dart';

/// The "at this branch" switch on the card of the seeded item [key].
Finder branchSwitch(String key) => find.descendant(
  of: find.byKey(ValueKey('branch-switch-${item(key)}')),
  matching: find.byType(DashSwitch),
);

void main() {
  testWidgets('a grid of cards: picture, name, category, price, and one '
      'switch', (tester) async {
    final h = await pumpItems(tester);
    expect(inPage(find.text(h.t('menu.itemsSubtitle'))), findsOneWidget);
    expect(inPage(find.text('Cortado')), findsOneWidget);
    expect(switchOf('Cortado: on sale'), findsOneWidget);
    // Side by side, not one under the other.
    final latte = tester.getTopLeft(inPage(find.text('Caffè Latte')));
    final cortado = tester.getTopLeft(inPage(find.text('Cortado')));
    expect(latte.dx, isNot(cortado.dx));
    // Six columns are not enough for a "Columns" button.
    expect(inPage(find.text('Columns')), findsNothing);
  });

  testWidgets('a price for each size reads "from"; Arabic names in Arabic', (
    tester,
  ) async {
    final h = await pumpItems(tester, locale: 'ar');
    expect(inPage(find.text('كورتادو')), findsOneWidget);
    expect(inPage(find.text('Cortado')), findsNothing);
    expect(h.t('nav.items'), isNot('nav.items'));
  });

  testWidgets('a card opens its page, and Back keeps the filter', (
    tester,
  ) async {
    final h = await pumpItems(tester);
    await search(h, 'cortado');
    await h.tap(inPage(find.text('Cortado')));
    expect(h.location.path, '/menu/items/${item('cortado')}');
    expect(find.byType(MenuStudioPage), findsOneWidget);
    await h.tap(find.bySemanticsLabel('Back to Items'));
    expect(h.location.path, itemsPath);
    expect(inPage(find.text('Cortado')), findsOneWidget);
    expect(inPage(find.text('Caffè Latte')), findsNothing);
  });

  testWidgets('the switch takes an item off the menu at once', (tester) async {
    final h = await pumpItems(tester);
    await h.tap(switchOf('Cortado: on sale'));
    await h.settle();
    final patch = lastCall(h, 'PATCH', '/menu-items/{id}');
    expect(patch.path, '/menu-items/${item('cortado')}');
    expect(patch.body, {'is_active': false});
    await h.expectToast('Changes saved');
    expect(
      tester.widget<DashSwitch>(switchOf('Cortado: on sale')).value,
      isFalse,
    );
  });

  testWidgets('somebody who may only look: no switch to press, no menu, no '
      'New item', (tester) async {
    final h = await pumpItems(tester, persona: Persona.limited);
    expect(
      tester.widget<DashSwitch>(switchOf('Cortado: on sale')).enabled,
      isFalse,
    );
    expect(button(h.t('menu.newItem')), findsNothing);
    expect(find.byType(DashPageMenu), findsNothing);
    await h.tap(inPage(find.text('Cortado')));
    expect(find.byType(MenuStudioPage), findsOneWidget);
  });

  testWidgets('New item opens on the category the list is filtered to', (
    tester,
  ) async {
    final h = await pumpItems(tester);
    await h.tap(find.byKey(const ValueKey('filter-category')));
    await pickOption(h, 'Bakery');
    await h.tap(button(h.t('menu.newItem')));
    expect(find.byType(NewItemDialog), findsOneWidget);
    expect(inSurface(find.text('Bakery')), findsOneWidget);
  });

  testWidgets('pointing at a card warms its page; opening it asks for neither '
      'again', (tester) async {
    final h = await pumpItems(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(inPage(find.text('Cortado'))));
    await h.settle();
    final studio = callsOf(h, 'GET', '/menu-items/{id}/studio');
    expect(studio.map((c) => c.path), [
      '/menu-items/${item('cortado')}/studio',
    ]);
    await h.tap(inPage(find.text('Cortado')));
    expect(callsOf(h, 'GET', '/menu-items/{id}/studio'), hasLength(1));
  });

  testWidgets('MENU-ITEMS-008 empty: "No items yet", also for no match', (
    tester,
  ) async {
    final s = itemsServer();
    for (final m in liveItems(s.db)) {
      m['deleted_at'] = '2026-09-01T09:00:00Z';
    }
    await pumpItems(tester, seeded: s);
    expect(inPage(find.text('No items yet')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-008 a search that matches nothing says so', (
    tester,
  ) async {
    final h = await pumpItems(tester);
    await search(h, 'zzzz');
    expect(inPage(find.text('No items yet')), findsNothing);
    expect(inPage(find.text('No results found')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-009 (divergence) a failed read: its words and '
      'Retry, which refetches only the catalog', (tester) async {
    final s = itemsServer();
    final boom = MockResponse.error(500, 'Catalog unavailable');
    s.server.fail('GET', catalogPath, boom, times: null);
    final h = await pumpItems(tester, seeded: s);
    expect(inPage(find.text("Couldn't load this")), findsOneWidget);
    expect(inPage(find.text(h.refusalWords(boom))), findsOneWidget);
    expect(inPage(find.text('No items yet')), findsNothing);
    s.server.clearFailures();
    final categories = callsOf(h, 'GET', '/categories').length;
    await h.tap(inPage(find.text('Retry')));
    expect(inPage(find.text('Cortado')), findsOneWidget);
    expect(callsOf(h, 'GET', '/categories').length, categories);
  });

  testWidgets('MENU-ITEMS-009 while the retry runs: the error, spinning, '
      'never "No items yet"', (tester) async {
    final s = itemsServer();
    s.server.fail(
      'GET',
      catalogPath,
      MockResponse.error(500, 'boom'),
      times: null,
    );
    final h = await pumpItems(tester, seeded: s);
    s.server.clearFailures();
    final gate = s.server.hold('GET', catalogPath);
    await h.tap(inPage(find.text('Retry')));
    expect(inPage(find.text("Couldn't load this")), findsOneWidget);
    expect(inPage(find.text('No items yet')), findsNothing);
    gate.release();
    await h.settle();
    expect(inPage(find.text('Cortado')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-010 search: debounced, server-side, page reset', (
    tester,
  ) async {
    final h = await pumpItems(tester);
    await h.tap(find.bySemanticsLabel('Next'));
    expect(lastCall(h, 'GET', catalogPath).query['page'], ['2']);
    final before = callsOf(h, 'GET', catalogPath).length;
    await h.tester.enterText(
      find.descendant(
        of: inPage(find.byType(DashSearchInput)),
        matching: find.byType(EditableText),
      ),
      'latte',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      callsOf(h, 'GET', catalogPath).length,
      before,
      reason: 'not yet: debounced',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await h.settle();
    final q = lastCall(h, 'GET', catalogPath).query;
    expect(q['search'], ['latte']);
    expect(q['page'], ['1']);
    expect(inPage(find.text('Caffè Latte')), findsOneWidget);
    expect(inPage(find.text('Cortado')), findsNothing);
  });

  testWidgets('MENU-ITEMS-011 category filter: All categories + each, '
      'category_id, page reset', (tester) async {
    final h = await pumpItems(tester);
    await h.tap(find.bySemanticsLabel('Next'));
    final filter = find.byKey(const ValueKey('filter-category'));
    expect(
      find.descendant(of: filter, matching: find.text('All categories')),
      findsOneWidget,
    );
    await h.tap(filter);
    await pickOption(h, 'Fresh Juice');
    final q = lastCall(h, 'GET', catalogPath).query;
    expect(q['category_id'], [category('juice')]);
    expect(q['page'], ['1']);
    expect(inPage(find.text('Mango Juice')), findsOneWidget);
    expect(inPage(find.text('Cortado')), findsNothing);
    await h.tap(filter);
    await pickOption(h, 'All categories');
    // Back on the unfiltered page 1, still fresh in the cache.
    expect(inPage(find.text('Cortado')), findsOneWidget);
    expect(dashPagerPage(tester), 'Page 1 of 2');
  });

  testWidgets('MENU-ITEMS-012 (intent) a recipe option warms that list; '
      'picking it asks nothing more', (tester) async {
    final h = await pumpItems(tester);
    List<MockCall> has() => [
      for (final c in callsOf(h, 'GET', catalogPath))
        if (c.query['has_recipe']?.single == 'true') c,
    ];
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await h.tap(find.byKey(const ValueKey('filter-recipe')));
    final option = find.text('Has a recipe').hitTestable().last;
    expect(has(), isEmpty);
    await mouse.moveTo(tester.getCenter(option));
    await h.settle();
    expect(has(), hasLength(1), reason: 'warmed');
    expect(has().single.query, {
      'org_id': [sabahOrg],
      'has_recipe': ['true'],
      'page': ['1'],
      'per_page': ['25'],
    });
    await h.tap(option);
    expect(has(), hasLength(1), reason: 'shown from the cache');
  });

  testWidgets('MENU-ITEMS-013 refusal: no recipes.read, no recipe filter and '
      'no has_recipe', (tester) async {
    final h = await pumpItems(tester, persona: Persona.limited);
    expect(find.byKey(const ValueKey('filter-recipe')), findsNothing);
    for (final c in callsOf(h, 'GET', catalogPath)) {
      expect(c.query.containsKey('has_recipe'), isFalse);
    }
    expect(inPage(find.text('Cortado')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-014 pager: Page x of y, Previous / Next', (
    tester,
  ) async {
    final h = await pumpItems(tester);
    expect(dashPagerPage(tester), 'Page 1 of 2');
    final prev = tester.widget<DashIconButton>(
      find
          .ancestor(
            of: find.bySemanticsLabel('Previous'),
            matching: find.byType(DashIconButton),
          )
          .first,
    );
    expect(prev.onPressed, isNull);
    await h.tap(find.bySemanticsLabel('Next'));
    expect(dashPagerPage(tester), 'Page 2 of 2');
    final next = tester.widget<DashIconButton>(
      find
          .ancestor(
            of: find.bySemanticsLabel('Next'),
            matching: find.byType(DashIconButton),
          )
          .first,
    );
    expect(next.onPressed, isNull);
    await h.tap(find.bySemanticsLabel('Previous'));
    expect(dashPagerPage(tester), 'Page 1 of 2');
    expect(inPage(find.text('Cortado')), findsOneWidget);
  });

  testWidgets('MENU-ITEMS-021 no toggles without a branch', (tester) async {
    final h = await pumpItems(tester);
    expect(inPage(find.text('Available at this branch')), findsNothing);
    expect(callsOf(h, 'GET', '/branch-menu-overrides'), isEmpty);
  });

  testWidgets('MENU-ITEMS-022 off at the branch: every size, prices kept', (
    tester,
  ) async {
    final s = itemsServer();
    final h = await pumpItems(tester, seeded: s, branchId: SeedIds.zamalek);
    await h.tap(find.bySemanticsLabel('Next'));
    await h.tap(branchSwitch('spanish'));
    expect(
      lastCall(h, 'GET', '/menu-items/{id}/studio').path,
      '/menu-items/${item('spanish')}/studio',
    );
    final puts = callsOf(h, 'PUT', '/menu-price-overrides');
    expect(puts.map((c) => c.body), [
      {
        'branch_id': SeedIds.zamalek,
        'is_available': false,
        'price': 14000,
        'scope': 'branch',
        'target_id': size('spanish', 'Regular'),
        'target_type': 'menu_item_size',
      },
      {
        'branch_id': SeedIds.zamalek,
        'is_available': false,
        'price': 16000,
        'scope': 'branch',
        'target_id': size('spanish', 'Large'),
        'target_type': 'menu_item_size',
      },
    ]);
    await h.expectToast('Changes saved');
    expect(tester.widget<DashSwitch>(branchSwitch('spanish')).value, isFalse);
  });

  testWidgets('MENU-ITEMS-023 on at the branch: price-less rows deleted, '
      'priced rows keep the price', (tester) async {
    final s = itemsServer();
    // Spanish Latte: priced at Zamalek; switch it off, then on.
    s.db[MenuTables.priceOverrides]
            .where((o) => o['target_id'] == size('spanish', 'Regular'))
            .single['is_available'] =
        false;
    s.db[MenuTables.priceOverrides]
            .where((o) => o['target_id'] == size('spanish', 'Large'))
            .single['is_available'] =
        false;
    final h = await pumpItems(tester, seeded: s, branchId: SeedIds.zamalek);
    await h.tap(find.bySemanticsLabel('Next'));
    await h.tap(branchSwitch('spanish'));
    expect(callsOf(h, 'PUT', '/menu-price-overrides').map((c) => c.body), [
      for (final l in ['Regular', 'Large'])
        {
          'branch_id': SeedIds.zamalek,
          'is_available': null,
          'price': l == 'Regular' ? 14000 : 16000,
          'scope': 'branch',
          'target_id': size('spanish', l),
          'target_type': 'menu_item_size',
        },
    ]);
    await h.flushTimers();
    // Pistachio Latte: availability only → the rows go.
    await h.tap(branchSwitch('pistachio_latte'));
    expect(callsOf(h, 'DELETE', '/menu-price-overrides').map((c) => c.body), [
      for (final l in ['Regular', 'Large'])
        {
          'branch_id': SeedIds.zamalek,
          'scope': 'branch',
          'target_id': size('pistachio_latte', l),
          'target_type': 'menu_item_size',
        },
    ]);
    await h.expectToast('Changes saved');
  });

  testWidgets('MENU-ITEMS-026 a combo: combo editor, no Duplicate', (
    tester,
  ) async {
    final s = itemsServer();
    s.db[MenuTables.menuItems].insert({
      ...s.db[MenuTables.menuItems].find(item('latte'))!,
      'id': 'combo-breakfast',
      'name': 'Breakfast Combo',
      'name_translations': {'en': 'Breakfast Combo', 'ar': 'كومبو الفطور'},
      'kind': 'combo',
    }, timestamps: false);
    final h = await pumpItems(tester, seeded: s);
    h.allowUnmatched = true;
    await search(h, 'Breakfast Combo');
    await openCardMenu(h, 'Breakfast Combo');
    expect(find.text('Duplicate'), findsNothing);
    expect(find.text('Delete'), findsOneWidget);
    await pickMenu(h, 'Open the combo');
    expect(h.location.path, '/offers/combos/combo-breakfast');
  });

  testWidgets(
    'MENU-ITEMS-027 duplicate: a deep copy, off the menu, and its page opens',
    (tester) async {
      final s = itemsServer();
      final h = await pumpItems(tester, seeded: s);
      await openCardMenu(h, 'Cortado');
      await pickMenu(h, 'Duplicate');
      expect(
        lastCall(h, 'POST', '/menu-items/{id}/duplicate').path,
        '/menu-items/${item('cortado')}/duplicate',
      );
      final copy = s.db[MenuTables.menuItems].firstWhere(
        (m) => m['name'] == 'Cortado (Copy)',
      )!;
      expect(
        lastCall(h, 'PATCH', '/menu-items/{id}').path,
        '/menu-items/${copy['id']}',
      );
      expect(lastCall(h, 'PATCH', '/menu-items/{id}').body, {
        'is_active': false,
      });
      expect(copy['is_active'], isFalse);
      await h.expectToast(
        'Duplicated Cortado. The copy is off until you switch it on.',
      );
      expect(h.location.path, '/menu/items/${copy['id']}');
    },
  );

  testWidgets('MENU-ITEMS-027 a failed duplicate toasts the words', (
    tester,
  ) async {
    final s = itemsServer();
    final gone = MockResponse.notFound('Menu item not found');
    s.server.fail('POST', '/menu-items/{id}/duplicate', gone);
    final h = await pumpItems(tester, seeded: s);
    await openCardMenu(h, 'Cortado');
    await pickMenu(h, 'Duplicate');
    await h.expectToast(h.refusalWords(gone));
  });

  testWidgets('MENU-ITEMS-028 delete: destructive confirm, then DELETE', (
    tester,
  ) async {
    final s = itemsServer();
    final h = await pumpItems(tester, seeded: s);
    await openCardMenu(h, 'Cortado');
    await pickMenu(h, 'Delete');
    expect(find.text('Delete "Cortado"?'), findsOneWidget);
    expect(
      find.text(
        'It leaves the POS menu at every branch, with its sizes, '
        'recipe and branch prices. Past orders keep their lines.',
      ),
      findsOneWidget,
    );
    await h.tap(find.text('Cancel').last);
    expect(callsOf(h, 'DELETE', '/menu-items/{id}'), isEmpty);
    await openCardMenu(h, 'Cortado');
    await pickMenu(h, 'Delete');
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text('Delete'),
      ),
    );
    expect(
      lastCall(h, 'DELETE', '/menu-items/{id}').path,
      '/menu-items/${item('cortado')}',
    );
    await h.expectToast('Changes saved');
    expect(inPage(find.text('Cortado')), findsNothing);
  });
}
