// Accounts and staff records as one row per person (the web's people.test.ts).
import 'package:dashboard_admin/src/people/people.dart';
import 'package:dashboard_admin/src/users/users_data.dart' show accountReach;
import 'package:dashboard_api/dashboard_api.dart';
import 'package:flutter_test/flutter_test.dart';

UserPublic _account([Map<String, Object?> o = const {}]) =>
    UserPublic.fromJson({
      'id': 'u1',
      'org_id': 'o1',
      'name': 'Karim',
      'role': 'teller',
      'is_active': true,
      'created_at': '2026-01-04T08:00:00Z',
      'updated_at': '2026-01-04T08:00:00Z',
      ...o,
    });

Employee _employee([Map<String, Object?> o = const {}]) => Employee.fromJson({
  'id': 'e1',
  'org_id': 'o1',
  'name': 'Hassan',
  'kind': 'manual',
  'app_access': false,
  'employment_status': 'active',
  'branch_ids': ['b1'],
  'cant_work_days': <int>[],
  'advance_within_cap': false,
  'on_payroll': true,
  'pay_method': 'cash',
  'salary_set': false,
  'created_at': '2026-01-04T08:00:00Z',
  'updated_at': '2026-01-04T08:00:00Z',
  ...o,
});

RoleView _role(
  String id,
  String name, {
  String kind = 'teller',
  bool system = true,
  int members = 0,
}) => RoleView.fromJson({
  'id': id,
  'key': id,
  'kind': kind,
  'name_en': name,
  'name_ar': name,
  'is_system': system,
  'editable': true,
  'members': members,
  'grants': <Object?>[],
});

