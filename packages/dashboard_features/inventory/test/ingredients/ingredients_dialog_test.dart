// Ingredients: the New / Edit ingredient dialog (INV-ING-004, -014…032,
// -050…052, -055, INV-ALL-010, -011, -023), driven through the real shell.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dialog_buttons.dart';
import 'support.dart';

DashButton saveButton(WidgetTester tester) =>
    tester.widget<DashButton>(formSave);

void main() {
  testWidgets('New ingredient: the basics first, the rest behind "More"; '
      'suppliers are asked with it', (tester) async {
    final h = await pumpIngredients(tester);
    expect(h.server.callsTo(categoriesRoute), isEmpty);
    await openCreate(h);
    expect(fieldText(tester, 'ingredient-name'), '');
    expect(byKey('ingredient-supplier'), findsNothing);
    expect(saveButton(tester).onPressed, isNull);
    await h.tap(byKey('ingredient-more'));
    expect(byKey('ingredient-supplier'), findsOneWidget);
    expect(byKey('ingredient-pars'), findsOneWidget);
    await h.enterText(byKey('ingredient-name'), 'Draft name');
    await h.tap(inDialog(find.text('Cancel')));
    expect(dialog, findsNothing);
    await openCreate(h);
    expect(fieldText(tester, 'ingredient-name'), '');
    expect(byKey('ingredient-supplier'), findsNothing);
  });

  testWidgets('units: every one on a new ingredient; the same measure on the '
      'page; locked for pcs', (tester) async {
    final h = await pumpIngredients(tester);
    DashSelectField<String> unit() =>
        tester.widget<DashSelectField<String>>(byKey('ingredient-unit'));
    await openCreate(h);
    expect([
      for (final o in unit().options) o.value,
    ], containsAll(['g', 'kg', 'ml', 'l', 'pcs']));
    await h.tap(inDialog(find.text('Cancel')));
    await openIngredient(h, 'Croissant Dough');
    expect(unit().enabled, isFalse);
    await h.go(ingredientsPath);
    await openIngredient(h, 'Oat Milk');
    expect([for (final o in unit().options) o.value], ['ml', 'l']);
  });

  testWidgets('INV-ING-016 / INV-ING-032 Save is off while the name is '
      'blank; a duplicate name is the server\'s 409', (tester) async {
    final h = await pumpIngredients(tester);
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), '   ');
    expect(saveButton(tester).onPressed, isNull);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Oat Milk');
    expect(saveButton(tester).onPressed, isNotNull);
    await h.tap(formSave);
    expect(
      inDialog(
        textHas('An ingredient with this name already exists in the catalog'),
      ),
      findsOneWidget,
    );
    expect(dialog, findsOneWidget);
    expect(fieldText(tester, 'ingredient-name'), 'Oat Milk');
    await h.flushTimers();
  });

  testWidgets('INV-ING-017 / INV-ING-027 "New category…" needs a name; Save '
      'creates the category, then the ingredient in it', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await pick(h, 'ingredient-category', 'New category…');
    expect(inDialog(byKey('ingredient-new-category')), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);
    await h.enterText(inDialog(byKey('ingredient-new-category')), 'Nut Pastes');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    expect(dialog, findsNothing);
    final cat = s.db[InvTables.categories].firstWhere(
      (c) => c['name'] == 'Nut Pastes',
    )!;
    expect(cat['slug'], 'nut_pastes');
    expect(lastBody(h, categoriesRoute, 'POST'), {'name': 'Nut Pastes'});
    final body = lastBody(h, catalogRoute, 'POST');
    expect(body['category_id'], cat['id']);
    expect(body['name'], 'Pistachio Paste');
    expect(body['unit'], 'g');
    expect(body['cost_per_unit'], isNull);
    expect(body.containsKey('supplier_id'), isFalse);
    // The new ingredient's own page opens.
    expect(record, findsOneWidget);
    await h.tap(backTo('Ingredients'));
    await search(h, 'Pistachio');
    expect(inTable(find.text('Nut Pastes')), findsOneWidget);
  });

  testWidgets('INV-ING-019 / INV-ING-029 changing the unit warns, then saves '
      'the unit and the cost in two requests; the server converts', (
    tester,
  ) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    final before = stockRow(s.db, SeedIds.zamalek, 'house-blend')!;
    final onHand = (before['on_hand']! as num).toDouble();
    await openIngredient(h, 'House Blend Beans');
    expect(inRecord(byKey('ingredient-unit-notice')), findsNothing);
    await pickIn(h, record, 'ingredient-unit', 'kg');
    expect(
      inRecord(
        find.text(
          "Changing the unit will convert this ingredient's recipes, stock "
          'and cost to the new unit.',
        ),
      ),
      findsOneWidget,
    );
    // The cost untouched: one PATCH, no cost in it.
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final patches = h.server.callsTo(catalogItemRoute, method: 'PATCH');
    expect(patches, hasLength(1));
    final body = patches.single.body! as Map<String, Object?>;
    expect(body['unit'], 'kg');
    expect(body.containsKey('cost_per_unit'), isFalse);
    final ing = ingredientRow(s.db, 'house-blend');
    expect(ing['unit'], 'kg');
    expect(ing['cost_per_unit'], 90000); // 90 piastres a gram → per kg
    final after = stockRow(s.db, SeedIds.zamalek, 'house-blend')!;
    expect(after['on_hand'], closeTo(onHand / 1000, 0.0005));
  });

  testWidgets('INV-ING-029 an edited cost with a new unit is a second PATCH '
      'of the cost alone', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Oat Milk');
    await pickIn(h, record, 'ingredient-unit', 'L');
    await h.enterText(inRecord(byKey('ingredient-cost')), '130');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final patches = h.server.callsTo(catalogItemRoute, method: 'PATCH');
    expect(patches, hasLength(2));
    expect((patches.first.body! as Map)['unit'], 'l');
    expect((patches.first.body! as Map).containsKey('cost_per_unit'), isFalse);
    expect(patches.last.body, {'cost_per_unit': 13000});
    expect(ingredientRow(s.db, 'oat')['cost_per_unit'], 13000);
  });

  testWidgets('INV-ING-028 edit with the unit unchanged is one PATCH of '
      'every field', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Cocoa Powder');
    await h.enterText(inRecord(byKey('ingredient-name')), 'Cocoa Powder 22%');
    await h.enterText(inRecord(byKey('ingredient-cost')), '0.3');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final patch = h.server.callsTo(catalogItemRoute, method: 'PATCH').single;
    expect(
      patch.path,
      '/inventory/orgs/${SeedIds.sabahOrg}/catalog/${InvIds.ingredient('cocoa')}',
    );
    final body = patch.body! as Map<String, Object?>;
    expect(body['name'], 'Cocoa Powder 22%');
    expect(body['unit'], 'g');
    expect(body['cost_per_unit'], 30);
    expect(body['category_id'], InvIds.category('dry_goods'));
    expect(body['supplier_id'], InvIds.supplier('metro'));
    // Not on the form: left as it is.
    expect(body.containsKey('description'), isFalse);
    await h.tap(backTo('Ingredients'));
    await search(h, 'Cocoa Powder 22%');
    expect(cellText('Cocoa Powder 22%'), findsOneWidget);
  });

  testWidgets('INV-ING-020 / INV-ALL-023 (divergence) a cost finer than a '
      'hundredth of a piastre and an inactive supplier survive a rename', (
    tester,
  ) async {
    final s = ingredientsServer();
    final id = InvIds.ingredient('hibiscus');
    s.db[InvTables.ingredients].update(id, {'cost_per_unit': 0.123456789});
    final supplier = ingredientRow(s.db, 'hibiscus')['supplier_id'];
    expect(supplier, InvIds.supplier('cairo-fresh'), reason: 'inactive');
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Dried Hibiscus');
    await h.enterText(inRecord(byKey('ingredient-name')), 'Hibiscus, dried');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final body = lastBody(h, catalogItemRoute, 'PATCH');
    expect(body['supplier_id'], supplier);
    expect(body.containsKey('cost_per_unit'), isFalse);
    expect(ingredientRow(s.db, 'hibiscus')['cost_per_unit'], 0.123456789);
  });

  testWidgets('INV-ING-020 (divergence) the cost keeps the hundredth of a '
      'piastre; blank is unknown', (tester) async {
    final h = await pumpIngredients(tester);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    await h.enterText(inDialog(byKey('ingredient-name')), 'Sea Salt');
    await h.enterText(inDialog(byKey('ingredient-cost')), '0.0045');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    expect(lastBody(h, catalogRoute, 'POST')['cost_per_unit'], 0.45);

    await h.go(ingredientsPath);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    await h.enterText(inDialog(byKey('ingredient-name')), 'Rock Salt');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final body = lastBody(h, catalogRoute, 'POST');
    expect(body.containsKey('cost_per_unit'), isTrue);
    expect(body['cost_per_unit'], isNull);
  });

  testWidgets('FDASH-W2-2 a typed cost keeps six decimals of a piastre (the '
      "web's rule); text that is not a cost is refused, never sent as "
      'no cost', (tester) async {
    final h = await pumpIngredients(tester);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    await h.enterText(inDialog(byKey('ingredient-name')), 'Sea Salt');
    for (final bad in ['-5', '1.2.3']) {
      await h.enterText(inDialog(byKey('ingredient-cost')), bad);
      await h.tap(formSave);
      await h.expectToast('Enter a valid cost');
      expect(h.server.callsTo(catalogRoute, method: 'POST'), isEmpty);
    }
    await h.enterText(inDialog(byKey('ingredient-cost')), '0.00456');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    expect(lastBody(h, catalogRoute, 'POST')['cost_per_unit'], 0.456);
  });

  testWidgets('INV-ING-023 / INV-ING-024 / INV-ING-025 the advanced fields: '
      'trimmed text, numbers, blanks left out', (tester) async {
    final h = await pumpIngredients(tester);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    await h.enterText(inDialog(byKey('ingredient-name')), '  Rose Water  ');
    await pick(h, 'ingredient-unit', 'ml');
    await h.enterText(inDialog(byKey('ingredient-pack-unit')), ' bottle ');
    await h.enterText(inDialog(byKey('ingredient-pack-size')), '250');
    await h.enterText(inDialog(byKey('ingredient-yield')), '97.5');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final body = lastBody(h, catalogRoute, 'POST');
    expect(body['name'], 'Rose Water');
    expect(body['unit'], 'ml');
    expect(body['pack_unit'], 'bottle');
    expect(body['pack_size'], 250);
    expect(body['yield_pct'], 97.5);
    expect(body.containsKey('density_g_per_ml'), isFalse);
  });

  testWidgets('INV-ING-026 / INV-ING-027 / INV-ING-050 reorder levels per '
      'ACTIVE branch; only filled rows are saved, after the ingredient', (
    tester,
  ) async {
    final s = ingredientsServer();
    s.db['branches'].update(SeedIds.heliopolis, {'is_active': false});
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    expect(inDialog(byKey('ingredient-pars')), findsOneWidget);
    for (final b in [SeedIds.maadi, SeedIds.newCairo, SeedIds.zamalek]) {
      expect(inDialog(byKey('ingredient-par-min-$b')), findsOneWidget);
    }
    expect(
      inDialog(byKey('ingredient-par-min-${SeedIds.heliopolis}')),
      findsNothing,
    );
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await h.enterText(
      inDialog(byKey('ingredient-par-min-${SeedIds.zamalek}')),
      '500',
    );
    await h.enterText(
      inDialog(byKey('ingredient-par-max-${SeedIds.maadi}')),
      '1200',
    );
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final created = s.db[InvTables.ingredients].firstWhere(
      (r) => r['name'] == 'Pistachio Paste',
    )!;
    final puts = h.server.callsTo(parRoute, method: 'PUT');
    expect(
      [for (final p in puts) (p.path, p.body)],
      [
        (
          '/inventory/branches/${SeedIds.zamalek}/stock/${created['id']}/par',
          {'par_min': 500, 'par_max': null},
        ),
        (
          '/inventory/branches/${SeedIds.maadi}/stock/${created['id']}/par',
          {'par_min': null, 'par_max': 1200},
        ),
      ],
    );
    final calls = h.server.calls.map((c) => c.template).toList();
    expect(calls.indexOf(catalogRoute) < calls.indexOf(parRoute), isTrue);
  });

  testWidgets('INV-ING-030 Save spins while the request runs', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Saffron');
    final gate = s.server.hold('POST', catalogRoute);
    await h.tap(formSave);
    expect(saveButton(tester).loading, isTrue);
    gate.release();
    await h.settle();
    await h.expectToast('Changes saved');
    expect(dialog, findsNothing);
  });

  testWidgets('INV-ING-031 / INV-ALL-011 a failed save toasts the server\'s '
      'words and keeps the dialog; a new category made first stays', (
    tester,
  ) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await pick(h, 'ingredient-category', 'New category…');
    await h.enterText(inDialog(byKey('ingredient-new-category')), 'Nut Pastes');
    s.server.fail(
      'POST',
      catalogRoute,
      MockResponse.badRequest('Unit must be one of: g, kg, ml, l, pcs'),
    );
    await h.tap(formSave);
    expect(
      inDialog(textHas('Unit must be one of: g, kg, ml, l, pcs')),
      findsOneWidget,
    );
    expect(dialog, findsOneWidget);
    expect(saveButton(tester).loading, isFalse);
    expect(fieldText(tester, 'ingredient-name'), 'Pistachio Paste');
    expect(
      s.db[InvTables.categories].firstWhere((c) => c['name'] == 'Nut Pastes'),
      isNotNull,
    );
    await h.flushTimers();
  });

  testWidgets('INV-ING-031 the server refuses a unit change across measures', (
    tester,
  ) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Sugar');
    s.server.fail(
      'PATCH',
      catalogItemRoute,
      MockResponse.badRequest(
        'A unit can only change within the same measure: g ↔ kg or ml ↔ l.',
      ),
    );
    await pickIn(h, record, 'ingredient-unit', 'kg');
    await h.tap(formSave);
    expect(
      inRecord(textHas('A unit can only change within the same measure')),
      findsOneWidget,
    );
    expect(record, findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('INV-ING-055 (divergence) a reorder level the server refuses: '
      'Save again finishes without a second ingredient', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.tap(byKey('ingredient-more'));
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await h.enterText(
      inDialog(byKey('ingredient-par-min-${SeedIds.zamalek}')),
      '500',
    );
    s.server.fail(
      'PUT',
      parRoute,
      MockResponse.badRequest('Par levels cannot be negative'),
    );
    final lists = h.server.callsTo(catalogRoute, method: 'GET').length;
    await h.tap(formSave);
    expect(
      inDialog(textHas('Par levels cannot be negative')),
      findsOneWidget,
    );
    expect(dialog, findsOneWidget);
    // The ingredient exists now: the list shows it.
    expect(h.server.callsTo(catalogRoute, method: 'GET').length, lists + 1);
    await h.flushTimers();
    // Edited after the failure: the new words reach the created ingredient.
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Cream');
    await h.enterText(inDialog(byKey('ingredient-cost')), '1.5');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    expect(h.server.callsTo(catalogRoute, method: 'POST'), hasLength(1));
    final patch = h.server.callsTo(catalogItemRoute, method: 'PATCH').single;
    final created = s.db[InvTables.ingredients].firstWhere(
      (r) => r['name'] == 'Pistachio Cream',
    )!;
    expect(
      patch.path,
      '/inventory/orgs/${SeedIds.sabahOrg}/catalog/${created['id']}',
    );
    expect(created['cost_per_unit'], 150);
    expect(h.server.callsTo(parRoute, method: 'PUT'), hasLength(2));
    expect(
      s.db[InvTables.ingredients].where((r) => r['name'] == 'Pistachio Paste'),
      isEmpty,
    );
  });

  testWidgets('INV-ING-055 (divergence) a new category renamed after a '
      'failure is created under its new name', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await pick(h, 'ingredient-category', 'New category…');
    await h.enterText(inDialog(byKey('ingredient-new-category')), 'Nut Paste');
    s.server.fail(
      'POST',
      catalogRoute,
      MockResponse.badRequest('Supplier does not belong to this organization'),
    );
    await h.tap(formSave);
    await h.flushTimers();
    await h.enterText(inDialog(byKey('ingredient-new-category')), 'Nut Pastes');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final posts = h.server.callsTo(categoriesRoute, method: 'POST');
    expect(
      [for (final p in posts) (p.body! as Map)['name']],
      ['Nut Paste', 'Nut Pastes'],
    );
    final cat = s.db[InvTables.categories].firstWhere(
      (c) => c['name'] == 'Nut Pastes',
    )!;
    expect(lastBody(h, catalogRoute, 'POST')['category_id'], cat['id']);
  });

  testWidgets('INV-ING-029 an untouched cost with a new unit is never sent '
      '(the server converts it)', (tester) async {
    final s = ingredientsServer();
    s.db[InvTables.ingredients].update(InvIds.ingredient('oat'), {
      'cost_per_unit': 12.345,
    });
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Oat Milk');
    await pickIn(h, record, 'ingredient-unit', 'L');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    expect(h.server.callsTo(catalogItemRoute, method: 'PATCH'), hasLength(1));
    expect(ingredientRow(s.db, 'oat')['cost_per_unit'], 12345);
  });

  testWidgets('INV-ING-052 a manager (no inventory.items.create) is not '
      'offered New ingredient', (tester) async {
    await pumpIngredients(tester, persona: Persona.manager);
    expect(byKey('ingredients-new'), findsNothing);
    expect(table, findsOneWidget);
  });

  testWidgets('INV-ALL-010 a save refreshes the inventory reads (catalog, '
      'stock)', (tester) async {
    final h = await pumpIngredients(tester, branch: SeedIds.zamalek);
    int n(String r) => h.server.callsTo(r, method: 'GET').length;
    final before = [n(catalogRoute), n(stockRoute)];
    await openCreate(h);
    await h.enterText(inDialog(byKey('ingredient-name')), 'Pistachio Paste');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    // The new ingredient's page then reads each place's stock too.
    expect(n(catalogRoute), before.first + 1);
    expect(n(stockRoute), greaterThan(before.last));
    expect(n(branchesRoute), greaterThan(0));
  });

  testWidgets('INV-ING-051 phone: the dialog is a centred card with its '
      'fields one under the other', (tester) async {
    final h = await pumpIngredients(tester, size: DashSize.phone, locale: 'ar');
    await openCreate(h);
    expect(
      find.ancestor(of: dialog, matching: find.byType(DashSurfaceScope)),
      findsOneWidget,
    );
    expectPhoneDialog(
      tester,
      primary: h.t('common.save'),
      secondary: h.t('common.cancel'),
    );
    final cat = tester.getRect(inDialog(byKey('ingredient-category')));
    final unit = tester.getRect(inDialog(byKey('ingredient-unit')));
    expect(cat.left, unit.left);
    expect(unit.top, greaterThan(cat.bottom));
  });
}
