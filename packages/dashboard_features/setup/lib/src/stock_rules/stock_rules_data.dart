/// The reads of Settings › Stock and suppliers, and what a hover on its rail
/// row warms.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show OrgInventorySettings, PaymentTerm, PurchasingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a saved rule changes: every stock, purchasing and payables read.
const List<String> stockRulePaths = [
  '/inventory',
  '/stocktakes',
  '/purchasing',
  '/payables',
];

/// `GET /inventory/orgs/{org_id}/settings`.
final countRulesProvider = FutureProvider.autoDispose
    .family<OrgInventorySettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .inventory
          .getInventorySettings(orgId: orgId);
    });

/// `GET /purchasing/orgs/{org_id}/settings`.
final purchasingRulesProvider = FutureProvider.autoDispose
    .family<PurchasingSettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .payables
          .getPurchasingSettings(orgId: orgId);
    });

/// `GET /purchasing/orgs/{org_id}/payment-terms` (active and inactive).
final termsProvider = FutureProvider.autoDispose
    .family<List<PaymentTerm>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/payment-terms'));
      return ref.watch(apiProvider).payables.listPaymentTerms(orgId: orgId);
    });

enum StockRulesTab { counts, purchasing, terms }

/// The tabs this person may open, as the settings list has them.
List<StockRulesTab> openStockRulesTabs(
  Authz authz, {
  required List<String>? modules,
  required Set<String>? features,
}) {
  final leaf = settingsNav
      .expand((g) => g.items)
      .firstWhere((i) => i.to == '/settings/stock');
  return [
    for (final t in openTabs(
      leaf.tabs,
      authz,
      modules: modules,
      features: features,
    ))
      StockRulesTab.values.byName(t.value),
  ];
}

void prefetchStockRules(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  final authz = warm.read(authzProvider);
  final mods = warm.read(orgModulesProvider);
  if (orgId == null || !authz.ready || !mods.known) return;
  switch (openStockRulesTabs(
    authz,
    modules: mods.modules,
    features: warm.read(planFeaturesProvider),
  ).firstOrNull) {
    case StockRulesTab.counts:
      warm(countRulesProvider(orgId));
    case StockRulesTab.purchasing:
      warm(purchasingRulesProvider(orgId));
    case StockRulesTab.terms:
      warm(termsProvider(orgId));
    case null:
  }
}
