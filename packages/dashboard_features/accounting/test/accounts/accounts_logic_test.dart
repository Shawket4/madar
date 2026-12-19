// The chart of accounts: grouping by type in code order, the delete and
// archive rules, and the form's checks.
import 'package:dashboard_accounting/src/accounts/accounts_logic.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _A = ({String code, String type});

void main() {
  test('groups by type in chart order, each by code', () {
    final rows = <_A>[
      (code: '5110', type: 'expense'),
      (code: '1120', type: 'asset'),
      (code: '2110', type: 'liability'),
      (code: '1110', type: 'asset'),
      (code: '4110', type: 'income'),
    ];
    final g = groupByType<_A>(
      rows,
      typeOf: (a) => a.type,
      codeOf: (a) => a.code,
    );
    expect(
      [for (final x in g) x.type],
      ['asset', 'liability', 'income', 'expense'],
    );
    expect([for (final a in g.first.items) a.code], ['1110', '1120']);
  });

  test('a type with no accounts is left out; an unknown one goes last', () {
    final g = groupByType<_A>(
      [(code: '9', type: 'mystery'), (code: '3110', type: 'equity')],
      typeOf: (a) => a.type,
      codeOf: (a) => a.code,
    );
    expect([for (final x in g) x.type], ['equity', 'mystery']);
  });

  test('every subtype belongs to exactly one type', () {
    final seen = <String>{};
    for (final e in subtypesByType.entries) {
      for (final s in e.value) {
        expect(seen.add(s), isTrue, reason: '$s listed twice');
        expect(typeOfSubtype(s), e.key);
      }
    }
    expect(seen.length, 22);
    expect(typeOfSubtype('nope'), isNull);
  });

  test('delete: used first, then mapped, else allowed', () {
    expect(deleteBlocker(used: true, mappedRoles: ['ap']), 'ACC_ACCOUNT_USED');
    expect(
      deleteBlocker(used: false, mappedRoles: ['ap']),
      'ACC_ACCOUNT_MAPPED',
    );
    expect(deleteBlocker(used: false, mappedRoles: []), isNull);
  });

  test('archive is refused while mapped', () {
    expect(archiveBlocker(mappedRoles: ['cogs']), 'ACC_ACCOUNT_MAPPED');
    expect(archiveBlocker(mappedRoles: []), isNull);
  });

  test('the form needs a code, both names and a known subtype', () {
    const ok = AccountForm(
      code: '6120',
      nameEn: 'Gas',
      nameAr: 'غاز',
      subtype: 'operating_expense',
    );
    expect(ok.valid, isTrue);
    expect(ok.copyWith(code: ' ').valid, isFalse);
    expect(ok.copyWith(nameAr: '').valid, isFalse);
    expect(ok.copyWith(subtype: 'bogus').valid, isFalse);
    expect(
      const AccountForm(code: '1', nameEn: 'a', nameAr: 'b').valid,
      isFalse,
    );
  });

  test('a negative signed balance is abnormal', () {
    expect(balanceIsAbnormal(-1), isTrue);
    expect(balanceIsAbnormal(0), isFalse);
  });
}
