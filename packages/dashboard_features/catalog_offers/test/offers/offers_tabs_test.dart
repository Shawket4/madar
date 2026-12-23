// Who sees which tab of Offers, and the filter its lists share (the web's
// `access.test.ts`, `matchesDeal`, `matchesDiscount`).
import 'package:dashboard_catalog_offers/src/offers/offers_tabs.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('who sees which tab', () {
    for (final (caps, tabs) in [
      ([Cap.menuItemsRead], [OfferTab.combos, OfferTab.deals]),
      ([Cap.discountsRead], [OfferTab.discounts]),
      (
        [Cap.menuItemsRead, Cap.discountsRead],
        [OfferTab.combos, OfferTab.deals, OfferTab.discounts],
      ),
      // What Settings > Combos and deals and > Staff drinks asked for.
      ([Cap.orgSettingsRead], [OfferTab.combos, OfferTab.staffDrinks]),
      ([Cap.menuCombosEdit], [OfferTab.combos]),
      ([Cap.orgSettingsEdit], [OfferTab.staffDrinks]),
      ([Cap.ordersRead], <OfferTab>[]),
    ]) {
      test('$caps', () => expect(offerTabsFor(caps.contains), tabs));
    }

    test('any tab opens the page', () {
      for (final cap in offersCaps) {
        expect(offerTabsFor((c) => c == cap), isNotEmpty, reason: cap);
      }
    });

    test('opens the tab asked for, else the first one they have', () {
      const both = [OfferTab.combos, OfferTab.discounts];
      expect(openOfferTab(OfferTab.discounts, both), OfferTab.discounts);
      expect(openOfferTab(null, both), OfferTab.combos);
      expect(
        openOfferTab(OfferTab.combos, [OfferTab.discounts]),
        OfferTab.discounts,
      );
      expect(openOfferTab(OfferTab.combos, []), isNull);
      expect(OfferTab.of('staff-drinks'), OfferTab.staffDrinks);
      expect(OfferTab.of('nope'), isNull);
    });
  });

  test('a list is searched by either name and filtered by status', () {
    bool hit(String q, {OfferStatus status = OfferStatus.all}) => matchesOffer(
      name: 'Any 2 pastries',
      translations: const {'ar': 'أي قطعتين'},
      isActive: true,
      query: q,
      status: status,
    );
    expect(hit(' PASTR '), isTrue);
    expect(hit('قطعتين'), isTrue);
    expect(hit('coffee'), isFalse);
    expect(hit('', status: OfferStatus.active), isTrue);
    expect(hit('', status: OfferStatus.inactive), isFalse);
  });
}
