/// The setup area's pages (`/settings`, `/settings/brand`,
/// `/settings/links-qr`, `/settings/delivery`, `/settings/delivery-zones`,
/// `/settings/bookings`, `/settings/combos`,
/// `/settings/payment-methods`, `/settings/staff-pool`,
/// `/settings/who-serving`, `/settings/printing`, `/settings/tills`, `/settings/kitchen-stations`, `/settings/kitchen-routing`,
/// `/settings/integrations`, `/settings/whatsapp`, Release D2's
/// `/settings/purchasing` (module `payables`) and Release D3's
/// `/settings/accounting` (module `accounting`)), each inside the settings
/// shell (the web's `routes/_app/settings/route.tsx` layout).
///
/// Gates, as the web's route files have them: NONE at the route. The
/// settings rail hides what a person may not use (the generated
/// `settingsNav`, in the shell), but a typed URL always renders the pane
/// (SET-SHL-009): most panes let their reads 403 into their own error
/// state; Combos, Staff drinks, Who's serving, Integrations and WhatsApp
/// refuse in the pane with their own words. A route-level `caps` would show the generic
/// `Restricted` instead, so none is set. Modules: every pane but
/// Appearance and WhatsApp belongs to `pos` (the shell's `ModuleGate` reads
/// it from the path). The old `/settings/links`, `/settings/qr` and `/qr`
/// are the generated legacy redirects to `/settings/links-qr` (the core's
/// router), not routes here.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'booking_settings/booking_settings_page.dart';
import 'brand_appearance/appearance_page.dart';
import 'brand_appearance/brand_page.dart';
import 'brand_appearance/settings_shell.dart';
import 'combo_settings/combo_settings_data.dart' show comboSettingsProvider;
import 'accounting_settings/accounting_settings_page.dart';
import 'purchasing_settings/purchasing_settings_page.dart';
import 'purchasing_settings/purchasing_settings_prefetch.dart';
import 'combo_settings/combo_settings_page.dart';
import 'delivery/delivery_data.dart';
import 'delivery/delivery_settings_page.dart';
import 'delivery/delivery_zones_page.dart';
import 'integrations/integrations_data.dart'
    show integrationCredentialsProvider;
import 'integrations/integrations_page.dart';
import 'kitchen/kitchen_data.dart';
import 'kitchen/kitchen_routing_page.dart';
import 'kitchen/kitchen_stations_page.dart';
import 'links/links_providers.dart';
import 'links_qr/links_qr_page.dart';
import 'payment_methods/payment_methods_page.dart';
import 'payment_methods/pm_data.dart' show paymentMethodsProvider;
import 'printing/printing_page.dart';
import 'qr/qr_output.dart' show qrOutputProvider;
import 'qr/qr_output_panel.dart' show qrLinksHasAddress, qrSampleKey;
import 'qr/qr_providers.dart' show qrCodeProvider, qrTablesProvider;
import 'rewards/automations_page.dart';
import 'rewards/members_page.dart';
import 'rewards/overview_page.dart';
import 'rewards/overview_reads.dart';
import 'rewards/programme_page.dart';
import 'rewards/rewards_data.dart';
import 'serve_pick/who_serving_page.dart';
import 'till_close/tills_page.dart';
import 'staff_pool/staff_pool_settings_page.dart';
import 'whatsapp/whatsapp_page.dart';

