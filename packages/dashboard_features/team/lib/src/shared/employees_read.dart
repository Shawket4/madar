/// Everyone on the staff records, for the names these pages show and to tell a
/// person's own request. The records themselves are People's (admin).
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'staff_query.dart';

/// `listEmployees(employment_status?, department_id?)`: its filters.
typedef EmployeesQuery = ({String? status, String? departmentId});

/// `GET /staff/employees` with those filters.
final employeesListProvider = FutureProvider.autoDispose
    .family<List<Employee>, EmployeesQuery>((ref, k) {
      ref.webCache();
      watchStaffPath(ref, '/staff/employees');
      return ref
          .watch(apiProvider)
          .staff
          .listEmployees(
            employmentStatus: k.status,
            departmentId: k.departmentId,
          );
    });

/// The read for [k]: "Active" with no department is the very request the
/// sidebar's set-up check makes (`employment_status=active`), so it shares
/// dashboard_core's read instead of asking twice.
FutureProvider<List<Employee>> employeesReadFor(EmployeesQuery k) =>
    k.status == 'active' && k.departmentId == null
    ? staffActiveEmployeesProvider
    : employeesListProvider(k);
