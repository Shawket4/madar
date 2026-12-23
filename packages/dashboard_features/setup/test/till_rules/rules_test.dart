// Settings › Till rules as data (web `till-rules/rules.test.ts`).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_setup/src/till_rules/rules.dart';
import 'package:flutter_test/flutter_test.dart';

final Map<String, Object?> _row = MockDb.seeded()['branches'].get(
  SeedIds.zamalek,
);

Branch _branch(String id, [Map<String, Object?> more = const {}]) =>
    Branch.fromJson({
      ..._row,
      'id': id,
      'name': id,
      'old_bill_hours': 3,
      'serve_pick': null,
      'kitchen_chit_print': null,
      'till_close_report': null,
      ...more,
    });

final Org _org = Org.fromJson({
  ...MockDb.seeded()['orgs'].get(SeedIds.sabahOrg),
  'serve_pick': 'off',
  'kitchen_chit_print': 'auto_after_receipt',
  'till_close_report': 'show',
});

void main() {
  test('lists only open branches that sell', () {
    final all = [
      _branch('a'),
      _branch('w', {'kind': 'warehouse'}),
      _branch('f', {'kind': 'factory'}),
      _branch('x', {'is_active': false}),
    ];
    expect([for (final b in tillBranches(all)) b.id], ['a']);
  });

  test("sends only what changed: the business's field, and each branch's "
      'own', () {
    final e = const TillRuleEdits()
        .withOrg(TillRule.servePick, ServePick.atCharge)
        .withBranch('b', TillRule.servePick, ServePick.off)
        .withBranch('b', TillRule.openingFloat, 50000);
    final save = saveOf(_org, [_branch('a'), _branch('b')], e);
    expect(save.org!.toJson(), {'serve_pick': 'at_charge'});
    expect(save.branches.single.id, 'b');
    expect(save.branches.single.patch.toJson(), {
      'serve_pick': 'off',
      'standard_float': 50000,
    });
  });

  test('an explicit null takes a branch back to the business', () {
    final save = saveOf(_org, [
      _branch('a', {'serve_pick': 'off'}),
    ], const TillRuleEdits().withBranch('a', TillRule.servePick, null));
    expect(save.branches.single.patch.toJson(), {'serve_pick': null});
  });

  test('a change put back is no change', () {
    final e = const TillRuleEdits()
        .withOrg(TillRule.closeReport, TillCloseReport.show)
        .withBranch('a', TillRule.oldBillHours, 3);
    expect(saveOf(_org, [_branch('a')], e).isEmpty, isTrue);
  });

  test("offers a branch's own chit rule only when the server knows it", () {
    expect(
      branchChitsKnown([
        _branch('a', {'kitchen_chit_print_effective': null}),
      ]),
      isFalse,
    );
    expect(
      branchChitsKnown([
        _branch('a', {'kitchen_chit_print_effective': 'on_tap'}),
      ]),
      isTrue,
    );
  });

  test("the business's rules as a branch that follows them has them", () {
    final rules = followedRules([
      _branch('a', {
        'serve_pick_effective': 'at_handover',
        'till_close_report': 'hide',
        'till_close_report_effective': 'hide',
      }),
    ]);
    expect(rules[TillRule.servePick], ServePick.atHandover);
    expect(rules.containsKey(TillRule.closeReport), isFalse);
  });
}
