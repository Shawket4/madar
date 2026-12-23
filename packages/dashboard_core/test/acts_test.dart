// The special acts (the rule book, madar-shared's `madar-policy`): who may do
// one is what `/authz/me` says, and an older server's own check without it.
import 'dart:io';

import 'package:dashboard_api/dashboard_api.dart' show MyAuthz;
import 'package:dashboard_api/mock.dart' show ownerActs;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

Authz _authz({List<String>? acts, bool owner = false}) => Authz.from(
  MyAuthz(
    userId: 'u',
    epoch: 1,
    specVersion: 2,
    owner: owner,
    platform: false,
    roleKinds: const ['branch_manager'],
    capabilities: const [],
    askManager: const [],
    limits: const {},
    acts: acts,
  ),
);

void main() {
  test('the server\'s list decides, whatever the older check says', () {
    final a = _authz(acts: const ['hr.holidays.decide']);
    expect(a.may(Act.hrHolidaysDecide, olderServer: false), isTrue);
    expect(a.may(Act.stockRulesEdit, olderServer: true), isFalse);
    expect(
      _authz(
        acts: const [],
        owner: true,
      ).may(Act.stockRulesEdit, olderServer: true),
      isFalse,
    );
  });

  test('an older server sends no list: its own check answers', () {
    expect(_authz().may(Act.stockRulesEdit, olderServer: true), isTrue);
    expect(_authz().may(Act.stockRulesEdit, olderServer: false), isFalse);
  });

  test('Madar may do every act', () {
    for (final act in Act.values) {
      expect(
        Authz.platformAdmin().may(act, olderServer: false),
        isTrue,
        reason: act.key,
      );
    }
  });

  test('the mock owner holds exactly the owner\'s acts', () {
    expect(ownerActs, [
      for (final a in Act.values)
        if (a.ownerOnly) a.key,
    ]);
  });

  test('acts.dart is authz-gen\'s file (copy it from app_core)', () {
    expect(
      File('lib/src/generated/acts.dart').readAsStringSync(),
      File('../app_core/lib/src/generated/acts.dart').readAsStringSync(),
    );
  });
}