void main() {
  group('one row per person', () {
    test('an account joined to its staff record; those with one of the two '
        'stay', () {
      final rows = joinPeople(
        [
          _account(),
          _account({'id': 'u2', 'name': 'Mona'}),
        ],
        [
          _employee({'user_id': 'u1'}),
          _employee({'id': 'e2'}),
        ],
      );
      expect(
        [for (final p in rows) (p.name, p.account != null, p.employee != null)],
        [('Hassan', false, true), ('Karim', true, true), ('Mona', true, false)],
      );
    });

    test('whose account may not be seen is still one row, and opens on either '
        "record's id", () {
      final hidden = joinPeople([], [
        _employee({'user_id': 'u9'}),
      ]);
      expect(hidden.single.id, 'e1');
      expect(findPerson(hidden, 'u9'), hidden.single);
      final both = joinPeople(
        [_account()],
        [
          _employee({'user_id': 'u1'}),
        ],
      );
      expect(findPerson(both, 'e1'), both.single);
      expect(findPerson(both, 'x'), isNull);
    });

    test("the staff record's number, when the account has none", () {
      final p = joinPeople(
        [
          _account({'phone': ''}),
        ],
        [
          _employee({'user_id': 'u1', 'phone': '2010'}),
        ],
      ).single;
      expect(p.phone, '2010');
    });
  });

  group('what they sign in to', () {
    List<SignIn> of({UserPublic? account, Employee? employee}) => signInsOf(
      Person(id: 'x', name: 'x', account: account, employee: employee),
    );

    test('only what the role guarantees, when the server does not say', () {
      expect(of(account: _account()), [SignIn.till]);
      expect(of(account: _account({'role': 'branch_manager'})), [
        SignIn.dashboard,
      ]);
      expect(of(account: _account({'role': 'production'})), [
        SignIn.production,
      ]);
      expect(of(account: _account({'role': 'kitchen'})), isEmpty);
    });

    test('exactly what is set, when it does', () {
      Map<String, Object?> owner(bool pin) => {
        'role': 'org_admin',
        'has_pin': pin,
        'has_password': true,
      };
      expect(of(account: _account(owner(true))), [
        SignIn.dashboard,
        SignIn.till,
      ]);
      expect(of(account: _account(owner(false))), [SignIn.dashboard]);
    });

    test('switched off opens nothing, nor the staff app for who left', () {
      expect(of(account: _account({'is_active': false})), isEmpty);
      expect(of(employee: _employee({'app_access': true})), [SignIn.staffApp]);
      expect(
        of(
          employee: _employee({
            'app_access': true,
            'employment_status': 'terminated',
          }),
        ),
        isEmpty,
      );
    });
  });

  test('an ended employment shows beside an account that still works', () {
    final p = Person(
      id: 'x',
      name: 'x',
      account: _account(),
      employee: _employee({'employment_status': 'terminated'}),
    );
    expect(statusesOf(p), [PersonStatus.active, PersonStatus.terminated]);
    expect(matchesStatus(p, PersonStatus.active), isFalse);
    expect(matchesStatus(p, PersonStatus.terminated), isTrue);
    expect(matchesStatus(p, null), isTrue);
  });

  group('roles', () {
    List<String> kinds(
      String viewer, {
      bool factory = false,
      bool waiters = true,
      Set<String> held = const {},
    }) => [
      for (final k in kindsOffered(
        viewer: viewer,
        factory: factory,
        waiters: waiters,
        held: held,
      ))
        k.value,
    ];

    test('the kitchen role is never offered to someone new, and kept', () {
      for (final v in ['super_admin', 'org_admin', 'branch_manager']) {
        expect(kinds(v), isNot(contains('kitchen')));
        expect(kinds(v, held: {'kitchen'}), contains('kitchen'));
      }
    });

    test('a waiter on a paid plan, production with a factory, till roles from '
        'a branch manager', () {
      expect(kinds('org_admin', waiters: false), [
        'org_admin',
        'branch_manager',
        'teller',
      ]);
      expect(kinds('org_admin', factory: true), contains('production'));
      expect(kinds('branch_manager'), ['teller', 'waiter']);
      expect(kinds('branch_manager', held: {'branch_manager'}), [
        'branch_manager',
        'teller',
        'waiter',
      ]);
    });

    final roles = [
      _role('r1', 'Cashier'),
      _role('r2', 'Shift lead', system: false, members: 2),
      _role('r3', 'Runner', kind: 'waiter', system: false),
    ];

    test("the business's own roles beside the built-in ones, by name", () {
      final list = roleChoicesOf(
        [UserRole.teller, UserRole.waiter],
        roles,
        nameOf: (r) => r.nameEn,
        kindName: (k) => 'built-in ${k.value}',
      );
      expect(
        [for (final c in list) (c.value, c.name, c.custom)],
        [
          ('r1', 'Cashier', false),
          ('r2', 'Shift lead', true),
          ('kind:waiter', 'built-in waiter', false),
          ('r3', 'Runner', true),
        ],
      );
    });

    test('asks only for accounts that might hold a made role', () {
      final people = [
        _account({'id': 'a'}),
        _account({'id': 'b', 'role': 'waiter'}),
        _account({'id': 'c', 'roles': <Object?>[]}),
      ];
      expect(rolesToAsk(people, roles), ['a']);
      expect(rolesToAsk(people, []), isEmpty);
    });

    test('the roles that fit what was ticked', () {
      final all = kindsOffered(
        viewer: 'org_admin',
        factory: true,
        waiters: true,
      );
      List<String> fit({required bool till, required bool dashboard}) => [
        for (final k in kindsFor(all, till: till, dashboard: dashboard))
          k.value,
      ];
      expect(fit(till: true, dashboard: false), ['teller', 'waiter']);
      expect(fit(till: false, dashboard: true), [
        'org_admin',
        'branch_manager',
        'production',
      ]);
      expect(fit(till: true, dashboard: true), [
        'org_admin',
        'branch_manager',
        'teller',
        'waiter',
      ]);
    });
  });

  test('whom an account may change: owners and Madar everyone up to '
      'themselves, a manager the till roles, nobody deletes themselves', () {
    ({bool edit, bool delete}) reach(String viewer, String target) =>
        accountReach(
          viewerId: 'me',
          viewerRole: viewer,
          target: _account({'id': 'them', 'role': target}),
        );
    const both = (edit: true, delete: true);
    const none = (edit: false, delete: false);
    for (final r in ['org_admin', 'branch_manager', 'teller', 'kitchen']) {
      expect(reach('super_admin', r), both, reason: r);
      expect(reach('org_admin', r), both, reason: r);
    }
    expect(reach('org_admin', 'super_admin'), none);
    for (final r in ['teller', 'waiter', 'kitchen']) {
      expect(reach('branch_manager', r), both, reason: r);
      expect(reach('teller', r), none, reason: r);
    }
    for (final r in ['org_admin', 'branch_manager', 'super_admin']) {
      expect(reach('branch_manager', r), none, reason: r);
    }
    expect(
      accountReach(viewerId: 'u1', viewerRole: 'org_admin', target: _account()),
      (edit: true, delete: false),
    );
    expect(
      accountReach(viewerId: null, viewerRole: null, target: _account()),
      none,
    );
  });

  test('a password is counted in characters', () {
    expect(passwordLongEnough('1234567'), isFalse);
    expect(passwordLongEnough('🔑🔑🔑🔑'), isFalse);
    expect(passwordLongEnough('12345678'), isTrue);
  });
}
