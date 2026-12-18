// `/menu/combined` (MENU-CMB-001..015) driven through the real shell: the
// organisation's list, a branch's view, reorder, delete, show and hide, the
// states and the gating. The rules run in Rust (madar-catalog `combined`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_page.dart';
import 'package:dashboard_catalog_menu/src/mock/combined_mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

typedef P = CombinedCategoriesPage;

/// One more of the organisation's (or of [branch]) with [members].
String _add(
  MockDb db,
  String name,
  List<String> members, {
  String? branch,
  int order = 5,
}) =>
    db[combinedTable].insert({
          'org_id': sabahOrg,
          'branch_id': branch,
          'name': name,
          'name_translations': {'en': name},
          'display_order': order,
          'image_catalog_key': null,
          'category_ids': [for (final m in members) cat(m)],
          'hidden_branch_ids': <String>[],
          'created_at': db.nowIso,
          'updated_at': db.nowIso,
        }, timestamps: false)['id']!
        as String;

bool _switchOn(WidgetTester tester, String id) =>
    tester.widget<DashSwitch>(find.byKey(P.switchKey(id))).value;

void main() {
  testWidgets('MENU-CMB-001 the organisation\'s list, in the rule\'s order, '
      'with what the till opens', (tester) async {
    final h = await pumpCombined(tester);
    expect(lastCall(h, 'GET', listRoute).query, {
      'org_id': [sabahOrg],
    });
    expect(shownOrder(tester, P.orgListKey), [drinks, bites]);
    // A branch's own is never in the organisation's list.
    expect(rowOf(morning), findsNothing);
    expect(inRow(drinks, find.text('Drinks')), findsOneWidget);
    for (final member in ['Hot Coffee', 'Iced Coffee', 'Tea & More']) {
      expect(inRow(drinks, find.text(member)), findsOneWidget);
    }
    // 11 hot + 7 iced + 6 tea; 5 bakery + 4 desserts (the seed's items).
    expect(
      inRow(drinks, find.text('On the till: 24 items in 3 categories')),
      findsOneWidget,
    );
    expect(
      inRow(bites, find.text('On the till: 9 items in 2 categories')),
      findsOneWidget,
    );
    expect(find.byKey(P.notShownKey(drinks)), findsNothing);
    expect(inRow(bites, find.text('Hidden at 1 branch')), findsOneWidget);
    expect(find.byKey(P.hiddenCountKey(drinks)), findsNothing);
    expect(
      inPage(
        find.text(
          'Drag to set the order. On the till, combined categories come '
          'before the categories themselves.',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('MENU-CMB-002 one the till will not show says so, and why', (
    tester,
  ) async {
    final s = combinedServer();
    final empty = _add(s.db, 'Later', const []);
    final nothing = _add(s.db, 'Juice bar', const ['juice'], order: 6);
    for (final m in s.db[MenuTables.menuItems].where(
      (m) => m['category_id'] == cat('juice'),
    )) {
      m['is_active'] = false;
    }
    s.db[MenuTables.categories].find(cat('tea'))!['is_active'] = false;
    await pumpCombined(tester, seeded: s);
    expect(inRow(empty, find.text('Not shown on the till')), findsOneWidget);
    expect(
      inRow(empty, find.text('It has no categories yet.')),
      findsOneWidget,
    );
    expect(find.byKey(P.notShownKey(nothing)), findsOneWidget);
    expect(
      inRow(nothing, find.text('Its categories have nothing on sale.')),
      findsOneWidget,
    );
    // A member that is switched off stays listed, marked, and is not counted.
    expect(inRow(drinks, find.text('Tea & More (off)')), findsOneWidget);
    expect(
      inRow(drinks, find.text('On the till: 18 items in 2 categories')),
      findsOneWidget,
    );
  });

  testWidgets('MENU-CMB-003 Move down reorders at once and saves every id of '
      'the organisation\'s, once', (tester) async {
    final h = await pumpCombined(tester);
    await h.tap(labelIn(rowOf(drinks), 'Move down'));
    final call = lastCall(h, 'PUT', orderRoute);
    expect(call.body, {
      'org_id': sabahOrg,
      'ordered_ids': [bites, drinks],
    });
    expect(shownOrder(tester, P.orgListKey), [bites, drinks]);
    await h.expectToast('Changes saved');
    // The server's order, read again.
    expect(shownOrder(tester, P.orgListKey), [bites, drinks]);
    expect(h.server.callsTo(listRoute, method: 'GET'), hasLength(2));
  });

  testWidgets('MENU-CMB-003 dragging a row by its handle saves the new '
      'order', (tester) async {
    final h = await pumpCombined(tester);
    final handle = labelIn(rowOf(drinks), 'Drag Drinks to reorder');
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    await drag.moveBy(const Offset(0, 60));
    await tester.pump();
    await drag.moveBy(const Offset(0, 80));
    await tester.pump();
    await drag.up();
    await h.settle();
    expect(lastCall(h, 'PUT', orderRoute).body, {
      'org_id': sabahOrg,
      'ordered_ids': [bites, drinks],
    });
    await h.expectToast('Changes saved');
  });

  testWidgets('MENU-CMB-004 a refused reorder puts the rows back and says '
      'why', (tester) async {
    final s = combinedServer();
    final refusal = MockResponse.badRequest(
      "ordered_ids must contain exactly the scope's combined categories",
    );
    s.server.fail('PUT', orderRoute, refusal);
    final h = await pumpCombined(tester, seeded: s);
    await h.tap(labelIn(rowOf(bites), 'Move up'));
    expect(shownOrder(tester, P.orgListKey), [drinks, bites]);
    await h.expectToast(h.refusalWords(refusal));
  });

  testWidgets('MENU-CMB-005 Delete asks first, then deletes and refreshes '
      'only the list', (tester) async {
    final h = await pumpCombined(tester);
    final categoryReads = h.server.callsTo('/categories', method: 'GET').length;
    await h.tap(labelIn(rowOf(bites), 'Delete Quick bites'));
    expect(find.text('Delete Quick bites?'), findsOneWidget);
    expect(
      find.text(
        'The tills stop showing it. Its categories and their items stay as '
        'they are.',
      ),
      findsOneWidget,
    );
    await h.tap(find.text('Cancel'));
    expect(h.server.callsTo(oneRoute, method: 'DELETE'), isEmpty);

    await h.tap(labelIn(rowOf(bites), 'Delete Quick bites'));
    await h.tap(find.text('Delete').last);
    expect(lastCall(h, 'DELETE', oneRoute).path, '$listRoute/$bites');
    await h.expectToast('Changes saved');
    expect(rowOf(bites), findsNothing);
    expect(rowOf(drinks), findsOneWidget);
    expect(
      h.server.callsTo('/categories', method: 'GET'),
      hasLength(categoryReads),
      reason: 'the menu is not re-read',
    );
  });

  testWidgets('MENU-CMB-005 a refused delete shows the server\'s words', (
    tester,
  ) async {
    final s = combinedServer();
    final refusal = MockResponse.denied('menu.categories.delete');
    s.server.fail('DELETE', oneRoute, refusal);
    final h = await pumpCombined(tester, seeded: s);
    await h.tap(labelIn(rowOf(bites), 'Delete Quick bites'));
    await h.tap(find.text('Delete').last);
    await h.expectToast(h.refusalWords(refusal));
    expect(rowOf(bites), findsOneWidget);
  });

  testWidgets('MENU-CMB-006 a branch: the organisation\'s with its switch, '
      'then its own; another branch\'s own never', (tester) async {
    final h = await pumpCombined(tester, branchId: SeedIds.zamalek);
    expect(inPage(find.text('From the organisation')), findsOneWidget);
    expect(inPage(find.text('Only at Zamalek')), findsOneWidget);
    expect(shownOrder(tester, P.branchOrgListKey), [drinks, bites]);
    expect(shownOrder(tester, P.branchOwnListKey), [morning]);
    expect(_switchOn(tester, drinks), isTrue);
    expect(_switchOn(tester, bites), isTrue);
    // The organisation's are read where they stand: no edit, no delete.
    expect(labelIn(rowOf(drinks), 'Edit Drinks'), findsNothing);
    expect(labelIn(rowOf(drinks), 'Delete Drinks'), findsNothing);
    expect(labelIn(rowOf(morning), 'Edit Morning counter'), findsOneWidget);
    // 4 breakfast + 11 hot.
    expect(
      inRow(morning, find.text('On the till: 15 items in 2 categories')),
      findsOneWidget,
    );
    // How many branches hide it is the organisation's business.
    expect(find.byKey(P.hiddenCountKey(bites)), findsNothing);
    expect(inPage(find.text('Add for this branch')), findsOneWidget);

    await h.container.read(scopeProvider.notifier).setBranch(SeedIds.newCairo);
    await h.settle();
    expect(rowOf(morning), findsNothing);
    expect(
      inPage(find.text('This branch has none of its own')),
      findsOneWidget,
    );
    expect(_switchOn(tester, bites), isFalse, reason: 'New Cairo hides it');
    // What it would open is still said (asked of the organisation's till).
    expect(find.byKey(P.notShownKey(bites)), findsNothing);
    // One list, one read, whatever the branch.
    expect(h.server.callsTo(listRoute, method: 'GET'), hasLength(1));
  });

  testWidgets('MENU-CMB-007 the switch hides one of the organisation\'s at '
      'this branch, and shows it again', (tester) async {
    final h = await pumpCombined(tester, branchId: SeedIds.newCairo);
    await h.tap(find.byKey(P.switchKey(drinks)));
    final hide = lastCall(h, 'PUT', hideRoute);
    expect(hide.path, '$listRoute/$drinks/hidden-branches/${SeedIds.newCairo}');
    await h.expectToast('Changes saved');
    expect(_switchOn(tester, drinks), isFalse);

    await h.tap(find.byKey(P.switchKey(bites)));
    final show = lastCall(h, 'DELETE', hideRoute);
    expect(show.path, '$listRoute/$bites/hidden-branches/${SeedIds.newCairo}');
    await h.expectToast('Changes saved');
    expect(_switchOn(tester, bites), isTrue);
  });

  testWidgets('MENU-CMB-007 a refused hide leaves the switch where it was', (
    tester,
  ) async {
    final s = combinedServer();
    final refusal = MockResponse.forbidden('Not assigned to this branch');
    s.server.fail('PUT', hideRoute, refusal);
    final h = await pumpCombined(tester, seeded: s, branchId: SeedIds.maadi);
    await h.tap(find.byKey(P.switchKey(drinks)));
    await h.expectToast(h.refusalWords(refusal));
    expect(_switchOn(tester, drinks), isTrue);
  });

  testWidgets('MENU-CMB-008 a branch\'s own list reorders with its branch', (
    tester,
  ) async {
    final s = combinedServer();
    final late = _add(s.db, 'Late counter', const [
      'dessert',
    ], branch: SeedIds.zamalek);
    final h = await pumpCombined(tester, seeded: s, branchId: SeedIds.zamalek);
    expect(shownOrder(tester, P.branchOwnListKey), [morning, late]);
    await h.tap(labelIn(rowOf(late), 'Move up'));
    expect(lastCall(h, 'PUT', orderRoute).body, {
      'org_id': sabahOrg,
      'branch_id': SeedIds.zamalek,
      'ordered_ids': [late, morning],
    });
    await h.expectToast('Changes saved');
    expect(shownOrder(tester, P.branchOwnListKey), [late, morning]);
    expect(shownOrder(tester, P.branchOrgListKey), [drinks, bites]);
  });

  testWidgets('MENU-CMB-009 loading rows, then the list', (tester) async {
    final s = combinedServer();
    final gate = s.server.hold('GET', listRoute);
    final h = await pumpCombined(tester, seeded: s);
    expect(find.byKey(P.loadingKey), findsOneWidget);
    expect(inPage(find.byType(DashSkeleton)), findsNWidgets(3));
    expect(find.byKey(P.addKey), findsNothing);
    gate.release();
    await h.settle();
    expect(find.byKey(P.loadingKey), findsNothing);
    expect(rowOf(drinks), findsOneWidget);
  });

  testWidgets('MENU-CMB-009 a failed read: the words and Retry', (
    tester,
  ) async {
    final s = combinedServer();
    s.server.fail(
      'GET',
      listRoute,
      MockResponse.error(500, 'boom'),
      times: null,
    );
    final h = await pumpCombined(tester, seeded: s);
    expect(
      inPage(find.text("Couldn't load the combined categories")),
      findsOneWidget,
    );
    expect(inPage(find.text('No combined categories yet')), findsNothing);
    s.server.clearFailures();
    await h.tap(inPage(find.text('Retry')));
    expect(rowOf(drinks), findsOneWidget);
  });

  testWidgets('MENU-CMB-009 empty: what it is for, and Add', (tester) async {
    final s = combinedServer();
    s.db[combinedTable].clear();
    final h = await pumpCombined(tester, seeded: s);
    expect(inPage(find.text('No combined categories yet')), findsOneWidget);
    expect(find.byKey(P.addEmptyKey), findsOneWidget);
    await h.container.read(scopeProvider.notifier).setBranch(SeedIds.maadi);
    await h.settle();
    expect(
      inPage(
        find.text(
          'The organisation has no combined categories yet. Switch to All '
          'branches to add one.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      inPage(find.text('This branch has none of its own')),
      findsOneWidget,
    );
  });

  testWidgets('MENU-CMB-010 read-only: no Add, no handle, no arrows, no '
      'Edit, no Delete', (tester) async {
    final h = await pumpCombined(tester, persona: Persona.limited);
    expect(rowOf(drinks), findsOneWidget);
    expect(find.byKey(P.addKey), findsNothing);
    for (final label in [
      'Drag Drinks to reorder',
      'Move down',
      'Edit Drinks',
      'Delete Drinks',
    ]) {
      expect(labelIn(rowOf(drinks), label), findsNothing, reason: label);
    }
    expect(
      inPage(
        find.text(
          'On the till, combined categories come before the categories '
          'themselves, in this order.',
        ),
      ),
      findsOneWidget,
    );
    // At their branch the switch is read, not pressed.
    await h.container.read(scopeProvider.notifier).setBranch(SeedIds.maadi);
    await h.settle();
    expect(
      tester.widget<DashSwitch>(find.byKey(P.switchKey(drinks))).enabled,
      isFalse,
    );
    expect(find.byKey(P.addKey), findsNothing);
  });

  testWidgets('MENU-CMB-010 each write control follows its own capability', (
    tester,
  ) async {
    final s = serverWithCaps(const [
      'menu.categories.read',
      'menu.items.read',
      'menu.categories.edit',
    ]);
    await pumpCombined(tester, persona: Persona.limited, seeded: s);
    expect(labelIn(rowOf(drinks), 'Edit Drinks'), findsOneWidget);
    expect(labelIn(rowOf(drinks), 'Move down'), findsOneWidget);
    expect(labelIn(rowOf(drinks), 'Delete Drinks'), findsNothing);
    expect(find.byKey(P.addKey), findsNothing);
  });

  testWidgets('MENU-CMB-010 a branch asks what the person holds AT that '
      'branch', (tester) async {
    final h = await pumpCombined(tester, branchId: SeedIds.zamalek);
    expect(
      h.server
          .callsTo('/authz/me', method: 'GET')
          .where((c) => c.query['branch_id']?.single == SeedIds.zamalek),
      hasLength(1),
    );
  });

  testWidgets('MENU-CMB-011 no organisation in scope: pick one', (
    tester,
  ) async {
    final h = await pumpCombined(tester, persona: Persona.platform);
    expect(h.container.read(orgIdProvider), isNull);
    expect(
      inPage(find.text('Select an organization to manage its menu')),
      findsOneWidget,
    );
    expect(h.server.callsTo(listRoute), isEmpty);
  });

  testWidgets('MENU-CMB-012 pointing at the sidebar row warms the page\'s '
      'reads; opening it asks nothing more', (tester) async {
    final h = await DashHarness.pump(
      tester,
      areas: const [catalogMenuArea],
      path: '/menu/bases',
    );
    int count(String route) => h.server.callsTo(route, method: 'GET').length;
    expect(count(listRoute), 0);
    final row = find.descendant(
      of: find.byType(DashSidebar),
      matching: find.text(h.t('nav.combinedCategories')),
    );
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .descendant(
            of: find.byType(DashSidebar),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await h.settle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    await h.settle();
    final warmed = {
      for (final r in [listRoute, '/menu-items', '/category-images'])
        r: count(r),
    };
    expect(warmed[listRoute], 1);
    expect(warmed['/menu-items'], greaterThanOrEqualTo(1));

    await h.tap(row);
    expect(h.location.path, combinedPath);
    expect(rowOf(drinks), findsOneWidget);
    for (final e in warmed.entries) {
      expect(count(e.key), e.value, reason: '${e.key} came from the cache');
    }
  });

  testWidgets('MENU-CMB-013 Arabic: the rule\'s names and the plural forms', (
    tester,
  ) async {
    await pumpCombined(tester, locale: 'ar', branchId: SeedIds.zamalek);
    expect(inRow(drinks, find.text('مشروبات')), findsOneWidget);
    expect(inRow(drinks, find.text('قهوة ساخنة')), findsOneWidget);
    expect(inRow(morning, find.text('ركن الصباح')), findsOneWidget);
    expect(
      inRow(drinks, find.textContaining('24')),
      findsOneWidget,
      reason: 'the till line',
    );
  });
}