const List<DashRoute> setupRoutes = [
  DashRoute(
    path: '/settings',
    builder: _appearance,
    titleKey: 'settings.appearance',
    titleFallback: 'Appearance',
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
    builder: _linksQr,
    titleKey: 'settings.linksAndQr',
    titleFallback: 'Links & QR codes',
    module: OrgModule.pos,
    prefetch: _prefetchLinksQr,
  ),
  DashRoute(
    path: '/settings/delivery',
    builder: _delivery,
    titleKey: 'nav.delivery',
    titleFallback: 'Delivery',
    module: OrgModule.pos,
    prefetch: _prefetchDelivery,
  ),
  DashRoute(
    path: '/settings/delivery-zones',
    builder: _deliveryZones,
    titleKey: 'nav.deliveryZones',
    titleFallback: 'Zone rings',
    module: OrgModule.pos,
    prefetch: _prefetchDeliveryZones,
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
    path: '/settings/combos',
    builder: _combos,
    titleKey: 'nav.combosSettings',
    titleFallback: 'Combos and deals',
    module: OrgModule.pos,
    prefetch: _prefetchCombos,
  ),
  DashRoute(
    path: '/settings/payment-methods',
    builder: _paymentMethods,
    titleKey: 'nav.paymentMethods',
    titleFallback: 'Payment methods',
    module: OrgModule.pos,
    prefetch: _prefetchPaymentMethods,
  ),
  DashRoute(
    path: '/settings/staff-pool',
    builder: _staffPool,
    titleKey: 'nav.staffPool',
    titleFallback: 'Staff drinks',
    module: OrgModule.pos,
    prefetch: prefetchStaffPool,
  ),
  DashRoute(
    path: WhoServingPage.path,
    builder: _whoServing,
    titleKey: 'settings.whoServing',
    titleFallback: "Who's serving",
    module: OrgModule.pos,
    prefetch: prefetchWhoServing,
  ),
  DashRoute(
    path: PrintingPage.path,
    builder: _printing,
    titleKey: 'settings.printing',
    titleFallback: 'Printing',
    module: OrgModule.pos,
    prefetch: prefetchPrinting,
  ),
  DashRoute(
    path: TillsPage.path,
    builder: _tills,
    titleKey: 'tillClose.nav',
    titleFallback: 'Tills',
    module: OrgModule.pos,
    prefetch: prefetchTills,
  ),
  DashRoute(
    path: '/settings/kitchen-stations',
    builder: _kitchenStations,
    titleKey: 'nav.kitchenStations',
    titleFallback: 'Stations',
    module: OrgModule.pos,
    prefetch: _prefetchKitchenStations,
  ),
  DashRoute(
    path: '/settings/kitchen-routing',
    builder: _kitchenRouting,
    titleKey: 'nav.kitchenRouting',
    titleFallback: 'Order routing',
    module: OrgModule.pos,
    prefetch: _prefetchKitchenRouting,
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
  // Release D2: PO approval and supplier bill rules (S9–S12). The page is the
  // payables area's; no route caps, as for every pane here (it refuses itself).
  DashRoute(
    path: '/settings/purchasing',
    builder: _purchasingSettings,
    titleKey: 'nav.settingsPurchasing',
    titleFallback: 'Purchasing',
    module: OrgModule.payables,
    prefetch: prefetchPurchasingSettings,
  ),
  // Release D3: the books' start and lock dates, account mapping and the
  // documents not posted. The page is the accounting area's.
  DashRoute(
    path: '/settings/accounting',
    builder: _accountingSettings,
    titleKey: 'nav.settingsAccounting',
    titleFallback: 'Accounting',
    module: OrgModule.accounting,
    prefetch: _prefetchAccountingSettings,
  ),
  // ── Rewards: what this app has of the loyalty programme. The card, the
  // stamp tracks and the messages are in Rewards by Madar. ──
  DashRoute(
    path: '/rewards',
    builder: _rewardsOverview,
    titleKey: 'nav.rewardsOverview',
    titleFallback: 'Overview',
    module: OrgModule.pos,
    prefetch: _prefetchRewardsOverview,
  ),
  DashRoute(
    path: '/rewards/members',
    builder: _rewardsMembers,
    titleKey: 'nav.rewardsMembers',
    titleFallback: 'Members',
    module: OrgModule.pos,
  ),
  DashRoute(
    path: '/rewards/programme',
    builder: _rewardsProgramme,
    titleKey: 'nav.rewardsProgramme',
    titleFallback: 'Programme',
    module: OrgModule.pos,
    prefetch: _prefetchProgramme,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/rewards/automations',
    builder: _rewardsAutomations,
    titleKey: 'nav.rewardsAutomations',
    titleFallback: 'Automations',
    module: OrgModule.pos,
    prefetch: _prefetchAutomations,
  ),
];

Widget _shell(GoRouterState s, Widget pane) =>
    SettingsShell(path: s.uri.path, child: pane);

Widget _appearance(BuildContext c, GoRouterState s) =>
    _shell(s, const AppearancePage());

Widget _brand(BuildContext c, GoRouterState s) => _shell(s, const BrandPage());

Widget _purchasingSettings(BuildContext c, GoRouterState s) =>
    _shell(s, const PurchasingSettingsPage());

Widget _accountingSettings(BuildContext c, GoRouterState s) =>
    _shell(s, const AccountingSettingsPage());

Widget _linksQr(BuildContext c, GoRouterState s) => _shell(
  s,
  LinksQrPage(section: LinksQrSection.parse(s.uri.queryParameters['section'])),
);

Widget _delivery(BuildContext c, GoRouterState s) =>
    _shell(s, const DeliverySettingsPage());

Widget _deliveryZones(BuildContext c, GoRouterState s) =>
    _shell(s, const DeliveryZonesPage());

Widget _bookings(BuildContext c, GoRouterState s) =>
    _shell(s, const BookingSettingsPage());

Widget _rewardsOverview(BuildContext c, GoRouterState s) =>
    const RewardsOverviewPage();

Widget _rewardsMembers(BuildContext c, GoRouterState s) =>
    const RewardsMembersPage();

Widget _rewardsProgramme(BuildContext c, GoRouterState s) =>
    ProgrammePage(tab: s.uri.queryParameters['tab']);

Widget _rewardsAutomations(BuildContext c, GoRouterState s) =>
    const AutomationsPage();

Widget _combos(BuildContext c, GoRouterState s) =>
    _shell(s, const ComboSettingsPage());

Widget _paymentMethods(BuildContext c, GoRouterState s) =>
    _shell(s, PaymentMethodsPage(edit: s.uri.queryParameters['edit']));

/// The web's `prefetchRoute('/settings/payment-methods')`: the list, with an
/// org in scope (SET-SHL-013, SET-PAY-038).
void _prefetchPaymentMethods(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(paymentMethodsProvider);
}

Widget _staffPool(BuildContext c, GoRouterState s) =>
    _shell(s, const StaffPoolSettingsPage());

Widget _whoServing(BuildContext c, GoRouterState s) =>
    _shell(s, const WhoServingPage());

Widget _printing(BuildContext c, GoRouterState s) =>
    _shell(s, const PrintingPage());

Widget _tills(BuildContext c, GoRouterState s) => _shell(s, const TillsPage());

Widget _kitchenStations(BuildContext c, GoRouterState s) =>
    _shell(s, const KitchenStationsPage());

Widget _kitchenRouting(BuildContext c, GoRouterState s) =>
    _shell(s, const KitchenRoutingPage());

Widget _integrations(BuildContext c, GoRouterState s) =>
    _shell(s, IntegrationsPage(edit: s.uri.queryParameters['edit']));

Widget _whatsapp(BuildContext c, GoRouterState s) =>
    _shell(s, const WhatsappPage());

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
  warm(menuDisplayProvider(orgId));
  if (planHasFeature(features, 'branding')) {
    final page = linksPageProvider(orgId);
    warm(page);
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

/// The branch's delivery settings and the org's discounts (the form's
/// discount picker); nothing with All branches (the pane asks for one).
void _prefetchDelivery(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b == null) return;
  warm(deliverySettingsProvider(b));
  if (s.orgId != null) warm(deliveryDiscountsProvider(s.orgId!));
}

/// The org's branches (one rules card per selling branch); each branch's
/// rules are read only when its dialog opens.
void _prefetchBookings(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(branchesProvider);
}

/// The books' settings (the page's first read).
void _prefetchAccountingSettings(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(accountingSettingsProvider(orgId));
  warm(accountingMappingProvider(orgId));
  warm(accountingMappingAccountsProvider(orgId));
  warm(accountingUnpostedProvider(orgId));
}

/// The branch's zone rings.
void _prefetchDeliveryZones(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b != null) warm(deliveryZonesProvider(b));
}

