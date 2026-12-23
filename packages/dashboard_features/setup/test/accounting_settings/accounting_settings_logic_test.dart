// Settings > Accounting: the mapping filters by `allowed`, a Save sends only
// what changed, the not-posted reasons come in words, and the Books card
// changes only what differs.
import 'package:dashboard_setup/src/accounting_settings/accounting_settings_logic.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Acc = ({String id, String subtype, bool active});
typedef _Row = ({String role, String ref, String? accountId});

const _words = <String, String>{
  'accounting.roles.till_cash': 'Cash in tills',
  'accounting.roles.tender': 'Payment method',
  'accounting.unposted.mappingMissing': 'No account is mapped for {{what}}.',
  'accounting.unposted.accountArchived': 'Archived: {{what}}.',
  'accounting.unposted.unknown': 'Could not be posted.',
  'errors.codes.ACC_RULE_FAILED': 'This document could not be posted.',
  'tills.payoutType.expense': 'Expense',
  'accounting.payMethods.instapay': 'InstaPay',
};

String _t(String key, {Map<String, Object?>? args}) {
  var s = _words[key] ?? key;
  args?.forEach((k, v) => s = s.replaceAll('{{$k}}', '$v'));
  return s;
}

bool _exists(String key) => _words.containsKey(key);

void main() {
  group('allowed accounts', () {
    const accounts = <_Acc>[
      (id: 'cash', subtype: 'cash', active: true),
      (id: 'bank', subtype: 'bank', active: true),
      (id: 'sales', subtype: 'sales', active: true),
      (id: 'old-cash', subtype: 'cash', active: false),
    ];

    List<String> pick(Iterable<String> allowed, {String? keep}) => [
      for (final a in allowedAccounts<_Acc>(
        accounts,
        allowed: allowed,
        subtypeOf: (a) => a.subtype,
        activeOf: (a) => a.active,
        idOf: (a) => a.id,
        keepId: keep,
      ))
        a.id,
    ];

    test('only active accounts of an allowed subtype', () {
      expect(pick(['cash', 'bank']), ['cash', 'bank']);
      expect(pick(['sales']), ['sales']);
      // None listed = any active one.
      expect(pick(const []), ['cash', 'bank', 'sales']);
    });

    test('the account already chosen stays, even archived', () {
      expect(pick(['cash'], keep: 'old-cash'), ['cash', 'old-cash']);
      expect(pick(['cash'], keep: 'sales'), ['cash', 'sales']);
    });
  });

  group('mapping rows', () {
    const rows = <_Row>[
      (role: 'tender', ref: 'card', accountId: null),
      (role: 'tender', ref: 'cash', accountId: 'a1'),
      (role: 'sales', ref: '', accountId: null),
      (role: 'ap', ref: '', accountId: 'a9'),
    ];

    test('grouped by role family in order, refs keep their order', () {
      final g = groupMappingRows<_Row>(rows, (r) => r.role);
      expect(
        [for (final x in g) x.family],
        ['salesTax', 'payments', 'suppliers'],
      );
      expect([for (final r in g[1].rows) r.ref], ['card', 'cash']);
    });

    test('an unknown role goes to other, last', () {
      final g = groupMappingRows<_Row>([
        (role: 'brand_new', ref: '', accountId: null),
        (role: 'ap', ref: '', accountId: null),
      ], (r) => r.role);
      expect([for (final x in g) x.family], ['suppliers', 'other']);
    });

    test('Save sends only changed rows, null where back to default', () {
      final changed = changedMappings<_Row>(
        rows,
        roleOf: (r) => r.role,
        refOf: (r) => r.ref,
        accountIdOf: (r) => r.accountId,
        edits: {
          mappingKey('tender', 'card'): 'a2',
          mappingKey('tender', 'cash'): '',
          mappingKey('sales', ''): '',
          mappingKey('ap', ''): 'a9',
        },
      );
      expect(changed, [
        (role: 'tender', ref: 'card', accountId: 'a2'),
        (role: 'tender', ref: 'cash', accountId: null),
      ]);
    });

    test('nothing edited, nothing sent', () {
      expect(
        changedMappings<_Row>(
          rows,
          roleOf: (r) => r.role,
          refOf: (r) => r.ref,
          accountIdOf: (r) => r.accountId,
          edits: const {},
        ),
        isEmpty,
      );
    });

    test('the select value is the edit, else the server, else default', () {
      expect(mappingValue('a1', null), 'a1');
      expect(mappingValue('a1', ''), '');
      expect(mappingValue(null, null), '');
    });
  });

  group('ref words', () {
    String ref(String role, String ref, String label) => refDisplay(
      role: role,
      ref: ref,
      refLabel: label,
      exists: _exists,
      t: _t,
    );

    test('the whole-org row says what it covers', () {
      expect(ref('sales', '', ''), 'accounting.mapping.refDefault');
      expect(ref('till_cash', '', ''), 'accounting.common.allBranches');
      expect(ref('expense', '', ''), 'accounting.mapping.noCategory');
    });
    test('payout types and pay methods use their own words', () {
      expect(ref('payout', 'expense', 'x'), 'Expense');
      expect(ref('pay_method', 'instapay', 'x'), 'InstaPay');
    });
    test('a branch or a method uses the label the server gave', () {
      expect(ref('till_cash', 'b1', 'Zamalek'), 'Zamalek');
      expect(ref('tender', 'card', ''), 'card');
    });
  });
}
