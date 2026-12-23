/// The pricing page's own reads, one provider per web hook, keyed by exactly
/// the request's params (the web's query keys):
///
/// | provider | web hook | path |
/// |---|---|---|
/// | [pricingAddonCatalogProvider] | `useListAddonCatalog` | `GET /addon-items/catalog` |
/// | [channelAddonOverridesProvider] | `useListChannelAddonOverrides` | `GET /delivery/channel-addon-overrides` |
///
/// Reads the web shares with other pages share their provider (and so their
/// cache) here too: the catalog pages (`menuCatalogProvider`) and the branch
/// item's studio (`menuStudioProvider`) with the studio, and the branches
/// with the shell's picker.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../choices/choices_providers.dart' show choicesListProvider;
import '../items/items_providers.dart';
import '../shared/menu_queries.dart';
import 'pricing_model.dart';

/// `{org_id, search, page}` (search null when blank), at the device's rows
/// per page.
typedef PricingPageKey = ({String orgId, String? search, int page});

/// `GET /addon-items/catalog`: one page of the org's add-ons.
final pricingAddonCatalogProvider = FutureProvider.autoDispose
    .family<PaginatedAddonItems, PricingPageKey>((ref, k) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.addonCatalog);
      return ref
          .watch(apiProvider)
          .menu
          .listAddonCatalog(
            orgId: k.orgId,
            search: k.search,
            page: k.page,
            perPage: ref.watch(pageSizeProvider),
          );
    });

/// The server's cap on one add-on catalogue page: the By choice view reads
/// the org's options in ONE request of this size.
const int pricingByChoiceCatalogCap = 500;

/// `GET /addon-items/catalog?per_page=500`: every option the By choice view
/// can place (an org holds a few hundred at most; more than the cap shows a
/// note and the flat list keeps them all).
final pricingByChoiceCatalogProvider = FutureProvider.autoDispose
    .family<PaginatedAddonItems, String>((ref, org) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.addonCatalog);
      return ref
          .watch(apiProvider)
          .menu
          .listAddonCatalog(
            orgId: org,
            page: 1,
            perPage: pricingByChoiceCatalogCap,
          );
    });

/// `{branch_id, channel}`.
typedef ChannelKey = ({String branchId, String channel});

/// `GET /delivery/channel-addon-overrides?branch_id&channel`.
final channelAddonOverridesProvider = FutureProvider.autoDispose
    .family<List<ChannelAddonOverride>, ChannelKey>((ref, k) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.channelAddonOverrides);
      return ref
          .watch(apiProvider)
          .delivery
          .listChannelAddonOverrides(branchId: k.branchId, channel: k.channel);
    });

/// The catalog key of a pricing page: the items page's key with no
/// category or recipe filter (the web's query keys drop undefined params).
CatalogQuery pricingCatalogKey(String orgId, String? search, int page) => (
  orgId: orgId,
  categoryId: null,
  search: search,
  hasRecipe: null,
  page: page,
);

/// The add-on page key.
PricingPageKey pricingAddonKey(String orgId, String? search, int page) =>
    (orgId: orgId, search: search, page: page);

/// The route's prefetch: the items and, with one branch picked, its option rows
/// and its named stops; on the add-ons tab the choices and their add-ons.
void prefetchPricing(DashPrefetcher warm, Scope s) {
  final org = s.orgId, branch = s.branchId;
  if (org == null) return;
  warm(menuCatalogProvider(pricingCatalogKey(org, null, 1)));
  if (warm.query['tab'] == 'addons') {
    warm(choicesListProvider((orgId: org, itemId: null)));
    warm(pricingByChoiceCatalogProvider(org));
  }
  if (branch == null) return;
  warm(branchAddonOverridesProvider(branch));
  for (final ch in pricingChannels) {
    warm(channelAddonOverridesProvider((branchId: branch, channel: ch)));
  }
  warm(branchDoseStopsProvider(branch));
}

/// `GET /branch-dose-stops?branch_id`: every dose group of the org with the
/// named stops this branch's dials show and where they come from.
final branchDoseStopsProvider = FutureProvider.autoDispose
    .family<List<BranchDoseStops>, String>((ref, branchId) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.branchDoseStops);
      return ref
          .watch(apiProvider)
          .menu
          .listBranchDoseStops(branchId: branchId);
    });

/// `GET /branch-addon-overrides?branch_id` (one branch scoped).
final branchAddonOverridesProvider = FutureProvider.autoDispose
    .family<List<BranchAddonOverride>, String>((ref, branchId) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.branchAddonOverrides);
      return ref
          .watch(apiProvider)
          .menu
          .listBranchAddonOverrides(branchId: branchId);
    });
