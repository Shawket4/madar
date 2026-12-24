// The adapter between the Rust core and the app: every field arrives, the token
// goes to the vault and nowhere else, and the screens are told to draw again.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_tayar/rust_bridge_tayar.dart' as rust;
import 'package:tayar/core/bridge_tayar.dart';
import 'package:tayar/core/tayar_core.dart';

rust.TayarPicture drawn({
  bool connected = true,
  List<rust.TayarStop> stops = const [],
}) => rust.TayarPicture(
  connected: connected,
  demo: false,
  ended: connected ? null : 'Disconnected.',
  rider: 'Ahmed',
  shop: 'Bean · October',
  shopPhone: '01155555555',
  shopLat: 29.97,
  shopLng: 30.94,
  online: true,
  checkedAt: '08:41 PM',
  note: 'No signal. This is the list as of 08:41 PM.',
  notices: const ['You took EGP 285.00 for D9.'],
  unsent: 1,
  stops: stops,
  bringLabel: 'EGP 140.00',
  bringMinor: 14000,
  bring: const [
    rust.TayarBringLine(
      orderId: 'a',
      number: 'D1',
      kind: rust.TayarBringKind.cash,
      what: 'Cash, the rest by InstaPay',
      amountLabel: 'EGP 140.00',
    ),
    rust.TayarBringLine(
      orderId: 'b',
      number: 'D2',
      kind: rust.TayarBringKind.notCash,
      what: 'InstaPay',
      amountLabel: 'EGP 300.00',
    ),
    rust.TayarBringLine(
      orderId: 'c',
      number: 'D3',
      kind: rust.TayarBringKind.bag,
      what: 'No answer',
      amountLabel: '',
    ),
    rust.TayarBringLine(
      orderId: 'd',
      number: 'D4',
      kind: rust.TayarBringKind.stillOut,
      what: 'Cash',
      amountLabel: 'EGP 310.00',
    ),
  ],
  stillLabel: 'EGP 310.00',
  stillMinor: 31000,
  doneToday: 5,
  counts: const [
    rust.TayarCount(
      id: 'n',
      title: 'Mona took EGP 640.00',
      detail: '4 orders · 07:14 PM',
      short: 'EGP 50.00 short. You owe it.',
    ),
  ],
  methods: const [
    rust.TayarMethod(name: 'cash', label: 'Cash', isCash: true),
    rust.TayarMethod(name: 'instapay', label: 'InstaPay', isCash: false),
  ],
  mapPath: '/maps/map-1.pmtiles',
  newer: 'https://downloads.example/?app=tayar',
);

rust.TayarStop stop(rust.TayarStopState state, {rust.TayarSaid? word}) =>
    rust.TayarStop(
      id: state.name,
      number: 'D42',
      state: state,
      name: 'Salma',
      phone: '01001234567',
      address: '12 Road 9, floor 3, flat 8',
      landmark: 'Blue gate',
      note: 'Ring twice',
      lat: 29.975,
      lng: 30.945,
      lines: const [rust.TayarBagLine(qty: 2, name: 'Latte · Large')],
      totalMinor: 24000,
      collectMinor: 23000,
      collectLabel: 'EGP 230.00',
      paid: false,
      saidMethod: 'instapay',
      saidLabel: 'InstaPay',
      leftAt: '07:58 PM',
      word: word,
    );

/// The library, answering as it is told to.
class _Library implements rust.BridgeTayar {
  rust.TayarPicture now = drawn();
  final asked = <String>[];
  rust.TayarWord? said;
  rust.TayarRefusal? refuse;

  /// What a pass or an ask waits for, and what it finds.
  Completer<bool>? pass;
  void Function()? onPass;

  Future<bool> _pass(String name) async {
    asked.add(name);
    final changed = pass == null || await pass!.future;
    onPass?.call();
    return changed;
  }

  @override
  rust.TayarPicture picture() => now;

  @override
  Future<String> connect(String code) async {
    if (refuse case final no?) throw no;
    asked.add('connect $code');
    return 'the token';
  }

  @override
  Future<void> leave() async {
    asked.add('leave');
    now = drawn(connected: false);
  }

  @override
  Future<bool> refresh() => _pass('refresh');

  @override
  Future<bool> flush() => _pass('flush');

  @override
  Future<void> say(String orderId, rust.TayarWord word) async {
    if (refuse case final no?) throw no;
    asked.add('say $orderId');
    said = word;
  }

  @override
  Future<void> unsay(String orderId) async => asked.add('unsay $orderId');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Library library;
  late BridgeTayar core;
  late List<String?> vault;
  late int changes;

  setUp(() {
    library = _Library();
    vault = [];
    core = BridgeTayar(library, (token) async => vault.add(token));
    changes = 0;
    core.changes.listen((_) => changes++);
  });

