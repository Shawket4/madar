// The owner's rule (2026-10-11): a filter carries through navigation. The
// team pages keep their tab and filters in the address, and the router puts
// them back.
import 'package:flutter_test/flutter_test.dart';

import 'attendance/attendance_support.dart';

Finder _option(String label) => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w.runtimeType.toString().startsWith('DashOptionList'),
      ),
      matching: find.text(label),
    )
    .last;

void main() {
  testWidgets('attendance: the status filter comes back after another page', (
    tester,
  ) async {
    final h = await pumpAttendance(tester);
    await h.tap(pageText('All statuses'));
    await h.tap(find.text('Late').hitTestable());
    expect(pageListCalls(h).last.query['status'], ['late']);
    final from = pageListCalls(h).last.query['from'];

    await h.go('/staff/requests');
    await h.go('/staff/attendance');
    expect(pageText('All statuses'), findsNothing);
    expect(pageListCalls(h).last.query['status'], ['late']);
    expect(pageListCalls(h).last.query['from'], from);
  });

  testWidgets('requests: the kind and status come back after another page', (
    tester,
  ) async {
    final h = await pumpAttendance(tester);
    await h.go('/staff/requests?tab=history');
    await h.tap(find.text('All kinds'));
    await h.tap(_option('Mission'));
    MockCallQuery last() =>
        h.server.callsTo('/staff/requests', method: 'GET').last.query;
    expect(last()['kind'], ['mission']);

    await h.go(attendancePath);
    await h.go('/staff/requests');
    expect(h.location.queryParameters, {'tab': 'history', 'kind': 'mission'});
    expect(last()['kind'], ['mission']);
    expect(find.text('All kinds'), findsNothing);
  });

  testWidgets('payroll: the tab comes back after another page', (tester) async {
    final h = await pumpAttendance(tester);
    await h.go('/staff/payroll');
    await h.tap(find.text(h.t('dawam.payLines')).first);
    expect(h.location.queryParameters['tab'], 'lines');
    await h.go(attendancePath);
    await h.go('/staff/payroll');
    expect(h.location.queryParameters['tab'], 'lines');
  });
}

typedef MockCallQuery = Map<String, List<String>>;
