/// The route registry's prefetch for Settings › Purchasing (the web's
/// `prefetchRoute('/settings/purchasing')`): the org's purchasing settings,
/// the page's one read.
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'purchasing_settings_page.dart' show purchasingSettingsProvider;

void prefetchPurchasingSettings(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId != null) warm(purchasingSettingsProvider(orgId));
}
