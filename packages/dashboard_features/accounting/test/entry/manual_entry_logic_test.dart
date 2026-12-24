// The manual entry form: one side per line, live totals, the balance check,
// and when Save draft and Post are on.
import 'package:dashboard_accounting/src/entry/manual_entry_logic.dart';
import 'package:flutter_test/flutter_test.dart';

EntryLine line(int k, {String? acc = 'a', int? dr, int? cr}) =>
    EntryLine(key: k, accountId: acc, debit: dr, credit: cr);

void main() {
  test('typing a debit clears the credit, and the other way round', () {
    var l = line(0, cr: 500);
    l = setDebit(l, 700);
    expect(l.debit, 700);
    expect(l.credit, isNull);
    l = setCredit(l, 300);
    expect(l.credit, 300);
    expect(l.debit, isNull);
  });

  test('emptying a field leaves the other side alone', () {
    var l = line(0, dr: 100);
    l = setCredit(l, null);
    expect(l.debit, 100);
    l = setDebit(l, null);
    expect(l.debit, isNull);
    expect(setDebit(line(0, cr: 5), 0).credit, 5);
  });

  test('totals and the difference', () {
    final ls = [line(0, dr: 1000), line(1, cr: 400), line(2, cr: 350)];
    expect(totalDebit(ls), 1000);
    expect(totalCredit(ls), 750);
    expect(imbalance(ls), 250);
  });

  test('balanced needs two complete lines, equal sides and an amount', () {
    expect(isBalanced([line(0, dr: 500), line(1, cr: 500)]), isTrue);
    expect(isBalanced([line(0, dr: 500), line(1, cr: 400)]), isFalse);
    expect(isBalanced([line(0, dr: 500)]), isFalse);
    expect(
      isBalanced([line(0, dr: 500), line(1, acc: null, cr: 500)]),
      isFalse,
    );
  });

  test('blank lines are dropped, a half-typed line blocks', () {
    final blank = const EntryLine(key: 9);
    expect(blank.isBlank, isTrue);
    final ls = [line(0, dr: 500), line(1, cr: 500), blank];
    expect(sendable(ls).length, 2);
    expect(isBalanced(ls), isTrue);
    expect(linesReady([...ls, line(3)]), isFalse);
  });

  test('a line with both sides is not complete', () {
    expect(line(0, dr: 5, cr: 5).isComplete, isFalse);
    expect(line(0).isComplete, isFalse);
    expect(line(0, dr: 5).isComplete, isTrue);
  });

  test('Post is off without the post capability, even when balanced', () {
    final ls = [line(0, dr: 500), line(1, cr: 500)];
    expect(canPost(lines: ls, hasDate: true, hasPostCap: false), isFalse);
    expect(canPost(lines: ls, hasDate: true, hasPostCap: true), isTrue);
  });

  test('Post is off when out of balance, without a date, or while busy', () {
    final bad = [line(0, dr: 500), line(1, cr: 100)];
    expect(canPost(lines: bad, hasDate: true, hasPostCap: true), isFalse);
    final ok = [line(0, dr: 500), line(1, cr: 500)];
    expect(canPost(lines: ok, hasDate: false, hasPostCap: true), isFalse);
    expect(
      canPost(lines: ok, hasDate: true, hasPostCap: true, busy: true),
      isFalse,
    );
  });

  test('a draft need not balance but must have complete lines', () {
    final unbalanced = [line(0, dr: 500), line(1, cr: 100)];
    expect(canSaveDraft(lines: unbalanced, hasDate: true), isTrue);
    expect(canSaveDraft(lines: [line(0)], hasDate: true), isFalse);
    expect(canSaveDraft(lines: const [], hasDate: true), isFalse);
    expect(canSaveDraft(lines: unbalanced, hasDate: false), isFalse);
  });

  test('Fill empties the closing line when the others balance without it, and '
      'leaves one line on the account', () {
    const cash = EntryLine(key: 1, accountId: 'cash', debit: 1000);
    EntryLine loan(int v) => EntryLine(key: 2, accountId: 'loan', credit: v);
    const equity = [
      EntryLine(key: 3, accountId: 'equity', credit: 1000),
      EntryLine(key: 4, accountId: 'equity', credit: 50),
    ];
    final none = fillBalancingLine([cash, loan(1000), ...equity], 'equity', 9);
    expect([for (final l in none) l.isBlank], [false, false, true, true]);
    expect(isBalanced(none), isTrue);
    final some = fillBalancingLine([cash, loan(400), ...equity], 'equity', 9);
    expect(some[2].credit, 600);
    expect(some[3].isBlank, isTrue);
    final balanced = [cash, loan(1000)];
    expect(fillBalancingLine(balanced, 'equity', 9), balanced);
  });
}
