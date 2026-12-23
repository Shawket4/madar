// Ingredients ▸ Categories (the web's categories-tab.tsx), through the real
// shell: add, rename, packaging, delete with its reassign dialog, and the
// server's refusals. The INV-SET ids are those of the old settings page.
import 'package:dashboard_api/dashboard_api.dart' show IngredientCategory;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/ingredients/categories_tab.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dialog_buttons.dart';
import 'support.dart' hide dialog, table;

const String categoryRoute = '/inventory/orgs/{org_id}/categories/{id}';

String cat(String slug) => InvIds.category(slug);

Finder get _table => byKey('categories-table');
Finder get _name => byKey('category-name');
Finder _switch(String slug) => byKey('category-packaging-${cat(slug)}');
Finder _menu(String slug) => byKey('category-menu-${cat(slug)}');
Finder _in(Finder of, Finder f) => find.descendant(of: of, matching: f);

bool _enabled(WidgetTester tester, Finder f) =>
    tester.widget<DashButton>(f).onPressed != null;

int _gets(DashHarness h) =>
    h.server.callsTo(categoriesRoute, method: 'GET').length;

int _usersOf(MockDb db, String slug) => db[InvTables.ingredients]
    .where((i) => i['category_id'] == cat(slug))
    .length;

IngredientCategory _shown(WidgetTester tester, String slug) => tester
    .widget<DashDataTable<IngredientCategory>>(_table)
    .rows
    .singleWhere((c) => c.slug == slug);

Future<DashHarness> _open(
  WidgetTester tester, {
  Persona persona = Persona.owner,
  DashSize size = DashSize.desktop,
  MockServer? server,
  MockDb? db,
}) => pumpIngredients(
  tester,
  path: '$ingredientsPath?tab=categories',
  persona: persona,
  size: size,
  server: server,
  db: db,
);

Future<void> _act(DashHarness h, String slug, String act) async {
  await h.tap(_menu(slug));
  await h.tap(find.text(act).last);
}

Future<void> _new(DashHarness h, String name) async {
  await h.tap(byKey('category-new'));
  await h.enterText(_name, name);
}

