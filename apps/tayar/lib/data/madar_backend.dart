import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/way.dart';

typedef Reply = ({int status, String body});

/// One call to the server. Throws when it cannot be reached; tests give their
/// own.
typedef Send =
    Future<Reply> Function(
      String method,
      String path, {
      String? token,
      Object? body,
    });

/// The long token that keeps this phone signed in, in the phone's own vault.
abstract interface class TokenVault {
  Future<String?> read();
  Future<void> write(String? token);
}

/// Madar's own server (`/rider/*`). One answer draws the whole app and every
/// act answers with it, so the phone never guesses what happened. It asks
/// again every few seconds while the app is in front.
class MadarRiderBackend implements RiderBackend {
  MadarRiderBackend({
    required this.send,
    required this.vault,
    required this.installId,
  });

  final Send send;
  final TokenVault vault;

  /// Made once by this install of the app.
  final String installId;

  /// On shift, or with an order in hand.
  static const busyEvery = Duration(seconds: 5);
  static const idleEvery = Duration(seconds: 30);

  @override
  Duration get offerLasts => const Duration(minutes: 2);

  final _changes = StreamController<RiderSnapshot>.broadcast();
  RiderSnapshot _now = const RiderSnapshot();
  String? _token;
  String? _deviceToken;
  Future<void>? _refreshing;
  Timer? _next;

  /// Questions are numbered as they are asked: an answer older than the one
  /// on screen is dropped. While a tap is on its way nothing else is asked.
  var _asked = 0;
  var _shown = 0;
  var _acting = 0;
  var _inFront = true;

  /// The server's clock, carried on by a watch the phone's own clock cannot
  /// move.
  DateTime _serverTime = DateTime.now().toUtc();
  final _since = Stopwatch()..start();
  Duration _offset = Duration.zero;

  @override
  RiderSnapshot get snapshot => _now;

  @override
  Stream<RiderSnapshot> get changes => _changes.stream;

  @override
  DateTime now() => _serverTime.add(_since.elapsed).add(_offset);

  /// Signed in from before? The app opens at once; the orders follow.
  Future<void> start() async {
    _deviceToken = await vault.read();
    if (_deviceToken == null) return;
    _enter();
    unawaited(_poll());
  }

  /// Signed in, with nothing known yet.
  void _enter() => _emit(
    const RiderSnapshot(
      me: Rider(name: Words2('', ''), phone: '', branches: []),
    ),
  );

  /// The app came to the front, or left it.
  void inFront({required bool yes}) {
    _inFront = yes;
    _next?.cancel();
    if (yes) unawaited(_poll());
  }

