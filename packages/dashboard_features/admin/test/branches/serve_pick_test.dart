// The business's "Who's serving?" rule as the branch dialog names it: the
// organisation's own when it could be read, else what a branch that follows
// it resolves to, else unknown ("Same as the business" with no rule).
import 'package:dashboard_admin/src/branches/serve_pick.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:flutter_test/flutter_test.dart';

Branch _branch(String? own, String effective) => Branch.fromJson({
  ...MockSeed.instance.branches.first.toJson(),
  'serve_pick': own,
  'serve_pick_effective': effective,
});

void main() {
  final org = MockSeed.instance.org;

  test("the organisation's own rule wins when it could be read", () {
    final atHandover = Org.fromJson({
      ...org.toJson(),
      'serve_pick': 'at_handover',
    });
    expect(
      businessServePick(atHandover, _branch('off', 'off')),
      ServePick.atHandover,
    );
    expect(businessServePick(atHandover, null), ServePick.atHandover);
  });

  test(
    'without the organisation, a branch that follows it says what it is',
    () {
      expect(
        businessServePick(null, _branch(null, 'at_charge')),
        ServePick.atCharge,
      );
    },
  );

  test('a branch with its own rule says nothing of the business\'s', () {
    expect(
      businessServePick(null, _branch('at_handover', 'at_handover')),
      isNull,
    );
    expect(businessServePick(null, null), isNull);
  });
}
