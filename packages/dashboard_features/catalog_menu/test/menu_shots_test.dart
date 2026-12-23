// The menu area's pages at 390 and 1440, English and Arabic. PNGs only with
// FDASH_SHOTS set.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/pricing/pricing_widgets.dart';
import 'package:dashboard_catalog_menu/src/studio/studio_choices.dart';
import 'package:dashboard_catalog_menu/src/studio/studio_grid.dart';
import 'package:dashboard_catalog_menu/src/studio/studio_meal.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final latte = MockSeed.menuItemId('latte');
  final pages = {
    'items': '/menu/items?tab=items',
    'categories': '/menu/items?tab=categories',
    'choices': '/menu/groups',
    'bases': '/menu/recipe-setup?tab=bases',
    'packaging': '/menu/recipe-setup?tab=packaging',
    'pricing': '/menu/pricing',
    'item': '/menu/items/$latte',
  };
  for (final (size, locale) in [
    (DashSize.desktop, 'en'),
    (DashSize.desktop, 'ar'),
    (DashSize.phone, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    for (final e in pages.entries) {
      testWidgets('${e.key} ${size.name} $locale', (tester) async {
        final h = await pumpMenu(
          tester,
          path: e.value,
          size: size,
          locale: locale,
        );
        await h.shot('menu/${e.key}');
      });
    }
    for (final branch in [null, SeedIds.zamalek]) {
      final where = branch == null ? 'all' : 'branch';
      testWidgets('pricing, open, $where ${size.name} $locale', (tester) async {
        final h = await pumpMenu(
          tester,
          path: '/menu/pricing',
          size: size,
          locale: locale,
          branch: branch,
        );
        await h.enterText(find.byType(DashSearchInput), 'Latte');
        await tester.pump(const Duration(milliseconds: 400));
        await h.settle();
        await h.tap(find.byType(PricingItemHead));
        await h.shot('menu/pricing-$where');
      });
    }
    testWidgets('the item page, down ${size.name} $locale', (tester) async {
      final h = await pumpMenu(
        tester,
        path: '/menu/items/$latte',
        size: size,
        locale: locale,
      );
      for (final (i, type) in [
        StudioSizesSection,
        StudioChoicesSection,
        StudioMealSection,
      ].indexed) {
        await tester.ensureVisible(find.byType(type));
        await h.settle();
        await h.shot('menu/item-$i');
      }
    });
    testWidgets('the choice editor ${size.name} $locale', (tester) async {
      final h = await pumpMenu(
        tester,
        path: '/menu/groups?edit=new',
        size: size,
        locale: locale,
      );
      // The preview asks a moment after the form stops changing.
      await tester.pump(const Duration(milliseconds: 500));
      await h.settle();
      await h.shot('menu/choice-new');
    });
    testWidgets('new item and one branch ${size.name} $locale', (tester) async {
      final h = await pumpMenu(
        tester,
        size: size,
        locale: locale,
        branch: SeedIds.zamalek,
      );
      await h.shot('menu/items-branch');
      await h.tap(button(h.t('menu.newItem')));
      await h.shot('menu/new-item');
    });
  }
}
