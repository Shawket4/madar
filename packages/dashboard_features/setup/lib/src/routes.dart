/// The setup area's pages: Settings (`/settings…`), each pane inside
/// the settings rail, which the shell draws around every `/settings` page. A setting has one home here; what belongs to one branch (its
/// devices, kitchen sections and delivery) is on that branch's page, and an
/// address that was a pane of its own before is the shell's redirect.
///
/// Gates, as the web's route files have them: NONE at the route. The rail
/// hides what a person may not use (the generated `settingsNav`), and a typed
/// URL renders the pane, which says itself who may open it. Modules: the
/// shell's `ModuleGate` reads them from the path.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'booking_settings/booking_settings_data.dart';
import 'booking_settings/booking_settings_page.dart';
import 'brand_appearance/appearance_page.dart';
import 'brand_appearance/brand_data.dart' show orgBrandProvider;
import 'brand_appearance/brand_page.dart';
import 'accounting_settings/accounting_settings_data.dart'
    show prefetchAccountingSettings;
import 'accounting_settings/accounting_settings_page.dart';
import 'integrations/integrations_data.dart'
    show integrationCredentialsProvider;
import 'integrations/integrations_page.dart';
import 'links/links_providers.dart';
import 'links_qr/links_qr_page.dart';
import 'loyalty/loyalty_data.dart' show loyaltySettingsProvider;
import 'loyalty/loyalty_page.dart';
import 'loyalty/tap_data.dart' show tapSettingsWarmProvider;
import 'payment_methods/payment_methods_page.dart';
import 'payment_methods/pm_data.dart' show paymentMethodsProvider;
import 'plan/plan_page.dart';
import 'qr/qr_output.dart' show qrOutputProvider;
import 'qr/qr_output_panel.dart' show qrLinksHasAddress, qrSampleKey;
import 'qr/qr_providers.dart' show qrCodeProvider, qrTablesProvider;
import 'stock_rules/stock_rules_data.dart' show prefetchStockRules;
import 'stock_rules/stock_rules_page.dart';
import 'till_rules/till_rules_data.dart' show prefetchTillRules;
import 'till_rules/till_rules_page.dart';
import 'whatsapp/whatsapp_page.dart';

const List<DashRoute> setupRoutes = [
  DashRoute(
    path: '/settings',
    builder: _appearance,
    titleKey: 'settings.appearance',
    titleFallback: 'Appearance',
  ),
  // A Free shop's own page; the rail lists it for them.
  DashRoute(
    path: PlanPage.path,
    builder: _plan,
    titleKey: 'settings.plan',
    titleFallback: 'Plan',
    prefetch: prefetchPlan,
  ),
  DashRoute(
    path: '/settings/brand',
    builder: _brand,
    titleKey: 'settings.brand',
    titleFallback: 'Brand',
    module: OrgModule.pos,
    prefetch: prefetchBrand,
  ),
  DashRoute(
    path: '/settings/links-qr',
    rememberQuery: ['tab'],
    builder: _linksQr,
    titleKey: 'settings.linksAndQr',
    titleFallback: 'Links & QR codes',
    module: OrgModule.pos,
    prefetch: _prefetchLinksQr,
  ),
  DashRoute(
    path: '/settings/bookings',
    builder: _bookings,
    titleKey: 'nav.bookings',
    titleFallback: 'Bookings',
    module: OrgModule.pos,
    prefetch: _prefetchBookings,
  ),
  DashRoute(
    path: '/settings/loyalty',
    builder: _loyalty,
    titleKey: 'nav.loyalty',
    titleFallback: 'Loyalty',
    module: OrgModule.pos,
    prefetch: _prefetchLoyalty,
  ),
  DashRoute(
    path: '/settings/payment-methods',
    rememberQuery: ['tab'],
    builder: _paymentMethods,
    titleKey: 'nav.paymentMethods',
    titleFallback: 'Payment methods',
    module: OrgModule.pos,
    prefetch: _prefetchPaymentMethods,
  ),
  DashRoute(
    path: TillRulesPage.path,
    builder: _tillRules,
    titleKey: 'nav.settingsTillRules',
    titleFallback: 'Till rules',
    module: OrgModule.pos,
    prefetch: prefetchTillRules,
  ),
  DashRoute(
    path: '/settings/integrations',
    builder: _integrations,
    titleKey: 'nav.integrations',
    titleFallback: 'Integrations',
    module: OrgModule.pos,
    prefetch: _prefetchIntegrations,
  ),
  DashRoute(
    path: '/settings/whatsapp',
    builder: _whatsapp,
    titleKey: 'nav.whatsapp',
    titleFallback: 'WhatsApp',
    prefetch: prefetchWhatsapp,
  ),
  // Its tabs belong to different modules, so none here: the page says which
  // one is off.
  DashRoute(
    path: StockRulesPage.path,
    rememberQuery: ['tab'],
    builder: _stockRules,
    titleKey: 'nav.settingsStock',
    titleFallback: 'Stock and suppliers',
    prefetch: prefetchStockRules,
  ),
  DashRoute(
    path: '/settings/accounting',
    rememberQuery: ['tab'],
    builder: _accountingSettings,
    titleKey: 'nav.settingsAccounting',
    titleFallback: 'Accounting',
    module: OrgModule.accounting,
    prefetch: prefetchAccountingSettings,
  ),
];

