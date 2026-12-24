/// The staff drinks rule for the business and the branches that differ, as one
/// form with one Save (the web's `features/staff-pool/form-schema.ts` and
/// `use-staff-rules.ts`).
///
/// The business's row is what every branch runs on; a branch's row REPLACES it
/// whole. A teller must be told one allowance, never a merge of two.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show MenuItem, StaffPoolSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show dashParseNumber;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/offers_cache.dart';

/// What the server holds: the business's row, and each branch's own row by
/// branch id. A branch not in it follows the business.
typedef SavedStaffRules = ({
  StaffPoolSettings business,
  Map<String, StaffPoolSettings> branches,
});

/// `GET /staff-pool/settings` and `GET /staff-pool/settings/branches`. The key
/// is the scoped org (neither request names it).
final staffRulesProvider = FutureProvider.autoDispose
    .family<SavedStaffRules, String>((ref, orgId) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider(OffersPaths.staffPoolSettings));
      final api = ref.watch(apiProvider).staffPool;
      final (business, own) = await (
        api.getStaffPoolSettings(),
        api.listStaffPoolBranchSettings(),
      ).wait;
      return (
        business: business,
        branches: {
          for (final s in own)
            if (s.branchId case final id? when s.inherited != true) id: s,
        },
      );
    });

/// `GET /menu-items?org_id=`: the picker's list and the chips' names.
final staffPoolMenuProvider = FutureProvider.autoDispose
    .family<List<MenuItem>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(OffersPaths.menuItems));
      return ref.watch(apiProvider).menu.listMenuItems(orgId: orgId);
    });

/// [staffPoolMenuProvider] in the menu's order for this reader: by category,
/// then A to Z by the name they read.
final staffPoolMenuInOrderProvider = Provider.autoDispose
    .family<AsyncValue<List<MenuItem>>, String>(
      (ref, orgId) =>
          watchInMenuOrder(ref, orgId, ref.watch(staffPoolMenuProvider(orgId))),
    );

/// Drinks a business day: a whole count from 0 to 1000, as typed. Zero is a
/// real setting ("every one is over"), not a way of switching off.
bool allowanceOk(String v) {
  final n = dashParseNumber(v);
  return n != null && n == n.roundToDouble() && n >= 0 && n <= 1000;
}

/// One rule: on or off, how many a day, which items.
@immutable
class StaffRule {
  const StaffRule({
    required this.enabled,
    required this.allowance,
    required this.itemIds,
  });

  /// A missing allowance reads as 0, never as nothing.
  factory StaffRule.from(StaffPoolSettings s) => StaffRule(
    enabled: s.enabled ?? false,
    allowance: '${s.dailyAllowance ?? 0}',
    itemIds: [...?s.eligibleItemIds],
  );

  final bool enabled;

  /// As typed.
  final String allowance;
  final List<String> itemIds;

  StaffRule copyWith({
    bool? enabled,
    String? allowance,
    List<String>? itemIds,
  }) => StaffRule(
    enabled: enabled ?? this.enabled,
    allowance: allowance ?? this.allowance,
    itemIds: itemIds ?? this.itemIds,
  );

  /// The scope SAVED TO (never the answer's `branch_id`), the items
  /// de-duplicated in their order.
  StaffPoolSettings toWire({required String orgId, String? branchId}) =>
      StaffPoolSettings(
        orgId: orgId,
        branchId: branchId,
        enabled: enabled,
        dailyAllowance: dashParseNumber(allowance)!.toInt(),
        eligibleItemIds: itemIds.toSet().toList(),
        explicitNulls: branchId == null ? const {'branch_id'} : const {},
      );

  @override
  bool operator ==(Object other) =>
      other is StaffRule &&
      other.enabled == enabled &&
      other.allowance.trim() == allowance.trim() &&
      setEquals(other.itemIds.toSet(), itemIds.toSet());

  @override
  int get hashCode => Object.hash(
    enabled,
    allowance.trim(),
    Object.hashAllUnordered(itemIds.toSet()),
  );
}

/// The rule's red lines, as i18n keys. On with no items is off, so it is
/// refused on the items.
typedef StaffRuleErrors = ({String? allowance, String? items});

StaffRuleErrors validateStaffRule(StaffRule r) => (
  allowance: allowanceOk(r.allowance) ? null : 'staffPool.errors.allowance',
  items: r.enabled && r.itemIds.isEmpty ? 'staffPool.errors.noItems' : null,
);

bool staffRuleOk(StaffRule r) =>
    validateStaffRule(r) == const (allowance: null, items: null);

/// The whole tab: the business's rule and the branches that differ, by id.
@immutable
class StaffRules {
  const StaffRules({required this.business, required this.branches});

  factory StaffRules.from(SavedStaffRules s) => StaffRules(
    business: StaffRule.from(s.business),
    branches: {
      for (final e in s.branches.entries) e.key: StaffRule.from(e.value),
    },
  );

  final StaffRule business;
  final Map<String, StaffRule> branches;

  StaffRules copyWith({
    StaffRule? business,
    Map<String, StaffRule>? branches,
  }) => StaffRules(
    business: business ?? this.business,
    branches: branches ?? this.branches,
  );

  bool get valid => staffRuleOk(business) && branches.values.every(staffRuleOk);
}

/// A row to write: [branchId] null = the business's.
typedef StaffRulePut = ({String? branchId, StaffRule rule});

/// What one Save has to send, against what the server holds NOW (so pressing
/// it again after half of it failed sends only the rest): the rows to write,
/// and the branches that go back to following the business.
({List<StaffRulePut> put, List<String> clear}) staffRulesWrites(
  SavedStaffRules saved,
  StaffRules next,
) {
  final before = StaffRules.from(saved);
  return (
    put: [
      if (before.business != next.business)
        (branchId: null, rule: next.business),
      // A new exception is written even when it says what the business says
      // today: it stops following.
      for (final e in next.branches.entries)
        if (before.branches[e.key] != e.value) (branchId: e.key, rule: e.value),
    ],
    clear: [
      for (final id in before.branches.keys)
        if (!next.branches.containsKey(id)) id,
    ],
  );
}