/// Overview's strip, for whoever sees it.
void _prefetchRewardsOverview(DashPrefetcher warm, Scope s) {
  final access = warm.read(loyaltyAccessProvider);
  if (s.orgId == null || !access.canListMembers) return;
  warm(behaviorProvider(s.rewardsRange));
  warm(statsProvider(s.rewardsRange));
  if (access.canReadProgram) warm(analyticsProvider(s.rewardsRange));
}

/// The rules and the two lists, the branch's or (All branches) the business's.
void _prefetchProgramme(DashPrefetcher warm, Scope s) {
  _prefetchAutomations(warm, s);
  if (s.orgId == null) return;
  warm(rewardItemsProvider(s.branchId));
  warm(earningItemsProvider(s.branchId));
}

void _prefetchAutomations(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(loyaltySettingsProvider(s.branchId));
}

/// The org's combo settings.
void _prefetchCombos(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(comboSettingsProvider(s.orgId));
}

/// The branch's stations and its routing mode.
void _prefetchKitchenStations(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b == null) return;
  warm(kitchenStationsProvider(b));
  warm(kitchenRoutingModeProvider(b));
}

/// The default By category tab: the branch's stations and routes, the org's
/// categories (the Per item catalog is read only on its own tab).
void _prefetchKitchenRouting(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b == null) return;
  warm(kitchenStationsProvider(b));
  warm(kitchenRoutesProvider(b));
  if (s.orgId != null) warm(kitchenCategoriesProvider(s.orgId!));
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
