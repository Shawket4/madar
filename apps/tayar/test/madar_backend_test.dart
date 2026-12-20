import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/madar_backend.dart';
import 'package:tayar/data/models.dart';

class _Vault implements TokenVault {
  _Vault([this.token]);

  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String? token) async => this.token = token;
}

Map<String, dynamic> _order(
  String id,
  String status, {
  bool customer = true,
  bool place = false,
}) => {
  'id': id,
  'order_ref': 'D-$id',
  'status': status,
  'source': place ? 'online' : 'phone',
  'branch_id': 'b1',
  'area': 'Near',
  'customer': customer
      ? {
          'name': 'Mona',
          'phone': '201000000011',
          'address': '14 Nile St',
          'notes': null,
          'lat': place ? 30.05 : null,
          'lng': place ? 31.21 : null,
        }
      : null,
  'lines': [
    {'qty': 2, 'name': 'Latte'},
  ],
  'total': 12000,
  'fee': 2000,
  'payment_hint': 'cash',
  'pay': 1000,
  'distance_meters': null,
  'ready': true,
  'expires_at': '2026-12-20T10:02:00Z',
  'done_at': status == 'settled' || status == 'delivered'
      ? '2026-12-20T22:30:00Z'
      : null,
  'fail_reason': null,
};

Map<String, dynamic> _state(List<Map<String, dynamic>> orders) => {
  'name': 'Karim',
  'phone': '201000000000',
  'online': true,
  'server_time': '2026-12-20T10:00:00Z',
  'branches': [
    {
      'id': 'b1',
      'name': 'Zamalek',
      'org_id': 'o1',
      'org_name': 'Nile',
      'address': null,
      'phone': null,
      'lat': null,
      'lng': null,
      'utc_offset_minutes': 120,
    },
  ],
  'orders': orders,
  'shows_history': true,
};

Reply _ok(Object body) => (status: 200, body: jsonEncode(body));
Reply _no(int status, String code) =>
    (status: status, body: jsonEncode({'error': 'x', 'code': code}));

