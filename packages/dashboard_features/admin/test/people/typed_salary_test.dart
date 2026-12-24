// A salary is the number typed, whichever comma or digits it is typed with,
// in the form and in an imported sheet.
import 'package:dashboard_admin/src/people/staff_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

Future<Object?> _salary(WidgetTester tester, String box, String typed) async {
  final b = AdminBackend();
  b.employee('mariam')
    ..['salary_set'] = false
    ..['base_salary_piastres'] = null;
  final h = await pumpAdmin(
    tester,
    person(SeedIds.user('mariam'), 'employment'),
    backend: b,
  );
  await h.enterText(labelled(box).last, typed);
  await h.tapText('Save');
  await h.settle();
  final sent = b.server.callsTo(employeeRoute, method: 'PUT');
  await h.flushTimers();
  return sent.isEmpty
      ? 'refused'
      : (sent.last.body! as Map)['base_salary_piastres'];
}

void main() {
  for (final typed in ['8500.50', '٨٥٠٠٫٥٠', '8500,50']) {
    testWidgets('a monthly salary of "$typed"', (tester) async {
      expect(await _salary(tester, 'Base salary (monthly)', typed), 850050);
    });
  }
  for (final (typed, piastres) in [
    ('9,000', 900000),
    ('8500,50', 850050),
    ('٩٬٠٠٠٫٥٠', 900050),
  ]) {
    test('a salary of "$typed" in the imported sheet', () {
      final r = parsePeople(
        [
          ['Name', 'Phone', 'Salary'],
          ['Sara', '01001234567', typed],
        ],
        [(id: 'b1', name: 'Zamalek')],
      );
      expect(
        r.people.isEmpty ? 'refused' : r.people.single.salaryPiastres,
        piastres,
      );
    });
  }
}
