// The pages of Offers at 390 and 1440, English and Arabic. PNGs only with
// FDASH_SHOTS set.
import 'package:dashboard_catalog_offers/src/area_seed.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final pages = {
    'combos': '/offers?tab=combos',
    'deals': '/offers?tab=deals',
    'discounts': '/offers?tab=discounts',
    'discount-new': '/offers?tab=discounts&edit=new',
    'staff': '/offers?tab=staff-drinks',
    'combo': '/offers/combos/${OffersSeed.comboId('morning-croissant')}',
    'deal': '/offers/deals/${OffersSeed.dealId('coffees-get-cookie')}',
    'deal-new': '/offers/deals/new',
  };
  for (final (size, locale) in [
    (DashSize.desktop, 'en'),
    (DashSize.desktop, 'ar'),
    (DashSize.phone, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    for (final e in pages.entries) {
      testWidgets('${e.key} ${size.name} $locale', (tester) async {
        final h = await pumpOffers(
          tester,
          path: e.value,
          size: size,
          locale: locale,
        );
        await h.shot('offers/${e.key}');
      });
    }
    testWidgets('where sold ${size.name} $locale', (tester) async {
      final h = await pumpOffers(tester, size: size, locale: locale);
      await h.tap(button(h.t('offers.soldOn.change')));
      expect(find.byType(EditableText), findsWidgets);
      await h.shot('offers/sold-on');
    });
  }
}
