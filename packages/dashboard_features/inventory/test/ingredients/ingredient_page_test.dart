// An ingredient's page: its details in one form with one Save (a cleared
// field goes as `null_clears`), its stock and history, where it is used, and
// the page's menu; driven through the real shell.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/ingredients/ingredient_form.dart';
import 'package:dashboard_inventory/src/waste/waste_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../dialog_buttons.dart';
import 'support.dart';

/// The newest movements of [key] at [branchId], as the server orders them.
List<MockRow> movementsOf(MockDb db, String branchId, String key) {
  final rows = db[InvTables.movements].where(
    (m) =>
        m['branch_id'] == branchId &&
        m['org_ingredient_id'] == InvIds.ingredient(key),
  );
  rows.sort((a, b) {
    final c = DateTime.parse(
      b['created_at']! as String,
    ).compareTo(DateTime.parse(a['created_at']! as String));
    return c != 0 ? c : compareJson(b['id'], a['id']);
  });
  return rows;
}

void main() {
  testWidgets('its name, category and supplier; a branch cost when the branch '
      'has one', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    final f = h.container.read(formatProvider);
    final rec = stockRow(s.db, SeedIds.zamalek, 'house-blend')!;
    final cost = rec['cost_per_unit'] as num?;
    await openIngredient(h, 'House Blend Beans', tab: 'Stock');
    expect(inRecord(find.text('Coffee Beans · Nile Roasters')), findsOneWidget);
    final label = cost != null ? 'Branch cost' : 'Standard cost';
    expect(
      tester.widget<Text>(byKey('ingredient-cost-line')).data,
      '$label: ${dashFigure(f.fmtMoney(cost ?? 90))}',
    );
  });

  testWidgets('All branches: what each place holds; nothing to count', (
    tester,
  ) async {
    final h = await pumpIngredients(tester);
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    expect(byKey('ingredient-count'), findsNothing);
    expect(byKey('ingredient-place-${SeedIds.zamalek}'), findsOneWidget);
    expect(h.server.callsTo(movementsRoute), isEmpty);
  });

  testWidgets('Used in lists the recipes', (tester) async {
    final h = await pumpIngredients(tester);
    await openIngredient(h, 'Oat Milk', tab: 'Used in');
    expect(h.location.queryParameters['tab'], 'used');
    expect(inRecord(find.byType(DashErrorState)), findsNothing);
  });

  testWidgets('Back returns to the list', (tester) async {
    final h = await pumpIngredients(tester);
    await openIngredient(h, 'Oat Milk');
    await h.tap(backTo('Ingredients'));
    expect(record, findsNothing);
    expect(h.location.path, ingredientsPath);
  });

  testWidgets('reorder levels are in the form: one Save sends the changed '
      'places only; a refusal stays beside Save', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Almond Milk');
    final min = 'ingredient-par-min-${SeedIds.zamalek}';
    final rec = stockRow(s.db, SeedIds.zamalek, 'almond')!;
    expect(fieldText(tester, min), '${(rec['par_min']! as num).toInt()}');
    await h.enterText(byKey(min), '2500');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final put = h.server.callsTo(parRoute, method: 'PUT').single;
    expect(
      put.path,
      '/inventory/branches/${SeedIds.zamalek}/stock/${InvIds.ingredient('almond')}/par',
    );
    expect((put.body! as Map)['par_min'], 2500);
    expect(stockRow(s.db, SeedIds.zamalek, 'almond')!['par_min'], 2500);

    s.server.fail('PUT', parRoute, MockResponse.denied('inventory.adjust'));
    await h.enterText(byKey(min), '2600');
    await h.tap(formSave);
    expect(
      textHas(h.refusalWords(MockResponse.denied('inventory.adjust'))),
      findsWidgets,
    );
    expect(fieldText(tester, min), '2600');
    await h.flushTimers();
  });

  testWidgets('a field emptied is cleared, not left as it was (null_clears)', (
    tester,
  ) async {
    final h = await pumpIngredients(tester);
    await openIngredient(h, 'Full Cream Milk');
    await h.enterText(byKey('ingredient-pack-unit'), '');
    await h.tap(formSave);
    await h.expectToast('Changes saved');
    final body = lastBody(h, catalogItemRoute, 'PATCH');
    expect(body['null_clears'], isTrue);
    expect(body.containsKey('pack_unit'), isTrue);
    expect(body['pack_unit'], isNull);
  });

  testWidgets('without inventory.adjust the fields are read only', (
    tester,
  ) async {
    final s = ingredientsServer();
    grantWithout(s.server, Persona.owner, {'inventory.adjust'});
    final h = await pumpIngredients(tester, server: s.server, db: s.db);
    await openIngredient(h, 'Oat Milk');
    expect(
      tester.widget<DashTextField>(byKey('ingredient-name')).enabled,
      isFalse,
    );
    expect(find.byType(DashSaveBar), findsNothing);
  });

  testWidgets('Record waste in the menu opens it on this ingredient', (
    tester,
  ) async {
    final h = await pumpIngredients(tester, branch: SeedIds.zamalek);
    await openIngredient(h, 'House Blend Beans');
    await recordAct(h, 'Record waste');
    expect(find.byType(RecordWasteDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RecordWasteDialog),
        matching: textHas('House Blend Beans'),
      ),
      findsWidgets,
    );
  });

  testWidgets('INV-ING-035 On hand below zero: tinted figure, "Below zero", '
      'when it was last counted', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    final f = h.container.read(formatProvider);
    final rec = stockRow(s.db, SeedIds.zamalek, 'oat')!;
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    final box = byKey('ingredient-on-hand');
    expect(inRecord(find.text('On hand')), findsOneWidget);
    expect(
      find.descendant(
        of: box,
        matching: textHas(dashFigure(f.fmtNumber(rec['on_hand']! as num))),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: box, matching: find.text('Below zero')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: box,
        matching: find.text(
          'Last counted ${dashFigure(f.fmtDateTime(rec['last_counted_at']))}',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('INV-ING-035 never counted at this branch', (tester) async {
    final h = await pumpIngredients(tester, branch: SeedIds.zamalek);
    await openIngredient(h, 'Hazelnut Syrup', tab: 'Stock');
    expect(
      inRecord(
        find.text(
          'Never counted at this branch. Count it to set the real figure.',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('INV-ING-036 / INV-ALL-024 (divergence) Count this item with no '
      'open count starts a one-item count, then Stock counts on the same '
      'branch', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    await openIngredient(h, 'Oat Milk');
    await h.tap(inRecord(byKey('ingredient-count')));
    final post = h.server.callsTo(stocktakesRoute, method: 'POST').single;
    expect(post.path, '/stocktakes/branches/${SeedIds.zamalek}');
    expect(post.body, {
      'category_id': null,
      'note': null,
      'org_ingredient_ids': [InvIds.ingredient('oat')],
    });
    expect(record, findsNothing);
    expect(h.location.path, '/inventory/counts');
    expect(h.container.read(currentScopeProvider).branchId, SeedIds.zamalek);
    final open = s.db[InvTables.stocktakes].firstWhere(
      (st) =>
          st['branch_id'] == SeedIds.zamalek && st['status'] == 'in_progress',
    );
    expect(open, isNotNull);
  });

  testWidgets('INV-ING-036 with a count open it just goes there', (
    tester,
  ) async {
    final h = await pumpIngredients(tester, branch: SeedIds.newCairo);
    await openIngredient(h, 'Sugar');
    await h.tap(inRecord(byKey('ingredient-count')));
    expect(h.server.callsTo(stocktakesRoute, method: 'POST'), isEmpty);
    expect(h.location.path, '/inventory/counts');
  });

  testWidgets('INV-ING-036 a refused count toasts and stays on the page', (
    tester,
  ) async {
    final s = ingredientsServer();
    s.server.fail(
      'POST',
      stocktakesRoute,
      MockResponse.denied('inventory.counts.create'),
    );
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    await openIngredient(h, 'Oat Milk');
    await h.tap(inRecord(byKey('ingredient-count')));
    expect(
      textHas(h.refusalWords(MockResponse.denied('inventory.counts.create'))),
      findsOneWidget,
    );
    expect(record, findsOneWidget);
    expect(h.location.path, startsWith('$ingredientsPath/'));
    await h.flushTimers();
  });

  testWidgets('INV-ING-056 the counts can\'t be read: a toast in words, and no '
      'count is started blindly', (tester) async {
    final s = ingredientsServer();
    final boom = MockResponse.error(500, 'down');
    s.server.fail('GET', stocktakesRoute, boom, times: null);
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.newCairo,
    );
    await openIngredient(h, 'Sugar');
    await h.tap(inRecord(byKey('ingredient-count')));
    await h.expectToast(h.refusalWords(boom));
    expect(h.server.callsTo(stocktakesRoute, method: 'POST'), isEmpty);
    expect(record, findsOneWidget);
  });

  testWidgets('INV-ING-038 / INV-ING-048 stock history: the latest 50, '
      'signed and tinted, with the balance', (tester) async {
    final s = ingredientsServer();
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    expect(h.server.callsTo(movementsRoute), isEmpty);
    final f = h.container.read(formatProvider);
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    final call = h.server.callsTo(movementsRoute).single;
    expect(call.path, '/inventory/branches/${SeedIds.zamalek}/movements');
    expect(call.query, {
      'org_ingredient_id': [InvIds.ingredient('oat')],
      'per_page': ['50'],
    });
    expect(inRecord(find.text('Stock history')), findsOneWidget);
    final rows = movementsOf(s.db, SeedIds.zamalek, 'oat');
    final first = rows.first;
    final list = byKey('ingredient-history');
    // Every one of the latest 50, no more.
    final shown = find.descendant(
      of: list,
      matching: find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('movement-') &&
            !(w.key! as ValueKey<String>).value.startsWith('movement-qty-'),
      ),
    );
    expect(shown, findsNWidgets(rows.length < 50 ? rows.length : 50));
    final row = byKey('movement-${first['id']}');
    expect(
      find.descendant(
        of: row,
        matching: find.text(
          h.t('inventory.movements.types.${first['movement_type']}'),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text(dashFigure(f.fmtDateTime(first['created_at']))),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text(
          dashFigure(f.fmtNumber(first['balance_after']! as num)),
        ),
      ),
      findsOneWidget,
    );
    // Signed quantity + unit, red below zero and green otherwise.
    final colors = tester.element(record).madarColors;
    for (final m in rows.take(rows.length < 50 ? rows.length : 50)) {
      final qty = tester.widget<Text>(byKey('movement-qty-${m['id']}'));
      final q = m['quantity']! as num;
      expect(
        qty.data,
        dashFigure(
          '${f.fmtNumber(q, const NumberOptions(signDisplay: SignDisplay.exceptZero))} ml',
        ),
      );
      expect(
        qty.style!.color,
        (q < 0 ? DashTone.danger : DashTone.success).foreground(colors),
        reason: '$q',
      );
    }
  });

  testWidgets('INV-ING-039 stock history loading: four skeleton rows', (
    tester,
  ) async {
    final s = ingredientsServer();
    final gate = s.server.hold('GET', movementsRoute);
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    expect(
      find.descendant(
        of: byKey('ingredient-history-loading'),
        matching: find.byType(DashSkeleton),
      ),
      findsNWidgets(12),
    );
    gate.release();
    await h.settle();
    expect(inRecord(byKey('ingredient-history')), findsOneWidget);
  });

  testWidgets('INV-ING-040 / INV-ALL-026 stock history error: its title and '
      'Retry, no server words; Retry asks again', (tester) async {
    final s = ingredientsServer();
    s.server.fail(
      'GET',
      movementsRoute,
      MockResponse.error(500, 'ledger offline'),
      times: null,
    );
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    expect(inRecord(find.text("Couldn't load stock history")), findsOneWidget);
    expect(inRecord(textHas('ledger offline')), findsNothing);
    final n = h.server.callsTo(movementsRoute).length;
    final stock = h.server.callsTo(stockRoute).length;
    s.server.clearFailures();
    await h.tap(inRecord(find.text('Retry')));
    expect(h.server.callsTo(movementsRoute).length, n + 1);
    expect(h.server.callsTo(stockRoute).length, stock);
    expect(inRecord(byKey('ingredient-history')), findsOneWidget);
  });

  testWidgets('INV-ING-041 / INV-ING-049 no movements and no branch row: '
      '"No movements yet", on hand 0', (tester) async {
    final h = await pumpIngredients(tester, branch: SeedIds.heliopolis);
    await openIngredient(h, 'Sugar', tab: 'Stock');
    expect(inRecord(find.text('No movements yet')), findsOneWidget);
    expect(
      find.descendant(
        of: byKey('ingredient-on-hand'),
        matching: textHas('${dashFigure('0')} g'),
      ),
      findsOneWidget,
    );
  });

  test('reorder levels follow the unit as the server converts them; a blank '
      'stays blank', () {
    expect(
      levelsIn(
        const {'b1': (min: '1000', max: '5000'), 'b2': (min: '250', max: '')},
        'g',
        'kg',
      ),
      const {'b1': (min: '1', max: '5'), 'b2': (min: '0.25', max: '')},
    );
  });

  testWidgets('INV-ING-053 a movement type with no word reads its code', (
    tester,
  ) async {
    final s = ingredientsServer();
    final rows = movementsOf(s.db, SeedIds.zamalek, 'oat');
    s.db[InvTables.movements].update(rows.first['id']! as String, {
      'movement_type': 'barter_in',
    });
    final h = await pumpIngredients(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    h.allowMissingKeys = true;
    await openIngredient(h, 'Oat Milk', tab: 'Stock');
    expect(inRecord(find.text('barter_in')), findsOneWidget);
  });
}
