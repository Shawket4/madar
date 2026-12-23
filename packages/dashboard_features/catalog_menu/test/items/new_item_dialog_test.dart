// "New item": a name, a category and a price; it is made on sale and its page
// opens (the web's `new-item-dialog.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/items/new_item_dialog.dart';
import 'package:dashboard_catalog_menu/src/studio/menu_studio_page.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const String _items = '/menu-items';

Finder _field(String label) => find.descendant(
  of: find.byType(NewItemDialog),
  matching: find.byWidgetPredicate(
    (w) => w is DashTextField && w.label == label,
  ),
);

Future<void> _open(DashHarness h) => h.tap(button(h.t('menu.newItem')));

Future<void> _fill(DashHarness h, {String price = '1,250.5'}) async {
  await h.enterText(_field('Name'), 'Rose Latte');
  await h.tap(
    find.descendant(
      of: find.byType(NewItemDialog),
      matching: find.byType(DashSelectField<String>),
    ),
  );
  await h.tap(
    find
        .descendant(
          of: find.byWidgetPredicate((w) => w is DashOptionList),
          matching: find.text('Hot Coffee'),
        )
        .last,
  );
  await h.enterText(_field('Price (EGP)'), price);
}

void main() {
  testWidgets('asks for all three, then makes it and opens its page', (
    tester,
  ) async {
    final s = menuServer();
    final h = await pumpMenu(tester, seeded: s);
    await _open(h);
    await h.tapText(h.t('menu.createItem'));
    expect(find.text(h.t('common.requiredField')), findsNWidgets(3));
    expect(h.server.callsTo(_items, method: 'POST'), isEmpty);

    await _fill(h, price: '95.5');
    await h.tapText(h.t('menu.createItem'));
    await h.settle();
    final body = (h.server.callsTo(_items, method: 'POST').single.body! as Map)
        .cast<String, Object?>();
    expect(body['name'], 'Rose Latte');
    expect(body['base_price'], 9550);
    expect(body['category_id'], MenuSeedIds.category('hot'));
    expect(body['client_ref'], isNotNull);
    expect(find.byType(MenuStudioPage), findsOneWidget);
    expect(find.text('Rose Latte'), findsWidgets);
    await h.flushTimers();
  });

  testWidgets('a refused create keeps what was typed and the same key', (
    tester,
  ) async {
    final s = menuServer();
    final no = MockResponse.badRequest('Not today');
    s.server.fail('POST', _items, no);
    final h = await pumpMenu(tester, seeded: s);
    await _open(h);
    await _fill(h, price: '95');
    await h.tapText(h.t('menu.createItem'));
    expect(find.byType(NewItemDialog), findsOneWidget);
    await h.expectToast(h.refusalWords(no));
    await h.tapText(h.t('menu.createItem'));
    await h.settle();
    final posts = h.server.callsTo(_items, method: 'POST');
    expect(posts, hasLength(2));
    expect(
      (posts.first.body! as Map)['client_ref'],
      (posts.last.body! as Map)['client_ref'],
    );
    await h.flushTimers();
  });
}
