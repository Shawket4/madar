/// Settings › Till rules, as data (web `features/settings/till-rules/
/// rules.ts`): the business's rules, what each branch has of its own, and what
/// one Save sends. Pure, so the page only draws it.
///
/// Three rules have a business value a branch may differ from (who's serving,
/// kitchen chits, the report after closing). Order tracking, the opening float
/// and old bills are kept per branch by the server, with no business value.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart' show isSelling;

/// One rule. The first three are the business's too.
enum TillRule {
  servePick('serve_pick'),
  kitchenChits('kitchen_chit_print'),
  closeReport('till_close_report'),
  orderFlow('order_flow_enabled'),
  receiptQr('order_flow_receipt_qr'),
  lateMinutes('order_flow_late_minutes'),
  openingFloat('standard_float'),
  oldBillHours('old_bill_hours');

  const TillRule(this.wire);

  /// The field's name on the wire.
  final String wire;
}

/// Values by rule: a [ServePick], a [KitchenChitPrint], a [TillCloseReport], a
/// bool or an int. In a branch's rules null = the same as the business (for
/// the float: none).
typedef TillRules = Map<TillRule, Object?>;

/// The minutes before a waiting order shows as late (madar-shared
/// `madar-flow`), and the hours before a bill is old.
const ({int min, int max, int fallback}) lateMinutesRange = (
  min: 1,
  max: 240,
  fallback: 10,
);
const ({int min, int max, int fallback}) oldBillHoursRange = (
  min: 1,
  max: 168,
  fallback: 3,
);

/// A value this build doesn't know reads as the rule's own default.
KitchenChitPrint _chits(KitchenChitPrint? v) =>
    v == KitchenChitPrint.onTap ? v! : KitchenChitPrint.autoAfterReceipt;
TillCloseReport _report(TillCloseReport? v) =>
    v == TillCloseReport.hide ? v! : TillCloseReport.show;

TillRules orgRules(Org o) => {
  TillRule.servePick: o.servePick ?? ServePick.off,
  TillRule.kitchenChits: _chits(o.kitchenChitPrint),
  TillRule.closeReport: _report(o.tillCloseReport),
};

TillRules branchRules(Branch b) => {
  TillRule.servePick: b.servePick,
  TillRule.kitchenChits: b.kitchenChitPrint,
  TillRule.closeReport: b.tillCloseReport,
  TillRule.orderFlow: b.orderFlowEnabled ?? false,
  TillRule.receiptQr: b.orderFlowReceiptQr ?? false,
  TillRule.lateMinutes: b.orderFlowLateMinutes,
  TillRule.openingFloat: b.standardFloat,
  TillRule.oldBillHours: b.oldBillHours,
};

/// The business's rules for someone who may not read the business itself: what
/// a branch that follows it ends up with. A rule left out = no branch here
/// says.
TillRules followedRules(List<Branch> branches) {
  final out = <TillRule, Object?>{};
  for (final b in branches) {
    if (b.servePick == null && b.servePickEffective != null) {
      out.putIfAbsent(TillRule.servePick, () => b.servePickEffective);
    }
    if (b.kitchenChitPrint == null && b.kitchenChitPrintEffective != null) {
      out.putIfAbsent(TillRule.kitchenChits, () => b.kitchenChitPrintEffective);
    }
    if (b.tillCloseReport == null && b.tillCloseReportEffective != null) {
      out.putIfAbsent(TillRule.closeReport, () => b.tillCloseReportEffective);
    }
  }
  return out;
}

/// Only an open branch that sells has a till.
List<Branch> tillBranches(List<Branch>? all) => [
  for (final b in all ?? const <Branch>[])
    if (isSelling(b) && b.isActive) b,
];

/// Does the server send (and so accept) a branch's own chit rule? An older one
/// sends neither field.
bool branchChitsKnown(List<Branch> branches) => branches.any(
  (b) => b.kitchenChitPrint != null || b.kitchenChitPrintEffective != null,
);

/// What is on the page but not saved.
class TillRuleEdits {
  const TillRuleEdits({this.org = const {}, this.branches = const {}});

  final TillRules org;
  final Map<String, TillRules> branches;

  TillRuleEdits withOrg(TillRule rule, Object? value) =>
      TillRuleEdits(org: {...org, rule: value}, branches: branches);

  TillRuleEdits withBranch(String id, TillRule rule, Object? value) =>
      TillRuleEdits(
        org: org,
        branches: {
          ...branches,
          id: {...?branches[id], rule: value},
        },
      );

  /// No box here holds a number it could not read (NaN).
  bool get readable => !branches.values.any(
    (rules) => rules.values.any((v) => v is num && !v.isFinite),
  );

  /// What is still to save once [sent] went through: an edit made or
  /// changed while it was out stays.
  TillRuleEdits without(TillRuleEdits sent) {
    TillRules left(TillRules now, TillRules? out) => {
      for (final MapEntry(:key, :value) in now.entries)
        if (out == null || !out.containsKey(key) || out[key] != value)
          key: value,
    };
    return TillRuleEdits(
      org: left(org, sent.org),
      branches: {
        for (final MapEntry(:key, :value) in branches.entries)
          if (left(value, sent.branches[key]) case final l when l.isNotEmpty)
            key: l,
      },
    );
  }
}

typedef BranchSave = ({String id, String name, UpdateBranchRequest patch});

/// What Save sends: the business first, then each changed branch, and only the
/// fields that changed.
class TillRulesSave {
  const TillRulesSave({this.org, this.branches = const []});

  final UpdateOrgRequest? org;
  final List<BranchSave> branches;

  bool get isEmpty => org == null && branches.isEmpty;
}

TillRules _differing(TillRules saved, TillRules? edits) => {
  for (final MapEntry(:key, :value) in (edits ?? const {}).entries)
    if (value != saved[key]) key: value,
};

TillRulesSave saveOf(Org? org, List<Branch> branches, TillRuleEdits edits) {
  final o = org == null
      ? const <TillRule, Object?>{}
      : _differing(orgRules(org), edits.org);
  return TillRulesSave(
    org: o.isEmpty
        ? null
        : UpdateOrgRequest(
            servePick: o[TillRule.servePick] as ServePick?,
            kitchenChitPrint: o[TillRule.kitchenChits] as KitchenChitPrint?,
            tillCloseReport: o[TillRule.closeReport] as TillCloseReport?,
          ),
    branches: [
      for (final b in branches)
        if (_differing(branchRules(b), edits.branches[b.id]) case final p
            when p.isNotEmpty)
          (id: b.id, name: b.name, patch: _branchPatch(p)),
    ],
  );
}

int? _whole(Object? v) => v is int ? v : null;

/// An explicit null takes the branch back to the business. A number that could
/// not be read is left out: Save is refused while there is one.
UpdateBranchRequest _branchPatch(TillRules p) => UpdateBranchRequest(
  servePick: p[TillRule.servePick] as ServePick?,
  kitchenChitPrint: p[TillRule.kitchenChits] as KitchenChitPrint?,
  tillCloseReport: p[TillRule.closeReport] as TillCloseReport?,
  orderFlowEnabled: p[TillRule.orderFlow] as bool?,
  orderFlowReceiptQr: p[TillRule.receiptQr] as bool?,
  orderFlowLateMinutes: _whole(p[TillRule.lateMinutes]),
  standardFloat: p[TillRule.openingFloat] as int?,
  oldBillHours: _whole(p[TillRule.oldBillHours]),
  explicitNulls: {
    for (final MapEntry(:key, :value) in p.entries)
      if (value == null) key.wire,
  },
);
