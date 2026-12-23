/// The tabs of a branch's page, in order, and who sees each (the web's
/// `branch-tabs.ts`). Adding one = one line here, and its content in
/// `branch_page.dart`.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum BranchTab {
  details('branches.tabDetails'),
  devices(
    'branches.tabDevices',
    caps: [Cap.branchesEdit, Cap.tillOpen],
    module: OrgModule.pos,
  ),
  kitchen(
    'branches.tabKitchen',
    caps: [Cap.kitchenStationsEdit],
    module: OrgModule.pos,
    feature: 'kitchen',
  ),
  delivery(
    'branches.tabDelivery',
    caps: [Cap.deliverySettingsRead],
    module: OrgModule.pos,
    feature: 'online',
  );

  const BranchTab(
    this.labelKey, {
    this.caps = const [],
    this.module,
    this.feature,
  });

  final String labelKey;

  /// Any of these. None = whoever sees the branch.
  final List<String> caps;
  final String? module;
  final String? feature;

  static BranchTab? of(String? name) {
    for (final t in values) {
      if (t.name == name) return t;
    }
    return null;
  }

  /// Only a branch that sells has more than its details.
  bool _in(Branch b) => this == details || isSelling(b);
}

/// The tabs this person sees on [branch].
List<BranchTab> branchTabs(
  Branch branch,
  Authz authz,
  OrgModulesState modules,
  Set<String>? plan,
) => [
  for (final t in BranchTab.values)
    if (t._in(branch) &&
        (t.module == null || modules.has(t.module!)) &&
        (t.feature == null || planHasFeature(plan, t.feature!)) &&
        (t.caps.isEmpty || authz.canAny(t.caps)))
      t,
];

/// What the whole shop lacks for the tab a link asked for: the page says that
/// instead of quietly opening Details. Null when it is open to the shop.
BranchTab? closedBranchTab(
  String? asked,
  OrgModulesState modules,
  Set<String>? plan,
) {
  final t = BranchTab.of(asked);
  if (t == null || !modules.known) return null;
  final open =
      (t.module == null || modules.has(t.module!)) &&
      (t.feature == null || planHasFeature(plan, t.feature!));
  return open ? null : t;
}

/// "Not part of this business's plan", for a closed tab: nobody's right, so it
/// never says to ask the owner.
class BranchTabClosed extends ConsumerWidget {
  const BranchTabClosed(this.tab, {super.key});
  final BranchTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final module = tab.module;
    if (module != null && !ref.watch(orgModulesProvider).has(module)) {
      return DashEmptyState(
        icon: 'layers',
        title: t('dawam.moduleOffTitle'),
        description: t('dawam.modulePosOff'),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: PlanLocked(feature: tab.feature),
    );
  }
}
