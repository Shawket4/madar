/// A rider's evening without a server: the core as the screens see it. The
/// people, the streets and the money are made up.
library;

import 'dart:async';

import 'package:design_system/design_system.dart' show Money;
import 'package:tayar/core/tayar_core.dart';

import 'words.dart';

typedef Both = (String en, String ar);

/// One bag as the shop has it, in both languages.
class Bag {
  Bag(
    this.number, {
    required this.name,
    required this.total,
    this.phone = '01001234567',
    this.address,
    this.landmark,
    this.note,
    this.at,
    this.lines = const [],
    this.said = 'cash',
    this.paid = false,
    this.left = 19 * 60 + 58,
  });

  final String number;
  final Both name;
  final int total;
  final String? phone;
  final Both? address;
  final Both? landmark;
  final Both? note;
  final (double, double)? at;
  final List<(int, Both)> lines;
  final String said;
  bool paid;
  final int left;

  bool cancelled = false;

  /// Out for over a day: the server no longer says whose it is.
  bool old = false;
  DoorWord? word;
  int saidAt = 0;

  String get id => 'order-$number';
  int get collect => paid ? 0 : total;
}

/// Three to deliver: one in cash, one paid, one by InstaPay with a long way to
/// say where it is.
List<Bag> threeBags() => [
  Bag(
    'D42',
    name: ('Salma Hany', 'سلمى هاني'),
    total: 28500,
    address: (
      '12 El Nada St, District 7, floor 3, flat 8',
      '12 شارع الندى، الحي السابع، الدور 3، شقة 8',
    ),
    landmark: ('Beside Blue Door Market', 'جنب ماركت الباب الأزرق'),
    note: ('The bell is broken. Please call.', 'الجرس عطلان. اتصل بيا.'),
    at: (29.9665, 30.9402),
    lines: [
      (2, ('Flat white · Large', 'فلات وايت · كبير')),
      (1, ('Almond croissant', 'كرواسون لوز')),
      (1, ('Chicken club sandwich', 'كلوب ساندوتش فراخ')),
    ],
  ),
  Bag(
    'D43',
    name: ('Omar Nabil', 'عمر نبيل'),
    phone: '01112223334',
    total: 41000,
    paid: true,
    said: 'card',
    address: (
      'Building 45, 2nd Neighbourhood, District 1, flat 71',
      'عمارة 45، المجاورة التانية، الحي الأول، شقة 71',
    ),
    lines: [
      (1, ('Mixed grill for two', 'مشاوي مشكلة لفردين')),
      (2, ('Tahini salad', 'سلطة طحينة')),
    ],
  ),
  Bag(
    'D44',
    name: ('Youssef Kamal El Din', 'يوسف كمال الدين'),
    phone: '01223334445',
    total: 165500,
    said: 'instapay',
    address: (
      'Villa 118, Royal Gardens Compound, gate 3, Dahshur Link Road',
      'فيلا 118، كمبوند رويال جاردنز، بوابة 3، وصلة دهشور',
    ),
    landmark: ('After the Green Lamp station', 'بعد محطة اللمبة الخضرا'),
    note: (
      'Tell the guard it is for Dr. Youssef. Leave the bag at the door and ring once, the baby is asleep.',
      'قول للأمن إنها للدكتور يوسف. سيب الشنطة على الباب ورن مرة واحدة، البيبي نايم.',
    ),
    at: (29.9912, 30.9071),
    lines: [
      (4, ('Seafood pasta · Family', 'مكرونة سي فود · عائلي')),
      (6, ('Lemon mint · 1 L', 'ليمون نعناع · 1 لتر')),
    ],
  ),
];

/// A code the shop's till would show.
const goodCode =
    'https://order.madar-pos.cloud/rider?lang=ar#Ab3-_Ab3-_Ab3-_Ab3-_Ab3-_Ab3-_Ab3-_Ab3-_Ab3-_xyz';

typedef Taken = ({String id, Both title, Both detail, Both? short});

/// What the rider keeps of a count: who took how much, and when.
Taken receipt(
  int cash,
  int orders,
  int at, {
  Both by = ('Mona', 'منى'),
  int short = 0,
  String id = '',
}) {
  Both both(String Function(FakeTayar) say) =>
      (say(FakeTayar()), say(FakeTayar(lang: 'ar')));
  return (
    id: 'count-$at$id',
    title: both(
      (t) =>
          t.tr('tayar.cash.took', {'name': t._t(by), 'amount': t.money(cash)}),
    ),
    detail: both(
      (t) =>
          '${t.tr('tayar.orders.count', {'count': '$orders'})} · ${t.clock(at)}',
    ),
    short: short == 0
        ? null
        : both((t) => t.tr('tayar.cash.owes', {'amount': t.money(short)})),
  );
}

