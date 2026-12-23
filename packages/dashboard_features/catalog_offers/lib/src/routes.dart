/// The offers area's pages, module `pos`: `/offers` (`?tab=`, `?edit=`), a
/// combo's page and a deal's page. The old addresses (`/menu/combos`,
/// `/menu/deals`, `/discounts`, `/settings/combos`, `/settings/staff-pool`)
/// redirect here (the shell's `legacyRedirects`).
///
/// The two record pages are their own routes, not children of the list, so
/// opening one never builds the list under it.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'combo_editor/combo_editor_providers.dart' show prefetchComboEditor;
import 'combo_editor/combo_page.dart';
import 'deals/deal_page.dart';
import 'deals/deals_data.dart' show prefetchDeals;
import 'offers/offers_page.dart';
import 'offers/offers_tabs.dart';

const List<DashRoute> catalogOffersRoutes = [
  // The page gates itself: each tab asks for its own right.
  DashRoute(
    path: offersPath,
    builder: _offers,
    titleKey: 'offers.title',
    titleFallback: 'Offers',
    module: OrgModule.pos,
    prefetch: prefetchOffers,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/offers/combos/:comboId',
    builder: _combo,
    titleKey: 'offers.tabs.combos',
    titleFallback: 'Combos',
    caps: [Cap.menuItemsRead],
    module: OrgModule.pos,
    prefetch: prefetchComboEditor,
  ),
  DashRoute(
    path: '/offers/deals/:dealId',
    builder: _deal,
    titleKey: 'offers.tabs.deals',
    titleFallback: 'Deals',
    caps: [Cap.menuItemsRead],
    module: OrgModule.pos,
    prefetch: prefetchDeals,
  ),
];

Widget _offers(BuildContext context, GoRouterState state) => OffersPage(
  tab: OfferTab.of(state.uri.queryParameters['tab']),
  edit: state.uri.queryParameters['edit'],
);

// Keyed by the record: "Create" names the new one in the address, and its page
// starts afresh.
Widget _combo(BuildContext context, GoRouterState state) {
  final id = state.pathParameters['comboId'] ?? 'new';
  return ComboPage(key: ValueKey(id), comboId: id);
}

Widget _deal(BuildContext context, GoRouterState state) {
  final id = state.pathParameters['dealId'] ?? 'new';
  return DealPage(key: ValueKey(id), dealId: id);
}
