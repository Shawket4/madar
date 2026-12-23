/// The mock of the two staff-record calls these pages make: the list (names, a
/// person's own request, the set-up check) and a create per imported row. The
/// records' other calls are People's (the admin area's mock, which answers
/// these two as well when the whole app runs on the mock).
///
/// - `GET|POST /staff/employees`
///
/// As MadarRust `src/staff/directory.rs`: the capability gate, the caller's
/// branches, salary redaction per caller (`hr.payroll.read`), pay written only
/// by someone holding `hr.payroll.edit` at every branch, and the 400/404/409
/// refusals in the backend's words.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';

// ── rules shared by the handlers ──────────────────────────────────────────

List<String> _branchesOf(MockRow e) =>
    (e['branch_ids'] as List?)?.cast<String>() ?? const [];

/// `kind`, as the server derives it on every read.
String _kindOf(MockRow e) => e['user_id'] != null
    ? 'linked'
    : e['app_access'] == true
    ? 'app'
    : 'manual';

/// Whether the caller holds [cap] at every branch (`require_everywhere`):
/// an org-wide act a branch manager may not make.
bool _everywhere(MockRequest req, String cap) =>
    req.persona.can(cap) && req.persona.branchIds == null;

/// The employee as the caller reads it: `kind` derived, and the salary (with
/// the advance cap it reveals) nulled unless the caller may read pay for one
/// of their branches (`redact_salary`). `salary_set` is never hidden.
MockRow _asRead(MockRequest req, MockRow e) {
  final scoped = req.persona.branchIds;
  final mayPay =
      req.persona.can('hr.payroll.read') &&
      (scoped == null || _branchesOf(e).any(scoped.contains));
  return {
    ...e,
    'kind': _kindOf(e),
    'salary_set': e['base_salary_piastres'] != null,
    if (!mayPay) ...{
      'base_salary_piastres': null,
      'advance_cap_piastres': null,
    },
  };
}

String _validateStatus(MockRequest req, String status) {
  if (!const {'active', 'suspended', 'terminated'}.contains(status)) {
    req.badRequest(
      "Unknown employment status '$status' — expected active, suspended, or "
      'terminated',
    );
  }
  return status;
}

/// Blank becomes null (`blank_to_none`).
String? _blank(Object? v) {
  final s = v is String ? v.trim() : null;
  return s == null || s.isEmpty ? null : s;
}

/// The canonical phone digits (`phone_canonical`), or null when not a phone.
String? _canonical(String raw) {
  if (raw.runes.length > 32) return null;
  var d = raw
      .replaceAllMapped(RegExp('[٠-٩]'), (m) {
        return String.fromCharCode(m.group(0)!.codeUnitAt(0) - 0x0660 + 0x30);
      })
      .replaceAll(RegExp('[^0-9]'), '');
  if (d.startsWith('00')) {
    d = d.substring(2);
  } else if (d.startsWith('20')) {
  } else if (d.startsWith('0')) {
    d = '20${d.substring(1)}';
  } else if (d.length == 10 && d.startsWith('1')) {
    d = '20$d';
  }
  if (d.length < 10 || d.length > 15) return null;
  if (RegExp('^201[0125]').hasMatch(d) && d.length != 12) return null;
  return d;
}

/// `clean_phone`: `+` and the canonical digits; blank is none; a non-phone
/// is a 400.
String? _cleanPhone(MockRequest req, Object? raw) {
  final p = _blank(raw);
  if (p == null) return null;
  final c = _canonical(p);
  if (c == null) req.badRequest('phone number looks invalid');
  return '+$c';
}

/// `phone_taken`: someone else in the org signs in to the app with it.
bool _phoneTaken(MockDb db, String org, String phone, String? except) {
  final key = _canonical(phone);
  return db['employees'].rows.any(
    (e) =>
        e['org_id'] == org &&
        e['id'] != except &&
        e['app_access'] == true &&
        e['employment_status'] != 'terminated' &&
        e['phone'] is String &&
        _canonical(e['phone']! as String) == key,
  );
}

Never _phoneTakenRefusal(MockRequest req, String phone) => req.fail(
  MockResponse.error(
    409,
    'Someone here already signs in with $phone.',
    code: 'PHONE_TAKEN',
    vars: {'phone': phone},
  ),
);

/// Every branch exists in the org (`check_branches`, 404) and the caller
/// may [cap] at each (`require_at`).
void _checkBranches(MockRequest req, MockDb db, Iterable<String> ids) {
  for (final b in ids) {
    final row = db['branches'].find(b);
    if (row == null || row['org_id'] != req.orgId) {
      req.notFound('Branch not found');
    }
  }
}

void _requireAt(MockRequest req, String cap, Iterable<String> ids) {
  for (final b in ids) {
    req.requireCap(cap, branchId: b);
  }
}

String? _departmentName(MockRequest req, MockDb db, String? id) {
  if (id == null) return null;
  final d = db[TeamTables.departments].find(id);
  if (d == null || d['org_id'] != req.orgId) {
    req.notFound('Department not found');
  }
  return d['name'] as String?;
}