class FakeTayar implements TayarCore {
  FakeTayar({
    this.lang = 'en',
    this.connected = true,
    List<Bag>? bags,
    this.counts = const [],
    this.counted = 0,
    this.mapPath,
    this.typed = 'same',
  }) : bags = bags ?? threeBags();

  @override
  String lang;
  bool connected;
  bool demo = false;
  bool ended = false;

  /// The rider left without signal: the shop does not know it yet.
  bool untold = false;
  bool online = true;

  /// Why no list comes while not [online]: a word's key.
  String silence = 'tayar.list.no_signal';

  /// No room on this phone for what is said at the doors.
  bool full = false;
  List<Bag> bags;
  String? mapPath;
  String? newerUrl;

  /// Cash in the rider's pocket that no list asks for: the word's key, the
  /// order's number, the amount.
  final pocket = <(String, String, int)>[];

  /// The customers typed in the `same` language as the app's, or the `other`.
  final String typed;

  /// Counts taken today, newest first, and the orders in them.
  List<Taken> counts;
  int counted;

  /// The branch's clock, in minutes of the day.
  int now = 20 * 60 + 41;
  int checked = 20 * 60 + 41;

  /// The shop never answered this phone yet.
  bool silent = false;

  /// The next acts are refused with these words.
  TayarError? refuse;

  /// How long the server takes to answer a code.
  Duration answers = Duration.zero;

  /// The server takes this long to answer an ask.
  Future<void>? holds;

  /// How often the server was asked; how many words went out.
  int asked = 0;
  int mapsAsked = 0;
  final sent = <(String, DoorWord?)>[];
  final codes = <String>[];

  final _changes = StreamController<void>.broadcast();

  /// The picture moved.
  void changed() => _changes.add(null);

  void dispose() => unawaited(_changes.close());

  static const methodsOf = <(String, Both, bool)>[
    ('cash', ('Cash', 'كاش'), true),
    ('card', ('Card', 'فيزا'), false),
    ('instapay', ('InstaPay', 'إنستاباي'), false),
    ('wallet', ('Vodafone Cash', 'فودافون كاش'), false),
  ];

  String _t(Both b) => lang == 'ar' ? b.$2 : b.$1;
  String? _tn(Both? b) => b == null ? null : _t(b);

  /// As the customer typed it.
  String? _said(Both? b) => b == null
      ? null
      : typed == 'same'
      ? _t(b)
      : lang == 'ar'
      ? b.$1
      : b.$2;
  String money(int minor) => Money.format(minor, currency: 'EGP', locale: lang);
  String _label(String method) => _t(
    methodsOf
        .firstWhere(
          (m) => m.$1 == method,
          orElse: () => (method, ('Points', 'نقط'), false),
        )
        .$2,
  );

  String clock(int minutes) {
    final h = minutes ~/ 60 % 24;
    String two(int n) => '$n'.padLeft(2, '0');
    final half = h < 12 ? _t(('AM', 'ص')) : _t(('PM', 'م'));
    return '${two(h % 12 == 0 ? 12 : h % 12)}:${two(minutes % 60)} $half';
  }

  Stop _stop(Bag b) {
    final shown = !b.cancelled && !b.old;
    final w = b.word;
    return Stop(
      id: b.id,
      number: b.number,
      state: b.cancelled
          ? StopState.cancelled
          : w == null
          ? StopState.toDo
          : w.delivered
          ? StopState.delivered
          : StopState.notDelivered,
      name: shown ? _said(b.name) : null,
      phone: shown ? b.phone : null,
      address: shown ? _said(b.address) : null,
      landmark: shown ? _said(b.landmark) : null,
      note: shown ? _said(b.note) : null,
      lat: shown ? b.at?.$1 : null,
      lng: shown ? b.at?.$2 : null,
      lines: [for (final (qty, name) in b.lines) (qty: qty, name: _t(name))],
      totalMinor: b.total,
      collectMinor: b.collect,
      collectLabel: money(b.collect),
      paid: b.paid,
      saidMethod: b.said,
      saidLabel: _label(b.said),
      leftAt: clock(b.left),
      word: w == null
          ? null
          : DoorWord(
              delivered: w.delivered,
              method: w.method,
              methodLabel: w.method == null ? null : _label(w.method!),
              cashMinor: w.cashMinor,
              reason: w.reason,
              reasonLabel: w.reason == null
                  ? null
                  : tr('tayar.door.${w.reason}'),
              at: clock(b.saidAt),
              sent: w.sent,
            ),
    );
  }

