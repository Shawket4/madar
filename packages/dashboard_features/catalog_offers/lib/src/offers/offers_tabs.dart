/// The tabs of Offers (`/offers?tab=`), who sees which, and the status filter
/// their lists share (the web's `features/offers/search.ts`, `access.ts`,
/// `status-filter.tsx`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/offers_format.dart' show arabicOf;

/// Offers' address.
const String offersPath = '/offers';

/// The page's tabs, in order; the first a person may open is where a plain
/// link lands. [id] is the address's word.
enum OfferTab {
  combos('combos', 'offers.tabs.combos', 'offers.hints.combos'),
  deals('deals', 'offers.tabs.deals', 'offers.hints.deals'),
  discounts('discounts', 'offers.tabs.discounts', 'offers.hints.discounts'),
  staffDrinks(
    'staff-drinks',
    'offers.tabs.staffDrinks',
    'offers.hints.staffDrinks',
  );

  const OfferTab(this.id, this.labelKey, this.hintKey);

  final String id;
  final String labelKey;

  /// The line under the page's title.
  final String hintKey;

  /// This tab's own address.
  String get location => '$offersPath?tab=$id';

  /// The tab [id] names, or null.
  static OfferTab? of(String? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// The [DashListMemory] name of [tab]'s search, filters and page.
String offersMemoryKey(OfferTab tab) => 'offers.${tab.id}';

/// The capabilities that open any tab of Offers: the route's and the nav's.
const List<String> offersCaps = [
  Cap.menuItemsRead,
  Cap.discountsRead,
  Cap.menuCombosEdit,
  Cap.orgSettingsRead,
  Cap.orgSettingsEdit,
];

/// Asks one capability (`Authz.can`).
typedef CanDo = bool Function(String cap);

/// Where combos and deals are sold, and the margin that warns: read by
/// whoever is judged by it.
bool canReadSoldOn(CanDo can) =>
    can(Cap.orgSettingsRead) || can(Cap.menuCombosEdit);

/// The tabs this person has: what each old page asked for. Without the menu,
/// somebody who may read the settings still finds where combos are sold.
List<OfferTab> offerTabsFor(CanDo can) => [
  for (final tab in OfferTab.values)
    if (switch (tab) {
      OfferTab.combos => can(Cap.menuItemsRead) || canReadSoldOn(can),
      OfferTab.deals => can(Cap.menuItemsRead),
      OfferTab.discounts => can(Cap.discountsRead),
      OfferTab.staffDrinks =>
        can(Cap.orgSettingsRead) || can(Cap.orgSettingsEdit),
    })
      tab,
];

/// The tab to open: the one asked for, else the first this person has.
OfferTab? openOfferTab(OfferTab? asked, List<OfferTab> tabs) =>
    tabs.contains(asked) ? asked : (tabs.isEmpty ? null : tabs.first);

/// All, active or inactive.
enum OfferStatus {
  all('common.all'),
  active('common.active'),
  inactive('common.inactive');

  const OfferStatus(this.labelKey);

  final String labelKey;

  /// The list's `is_active`: null = both.
  bool? get isActive => switch (this) {
    OfferStatus.all => null,
    OfferStatus.active => true,
    OfferStatus.inactive => false,
  };
}

/// A deal's or a discount's search (either name) and status filter.
bool matchesOffer({
  required String name,
  required Map<String, Object?>? translations,
  required bool isActive,
  required String query,
  required OfferStatus status,
}) {
  if (status != OfferStatus.all && isActive != status.isActive) return false;
  final q = query.trim().toLowerCase();
  return q.isEmpty ||
      name.toLowerCase().contains(q) ||
      (arabicOf(translations) ?? '').toLowerCase().contains(q);
}

/// The same filter on every list of Offers.
class OfferStatusFilter extends ConsumerWidget {
  const OfferStatusFilter({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final OfferStatus value;
  final ValueChanged<OfferStatus> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashSegmentedControl<OfferStatus>(
      semanticLabel: t('common.status'),
      options: [
        for (final s in OfferStatus.values)
          DashOption(value: s, label: t(s.labelKey)),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}
