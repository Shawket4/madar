// The Departments dialog (TEAM-EMP-060…063), from the People page's menu: the
// list for everyone; adding and deleting for whoever holds the right at every
// branch.
import 'package:dashboard_admin/src/people/departments_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

const String _list = '/staff/departments';
const String _one = '/staff/departments/{id}';

Finder _in(Finder f) =>
    find.descendant(of: find.byType(DepartmentsDialog), matching: f);

/// The area's own mock has no departments (team's puts them there in the whole
/// app): a Bar that Hana works in, and a Kitchen somebody manages.
AdminBackend _backend({Persona persona = Persona.owner}) {
  final b = AdminBackend(persona: persona);
  for (final (name, manager) in [('Bar', null), ('Kitchen', SeedIds.owner)]) {
    b.db['departments'].insert({
      'id': mockUuid('department:test:$name'),
      'org_id': SeedIds.sabahOrg,
      'name': name,
      'manager_user_id': manager,
      'manager_name': null,
    });
  }
  b.employee('hana')['department_id'] = mockUuid('department:test:Bar');
  return b;
}

Map<String, Object?> _department(AdminBackend b, String name) => b
    .db['departments']
    .rows
    .firstWhere((d) => d['org_id'] == SeedIds.sabahOrg && d['name'] == name);

Finder _row(AdminBackend b, String name) =>
    byKey('department-${_department(b, name)['id']}');

Future<DashHarness> _open(
  WidgetTester tester,
  AdminBackend b, {
  Persona persona = Persona.owner,
}) async {
  final h = await pumpAdmin(tester, '/people', persona: persona, backend: b);
  await act(h, 'More actions', 'Departments');
  expect(find.byType(DepartmentsDialog), findsOneWidget);
  return h;
}

void main() {
  testWidgets('TEAM-EMP-060/061 one row each: its name, how many work there, '
      'who manages it; Close closes', (tester) async {
    final b = _backend();
    final h = await _open(tester, b);
    Finder said(String name, String words) =>
        find.descendant(of: _row(b, name), matching: find.text(words));
    expect(said('Bar', 'Bar'), findsOneWidget);
    expect(said('Bar', '1 staff'), findsOneWidget);
    expect(said('Kitchen', '0 staff'), findsOneWidget);
    expect(said('Kitchen', 'Managed by Nour El-Sayed'), findsOneWidget);
    await h.tap(_in(find.text('Close')));
    expect(find.byType(DepartmentsDialog), findsNothing);
  });

  testWidgets('TEAM-EMP-061 none: "No departments yet."', (tester) async {
    final b = _backend();
    b.db['departments'].removeWhere((d) => d['org_id'] == SeedIds.sabahOrg);
    await _open(tester, b);
    expect(_in(find.text('No departments yet.')), findsOneWidget);
  });

  testWidgets('TEAM-EMP-061 loading: skeletons, never "No departments yet." '
      'before the answer; a failure says so, with Retry', (tester) async {
    final b = _backend();
    final gate = b.server.hold('GET', _list);
    final h = await _open(tester, b);
    expect(_in(find.text('No departments yet.')), findsNothing);
    expect(_in(find.byType(DashSkeleton)), findsNWidgets(3));
    gate.release();
    await h.settle();
    expect(_row(b, 'Bar'), findsOneWidget);

    final down = _backend();
    down.server.fail(
      'GET',
      _list,
      MockResponse.error(500, 'Database error: down'),
      times: null,
    );
    final h2 = await _open(tester, down);
    expect(_in(find.text('No departments yet.')), findsNothing);
    final asked = down.server.callsTo(_list).length;
    await h2.tap(_in(find.text('Retry')));
    expect(down.server.callsTo(_list).length, asked + 1);
  });

  testWidgets('TEAM-EMP-062 add: Enter or the + button; the box clears; '
      'nothing to add, no +', (tester) async {
    final b = _backend();
    final h = await _open(tester, b);
    final add = _in(labelled('Add department'));
    expect(
      tester
          .widget<DashIconButton>(
            find.ancestor(of: add, matching: find.byType(DashIconButton)).first,
          )
          .onPressed,
      isNull,
    );
    final box = _in(find.byType(DashTextInput));
    await h.enterText(box, '  Bakery ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await h.settle();
    expect(b.sent(_list, method: 'POST'), {'name': 'Bakery'});
    expect(_row(b, 'Bakery'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: box, matching: find.byType(EditableText)),
          )
          .controller
          .text,
      '',
    );
    await h.enterText(box, 'Delivery');
    await h.tap(add);
    expect(b.server.callsTo(_list, method: 'POST'), hasLength(2));
    expect(_row(b, 'Delivery'), findsOneWidget);
  });

  testWidgets('TEAM-EMP-062 a refused add is said and keeps what was typed; a '
      'branch manager only reads the list', (tester) async {
    final b = _backend();
    b.server.fail(
      'POST',
      _list,
      MockResponse.badRequest('Department name is required'),
    );
    final h = await _open(tester, b);
    await h.enterText(_in(find.byType(DashTextInput)), 'Bakery');
    await h.tap(_in(labelled('Add department')));
    await h.expectToast('Department name is required');
    expect(find.byType(DepartmentsDialog), findsOneWidget);
    expect(_in(find.text('Bakery')), findsOneWidget);
    expect(
      b.db['departments'].rows.where((d) => d['name'] == 'Bakery'),
      isEmpty,
    );

    final m = _backend(persona: Persona.manager);
    await _open(tester, m, persona: Persona.manager);
    expect(_in(find.byType(DashTextInput)), findsNothing);
    expect(_in(labelled('Add department')), findsNothing);
    expect(_in(labelled(RegExp('^Actions for'))), findsNothing);
    expect(_row(m, 'Bar'), findsOneWidget);
  });

  testWidgets('TEAM-EMP-063 delete asks by name; Cancel sends nothing; one '
      'with people in it stays', (tester) async {
    final b = _backend();
    final id = _department(b, 'Bar')['id'];
    final h = await _open(tester, b);
    await act(h, 'Actions for Bar', 'Delete');
    expect(find.text('Delete the Bar department?'), findsOneWidget);
    await confirm(h, 'Cancel');
    expect(b.server.callsTo(_one, method: 'DELETE'), isEmpty);
    await act(h, 'Actions for Bar', 'Delete');
    await confirm(h, 'Delete');
    final sent = b.server.callsTo(_one, method: 'DELETE').single;
    expect(sent.path, '/staff/departments/$id');
    expect(sent.status, 400);
    await h.expectToast(
      '1 employee(s) are still in this department — move them first',
    );
    expect(_row(b, 'Bar'), findsOneWidget);
  });
}
