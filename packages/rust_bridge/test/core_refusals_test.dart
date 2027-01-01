// What the core refuses is raised in English, for its log, with money in
// piastres. A cashier reads the shop's words and EGP, in the app's language.

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  _Bridge({this.arabic = false});

  final bool arabic;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    return switch (invocation.memberName) {
      #tr => '${a[#key]} {amount} {legs} {total} {name} {left} {hours}',
      #locale => arabic ? 'ar' : 'en',
      #formatMoney => 'EGP ${((a[#minor] as int) / 100).toStringAsFixed(2)}',
      _ => null,
    };
  }
}

String _said(MadarError e, {bool arabic = false}) =>
    _Bridge(arabic: arabic).humanMessage(e);

String _refused(String detail, {String field = 'x', bool arabic = false}) =>
    _said(
      MadarError.validation(field: field, detail: detail),
      arabic: arabic,
    );

void main() {
  test('an amount too large is said in EGP, not in piastres', () {
    final said = _refused('3000000000 is too large to record');
    expect(said, startsWith('err.amount_too_large EGP 30000000.00'));
    expect(said, isNot(contains('3000000000')));
  });

  test('a split that does not add up says both sums in EGP', () {
    final said = _refused(
      'split payments (9000) must sum to the total (9500)',
      field: 'splits',
    );
    expect(said, startsWith('err.split_sum {amount} EGP 90.00 EGP 95.00'));
  });

  test('a name inside a refusal is kept', () {
    expect(_refused('table is taken by Mona'), contains(' Mona '));
    expect(
      _refused('held order is already resumed'),
      startsWith('err.parked_done'),
    );
  });

  test('words the core already chose are shown as they are', () {
    const en = 'This sale changed on the server.';
    const ar = 'البيعة دي اتغيرت.';
    expect(_refused(en, field: 'order_id'), en);
    expect(_refused(ar, field: 'order_id', arabic: true), ar);
  });

  // This said the English never reaches an Arabic till. That left "something
  // went wrong" and no reason at all, which is a dead end for the cashier and
  // for whoever they call: the Arabic comes first, the English under it.
  test('English the app has no words for is under the Arabic line', () {
    for (final (e, said) in const [
      (
        MadarError.validation(field: 'x', detail: 'brand new refusal'),
        'x brand new refusal',
      ),
      (
        MadarError.server(status: 409, code: 'NEW', detail: 'Conflict: new'),
        'new',
      ),
      (
        MadarError.unauthenticated(detail: 'brand new refusal'),
        'brand new refusal',
      ),
    ]) {
      expect(_said(e, arabic: true), startsWith('err.generic'));
      expect(_said(e, arabic: true), endsWith('\n\u2066$said\u2069'));
      expect(_said(e, arabic: false), isNot(contains('err.generic')));
    }
  });

  test('a fault inside the core is not read out', () {
    for (final arabic in [false, true]) {
      expect(
        _said(
          const MadarError.internal(detail: 'db: no such table'),
          arabic: arabic,
        ),
        startsWith('err.generic'),
      );
    }
  });
}