void main() {
  final calls = <String>[];
  late FutureOr<Reply> Function(String path, String? token) answer;
  late _Vault vault;
  late MadarRiderBackend b;

  void open([String? token]) {
    calls.clear();
    vault = _Vault(token);
    b = MadarRiderBackend(
      send: (method, path, {token, body}) async {
        calls.add(path);
        return answer(path, token);
      },
      vault: vault,
      installId: 'i',
    );
    addTearDown(b.dispose);
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('a phone order has an address and a number, and no place', () {
    final s = readState(_state([_order('1', 'accepted')]));
    final o = s.snapshot.orders.single;
    expect(o.source, OrderSource.phone);
    expect(o.drop.at, isNull);
    expect(o.heading, isNull);
    expect(o.drop.phone, '201000000011');
    expect(o.drop.address!.en, '14 Nile St');
    expect(o.subtotal, 10000);
    expect(o.pay, 1000);
  });

  test('an offer hides the customer; an online ride heads for the point', () {
    final s = readState(
      _state([
        _order('1', 'offered', customer: false),
        _order('2', 'picked_up', place: true),
        _order('3', 'some_new_step'),
      ]),
    ).snapshot;
    expect(s.orders, hasLength(2));
    expect(s.offers.single.drop.customer, isNull);
    expect(s.order('2')!.heading, (lat: 30.05, lng: 31.21));
  });

  test('cash is carried until the till takes it; days are the branch\'s', () {
    final s = readState(
      _state([_order('1', 'delivered'), _order('2', 'settled')]),
    ).snapshot;
    expect(s.cashHeld, 12000);
    // 22:30 in London is half past midnight in Cairo.
    expect(s.order('1')!.doneAt!.day, 21);
  });

  test('signs in, keeps the long token, and shows the orders', () async {
    open();
    answer = (path, token) => switch (path) {
      '/rider/code' => _ok({'sent': true}),
      '/rider/sign-in' => _ok({
        'token': 't1',
        'device_token': 'd1',
        'expires_in': 3600,
      }),
      _ => _ok(_state([_order('1', 'accepted')])),
    };
    await expectLater(b.requestCode('123'), throwsA(RiderError.badPhone));
    expect(calls, isEmpty);
    await b.requestCode('٠١٠ ٠٠٠٠ ٠٠٠٠');
    await b.signIn('01000000000', '123456');
    expect(vault.token, 'd1');
    expect(b.snapshot.me!.name.en, 'Karim');
    expect(b.snapshot.active, hasLength(1));
  });

  test('a token that ran out is renewed once, unseen', () async {
    open('d1');
    var good = 't1';
    answer = (path, token) {
      if (path == '/rider/refresh') return _ok({'token': good});
      return token == good ? _ok(_state([])) : _no(401, 'TOKEN_EXPIRED');
    };
    await b.start();
    await settle();
    expect(b.snapshot.me!.name.en, 'Karim');
    good = 't2';
    calls.clear();
    await b.accept('1');
    expect(calls, [
      '/rider/assignments/1/accept',
      '/rider/refresh',
      '/rider/assignments/1/accept',
    ]);
  });

  test('signed in on another phone: this one goes back to sign-in', () async {
    open('d1');
    answer = (path, _) => _no(401, 'RIDER_SIGNED_OUT');
    await b.start();
    expect(b.snapshot.me, isNotNull);
    await settle();
    expect(b.snapshot.me, isNull);
    expect(vault.token, isNull);
  });

  test('no connection keeps the orders on screen and says so', () async {
    open('d1');
    var up = true;
    answer = (path, _) {
      if (!up) throw const SocketException('down');
      return path == '/rider/refresh'
          ? _ok({'token': 't'})
          : _ok(_state([_order('1', 'accepted')]));
    };
    await b.start();
    await settle();
    up = false;
    await expectLater(b.pickUp('1'), throwsA(RiderError.noConnection));
    expect(b.snapshot.active, hasLength(1));
    expect(b.snapshot.connected, isFalse);
    up = true;
    await b.pickUp('1');
    expect(b.snapshot.connected, isTrue);
  });

  test('a Wi-Fi sign-in page is no connection, and it asks again', () async {
    open('d1');
    answer = (path, _) => (status: 200, body: '<html>Welcome</html>');
    await b.start();
    await settle();
    expect(b.snapshot.connected, isFalse);
    answer = (path, _) =>
        path == '/rider/refresh' ? _ok({'token': 't'}) : _ok(_state([]));
    b.inFront(yes: true);
    await settle();
    expect(b.snapshot.connected, isTrue);
  });

  test('an older answer never replaces a newer one', () async {
    open('d1');
    final slow = Completer<Reply>();
    var polls = 0;
    answer = (path, _) => switch (path) {
      '/rider/refresh' => _ok({'token': 't'}),
      '/rider/state' when polls++ > 0 => slow.future,
      '/rider/state' => _ok(_state([_order('1', 'accepted')])),
      _ => _ok(_state([_order('1', 'picked_up')])),
    };
    await b.start();
    await settle();
    b.inFront(yes: true);
    await settle();
    await b.pickUp('1');
    slow.complete(_ok(_state([_order('1', 'accepted')])));
    await settle();
    expect(b.snapshot.order('1')!.stage, RideStage.pickedUp);
  });

  test('an offer that is gone says so, and is looked at again', () async {
    open('d1');
    answer = (path, _) => switch (path) {
      '/rider/refresh' => _ok({'token': 't'}),
      '/rider/state' => _ok(_state([])),
      _ => _no(409, 'RIDER_OFFER_GONE'),
    };
    await b.start();
    await settle();
    calls.clear();
    await expectLater(b.accept('1'), throwsA(RiderError.offerGone));
    await settle();
    expect(calls.last, '/rider/state');
  });

  test('the road comes from Madar; a refusal is no road', () async {
    open('d1');
    var status = 200;
    answer = (path, _) => path == '/rider/refresh'
        ? _ok({'token': 't'})
        : status == 200
        ? _ok({'line': '_p~iF~ps|U_ulLnnqC', 'meters': 10, 'seconds': 90})
        : _no(404, 'RIDER_NO_LOCATION');
    const here = LatLng(30, 31);
    await b.start();
    await settle();
    expect((await b.road('1', here, here))!.time.inSeconds, 90);
    status = 404;
    expect(await b.road('1', here, here), isNull);
  });
}