  test('every field of the picture arrives', () {
    library.now = drawn(
      stops: [
        stop(rust.TayarStopState.cancelled),
        stop(rust.TayarStopState.toDo),
        stop(
          rust.TayarStopState.delivered,
          word: const rust.TayarSaid(
            delivered: true,
            method: 'instapay',
            methodLabel: 'InstaPay',
            cashMinor: 14000,
            at: '08:20 PM',
            sent: false,
          ),
        ),
        stop(
          rust.TayarStopState.notDelivered,
          word: const rust.TayarSaid(
            delivered: false,
            reason: 'no_answer',
            reasonLabel: 'No answer',
            at: '08:21 PM',
            sent: true,
          ),
        ),
      ],
    );
    final p = core.picture();
    expect((p.connected, p.demo, p.online, p.ended), (true, false, true, null));
    expect(
      (p.rider, p.shop, p.shopPhone),
      ('Ahmed', 'Bean · October', '01155555555'),
    );
    expect((p.shopLat, p.shopLng), (29.97, 30.94));
    expect((p.checkedAt, p.unsent, p.doneToday), ('08:41 PM', 1, 5));
    expect((p.bringLabel, p.bringMinor), ('EGP 140.00', 14000));
    expect((p.stillLabel, p.stillMinor), ('EGP 310.00', 31000));
    expect(p.note, 'No signal. This is the list as of 08:41 PM.');
    expect(p.notices, ['You took EGP 285.00 for D9.']);
    expect(p.newerUrl, 'https://downloads.example/?app=tayar');
    expect(p.bring.map((l) => (l.orderId, l.number, l.kind, l.what)), [
      ('a', 'D1', BringKind.cash, 'Cash, the rest by InstaPay'),
      ('b', 'D2', BringKind.notCash, 'InstaPay'),
      ('c', 'D3', BringKind.bag, 'No answer'),
      ('d', 'D4', BringKind.stillOut, 'Cash'),
    ]);
    expect(p.bring.map((l) => l.amountLabel), [
      'EGP 140.00',
      'EGP 300.00',
      '',
      'EGP 310.00',
    ]);
    expect(p.counts.single, (
      id: 'n',
      title: 'Mona took EGP 640.00',
      detail: '4 orders · 07:14 PM',
      short: 'EGP 50.00 short. You owe it.',
    ));
    expect(p.methods, [
      (name: 'cash', label: 'Cash', isCash: true),
      (name: 'instapay', label: 'InstaPay', isCash: false),
    ]);
    expect(p.mapPath, '/maps/map-1.pmtiles');

    expect(p.stops.map((s) => s.state), [
      StopState.cancelled,
      StopState.toDo,
      StopState.delivered,
      StopState.notDelivered,
    ]);
    final s = p.stops[1];
    expect(
      (s.id, s.number, s.name, s.phone),
      ('toDo', 'D42', 'Salma', '01001234567'),
    );
    expect(
      (s.address, s.landmark, s.note),
      ('12 Road 9, floor 3, flat 8', 'Blue gate', 'Ring twice'),
    );
    expect(
      (s.lat, s.lng, s.leftAt, s.paid),
      (29.975, 30.945, '07:58 PM', false),
    );
    expect(
      (s.totalMinor, s.collectMinor, s.collectLabel),
      (24000, 23000, 'EGP 230.00'),
    );
    expect((s.saidMethod, s.saidLabel, s.word), ('instapay', 'InstaPay', null));
    expect(s.lines, [(qty: 2, name: 'Latte · Large')]);

    final done = p.stops[2].word!;
    expect(
      (done.delivered, done.method, done.methodLabel, done.cashMinor),
      (true, 'instapay', 'InstaPay', 14000),
    );
    expect((done.at, done.sent), ('08:20 PM', false));
    final back = p.stops[3].word!;
    expect(
      (back.delivered, back.reason, back.reasonLabel, back.sent),
      (false, 'no_answer', 'No answer', true),
    );
  });

  test('the token goes to the vault, and out of it on leaving', () async {
    await core.connect('the code');
    expect(library.asked, ['connect the code']);
    expect(vault, ['the token']);
    await core.leave();
    expect(vault, ['the token', null]);
    await pumpEventQueue();
    expect(changes, 2);
  });

  test('a phone the shop disconnected gives its key back', () async {
    library.onPass = () => library.now = drawn(connected: false);
    await core.refresh();
    expect(vault, [null]);
    expect(core.picture().ended, 'Disconnected.');
    // It is over once.
    await core.refresh();
    expect(vault, [null]);
  });

  test('a word is kept first, and sent behind the rider', () async {
    library.pass = Completer();
    await core.say(
      'a',
      const DoorWord(delivered: true, method: 'instapay', cashMinor: 14000),
    );
    expect(library.asked, ['say a', 'flush']);
    expect(
      (library.said!.method, library.said!.cashMinor),
      ('instapay', 14000),
    );
    await pumpEventQueue();
    expect(changes, 1, reason: 'drawn at once');
    library.pass!.complete(true);
    await pumpEventQueue();
    expect(changes, 2, reason: 'and again when the shop has it');

    await core.unsay('a');
    expect(library.asked.sublist(2), ['unsay a', 'flush']);
  });

  test('a link that hangs says how old the list is, and stops saying it', () {
    fakeAsync((time) {
      final core = BridgeTayar(library, (_) async {});
      var drawn = 0;
      final heard = core.changes.listen((_) => drawn++);
      library.pass = Completer();
      unawaited(core.refresh());
      time.elapse(const Duration(seconds: 1));
      expect(drawn, 0);
      time.elapse(const Duration(seconds: 1));
      expect(drawn, 1, reason: 'the line over the list');
      library.pass!.complete(false);
      time.flushMicrotasks();
      expect(drawn, 2, reason: 'and gone again');
      unawaited(heard.cancel());
      time.flushMicrotasks();
    });
  });

  test('nothing new draws nothing', () async {
    library.pass = Completer()..complete(false);
    await core.refresh();
    await pumpEventQueue();
    expect(changes, 0);
  });

  test("a refusal arrives in the core's words", () async {
    library.refuse = const rust.TayarRefusal(words: 'No signal.', lost: true);
    for (final act in [
      () => core.connect('x'),
      () => core.say('a', const DoorWord(delivered: true)),
    ]) {
      await expectLater(
        act(),
        throwsA(
          isA<TayarError>()
              .having((e) => e.words, 'words', 'No signal.')
              .having((e) => e.lost, 'lost', true),
        ),
      );
    }
    expect(vault, isEmpty);
    expect(library.asked, isEmpty);
  });
}
