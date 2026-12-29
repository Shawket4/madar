import 'package:dashboard_api/dashboard_api.dart'
    show Employee, PutEmployeeRequest;

/// A staff record as the server takes it back. `PUT /staff/employees/{id}`
/// replaces the whole profile (a field left null is cleared), so each tab
/// sends the record it read with its own fields on top ([change], wire names).
/// The salary and "paid through Dawam" are left out, which keeps them: whoever
/// may set pay adds them.
PutEmployeeRequest employeeBody(Employee e, Map<String, Object?> change) {
  final body = <String, Object?>{
    'name': e.name,
    'phone': e.phone ?? '',
    'app_access': e.appAccess,
    'branch_ids': e.branchIds,
    'department_id': e.departmentId,
    'employee_code': e.employeeCode,
    'job_title': e.jobTitle,
    'hire_date': e.hireDate,
    'employment_status': e.employmentStatus,
    'termination_date': e.employmentStatus == 'terminated'
        ? e.terminationDate
        : null,
    'national_id': e.nationalId,
    'emergency_contact_name': e.emergencyContactName,
    'emergency_contact_phone': e.emergencyContactPhone,
    'notes': e.notes,
    'gender': e.gender,
    'pay_method': e.payMethod,
    'pay_account': e.payMethod == 'cash' ? null : e.payAccount,
    ...change,
  };
  final r = PutEmployeeRequest.fromJson(body);
  return PutEmployeeRequest(
    name: r.name,
    phone: r.phone,
    appAccess: r.appAccess,
    branchIds: r.branchIds,
    departmentId: r.departmentId,
    employeeCode: r.employeeCode,
    jobTitle: r.jobTitle,
    hireDate: r.hireDate,
    employmentStatus: r.employmentStatus,
    terminationDate: r.terminationDate,
    nationalId: r.nationalId,
    emergencyContactName: r.emergencyContactName,
    emergencyContactPhone: r.emergencyContactPhone,
    notes: r.notes,
    gender: r.gender,
    payMethod: r.payMethod,
    payAccount: r.payAccount,
    onPayroll: r.onPayroll,
    baseSalaryPiastres: r.baseSalaryPiastres,
    awayWhileLeft: r.awayWhileLeft,
    explicitNulls: {
      for (final k in body.keys)
        if (body[k] == null) k,
    },
  );
}
