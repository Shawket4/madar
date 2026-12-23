// The add/edit dialog of `/menu/combined` (MENU-CMB-014, -015): what it
// refuses, what it sends, and the till preview, which is the Rust rule's.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_dialog.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_section.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart' show rowAct;
import 'support.dart';

typedef P = CombinedSection;
typedef D = CombinedDialog;

/// The preview's sections (category ids) top to bottom.
List<String> _previewOrder(WidgetTester tester) {
  const prefix = 'combined-preview-section-';
  final rows = [
    for (final e
        in find
            .descendant(
              of: find.byKey(D.previewKey),
              matching: find.byWidgetPredicate((w) {
                final k = w.key;
                return k is ValueKey<String> && k.value.startsWith(prefix);
              }),
            )
            .evaluate())
      (
        tester.getTopLeft(find.byWidget(e.widget)).dy,
        (e.widget.key! as ValueKey<String>).value.substring(prefix.length),
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final r in rows) r.$2];
}

Finder get _save => find.descendant(
  of: find.byType(CombinedDialog),
  matching: find.text('Save'),
);

void main() {
  testWidgets('MENU-CMB-014 New: refuses an empty form, previews what the '
      'till opens, saves in the picked order', (tester) async {
    final h = await pumpCombined(tester);
    await h.tap(find.byKey(P.addKey));
    expect(inDialog(find.text('New combined category')), findsOneWidget);
    expect(
      inDialog(find.text('Add a category to see what the till will open.')),
      findsOneWidget,
    );

    await h.tap(_save);
    expect(inDialog(find.text('Pick at least one category')), findsOneWidget);
    expect(inDialog(find.text(h.t('common.requiredField'))), findsOneWidget);
    expect(h.server.callsTo(listRoute, method: 'POST'), isEmpty);

    await h.enterText(labelIn(dialog, 'Name'), 'Sweet things');
    await h.tap(find.byKey(D.memberAddKey(cat('dessert'))));
    await h.tap(find.byKey(D.memberAddKey(cat('bakery'))));
    // The manager's order of members, not the menu's.
    expect(_previewOrder(tester), [cat('dessert'), cat('bakery')]);
    expect(
      tester.widget<Text>(find.byKey(D.previewNameKey)).data,
      'Sweet things',
    );
    expect(find.byKey(D.memberAddKey(cat('dessert'))), findsNothing);

    await h.tap(_save);
    final body = lastCall(h, 'POST', listRoute).body as Map;
    expect(body['org_id'], sabahOrg);
    expect(body['branch_id'], isNull);
    expect(body['name'], 'Sweet things');
    expect(body['category_ids'], [cat('dessert'), cat('bakery')]);
    await h.expectToast('Changes saved');
    expect(dialog, findsNothing);
    expect(inPage(find.text('Sweet things')), findsOneWidget);
  });

  testWidgets('MENU-CMB-014 Add for this branch saves it for that branch', (
    tester,
  ) async {
    final h = await pumpCombined(tester, branchId: SeedIds.maadi);
    await h.tap(inPage(find.text('Add for this branch')));
    await h.enterText(labelIn(dialog, 'Name'), 'Maadi counter');
    await h.tap(find.byKey(D.memberAddKey(cat('juice'))));
    await h.tap(_save);
    final body = lastCall(h, 'POST', listRoute).body as Map;
    expect(body['branch_id'], SeedIds.maadi);
    expect(body['category_ids'], [cat('juice')]);
    await h.expectToast('Changes saved');
    expect(shownOrder(tester, P.branchOwnListKey), hasLength(1));
  });

  testWidgets('MENU-CMB-015 Edit: opens with what is stored, reorders and '
      'removes members, sends the whole list', (tester) async {
    final h = await pumpCombined(tester);
    await rowAct(h, 'Drinks', 'Edit');
    expect(inDialog(find.text('Edit combined category')), findsOneWidget);
    expect(_previewOrder(tester), [cat('hot'), cat('iced'), cat('tea')]);

    await h.tap(labelIn(find.byKey(D.memberKey(cat('tea'))), 'Move up'));
    expect(_previewOrder(tester), [cat('hot'), cat('tea'), cat('iced')]);
    await h.tap(find.byKey(D.memberRemoveKey(cat('iced'))));
    expect(_previewOrder(tester), [cat('hot'), cat('tea')]);
    // A removed member can be added back.
    expect(find.byKey(D.memberAddKey(cat('iced'))), findsOneWidget);

    await h.tap(_save);
    final call = lastCall(h, 'PATCH', oneRoute);
    expect(call.path, '$listRoute/$drinks');
    final body = call.body as Map;
    expect(body['name'], 'Drinks');
    expect(body['name_translations'], {'ar': 'مشروبات'});
    expect(body['category_ids'], [cat('hot'), cat('tea')]);
    await h.expectToast('Changes saved');
    expect(
      inRow(drinks, find.text('On the till: 17 items in 2 categories')),
      findsOneWidget,
    );
  });

  testWidgets('MENU-CMB-015 a refused save shows the server\'s words and '
      'keeps the dialog', (tester) async {
    final s = combinedServer();
    final refusal = MockResponse.denied('menu.categories.edit');
    s.server.fail('PATCH', oneRoute, refusal);
    final h = await pumpCombined(tester, seeded: s);
    await rowAct(h, 'Drinks', 'Edit');
    await h.tap(_save);
    await h.expectToast(h.refusalWords(refusal));
    expect(dialog, findsOneWidget);
  });
}