  void _emit(RiderSnapshot next) {
    _now = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  void _schedule() {
    _next?.cancel();
    if (!_inFront || _deviceToken == null || _changes.isClosed) return;
    final busy = _now.online || _now.active.isNotEmpty || !_now.connected;
    _next = Timer(busy ? busyEvery : idleEvery, () => unawaited(_poll()));
  }

  Future<void> _poll() async {
    if (_deviceToken == null || _changes.isClosed) return;
    if (_acting == 0) {
      try {
        await _ask('GET', '/rider/state');
      } on RiderError {
        // Shown as not connected, or signed out; asked again either way.
      }
    }
    _schedule();
  }

  // ── Sign-in ────────────────────────────────────────────────

  @override
  Future<void> requestCode(String phone) async {
    final number = _digits(phone);
    if (!RegExp(r'^01\d{9}$').hasMatch(number)) throw RiderError.badPhone;
    await _plain('/rider/code', {'phone': number});
  }

  @override
  Future<void> signIn(String phone, String code) async {
    final digits = _digits(code);
    if (!RegExp(r'^\d{6}$').hasMatch(digits)) throw RiderError.badCode;
    final session = await _plain('/rider/sign-in', {
      'phone': _digits(phone),
      'code': digits,
      'install_id': installId,
    });
    _token = session['token'] as String;
    final device = session['device_token'] as String;
    await vault.write(device);
    _deviceToken = device;
    _enter();
    await _poll();
  }

  @override
  Future<void> signOut() async {
    // The server has to know, or it keeps offering orders to this phone.
    await _call('POST', '/rider/sign-out');
    await _forget();
  }

  Future<void> _forget() async {
    _next?.cancel();
    _token = null;
    _deviceToken = null;
    _shown = ++_asked;
    await vault.write(null);
    _emit(const RiderSnapshot());
  }

  // ── The ride ───────────────────────────────────────────────

  @override
  Future<void> setOnline({required bool online}) =>
      _act('PUT', '/rider/online', {'online': online});

  @override
  Future<void> accept(String orderId) => _ride(orderId, 'accept');

  @override
  Future<void> decline(String orderId) => _ride(orderId, 'decline');

  /// The same answer as a decline: the shop picks another rider.
  @override
  Future<void> giveBack(String orderId) => _ride(orderId, 'decline');

  @override
  Future<void> pickUp(String orderId) => _ride(orderId, 'pickup');

  @override
  Future<void> deliver(String orderId) => _ride(orderId, 'deliver');

  @override
  Future<void> fail(String orderId, FailReason reason) =>
      _ride(orderId, 'fail', {
        'reason': switch (reason) {
          FailReason.noAnswer => 'no_answer',
          FailReason.wrongAddress => 'wrong_address',
          FailReason.refused => 'refused',
          FailReason.other => 'other',
        },
      });

  @override
  Future<void> returned(String orderId) => _ride(orderId, 'return');

  Future<void> _ride(String id, String act, [Object? body]) =>
      _act('POST', '/rider/assignments/$id/$act', body);

  /// The road to the ride's next stop. Null for any refusal.
  Future<Road?> road(String ride, LatLng from, LatLng _) async {
    try {
      final r = await _call('POST', '/rider/assignments/$ride/road', {
        'lat': from.latitude,
        'lng': from.longitude,
      });
      return roadOf(r['line'] as String, (r['seconds'] as num).round());
    } on RiderError {
      return null;
    }
  }

  // ── Asking ─────────────────────────────────────────────────

  Future<void> _act(String method, String path, [Object? body]) async {
    _acting++;
    try {
      await _ask(method, path, body);
    } on RiderError catch (e) {
      // What is on screen was out of date: show what is true now.
      if (e == RiderError.offerGone || e == RiderError.wrongStep) {
        unawaited(Future.microtask(_poll));
      }
      rethrow;
    } finally {
      _acting--;
      _schedule();
    }
  }

  /// A call answered with the whole state, which goes on screen.
  Future<void> _ask(String method, String path, [Object? body]) async {
    final number = ++_asked;
    try {
      final state = await _call(method, path, body);
      if (number < _shown || _deviceToken == null) return;
      _shown = number;
      _draw(state);
      // Not our server's answer (a Wi-Fi sign-in page, a broken proxy).
      // ignore: avoid_catching_errors
    } on TypeError {
      throw RiderError.noConnection;
    } on RiderError catch (e) {
      if (e == RiderError.noConnection && _now.connected && _now.me != null) {
        _emit(_now.copyWith(connected: false));
      }
      rethrow;
    }
  }

  void _draw(Map<String, dynamic> state) {
    _serverTime = DateTime.parse(state['server_time'] as String).toUtc();
    _since.reset();
    final next = readState(state);
    _offset = next.offset;
    _emit(next.snapshot);
  }

  /// A call as this rider. A token that ran out is renewed once.
  Future<Map<String, dynamic>> _call(
    String method,
    String path, [
    Object? body,
  ]) async {
    if (_token == null) await _refresh();
    var used = _token;
    var reply = await _try(method, path, token: used, body: body);
    if (reply.status == 401 && _code(reply) != 'RIDER_SIGNED_OUT') {
      // Another call may have renewed it meanwhile.
      if (_token == used) await _refresh();
      used = _token;
      reply = await _try(method, path, token: used, body: body);
    }
    return _read(reply);
  }

  Future<void> _refresh() => _refreshing ??= () async {
    try {
      final device = _deviceToken;
      if (device == null) throw RiderError.signedOut;
      final reply = await _try(
        'POST',
        '/rider/refresh',
        body: {'device_token': device},
      );
      _token = (await _read(reply))['token'] as String;
    } finally {
      _refreshing = null;
    }
  }();

  Future<Map<String, dynamic>> _plain(String path, Object body) async =>
      _read(await _try('POST', path, body: body));

  Future<Reply> _try(
    String method,
    String path, {
    String? token,
    Object? body,
  }) async {
    try {
      return await send(method, path, token: token, body: body);
    } on Exception catch (e) {
      debugPrint('rider: $path not reached (${e.runtimeType})');
      throw RiderError.noConnection;
    }
  }

  Future<Map<String, dynamic>> _read(Reply reply) async {
    if (reply.status == 204) return const {};
    if (reply.status == 200) {
      try {
        if (jsonDecode(reply.body) case final Map<String, dynamic> body) {
          return body;
        }
      } on FormatException {
        // As below.
      }
      // A Wi-Fi sign-in page, not our server.
      throw RiderError.noConnection;
    }
    final error = switch (_code(reply)) {
      'RIDER_NOT_REGISTERED' => RiderError.notRegistered,
      'OTP_RECENTLY_SENT' => RiderError.codeWait,
      'OTP_NONE_ACTIVE' => RiderError.codeExpired,
      'OTP_WRONG' => RiderError.badCode,
      'RIDER_OFFER_GONE' => RiderError.offerGone,
      'RIDER_WRONG_STEP' => RiderError.wrongStep,
      'RIDER_SIGNED_OUT' => RiderError.signedOut,
      _ => switch (reply.status) {
        401 => RiderError.signedOut,
        404 || 409 => RiderError.wrongStep,
        _ => RiderError.noConnection,
      },
    };
    if (error == RiderError.signedOut && _deviceToken != null) await _forget();
    throw error;
  }

  static String? _code(Reply reply) {
    try {
      return (jsonDecode(reply.body) as Map<String, dynamic>)['code']
          as String?;
    } on Object {
      return null;
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    unawaited(_changes.close());
  }
}

/// Arabic and Persian digits as Western ones; spaces and dashes gone.
String _digits(String typed) => typed
    .replaceAllMapped(RegExp('[٠-٩۰-۹]'), (m) => '${m[0]!.codeUnitAt(0) & 0xF}')
    .replaceAll(RegExp(r'\D'), '');

/// The server's `RiderState` as the screens draw it. Times are on the first
/// branch's clock, like [RiderBackend.now].
({RiderSnapshot snapshot, Duration offset}) readState(Map<String, dynamic> s) {
  Words2 same(String text) => Words2(text, text);
  Words2? said(Object? text) =>
      text is String && text.isNotEmpty ? same(text) : null;
  Place? place(Map<String, dynamic> j) => switch ((j['lat'], j['lng'])) {
    (final num lat, final num lng) => (
      lat: lat.toDouble(),
      lng: lng.toDouble(),
    ),
    _ => null,
  };
  List<Map<String, dynamic>> all(Object? list) =>
      (list! as List).cast<Map<String, dynamic>>();

  final rows = all(s['branches']);
  final offset = Duration(
    minutes: rows.isEmpty
        ? 0
        : (rows.first['utc_offset_minutes'] as num).toInt(),
  );
  DateTime? at(Object? text) =>
      text is String ? DateTime.parse(text).toUtc().add(offset) : null;

  final branches = [
    for (final b in rows)
      Branch(
        id: b['id'] as String,
        org: Org(b['org_id'] as String, same(b['org_name'] as String)),
        name: same(b['name'] as String),
        address: said(b['address']),
        phone: b['phone'] as String?,
        at: place(b),
      ),
  ];
  RiderOrder? order(Map<String, dynamic> o) {
    final status = o['status'] as String;
    final stage = switch (status) {
      'offered' => RideStage.offered,
      'accepted' => RideStage.accepted,
      'picked_up' => RideStage.pickedUp,
      'delivered' || 'settled' => RideStage.delivered,
      'returning' => RideStage.returning,
      'returned' => RideStage.returned,
      // A step this version does not know is not drawn.
      _ => null,
    };
    final branch = branches.where((b) => b.id == o['branch_id']).firstOrNull;
    if (stage == null || branch == null) return null;
    final customer = o['customer'] as Map<String, dynamic>?;
    final fee = (o['fee'] as num).toInt();
    return RiderOrder(
      id: o['id'] as String,
      ref: o['order_ref'] as String,
      source: o['source'] == 'phone' ? OrderSource.phone : OrderSource.online,
      branch: branch,
      drop: DropOff(
        customer: said(customer?['name']),
        phone: customer?['phone'] as String?,
        area: said(o['area']),
        address: said(customer?['address']),
        notes: said(customer?['notes']),
        at: customer == null ? null : place(customer),
      ),
      lines: [
        for (final l in all(o['lines']))
          OrderLine((l['qty'] as num).toInt(), same(l['name'] as String)),
      ],
      subtotal: (o['total'] as num).toInt() - fee,
      fee: fee,
      payment: o['payment_hint'] == 'card' ? Payment.card : Payment.cash,
      distanceMeters: (o['distance_meters'] as num?)?.toInt(),
      pay: (o['pay'] as num?)?.toInt(),
      stage: stage,
      shopReady: o['ready'] as bool,
      offerEndsAt: at(o['expires_at']),
      doneAt: at(o['done_at']) ?? at(s['server_time']),
      failReason: switch (o['fail_reason']) {
        'no_answer' => FailReason.noAnswer,
        'wrong_address' => FailReason.wrongAddress,
        'refused' => FailReason.refused,
        null => null,
        _ => FailReason.other,
      },
      handedIn: status == 'settled',
    );
  }

  return (
    snapshot: RiderSnapshot(
      me: Rider(
        name: same(s['name'] as String),
        phone: s['phone'] as String,
        branches: branches,
      ),
      online: s['online'] as bool,
      orders: [for (final o in all(s['orders'])) ?order(o)],
      showsHistory: s['shows_history'] as bool,
    ),
    offset: offset,
  );
}

/// Calls over the network to [base].
Send sendTo(String base) {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  return (method, path, {token, body}) async {
    Future<Reply> run() async {
      final request = await http.openUrl(method, Uri.parse('$base$path'));
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final reply = await request.close();
      return (status: reply.statusCode, body: await utf8.decodeStream(reply));
    }

    return run().timeout(const Duration(seconds: 20));
  };
}