  /// What to bring, by what was said at the doors; then what nothing was said
  /// about, which is not in the sum.
  List<BringLine> _bring() {
    final out = <BringLine>[];
    void add(Bag b, BringKind kind, String what, [int? amount]) => out.add((
      orderId: b.id,
      number: b.number,
      kind: kind,
      what: what,
      amountLabel: amount == null ? '' : money(amount),
    ));
    for (final b in _inOrder) {
      final w = b.word;
      if (b.cancelled) {
        add(b, BringKind.bag, tr('tayar.order.cancelled'));
      } else if (w == null) {
        b.paid
            ? add(b, BringKind.stillOut, tr('tayar.order.paid'))
            : add(b, BringKind.stillOut, _label(b.said), b.total);
      } else if (!w.delivered) {
        add(b, BringKind.bag, tr('tayar.door.${w.reason}'));
      } else if (w.method == 'cash') {
        add(b, BringKind.cash, _label('cash'), b.total);
      } else if (w.cashMinor case final part?) {
        final what = tr('tayar.cash.part', {'method': _label(w.method!)});
        add(b, BringKind.cash, what, part);
      } else if (b.paid) {
        add(b, BringKind.notCash, tr('tayar.cash.paid'), b.total);
      } else {
        add(b, BringKind.notCash, _label(w.method!), b.total);
      }
    }
    return out;
  }

  /// The cash this bag put in the rider's pocket, as they said it.
  int _took(Bag b) => switch (b.word) {
    DoorWord(delivered: true, method: 'cash') => b.total,
    DoorWord(delivered: true, :final cashMinor?) => cashMinor,
    _ => 0,
  };

  int _cash() => [
    for (final b in bags)
      if (!b.cancelled) _took(b),
  ].fold(0, (a, b) => a + b);

  int _still() => [
    for (final b in bags)
      if (!b.cancelled && b.word == null && !b.paid && b.said == 'cash')
        b.total,
  ].fold(0, (a, b) => a + b);

  int get _delivered =>
      bags.where((b) => !b.cancelled && (b.word?.delivered ?? false)).length;

  List<Bag> get _inOrder {
    int rank(Bag b) => b.cancelled
        ? 0
        : b.word == null
        ? 1
        : 2;
    return [
      for (final r in [0, 1, 2]) ...bags.where((b) => rank(b) == r),
    ];
  }

  String? get _note {
    if (full && bags.any((b) => b.word?.sent == false)) {
      return tr('tayar.list.full');
    }
    if (online || demo) return null;
    return [
      tr(silence),
      if (!silent) tr('tayar.list.as_of', {'time': clock(checked)}),
    ].join(' ');
  }

  @override
  Picture picture() {
    if (!connected) {
      final why = untold ? 'tayar.untold' : 'tayar.ended';
      return Picture(ended: ended || untold ? tr(why) : null);
    }
    return Picture(
      connected: true,
      demo: demo,
      rider: _t(('Ahmed Samir', 'أحمد سمير')),
      shop: _t(('Bean · October', 'بن · أكتوبر')),
      shopPhone: '0238370000',
      online: online,
      checkedAt: silent ? null : clock(checked),
      note: _note,
      notices: [
        for (final (key, number, amount) in pocket)
          tr(key, {'amount': money(amount), 'number': number}),
      ],
      unsent: bags.where((b) => b.word?.sent == false).length,
      stops: [
        if (!silent)
          for (final b in _inOrder) _stop(b),
      ],
      bringLabel: money(_cash()),
      bringMinor: _cash(),
      bring: [if (!silent) ..._bring()],
      stillLabel: money(silent ? 0 : _still()),
      stillMinor: silent ? 0 : _still(),
      doneToday: counted + _delivered,
      counts: [
        for (final c in counts)
          (
            id: c.id,
            title: _t(c.title),
            detail: _t(c.detail),
            short: _tn(c.short),
          ),
      ],
      methods: [
        for (final (name, label, cash) in methodsOf)
          (name: name, label: _t(label), isCash: cash),
      ],
      mapPath: mapPath,
      newerUrl: newerUrl,
    );
  }

  // ── What the shop does ───────────────────────────────────────────────────

  Bag bag(String number) => bags.firstWhere((b) => b.number == number);

  /// What the customers typed, as the screens show it.
  Iterable<String> get typedWords => [
    for (final b in bags)
      for (final words in [b.name, b.landmark, b.note]) ?_said(words),
  ];

