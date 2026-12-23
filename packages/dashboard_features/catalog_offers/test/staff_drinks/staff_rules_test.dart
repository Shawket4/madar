// The staff drinks rule: the form, its red lines and what its one Save sends
// (the web's `staff-pool/form-schema.test.ts`).
import 'package:dashboard_api/dashboard_api.dart' show StaffPoolSettings;
import 'package:dashboard_catalog_offers/src/staff_drinks/staff_rules.dart';
import 'package:flutter_test/flutter_test.dart';

const _business = StaffPoolSettings(
  orgId: 'org-1',
  enabled: true,
  dailyAllowance: 3,
  eligibleItemIds: ['item-a', 'item-b'],
);

void main() {
  const SavedStaffRules saved = (
    business: _business,
    branches: {
      'b-1': StaffPoolSettings(
        orgId: 'org-1',
        branchId: 'b-1',
        enabled: true,
        dailyAllowance: 5,
        eligibleItemIds: ['item-a', 'item-b'],
      ),
    },
  );
  final rule = StaffRule.from(_business);
  final rules = StaffRules.from(saved);

  test('the wire body carries the scope saved to, each item once', () {
    final out = rule
        .copyWith(itemIds: ['item-a', 'item-a', 'item-b'])
        .toWire(orgId: 'org-1', branchId: 'b-9')
        .toJson();
    expect(out['branch_id'], 'b-9');
    expect(out['daily_allowance'], 3);
    expect(out['eligible_item_ids'], ['item-a', 'item-b']);
    final org = rule.toWire(orgId: 'org-1').toJson();
    expect(org.containsKey('branch_id'), isTrue);
    expect(org['branch_id'], isNull);
  });

  test('what the server leaves out reads as off, 0 and no items', () {
    final v = StaffRule.from(const StaffPoolSettings(orgId: 'org-1'));
    expect((v.enabled, v.allowance, v.itemIds.length), (false, '0', 0));
  });

  test('refuses an allowance that is not a whole count', () {
    for (final bad in ['', '-1', '2.5', 'abc', '1e3', '99999']) {
      expect(
        validateStaffRule(rule.copyWith(allowance: bad)).allowance,
        'staffPool.errors.allowance',
        reason: bad,
      );
    }
    expect(staffRuleOk(rule.copyWith(allowance: '0')), isTrue);
  });

  test("refuses 'on' with no items, for the business and for a branch", () {
    final empty = rule.copyWith(itemIds: []);
    expect(validateStaffRule(empty).items, 'staffPool.errors.noItems');
    expect(staffRuleOk(empty.copyWith(enabled: false)), isTrue);
    expect(rules.valid, isTrue);
    expect(rules.copyWith(branches: {'b-1': empty}).valid, isFalse);
  });

  test('sends nothing when nothing changed', () {
    final w = staffRulesWrites(saved, rules);
    expect([...w.put, ...w.clear], isEmpty);
  });

  test('writes only the rows that changed, a new exception included', () {
    final w = staffRulesWrites(
      saved,
      // The same words as the business's today: it still stops following.
      rules.copyWith(
        branches: {...rules.branches, 'b-2': rules.business.copyWith()},
      ),
    );
    expect([for (final p in w.put) p.branchId], ['b-2']);
    expect(w.clear, isEmpty);
    final org = staffRulesWrites(
      saved,
      rules.copyWith(business: rule.copyWith(allowance: '4')),
    );
    expect([for (final p in org.put) p.branchId], [null]);
  });

  test('a branch taken off the list follows the business again', () {
    final w = staffRulesWrites(saved, rules.copyWith(branches: {}));
    expect(w.put, isEmpty);
    expect(w.clear, ['b-1']);
  });
}
