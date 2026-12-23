/// What a location is (the web's `kind.tsx`): its glyph, its name, what it
/// does, and the kinds a shop may pick.
library;

import 'package:dashboard_api/dashboard_api.dart' show BranchKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';

String branchKindIcon(BranchKind k) => switch (k) {
  BranchKind.factory_ => 'factory',
  BranchKind.warehouse => 'warehouse',
  _ => 'store',
};

String branchKindLabel(Translator t, BranchKind k) => switch (k) {
  BranchKind.factory_ => t('branches.kindFactory'),
  BranchKind.warehouse => t('branches.kindWarehouse'),
  _ => t('branches.kindBranch'),
};

String branchKindHint(Translator t, BranchKind k) => switch (k) {
  BranchKind.factory_ => t('branches.kindFactoryHint'),
  BranchKind.warehouse => t('branches.kindWarehouseHint'),
  _ => t('branches.kindBranchHint'),
};

/// A factory only with the factory module, or when it already is one.
List<BranchKind> branchKindsFor(OrgModulesState modules, [BranchKind? now]) => [
  BranchKind.branch,
  BranchKind.warehouse,
  if (modules.has(OrgModule.factory) || now == BranchKind.factory_)
    BranchKind.factory_,
];

List<DashOption<BranchKind>> branchKindOptions(
  Translator t,
  OrgModulesState modules, [
  BranchKind? now,
]) => [
  for (final k in branchKindsFor(modules, now))
    DashOption(value: k, label: branchKindLabel(t, k), icon: branchKindIcon(k)),
];
