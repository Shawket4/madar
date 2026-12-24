import 'dart:async';

import 'package:rust_bridge_tayar/rust_bridge_tayar.dart' as rust;
import 'package:tayar/core/tayar_core.dart';

/// Puts the token in the phone's vault; null empties it. It never throws: a
/// phone whose vault is shut stays connected until the app closes.
typedef KeepToken = Future<void> Function(String? token);

/// The Rust core as the app sees it. It turns the core's records into the
/// app's, hands the token to the phone's vault, and says when to draw again.
class BridgeTayar implements TayarCore {
  BridgeTayar(this._core, this._keepToken);

  /// Opens what this phone holds. [token] is what the vault gave back.
  static Future<BridgeTayar> open({
    required String dir,
    required String baseUrl,
    required String lang,
    required String installId,
    required String platform,
    required KeepToken keepToken,
    String? model,
    String? appVersion,
    String? token,
  }) async {
    final core = await rust.BridgeTayar.open(
      dir: dir,
      baseUrl: baseUrl,
      lang: lang,
      installId: installId,
      platform: platform,
      model: model,
      appVersion: appVersion,
    );
    core.setToken(token);
    return BridgeTayar(core, keepToken);
  }

  final rust.BridgeTayar _core;
  final KeepToken _keepToken;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Picture picture() => _picture(_core.picture());

  @override
  Future<void> connect(String code) => _worded(() async {
    await _keepToken(await _core.connect(code));
    _changed();
  });

  @override
  Future<void> startDemo() async {
    _core.startDemo();
    _changed();
  }

  @override
  Future<void> leave() async {
    await _core.leave();
    await _keepToken(null);
    _changed();
  }

  /// On a link that hangs, the list says how old it is long before the ask
  /// gives up (the core's `note`), and stops saying it when the answer is here.
  @override
  Future<void> refresh() async {
    final slow = Timer(const Duration(seconds: 2), _changed);
    await _heard(_core.refresh);
    if (!slow.isActive) _changed();
    slow.cancel();
  }

  @override
  Future<void> say(String orderId, DoorWord word) => _worded(() async {
    await _core.say(
      orderId,
      rust.TayarWord(
        delivered: word.delivered,
        method: word.method,
        cashMinor: word.cashMinor,
        reason: word.reason,
      ),
    );
    _kept();
  });

  @override
  Future<void> unsay(String orderId) => _worded(() async {
    await _core.unsay(orderId);
    _kept();
  });

  @override
  String? restLabel(String orderId, int cashMinor) =>
      _core.restLabel(orderId, cashMinor);

  @override
  Future<Road> road(String orderId, double lat, double lng) => _worded(
    () async {
      final road = await _core.road(orderId, lat, lng);
      return (points: road.points, meters: road.meters, seconds: road.seconds);
    },
  );

  @override
  Future<void> fetchMap() => _worded(() async {
    final before = _core.picture().mapPath;
    if (await _core.fetchMap() != before) _changed();
  });

  @override
  Future<void> registerPush(String token) =>
      _worded(() => _core.registerPush(token));

  @override
  String messageFor(String orderId, String kind) =>
      _core.messageFor(orderId, kind);

  @override
  String get lang => _core.lang;

  @override
  void setLang(String lang) {
    _core.setLang(lang);
    _changed();
  }

  @override
  String tr(String key, [Map<String, String> args = const {}]) =>
      _core.tr(key, args);

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// A word is on the phone: draw it now, and send it without anybody waiting.
  void _kept() {
    _changed();
    unawaited(_heard(_core.flush));
  }

  /// A call that may bring news. The shop may also have disconnected this
  /// phone: then its key opens nothing any more.
  Future<void> _heard(Future<bool> Function() ask) async {
    final was = _core.picture();
    if (!await ask()) return;
    _changed();
    if (was.connected && !_core.picture().connected) await _keepToken(null);
  }

  /// The core words its own refusals.
  Future<T> _worded<T>(Future<T> Function() act) async {
    try {
      return await act();
    } on rust.TayarRefusal catch (no) {
      // One of them may be that this phone was disconnected.
      if (!_core.picture().connected) _changed();
      throw TayarError(no.words, lost: no.lost);
    }
  }
}

Picture _picture(rust.TayarPicture p) => Picture(
  connected: p.connected,
  demo: p.demo,
  ended: p.ended,
  rider: p.rider,
  shop: p.shop,
  shopPhone: p.shopPhone,
  shopLat: p.shopLat,
  shopLng: p.shopLng,
  online: p.online,
  checkedAt: p.checkedAt,
  note: p.note,
  notices: p.notices,
  unsent: p.unsent,
  stops: [for (final s in p.stops) _stop(s)],
  bringLabel: p.bringLabel,
  bringMinor: p.bringMinor,
  bring: [
    for (final l in p.bring)
      (
        orderId: l.orderId,
        number: l.number,
        kind: switch (l.kind) {
          rust.TayarBringKind.cash => BringKind.cash,
          rust.TayarBringKind.notCash => BringKind.notCash,
          rust.TayarBringKind.bag => BringKind.bag,
          rust.TayarBringKind.stillOut => BringKind.stillOut,
        },
        what: l.what,
        amountLabel: l.amountLabel,
      ),
  ],
  stillLabel: p.stillLabel,
  stillMinor: p.stillMinor,
  doneToday: p.doneToday,
  counts: [
    for (final c in p.counts)
      (id: c.id, title: c.title, detail: c.detail, short: c.short),
  ],
  methods: [
    for (final m in p.methods) (name: m.name, label: m.label, isCash: m.isCash),
  ],
  mapPath: p.mapPath,
  newerUrl: p.newer,
);

Stop _stop(rust.TayarStop s) => Stop(
  id: s.id,
  number: s.number,
  state: switch (s.state) {
    rust.TayarStopState.toDo => StopState.toDo,
    rust.TayarStopState.delivered => StopState.delivered,
    rust.TayarStopState.notDelivered => StopState.notDelivered,
    rust.TayarStopState.cancelled => StopState.cancelled,
  },
  name: s.name,
  phone: s.phone,
  address: s.address,
  landmark: s.landmark,
  note: s.note,
  lat: s.lat,
  lng: s.lng,
  lines: [for (final l in s.lines) (qty: l.qty, name: l.name)],
  totalMinor: s.totalMinor,
  collectMinor: s.collectMinor,
  collectLabel: s.collectLabel,
  paid: s.paid,
  saidMethod: s.saidMethod,
  saidLabel: s.saidLabel,
  leftAt: s.leftAt,
  word: switch (s.word) {
    null => null,
    final w => DoorWord(
      delivered: w.delivered,
      method: w.method,
      methodLabel: w.methodLabel,
      cashMinor: w.cashMinor,
      reason: w.reason,
      reasonLabel: w.reasonLabel,
      at: w.at,
      sent: w.sent,
    ),
  },
);
