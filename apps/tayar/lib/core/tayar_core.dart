/// The riders' app as its screens see it: one picture to draw, and a handful of
/// things to ask for. The Rust core behind it (`core/tayar.rs`) works out every
/// figure and every word; a screen never adds up money and never words a state.
library;

/// How an order in the list stands.
enum StopState { toDo, delivered, notDelivered, cancelled }

/// One line of the bag: `2 × Latte · Large`.
typedef BagLine = ({int qty, String name});

/// What the rider said at a door.
class DoorWord {
  const DoorWord({
    required this.delivered,
    this.method,
    this.methodLabel,
    this.cashMinor,
    this.reason,
    this.reasonLabel,
    this.at = '',
    this.sent = true,
  });

  final bool delivered;

  /// The method's wire name; null when it was paid before it left.
  final String? method;
  final String? methodLabel;

  /// The part in cash beside a method that is not cash.
  final int? cashMinor;

  /// `no_answer` | `refused` | `wrong_address` | `other`.
  final String? reason;
  final String? reasonLabel;

  /// "8:41 PM", on the branch's clock.
  final String at;

  /// The shop has it. False: kept here, sent when there is signal.
  final bool sent;
}

/// One order the rider has, or has to bring back.
class Stop {
  const Stop({
    required this.id,
    required this.number,
    required this.state,
    required this.totalMinor,
    required this.collectMinor,
    required this.collectLabel,
    this.name,
    this.phone,
    this.address,
    this.landmark,
    this.note,
    this.lat,
    this.lng,
    this.lines = const [],
    this.paid = false,
    this.saidMethod,
    this.saidLabel,
    this.leftAt = '',
    this.word,
  });

  final String id;

  /// The number on the bag: `D42`.
  final String number;
  final StopState state;
  final String? name;

  /// As it is dialled: `01001234567`.
  final String? phone;

  /// One line, every part named: "12 Road 9, Maadi, floor 3, flat 8".
  final String? address;
  final String? landmark;
  final String? note;

  /// Both or neither.
  final double? lat;
  final double? lng;
  final List<BagLine> lines;

  /// The bill, paid already or not.
  final int totalMinor;

  /// What to take at the door; 0 when it is paid.
  final int collectMinor;

  /// "EGP 115.00".
  final String collectLabel;
  final bool paid;

  /// How it was paid, or how the customer said they would pay.
  final String? saidMethod;
  final String? saidLabel;

  /// "7:58 PM".
  final String leftAt;
  final DoorWord? word;
}

/// A way this branch takes money.
typedef PayMethod = ({String name, String label, bool isCash});

/// One line of what to bring the cashier. [stillOut]: the rider said nothing
/// about it yet, so its money is still at the door.
enum BringKind { cash, notCash, bag, stillOut }

typedef BringLine = ({
  String orderId,
  String number,
  BringKind kind,
  String what,
  String amountLabel,
});

/// A count the cashier took: "Mona took EGP 640.00" over "4 orders · 10:14 PM".
typedef CountDone = ({String id, String title, String detail, String? short});

/// The road to a stop.
typedef Road = ({List<(double, double)> points, double meters, double seconds});

/// Everything the app draws.
class Picture {
  const Picture({
    this.connected = false,
    this.demo = false,
    this.ended,
    this.rider = '',
    this.shop = '',
    this.shopPhone,
    this.shopLat,
    this.shopLng,
    this.online = true,
    this.checkedAt,
    this.note,
    this.notices = const [],
    this.unsent = 0,
    this.stops = const [],
    this.bringLabel = '',
    this.bringMinor = 0,
    this.bring = const [],
    this.stillLabel = '',
    this.stillMinor = 0,
    this.doneToday = 0,
    this.counts = const [],
    this.methods = const [],
    this.mapPath,
    this.newerUrl,
  });

  /// A rider is connected (or the demo is on). False: the scan screen.
  final bool connected;
  final bool demo;

  /// Why the phone was disconnected, in words, for the scan screen.
  final String? ended;
  final String rider;

  /// "Bean · October".
  final String shop;
  final String? shopPhone;

  /// Where the shop is, for the map. Both or neither.
  final double? shopLat;
  final double? shopLng;

  /// The last ask got an answer.
  final bool online;

  /// "8:41 PM": when the list was last right.
  final String? checkedAt;

  /// Why the list may be old, in words, for the line over it: no signal, the
  /// shop is switched off, this phone is full. Null while all is well.
  final String? note;

  /// Money in the rider's pocket that no list asks for any more: "You took EGP
  /// 285.00 for D42, and the shop cancelled it. Give it to the cashier."
  final List<String> notices;

  /// Words kept here and not sent yet.
  final int unsent;

  /// To do first, in the order they left; then what was said; cancelled on top.
  final List<Stop> stops;

  /// The cash to bring, by what the rider said at the doors: "EGP 655.00".
  final String bringLabel;
  final int bringMinor;
  final List<BringLine> bring;

  /// What is still to collect, at the doors nothing was said about.
  final String stillLabel;
  final int stillMinor;

  /// Orders delivered today, counted and not.
  final int doneToday;
  final List<CountDone> counts;
  final List<PayMethod> methods;

  /// The branch's map on this phone; null while there is none.
  final String? mapPath;

  /// Where to get a newer Tayar, when this one is too old. Riders install it by
  /// hand, so nobody else would tell them.
  final String? newerUrl;
}

/// A refusal in words, for the screen that asked.
class TayarError implements Exception {
  const TayarError(this.words, {this.lost = false});

  final String words;

  /// No answer came: nothing is known to be wrong but the signal.
  final bool lost;

  @override
  String toString() => words;
}

/// What the app asks of the core. A fake stands in for it in the tests.
abstract interface class TayarCore {
  /// What to draw now. Local, at once, never the network.
  Picture picture();

  /// Fires when the picture may have changed (an answer came, a word went out).
  Stream<void> get changes;

  /// Connect this phone by the code the till shows: the address in it, or its
  /// key alone. Throws [TayarError].
  Future<void> connect(String code);

  /// Look around without a shop.
  Future<void> startDemo();

  /// Leave: tell the shop, forget everything here. Works without signal.
  Future<void> leave();

  /// Ask the server, and send what waits. Never throws for want of signal:
  /// the picture says so.
  Future<void> refresh();

  /// Say how it went. Kept at once; sent now if there is signal.
  Future<void> say(String orderId, DoorWord word);

  /// Take the word back, until the cashier has counted.
  Future<void> unsay(String orderId);

  /// What is left for the other method beside [cashMinor] in cash:
  /// "EGP 145.00". Null when that is not a part of the bill.
  String? restLabel(String orderId, int cashMinor);

  /// The road from here to that stop. Throws [TayarError].
  Future<Road> road(String orderId, double lat, double lng);

  /// Fetch the branch's map if this phone has none, or an old one.
  Future<void> fetchMap();

  Future<void> registerPush(String token);

  /// The words of a WhatsApp message to the customer: `hello` (on the way),
  /// `location` (asks for theirs), or `hi`, only the greeting, once the rider
  /// said how it went.
  String messageFor(String orderId, String kind);

  String get lang;
  void setLang(String lang);

  /// A word of the app. Kept in the core, both languages.
  String tr(String key, [Map<String, String> args = const {}]);
}