List<String> _dedup(Iterable<String> ids) {
  final seen = <String>{};
  return [
    for (final b in ids)
      if (seen.add(b)) b,
  ];
}

int _byName(MockRow a, MockRow b) =>
    '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase());

// ── handlers ──────────────────────────────────────────────────────────────

void registerEmployeesMocks(MockServer server, MockDb db) {
  server.on('GET', '/staff/employees', (req) {
    final branchId = req.q('branch_id');
    req.requireCap('hr.staff.read', branchId: branchId);
    final status = req.q('employment_status');
    if (status != null) _validateStatus(req, status);
    final kind = req.q('kind');
    if (kind != null && !const {'linked', 'app', 'manual'}.contains(kind)) {
      req.badRequest('kind is linked, app or manual');
    }
    final rows = db['employees'].query(
      filters: {
        'org_id': req.orgId,
        'employment_status': status,
        'department_id': req.q('department_id'),
      },
      where: (e) {
        final ids = _branchesOf(e);
        if (branchId != null && !ids.contains(branchId)) return false;
        if (kind != null && _kindOf(e) != kind) return false;
        final scoped = req.persona.branchIds;
        return scoped == null || ids.any(scoped.contains);
      },
      search: req.q('search'),
      searchFields: const ['name', 'employee_code', 'job_title'],
    )..sort(_byName);
    return MockResponse.ok([for (final e in rows) _asRead(req, e)]);
  });

  server.on('POST', '/staff/employees', (req) {
    req.requireCap('hr.staff.create');
    final b = req.json;
    final branches = _dedup([
      if (b['branch_id'] is String) b['branch_id']! as String,
      ...((b['branch_ids'] as List?)?.cast<String>() ?? const []),
    ]);
    if (branches.isEmpty) req.badRequest('Pick the branch they work at');
    _checkBranches(req, db, branches);
    _requireAt(req, 'hr.staff.create', branches);

    final userId = b['user_id'] as String?;
    MockRow? user;
    if (userId != null) {
      user = db['users'].find(userId);
      if (user == null ||
          user['org_id'] != req.orgId ||
          user['deleted_at'] != null ||
          user['role'] == 'super_admin') {
        req.notFound('User not found');
      }
      if (db['employees'].rows.any((e) => e['user_id'] == userId)) {
        req.fail(
          MockResponse.error(
            409,
            'That user is already an employee.',
            code: 'ALREADY_EMPLOYEE',
          ),
        );
      }
    }
    final name = _blank(b['name']) ?? user?['name'] as String?;
    if (name == null) req.badRequest('name is required');
    // A linked user's number is the default; a non-phone there is dropped.
    String? phone;
    if (_blank(b['phone']) != null) {
      phone = _cleanPhone(req, b['phone']);
    } else if (user != null && user['phone'] is String) {
      final c = _canonical(user['phone']! as String);
      phone = c == null ? null : '+$c';
    }
    final appAccess = b['app_access'] as bool? ?? phone != null;
    if (appAccess && phone == null) {
      req.badRequest('The staff app needs their WhatsApp number.');
    }
    if (appAccess &&
        phone != null &&
        _phoneTaken(db, req.orgId!, phone, null)) {
      _phoneTakenRefusal(req, phone);
    }
    final salary = b['base_salary_piastres'] as num?;
    if (salary != null && salary < 0) {
      req.badRequest('Salary cannot be negative');
    }
    // Without the pay right the figure is ignored: "not set", never 0 (D9).
    final pay = _everywhere(req, 'hr.payroll.edit') ? salary?.toInt() : null;
    final departmentId = b['department_id'] as String?;
    final departmentName = _departmentName(req, db, departmentId);
    final now = req.now.toIso8601String();
    final row = db['employees'].insert({
      'id': db.newId('employees'),
      'org_id': req.orgId,
      'user_id': userId,
      'name': name,
      'phone': phone,
      'app_access': appAccess,
      'role': user?['role'],
      'email': user?['email'],
      'department_id': departmentId,
      'department_name': departmentName,
      'employee_code': _blank(b['employee_code']),
      'job_title': _blank(b['job_title']),
      'hire_date': b['hire_date'] as String? ?? MockClock.cairoDate(req.now),
      'termination_date': null,
      'employment_status': 'active',
      'base_salary_piastres': pay,
      'salary_set': pay != null,
      'national_id': null,
      'photo_url': null,
      'emergency_contact_name': null,
      'emergency_contact_phone': null,
      'notes': null,
      'gender': _blank(b['gender']),
      'pay_method': 'cash',
      'pay_account': null,
      'on_payroll': true,
      'advance_cap_piastres': null,
      'advance_within_cap': true,
      'pref_time': null,
      'cant_work_days': <int>[],
      'branch_ids': branches,
      'device_model': null,
      'device_since': null,
      'device_last_seen': null,
      'created_at': now,
      'updated_at': now,
    });
    return MockResponse.json(201, _asRead(req, row));
  });
}
