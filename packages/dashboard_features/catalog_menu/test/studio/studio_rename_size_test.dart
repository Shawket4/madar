// FDASH-W2-1 (the web's WEB-16): `PUT /menu-items/{id}/sizes` upserts by
// label, so a renamed size is a NEW row with no recipe, and the old row goes
// with its recipe (or is deactivated when it has sales). The save must write
// the recipe of every renamed size to the id the server returns for its new
// label, or the size stops deducting stock while the page says saved.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

String _sizeId(DashHarness h, String key, String label) =>
    h.db![MenuTables.sizes].firstWhere(
          (z) => z['menu_item_id'] == item(key) && z['label'] == label,
        )!['id']!
        as String;

/// The size's own lines (bases and packaging rules add their own).
List<Map<String, Object?>> _linesOf(DashHarness h, String sizeId) => [
  for (final l in h.db![MenuTables.recipeLines].rows)
    if (l['size_id'] == sizeId && (l['source'] ?? 'own') == 'own') l,
];

void main() {
  testWidgets('a renamed size keeps its recipe (Large -> L)', (tester) async {
    final h = await pumpStudio(tester);
    final labels = studioLabel(h.t('menu.sizeLabel'));
    await h.enterText(labels.last, 'L');
    await tapSave(h);
    await h.expectToast(h.t('common.savedChanges'));
    final l = _sizeId(h, 'latte', 'L');
    final recipe = h.server.callsTo(recipeT);
    expect(recipe.map((c) => c.path), contains('/menu-item-sizes/$l/recipe'));
    expect(
      recipe.firstWhere((c) => c.path == '/menu-item-sizes/$l/recipe').body,
      {
        'lines': [
          {
            'ingredient_id': MenuSeedIds.ingredient('full_milk'),
            'quantity': 240.0,
            'unit': 'ml',
          },
        ],
      },
    );
    expect(_linesOf(h, l), hasLength(1));
  });

  testWidgets('"Add size" on a one-price item: the first size keeps the '
      'recipe the item had', (tester) async {
    final h = await pumpStudio(tester, key: 'cortado');
    await h.tap(studioText(h.t('modeling.grid.addSize')));
    final labels = studioLabel(h.t('menu.sizeLabel'));
    await h.enterText(labels.first, 'Small');
    await h.enterText(labels.last, 'Large');
    await h.enterText(
      studioLabel(h.t('modeling.grid.priceAria', args: {'size': 'Large'})),
      '90',
    );
    await h.enterText(
      studioLabel(
        h.t(
          'modeling.grid.cellAria',
          args: {'ingredient': 'Full cream milk', 'size': 'Large'},
        ),
      ),
      '90',
    );
    await tapSave(h);
    await h.expectToast(h.t('common.savedChanges'));
    final small = _sizeId(h, 'cortado', 'Small');
    final paths = h.server.callsTo(recipeT).map((c) => c.path);
    expect(paths, contains('/menu-item-sizes/$small/recipe'));
    final lines = _linesOf(h, small);
    expect(lines, hasLength(1));
    expect(lines.single['ingredient_id'], MenuSeedIds.ingredient('full_milk'));
  });

  // Review S1: the recipe write follows the id. A recipe step that fails
  // after a rename leaves the page unsaved (Save writes it again), and
  // renaming back, which the server answers with a new row, writes it too.
  testWidgets('S1 a failed recipe step after a rename stays unsaved; Save '
      'writes it', (tester) async {
    final s = studioServer();
    final refusal = MockResponse.badRequest('Quantity must be more than 0');
    s.server.fail('PUT', recipeT, refusal);
    final h = await pumpStudio(tester, seeded: s);
    await h.enterText(studioLabel(h.t('menu.sizeLabel')).last, 'L');
    await tapSave(h);
    await h.expectToast(
      h.t(
        'menu.studio.saveFailedIn',
        args: {
          'section': h.t('menu.studio.sectionRecipeFor', args: {'label': 'L'}),
          'error': h.refusalWords(refusal),
        },
      ),
    );
    final l = _sizeId(h, 'latte', 'L');
    expect(_linesOf(h, l), isEmpty);
    // Still something to save: the recipe of L.
    expect(saveBar, findsOneWidget);
    await tapSave(h);
    await h.expectToast(h.t('common.savedChanges'));
    expect(_linesOf(h, l), hasLength(1));
  });

  testWidgets('S1 renaming back after a failed recipe step writes the recipe '
      'to the row the server made', (tester) async {
    final s = studioServer();
    s.server.fail(
      'PUT',
      recipeT,
      MockResponse.badRequest('Quantity must be more than 0'),
    );
    final h = await pumpStudio(tester, seeded: s);
    await h.enterText(studioLabel(h.t('menu.sizeLabel')).last, 'L');
    await tapSave(h);
    await h.flushTimers();
    await h.enterText(studioLabel(h.t('menu.sizeLabel')).last, 'Large');
    await tapSave(h);
    await h.expectToast(h.t('common.savedChanges'));
    final large = _sizeId(h, 'latte', 'Large');
    expect(_linesOf(h, large), hasLength(1));
    expect(_linesOf(h, large).single['quantity'], anyOf('240', 240));
  });
}