  void give(Bag b) {
    bags = [...bags, b];
    changed();
  }

  /// What they took for it stays in their pocket, and no list asks for it.
  void _keepPocket(String number, String key) {
    final cash = _took(bag(number));
    if (cash > 0) pocket.add((key, number, cash));
  }

  /// One they had handed over already: there is no bag to bring back, only a
  /// line that says so.
  void cancel(String number) {
    final b = bag(number);
    if (b.word?.delivered ?? false) {
      final cash = _took(b);
      final key = cash > 0 ? 'tayar.took.cancelled' : 'tayar.took.delivered';
      pocket.add((key, number, cash));
      bags = [...bags]..remove(b);
    } else {
      b.cancelled = true;
    }
    changed();
  }

  void markPaid(String number) {
    _keepPocket(number, 'tayar.took.paid');
    bag(number).paid = true;
    changed();
  }

  /// Moved to another rider, or taken back.
  void takeAway(String number) {
    _keepPocket(number, 'tayar.took.gone');
    bags = [
      for (final b in bags)
        if (b.number != number) b,
    ];
    changed();
  }

  /// The cashier takes the money: the receipt comes, the orders go.
  void count() {
    final cash = _cash();
    final delivered = _delivered;
    counted += delivered;
    counts = [receipt(cash, delivered, now, id: 'now'), ...counts];
    bags = [];
    pocket.clear();
    changed();
  }

  /// The shop disconnects this phone, or another one took its place.
  void disconnect() {
    connected = false;
    ended = true;
    bags = [];
    changed();
  }

  void lose() {
    online = false;
    changed();
  }

  // ── TayarCore ────────────────────────────────────────────────────────────

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> connect(String code) async {
    codes.add(code);
    if (answers > Duration.zero) await Future<void>.delayed(answers);
    if (!online) {
      throw TayarError(tr('tayar.err.no_signal'), lost: true);
    }
    if (refuse case final no?) throw no;
    if (!code.contains('#')) {
      throw TayarError(tr('tayar.err.not_a_code'));
    }
    connected = true;
    ended = untold = false;
    changed();
  }

  @override
  Future<void> startDemo() async {
    demo = connected = true;
    changed();
  }

  @override
  Future<void> leave() async {
    untold = !demo && !online;
    connected = demo = ended = false;
    bags = threeBags();
    changed();
  }

  @override
  Future<void> refresh() async {
    asked++;
    await holds;
    if (!online) return;
    checked = now;
    silent = false;
    _flush();
    changed();
  }

  void _flush() {
    for (final b in bags) {
      final w = b.word;
      if (w == null || w.sent) continue;
      sent.add((b.number, w));
      b.word = _as(w, sent: true);
    }
  }

  DoorWord _as(DoorWord w, {required bool sent}) => DoorWord(
    delivered: w.delivered,
    method: w.method,
    cashMinor: w.cashMinor,
    reason: w.reason,
    sent: sent,
  );

  @override
  Future<void> say(String orderId, DoorWord word) async {
    if (refuse case final no?) throw no;
    final b = bags.firstWhere((b) => b.id == orderId)
      ..word = _as(word, sent: online)
      ..saidAt = now;
    now += 6;
    if (online) sent.add((b.number, word));
    changed();
  }

  @override
  Future<void> unsay(String orderId) async {
    if (refuse case final no?) throw no;
    final b = bags.firstWhere((b) => b.id == orderId)..word = null;
    if (online) sent.add((b.number, null));
    changed();
  }

  @override
  Future<Road> road(String orderId, double lat, double lng) async =>
      throw TayarError(tr('tayar.err.no_road'));

  @override
  Future<void> fetchMap() async => mapsAsked++;

  @override
  Future<void> registerPush(String token) async {}

  @override
  String? restLabel(String orderId, int cashMinor) {
    final total = bags.firstWhere((b) => b.id == orderId).total;
    return cashMinor > 0 && cashMinor < total ? money(total - cashMinor) : null;
  }

  @override
  String messageFor(String orderId, String kind) {
    final b = bags.firstWhere((b) => b.id == orderId);
    final hi = tr('tayar.msg.hi', {
      'name': _t(b.name),
      'rider': picture().rider,
      'shop': _t(('Bean', 'بن')),
      'number': b.number,
    });
    return kind == 'hi' ? hi : '$hi ${tr('tayar.msg.$kind')}';
  }

  @override
  void setLang(String next) {
    lang = next;
    changed();
  }

  @override
  String tr(String key, [Map<String, String> args = const {}]) =>
      word(key, lang, args);
}