Widget _appearance(BuildContext c, GoRouterState s) => const AppearancePage();

Widget _plan(BuildContext c, GoRouterState s) => const PlanPage();

Widget _brand(BuildContext c, GoRouterState s) => const BrandPage();

Widget _stockRules(BuildContext c, GoRouterState s) => const StockRulesPage();

Widget _accountingSettings(BuildContext c, GoRouterState s) =>
    const AccountingSettingsPage();

Widget _linksQr(BuildContext c, GoRouterState s) => const LinksQrPage();

Widget _bookings(BuildContext c, GoRouterState s) =>
    const BookingSettingsPage();

Widget _loyalty(BuildContext c, GoRouterState s) => const LoyaltyPage();

Widget _paymentMethods(BuildContext c, GoRouterState s) =>
    PaymentMethodsPage(edit: s.uri.queryParameters['edit']);

/// The web's `prefetchRoute('/settings/payment-methods')`: the list, with an
/// org in scope (SET-SHL-013, SET-PAY-038).
void _prefetchPaymentMethods(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(paymentMethodsProvider);
}

Widget _tillRules(BuildContext c, GoRouterState s) => const TillRulesPage();

Widget _integrations(BuildContext c, GoRouterState s) =>
    IntegrationsPage(edit: s.uri.queryParameters['edit']);

Widget _whatsapp(BuildContext c, GoRouterState s) => const WhatsappPage();

// What each pane watches on mount, with the same arguments (the org and the
// branch in scope), so a hover, focus or touch on its rail row (or any link
// to it) makes the pane open from the cache.

/// Links & QR codes: the editors' reads (the links page and its preview on
/// a plan with `branding`, the menu without prices on every plan), the
/// output panel's sample (the shop's main code at 150 DPI under the output
/// this device remembers for the shop: exactly the panel's read), and the
/// branch's tables for the table codes (`online`). Which code the sample is
/// hangs on the links page read (its links page where it has an address,
/// else the menu), so on `branding` the sample is warmed once that read
/// lands. The sample is read on every open anyway, so warming it mints
/// nothing a visit would not; the codes a person asks for are never warmed
/// with the page.
void _prefetchLinksQr(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  final features = warm.read(planFeaturesProvider);
  void sample({required bool linksCode}) => warm(
    qrCodeProvider(
      qrSampleKey(
        orgId,
        linksCode: linksCode,
        output: warm.read(qrOutputProvider(orgId)),
      ),
    ),
  );
  // The links page and the menu are the business's settings.
  final settings = warm.read(authzProvider).can(Cap.orgSettingsRead);
  if (settings) warm(menuDisplayProvider(orgId));
  if (settings && planHasFeature(features, 'branding')) {
    final page = linksPageProvider(orgId);
    warm(page);
    // The shop's name in its other addresses.
    warm(orgBrandProvider(orgId));
    warm(publicLinksProvider(orgId));
    warm
        .read(page.future)
        .then(
          (links) => sample(linksCode: qrLinksHasAddress(links)),
          // Failed: the page reads it again on open, and decides then.
          onError: (Object _) {},
        );
  } else {
    sample(linksCode: false);
  }
  final b = s.branchId;
  if (b != null && planHasFeature(features, 'online')) {
    warm(qrTablesProvider(b));
  }
}

/// The booking rules of the top bar's branch.
void _prefetchBookings(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b != null && mayEditBookingRules(warm.read(authzProvider))) {
    warm(bookingRulesProvider(b));
  }
}

/// The default Programme tab: the branch's (or, with All branches, the
/// org's) programme.
void _prefetchLoyalty(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(loyaltySettingsProvider(s.branchId));
  // The branch's tap stands, for who may set them up.
  final b = s.branchId;
  if (b != null) warm(tapSettingsWarmProvider(b));
}

/// The org's API credentials, for whoever the pane shows them to (it
/// refuses without `integrations.read`, so nothing is asked for them).
void _prefetchIntegrations(DashPrefetcher warm, Scope s) {
  if (s.orgId == null) return;
  final authz = warm.read(authzProvider);
  if (authz.ready && authz.can(Cap.integrationsRead)) {
    warm(integrationCredentialsProvider);
  }
}
