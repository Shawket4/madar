// Who sold an order (teller pick): one rule for every screen that names an
// order's teller.
import 'package:dashboard_api/dashboard_api.dart' show ServeShare, ServedBy;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nobody picked: the signed-in person, and no "Signed in"', () {
    final s = orderSeller(tellerId: 't1', tellerName: 'Ali Hassan');
    expect(s.teller, 'Ali Hassan');
    expect(s.signedIn, isNull);
  });

  test('someone else picked: their name; "Signed in" is the signed-in '
      'person', () {
    final s = orderSeller(
      tellerId: 't1',
      tellerName: 'Ali Hassan',
      soldBy: 'm1',
      soldByName: 'Mona Adel',
    );
    expect(s.teller, 'Mona Adel');
    expect(s.signedIn, 'Ali Hassan');
  });

  test('the signed-in person picked themself: no "Signed in"', () {
    final s = orderSeller(
      tellerId: 't1',
      tellerName: 'Ali Hassan',
      soldBy: 't1',
      soldByName: 'Ali Hassan',
    );
    expect(s.teller, 'Ali Hassan');
    expect(s.signedIn, isNull);
  });

  // A sale split across the people who served it (`serve_shares`): the API
  // lists them largest share first, the lead person at the head.
  group('a sale split across the people who served it', () {
    ServeShare share(String person, String? name, {int tip = 0}) => ServeShare(
      person: person,
      name: name,
      units: 2,
      subtotal: 9000,
      discount: 0,
      tax: 0,
      serviceCharge: 0,
      deliveryFee: 0,
      total: 9000,
      tip: tip,
      refunded: 0,
    );

    test('names everyone, in the order the API lists them', () {
      final s = orderSeller(
        tellerId: 't1',
        tellerName: 'Ali Hassan',
        soldBy: 'm1',
        soldByName: 'Mona Adel',
        serveShares: [share('m1', 'Mona Adel'), share('k1', 'Karim Saleh')],
      );
      expect(s.teller, 'Mona Adel, Karim Saleh');
      expect(s.signedIn, 'Ali Hassan');
    });

    test('names written in Arabic are joined the Arabic way', () {
      final s = orderSeller(
        tellerId: 't1',
        tellerName: 'علي',
        soldBy: 'm1',
        soldByName: 'منى',
        serveShares: [share('m1', 'منى'), share('k1', 'كريم')],
      );
      expect(s.teller, 'منى، كريم');
    });

    test('the signed-in person is not named apart when they are one of '
        'the people', () {
      final s = orderSeller(
        tellerId: 't1',
        tellerName: 'Ali Hassan',
        soldBy: 'm1',
        soldByName: 'Mona Adel',
        serveShares: [share('m1', 'Mona Adel'), share('t1', 'Ali Hassan')],
      );
      expect(s.teller, 'Mona Adel, Ali Hassan');
      expect(s.signedIn, isNull);
    });

    test('no shares, an empty list or a single share is one person\'s '
        'sale', () {
      for (final shares in <List<ServeShare>?>[
        null,
        const [],
        [share('m1', 'Mona Adel')],
      ]) {
        final s = orderSeller(
          tellerId: 't1',
          tellerName: 'Ali Hassan',
          soldBy: 'm1',
          soldByName: 'Mona Adel',
          serveShares: shares,
        );
        expect(s.teller, 'Mona Adel');
        expect(orderServers(shares), isEmpty);
      }
    });

    test('a line says who served it: one name, or names with units when '
        'divided', () {
      expect(
        servedByText(const [ServedBy(person: 'm1', name: 'Mona', units: 3)]),
        'Mona',
      );
      expect(
        servedByText(const [
          ServedBy(person: 'm1', name: 'Mona', units: 2),
          ServedBy(person: 'k1', name: 'Karim', units: 1),
        ]),
        'Mona 2 · Karim 1',
      );
      expect(servedByText(null), isNull);
      expect(servedByText(const []), isNull);
    });

    test('the tip by person leaves out anyone who took none', () {
      expect(
        tipShares([share('m1', 'Mona', tip: 300), share('k1', 'Karim')]),
        [(person: 'm1', name: 'Mona', tip: 300)],
      );
      expect(tipShares(null), isEmpty);
    });
  });
}
