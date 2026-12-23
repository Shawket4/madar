/// `/offers`: every way to give money off, one tab each (the web's
/// `features/offers/offers-page.tsx`). A combo and a deal open as pages of
/// their own; a discount is a dialog (`?edit=`); staff drinks is one rule for
/// the business with the branches that differ under it.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashRoutePrefetch;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../combos/combos_providers.dart' show prefetchCombosList;
import '../combos/combos_tab.dart';
import '../deals/deals_data.dart' show prefetchDeals;
import '../deals/deals_tab.dart';
import '../discounts/discounts_data.dart' show discountsProvider;
import '../discounts/discounts_tab.dart';
import '../staff_drinks/staff_drinks_tab.dart';
import '../staff_drinks/staff_rules.dart' show staffRulesProvider;
import 'offers_tabs.dart';
import 'sold_on_form.dart' show comboSettingsProvider;

/// What every tab's page has in common; the tab adds its search, its filters
/// and its button.
typedef OffersFrame = ({
  String title,
  String description,
  DashTabs<OfferTab> tabs,
});

class OffersPage extends ConsumerWidget {
  const OffersPage({this.tab, this.edit, super.key});

  /// The address's `?tab=`; null = the first the person has.
  final OfferTab? tab;

  /// The address's `?edit=` (the discount dialog): an id or `new`.
  final String? edit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('offers.title');
    final tabs = offerTabsFor(authz.can);
    final open = openOfferTab(tab, tabs);
    if (open == null) {
      if (!authz.ready) {
        return authz.error == null
            ? const SizedBox.shrink()
            : const AuthzLoadError();
      }
      return Restricted(title: title, who: t('offers.noAccess'));
    }
    final frame = (
      title: title,
      description: t(open.hintKey),
      tabs: DashTabs<OfferTab>(
        value: open,
        onChange: (next) {
          // Each list starts clean: a search typed on one says nothing about
          // the next.
          ref.read(dashListMemoryProvider).forget(offersMemoryKey(next));
          context.go(next.location);
        },
        onIntent: (next) => ref.prefetchRoute(next.location),
        items: [for (final v in tabs) DashTab(value: v, label: t(v.labelKey))],
      ),
    );
    // Every tab is the whole business's: no dates, no branch.
    return DashPageScope(
      branch: false,
      dates: false,
      child: switch (open) {
        OfferTab.combos => CombosTab(frame: frame),
        OfferTab.deals => DealsTab(frame: frame),
        OfferTab.discounts => DiscountsTab(frame: frame, edit: edit),
        OfferTab.staffDrinks => StaffDrinksTab(frame: frame),
      },
    );
  }
}

/// The route's prefetch: the reads of the tab the address names, else the
/// first's.
void prefetchOffers(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  switch (OfferTab.of(warm.query['tab']) ?? OfferTab.combos) {
    case OfferTab.combos:
      prefetchCombosList(warm, s);
      warm(comboSettingsProvider(org));
    case OfferTab.deals:
      prefetchDeals(warm, s);
      warm(comboSettingsProvider(org));
    case OfferTab.discounts:
      warm(discountsProvider(org));
    case OfferTab.staffDrinks:
      warm(staffRulesProvider(org));
  }
}