void main() {
  group('INV-SET-020 a new category', () {
    testWidgets('Save waits for a name; it is trimmed, and the list has it', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tap(byKey('category-new'));
      expect(_enabled(tester, dialogSave), isFalse);
      await h.enterText(_name, '   ');
      expect(_enabled(tester, dialogSave), isFalse);
      await h.enterText(_name, '  Seasonal  ');
      final before = _gets(h);
      await h.tap(dialogSave);
      final post = h.server.callsTo(categoriesRoute, method: 'POST').single;
      expect(post.path, '/inventory/orgs/${SeedIds.sabahOrg}/categories');
      expect(post.body, {'name': 'Seasonal'});
      expect(_gets(h), greaterThan(before));
      expect(find.byType(CategoryNameDialog), findsNothing);
      expect(_in(_table, find.text('Seasonal')), findsOneWidget);
      await h.expectToast('Changes saved');
    });

    testWidgets('Enter in the name saves too', (tester) async {
      final h = await _open(tester);
      await _new(h, 'Tea');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await h.settle();
      expect(h.server.callsTo(categoriesRoute, method: 'POST').single.body, {
        'name': 'Tea',
      });
      await h.expectToast('Changes saved');
    });

    for (final (what, name, refusal) in [
      (
        'no letter or digit',
        '!!!',
        MockResponse.badRequest('Category name must contain a letter or digit'),
      ),
      (
        'a key that exists',
        'Milk',
        MockResponse.conflict("A category with the key 'milk' already exists"),
      ),
    ]) {
      testWidgets('$what: the server\'s refusal is a toast and the name '
          'stays', (tester) async {
        final h = await _open(tester);
        await _new(h, name);
        await h.tap(dialogSave);
        await h.expectToast(h.refusalWords(refusal));
        expect(fieldText(tester, 'category-name'), name);
      });
    }
  });

  group('INV-SET-010 / 026 the packaging switch', () {
    testWidgets('names its category; toggling PATCHes is_packaging only', (
      tester,
    ) async {
      final h = await _open(tester);
      expect(tester.widget<DashSwitch>(_switch('packaging')).value, isTrue);
      expect(tester.widget<DashSwitch>(_switch('milk')).value, isFalse);
      expect(
        tester.widget<DashSwitch>(_switch('milk')).semanticLabel,
        'Milk is packaging',
      );
      await h.tap(_switch('milk'));
      final patch = h.server.callsTo(categoryRoute, method: 'PATCH').single;
      expect(patch.path, endsWith('/categories/${cat('milk')}'));
      expect(patch.body, {'is_packaging': true});
      expect(_shown(tester, 'milk').isPackaging, isTrue);
      expect(tester.widget<DashSwitch>(_switch('milk')).value, isTrue);
    });

    testWidgets('a failure is a toast and the switch goes back', (
      tester,
    ) async {
      final s = ingredientsServer();
      final boom = MockResponse.error(500, 'The ledger is resting');
      s.server.fail('PATCH', categoryRoute, boom);
      final h = await _open(tester, server: s.server, db: s.db);
      await h.tap(_switch('milk'));
      await h.expectToast(h.refusalWords(boom));
      expect(tester.widget<DashSwitch>(_switch('milk')).value, isFalse);
    });
  });

  group('INV-SET-021 rename', () {
    testWidgets('its name is there; the new one is trimmed and sent alone', (
      tester,
    ) async {
      final h = await _open(tester);
      await _act(h, 'milk', 'Rename');
      expect(fieldText(tester, 'category-name'), 'Milk');
      await h.enterText(_name, ' Fresh milk ');
      await h.tap(dialogSave);
      expect(h.server.callsTo(categoryRoute, method: 'PATCH').single.body, {
        'name': 'Fresh milk',
      });
      expect(_in(_table, find.text('Fresh milk')), findsOneWidget);
      await h.expectToast('Changes saved');
    });

    testWidgets('a row opens it; Cancel asks nothing', (tester) async {
      final h = await _open(tester);
      await h.tap(_in(_table, find.text('Milk')));
      expect(find.byType(CategoryNameDialog), findsOneWidget);
      await h.tap(dialogCancel);
      expect(find.byType(CategoryNameDialog), findsNothing);
      expect(h.server.callsTo(categoryRoute, method: 'PATCH'), isEmpty);
    });

    testWidgets('a failure is a toast and the dialog stays', (tester) async {
      final s = ingredientsServer();
      final boom = MockResponse.error(500, 'The ledger is resting');
      s.server.fail('PATCH', categoryRoute, boom);
      final h = await _open(tester, server: s.server, db: s.db);
      await _act(h, 'milk', 'Rename');
      await h.enterText(_name, 'Dairy');
      await h.tap(dialogSave);
      await h.expectToast(h.refusalWords(boom));
      expect(fieldText(tester, 'category-name'), 'Dairy');
    });
  });

  group('INV-SET-013…016 delete', () {
    testWidgets('General is marked as the default and has no Delete', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tap(_menu('general'));
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('in use: Delete waits for where its ingredients go, then they '
        'move', (tester) async {
      final s = ingredientsServer();
      final users = _usersOf(s.db, 'syrup');
      final general = _usersOf(s.db, 'general');
      final h = await _open(tester, server: s.server, db: s.db);
      final name = _shown(tester, 'syrup').name;
      await _act(h, 'syrup', 'Delete');
      expect(
        _in(find.byType(DeleteCategoryDialog), textHas('$users')),
        findsWidgets,
      );
      expect(_enabled(tester, dialogSave), isFalse);
      await h.tap(byKey('category-move-to'));
      expect(
        tester
            .widget<DashOptionList<String>>(find.byType(DashOptionList<String>))
            .options
            .map((o) => o.label),
        isNot(contains(name)),
      );
      await h.tap(find.text(_shown(tester, 'general').name).last);
      await h.tap(dialogSave);
      final sent = h.server.callsTo(categoryRoute, method: 'DELETE').single;
      expect(sent.query['reassign_to'], [cat('general')]);
      expect(_usersOf(s.db, 'general'), general + users);
      expect(_in(_table, find.text(name)), findsNothing);
      await h.expectToast('Done');
    });

    testWidgets('empty: no picker, and no reassign_to', (tester) async {
      final s = ingredientsServer();
      s.db[InvTables.categories].insert({
        'id': cat('seasonal'),
        'org_id': SeedIds.sabahOrg,
        'slug': 'seasonal',
        'name': 'Seasonal',
        'sort_order': 8,
        'is_packaging': false,
        'ingredient_count': 0,
      });
      final h = await _open(tester, server: s.server, db: s.db);
      await _act(h, 'seasonal', 'Delete');
      expect(byKey('category-move-to'), findsNothing);
      await h.tap(dialogSave);
      final sent = h.server.callsTo(categoryRoute, method: 'DELETE').single;
      expect(sent.query.containsKey('reassign_to'), isFalse);
      await h.expectToast('Done');
    });

    testWidgets('a failure is a toast; the dialog stays open', (tester) async {
      final s = ingredientsServer();
      final boom = MockResponse.error(500, 'The ledger is resting');
      s.server.fail('DELETE', categoryRoute, boom);
      final h = await _open(tester, server: s.server, db: s.db);
      await _act(h, 'syrup', 'Delete');
      await h.tap(byKey('category-move-to'));
      await h.tap(find.text(_shown(tester, 'general').name).last);
      await h.tap(dialogSave);
      await h.expectToast(h.refusalWords(boom));
      expect(find.byType(DeleteCategoryDialog), findsOneWidget);
    });
  });

  testWidgets('INV-SET-023 a manager renames and marks packaging, but is not '
      'offered New or Delete (the server refuses them)', (tester) async {
    final h = await _open(tester, persona: Persona.manager);
    expect(byKey('category-new'), findsNothing);
    expect(tester.widget<DashSwitch>(_switch('milk')).enabled, isTrue);
    await h.tap(_menu('milk'));
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('the search narrows the list by name', (tester) async {
    final h = await _open(tester);
    await h.enterText(
      _in(find.byType(DashListPage), find.byType(EditableText)).first,
      'milk',
    );
    expect(_in(_table, find.text('Milk')), findsOneWidget);
    expect(_in(_table, find.text('General')), findsNothing);
  });
}
