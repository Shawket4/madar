import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dashboard_kit/dashboard_kit.dart';

import '../support.dart';

const String userRoute = '/users/{id}';
const String usersRoute = '/users';
const String staffRoute = '/staff/employees';
const String employeeRoute = '/staff/employees/{employee_id}';
const String assignRoute = '/authz/users/{id}/assignments';

/// A person's page, on [tab].
String person(String id, [String? tab]) =>
    '/people/$id${tab == null ? '' : '?tab=$tab'}';

/// The answer to an open confirm: its button [verb].
Future<void> confirm(DashHarness h, String verb) => h.tap(
  find.descendant(
    of: find.byType(DashConfirmDialog),
    matching: find.text(verb),
  ),
);

/// Picks [option] in the select [key].
Future<void> choose(DashHarness h, String key, String option) async {
  await h.tap(
    find.descendant(of: byKey(key), matching: find.byType(DashSelectTrigger)),
  );
  await h.tap(top(option).last);
}

/// The row (or card) of [name].
Finder rowOf(String name) => find
    .ancestor(of: find.text(name), matching: find.byType(DashPressable))
    .first;

extension PeopleBackend on AdminBackend {
  Map<String, Object?> user(String key) => db['users'].get(SeedIds.user(key));
  Map<String, Object?> employee(String key) =>
      db['employees'].get(SeedIds.employee(key));
}
