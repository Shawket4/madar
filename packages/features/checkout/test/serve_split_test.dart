// "Who's serving?" split across the items of a sale — the Charge sheet's
// "Split by item" view, on a branch that asks.
//
// The rule is the core's (who has which units after a tap, the tip by
// person, whether the split is whole: `serve_split.rs`, madar-shared
// underneath, pinned there). What this file pins is the sheet: one tap on a
// person is still the whole answer; the split lists the lines, gives a
// tapped line to the active person, divides a line of several units, shows
// the tip by person, and keeps the tender locked until the core calls the
// split ready; and whichever call takes the money carries the answer.
//
// `MADAR_RENDER=true` writes each state to `build/render/serve-split-*.png`.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

const _methods = [
  PaymentMethodView(
    id: 'cash',
    name: 'Cash',
    isCash: true,
    icon: 'cash',
    color: '#178A4C',
  ),
  PaymentMethodView(
    id: 'card',
    name: 'Card',
    isCash: false,
    icon: 'card',
    color: '#0F7A8A',
  ),
];

const _session = SessionSnapshot(
  userId: 'u-sara',
  displayName: 'Sara',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: true,
  permissionsLoaded: true,
);

const _openTill = TillView(
  id: 'sh-1',
  branchId: 'b1',
  tellerId: 'u-sara',
  tellerName: 'Sara',
  openingCashMinor: 0,
  openedAt: '2026-12-04T09:00:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

const _ticket = TicketView(
  id: 'tk-1',
  ticketRef: 'T-0001',
  tableId: 't1',
  status: 'ready',
  ready: true,
  subtotalMinor: 16850,
  openedAt: '2026-12-04T10:00:00Z',
  queuedOffline: false,
  lines: [],
);

const _online = DeliveryOrderView(
  byPhone: false,
  id: 'd-118',
  orderRef: '#D-118',
  channel: 'outside',
  status: 'ready',
  customerName: 'Nour Hassan',
  customerPhone: '0122 333 4455',
  subtotalMinor: 16850,
  discountMinor: 0,
  deliveryFeeMinor: 0,
  taxMinor: 0,
  taxInclusive: false,
  totalMinor: 16850,
  itemCount: 2,
  lines: [],
  createdAt: '2026-12-04T09:40:00Z',
  extraPrepMinutes: 0,
  isTerminal: false,
  contactOverride: false,
);

const _ahmed = PickPerson(userId: 'u-ahmed', name: 'Ahmed');
const _mona = PickPerson(userId: 'u-mona', name: 'Mona');
const _sara = PickPerson(userId: 'u-sara', name: 'Sara');

const _people = TellerPick(
  required_: true,
  requiredOnline: true,
  atHandover: false,
  mode: PickMode.all,
  primary: [_ahmed, _mona, _sara],
  more: [],
);

/// Three lattes (135.00) and a cake (33.50): 168.50.
const _lines = [
  ServeLine(key: 'latte', name: 'Latte', qty: 3, valueMinor: 13500),
  ServeLine(key: 'cake', name: 'Cake', qty: 1, valueMinor: 3350),
];

ReceiptView _receipt() => const ReceiptView(
  deals: [],
  localOrderId: 'order-1',
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 16850,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 16850,
  tipMinor: 0,
  amountTenderedMinor: 16850,
  changeMinor: 0,
  isCash: true,
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-12-04T10:05:00Z',
  payments: [],
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0,
);

// ── the core's split, stood in for ─────────────────────────────────────
//
// A plain stand-in for `serve_split.rs` so the sheet has something to draw.
// The real rule (and its rounding) is tested in the core and in
// madar-shared; nothing here is asserted as the rule.

String _name(String id) => _people.primary
    .firstWhere((p) => p.userId == id, orElse: () => _ahmed)
    .name;

List<ServeUnits> _of(ServeDraft d, String key) => [
  for (final l in d.lines)
    if (l.key == key) ...l.servedBy,
];

ServeDraft _with(
  ServeDraft d,
  String key,
  List<ServeUnits> served, {
  bool keepTips = false,
}) => ServeDraft(
  lines: [
    for (final l in d.lines)
      if (l.key != key) l,
    if (served.isNotEmpty) ServeDraftLine(key: key, servedBy: served),
  ],
  tips: keepTips ? d.tips : const [],
);

int _qty(List<ServeLine> lines, String key) =>
    lines.firstWhere((l) => l.key == key).qty;

int _given(ServeDraft d, String key) =>
    _of(d, key).fold(0, (sum, s) => sum + s.units);

ServeDraft _paint(
  List<ServeLine> lines,
  ServeDraft d,
  String key,
  String user,
) {
  final now = _of(d, key).where((s) => s.units > 0).toList();
  final theirs =
      now.length == 1 &&
      now.first.userId == user &&
      now.first.units == _qty(lines, key);
  return _with(d, key, [
    if (!theirs) ServeUnits(userId: user, units: _qty(lines, key)),
  ]);
}

ServeDraft _rest(List<ServeLine> lines, ServeDraft d, String user) {
  var out = d;
  for (final l in lines) {
    final left = l.qty - _given(out, l.key);
    if (left <= 0) continue;
    final served = _of(out, l.key);
    final mine = served.where((s) => s.userId == user).firstOrNull;
    out = _with(out, l.key, [
      for (final s in served)
        if (s.userId != user) s,
      ServeUnits(userId: user, units: (mine?.units ?? 0) + left),
    ]);
  }
  return out;
}

ServeDraft _setUnits(
  List<ServeLine> lines,
  ServeDraft d,
  String key,
  String user,
  int units,
) {
  final served = _of(d, key);
  final others = served
      .where((s) => s.userId != user)
      .fold(0, (sum, s) => sum + s.units);
  final held = units.clamp(0, _qty(lines, key) - others);
  final has = served.any((s) => s.userId == user);
  return _with(d, key, [
    for (final s in served)
      if (s.userId == user) ServeUnits(userId: user, units: held) else s,
    if (!has) ServeUnits(userId: user, units: held),
  ]);
}

List<ServePersonView> _peopleOf(List<ServeLine> lines, ServeDraft d) {
  final units = <String, int>{};
  final value = <String, int>{};
  for (final l in lines) {
    for (final s in _of(d, l.key)) {
      if (s.units <= 0) continue;
      units[s.userId] = (units[s.userId] ?? 0) + s.units;
      value[s.userId] =
          (value[s.userId] ?? 0) + l.valueMinor * s.units ~/ l.qty;
    }
  }
  final people = [
    for (final id in units.keys)
      ServePersonView(
        userId: id,
        name: _name(id),
        units: units[id]!,
        valueMinor: value[id]!,
      ),
  ];
  return people..sort((a, b) {
    final byValue = b.valueMinor.compareTo(a.valueMinor);
    return byValue != 0 ? byValue : a.userId.compareTo(b.userId);
  });
}

ServeDraft _setTip(
  List<ServeLine> lines,
  ServeDraft d,
  int tip,
  String user,
  int amount,
) {
  final shown = _view(lines, d, tip).tips;
  return ServeDraft(
    lines: d.lines,
    tips: [
      for (final t in shown)
        ServeTip(
          userId: t.userId,
          amountMinor: t.userId == user ? amount : t.amountMinor,
        ),
    ],
  );
}

ServeSplitView _view(List<ServeLine> lines, ServeDraft d, int tip) {
  final people = _peopleOf(lines, d);
  final lineViews = [
    for (final l in lines)
      ServeLineView(
        key: l.key,
        name: l.name,
        sizeLabel: l.sizeLabel,
        qty: l.qty,
        valueMinor: l.valueMinor,
        servedBy: [
          for (final s in _of(d, l.key))
            ServeUnitsView(
              userId: s.userId,
              name: _name(s.userId),
              units: s.units,
            ),
        ],
        unassigned: l.qty - _given(d, l.key),
      ),
  ];
  final left = lineViews.fold(0, (sum, l) => sum + l.unassigned);
  final split = people.length > 1;
  final total = people.fold(0, (sum, p) => sum + p.valueMinor);
  final stated = d.tips.length == people.length && d.tips.isNotEmpty;
  final tips = <ServeTipView>[];
  if (split && tip > 0) {
    var given = 0;
    for (var i = 0; i < people.length; i++) {
      final p = people[i];
      final amount = stated
          ? d.tips.firstWhere((t) => t.userId == p.userId).amountMinor
          : i == people.length - 1
          ? tip - given
          : tip * p.valueMinor ~/ total;
      given += amount;
      tips.add(
        ServeTipView(userId: p.userId, name: p.name, amountMinor: amount),
      );
    }
  }
  final tipsLeft = tips.isEmpty
      ? 0
      : tip - tips.fold<int>(0, (sum, t) => sum + t.amountMinor);
  return ServeSplitView(
    lines: lineViews,
    people: people,
    unassignedUnits: left,
    whole: left == 0,
    split: split,
    lead: people.isEmpty ? null : people.first.userId,
    tipMinor: tip,
    tips: tips,
    tipsLeftMinor: tipsLeft,
    ready: left == 0 && tipsLeft == 0,
  );
}

class _Fake implements MadarBridge {
  /// Every money call: which one, who it named, and the split it carried.
  final List<(Symbol, String?, ServeDraft?)> charged = [];

  /// Which lines call each split opened over.
  final List<Symbol> linesAsked = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => _session.role);
    if (can != null) return can;
    final picked = fakeTellerPickInvocation(invocation, _people);
    if (picked != null) return picked;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String);
    if (name == #serveLinesCart ||
        name == #serveLinesTicket ||
        name == #serveLinesDelivery) {
      linesAsked.add(name);
      return _lines;
    }
    if (name == #serveSplitView) {
      return _view(
        a[#lines] as List<ServeLine>,
        a[#draft] as ServeDraft,
        a[#tipMinor] as int,
      );
    }
    if (name == #serveSplitPaint) {
      return _paint(
        a[#lines] as List<ServeLine>,
        a[#draft] as ServeDraft,
        a[#key] as String,
        a[#userId] as String,
      );
    }
    if (name == #serveSplitRest) {
      return _rest(
        a[#lines] as List<ServeLine>,
        a[#draft] as ServeDraft,
        a[#userId] as String,
      );
    }
    if (name == #serveSplitSetUnits) {
      return _setUnits(
        a[#lines] as List<ServeLine>,
        a[#draft] as ServeDraft,
        a[#key] as String,
        a[#userId] as String,
        a[#units] as int,
      );
    }
    if (name == #serveSplitRemovePerson) {
      final d = a[#draft] as ServeDraft;
      final key = a[#key] as String;
      return _with(d, key, [
        for (final s in _of(d, key))
          if (s.userId != a[#userId]) s,
      ]);
    }
    if (name == #serveSplitSetTip) {
      return _setTip(
        a[#lines] as List<ServeLine>,
        a[#draft] as ServeDraft,
        a[#tipMinor] as int,
        a[#userId] as String,
        a[#amountMinor] as int,
      );
    }
    if (name == #canWaiveServiceCharge) return false;
    if (name == #cartRewardLines || name == #ticketRewardLines) {
      return const <RewardLineInput>[];
    }
    if (name == #isRtl) return false;
    if (name == #locale) return 'en';
    if (name == #currentSession) return _session;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        branchName: 'Rue',
        reconfiguring: false,
        configured: true,
      );
    }
    if (name == #orgLogoLocalPath) return null;
    if (name == #receiptFooter) return 'Thank you!';
    if (name == #availablePaymentMethods) {
      return Future<List<PaymentMethodView>>.value(_methods);
    }
    if (name == #listDiscounts) {
      return Future<List<DiscountView>>.value(const []);
    }
    if (name == #loyaltySettings) {
      return Future<LoyaltyProgrammeView>.value(
        const LoyaltyProgrammeView(
          enabled: false,
          mode: 'points',
          programName: '',
          balanceLabel: '',
        ),
      );
    }
    if (name == #cartDiscount) {
      return Future<CartDiscountView>.value(
        const CartDiscountView(kind: '', offMinor: 0),
      );
    }
    if (name == #cartDiscountId) return Future<String?>.value();
    if (name == #cartTotals) {
      return Future<CartTotals>.value(
        const CartTotals(
          itemCount: 4,
          subtotalMinor: 16850,
          discountMinor: 0,
          taxMinor: 0,
          serviceChargeMinor: 0,
          totalMinor: 16850,
        ),
      );
    }
    if (name == #cartLines) return Future<List<CartLineView>>.value(const []);
    if (name == #ownOpenTill) return _openTill;
    if (name == #currentTill) return Future<TillView?>.value(_openTill);
    if (name == #checkout) {
      final input = a[#input] as CheckoutInput;
      charged.add((name, input.soldBy, input.serveSplit));
      return Future<ReceiptView>.value(_receipt());
    }
    if (name == #settleTicket) {
      charged.add((name, a[#soldBy] as String?, a[#serveSplit] as ServeDraft?));
      return Future<String?>.value('order-9');
    }
    if (name == #deliveryFinalize) {
      charged.add((name, a[#soldBy] as String?, a[#serveSplit] as ServeDraft?));
      return Future<DeliveryFinalizeView>.value(
        const DeliveryFinalizeView(orderId: 'order-7', warnings: []),
      );
    }
    if (name == #orderReceiptView) return Future<ReceiptView>.value(_receipt());
    if (name == #splitRestHere) return 0;
    if (name == #splitAutoFill) return null;
    if (name == #tenderSummary) {
      final due = a[#dueMinor] as int;
      final tip = a[#tipMinor] as int;
      final tendered = a[#tenderedMinor] as int;
      return TenderSummaryView(
        chargeTotalMinor: due + tip,
        dueCashMinor: due,
        changeMinor: tendered > due ? tendered - due : 0,
        shortMinor: due > tendered ? due - tendered : 0,
        splitAllocatedMinor: 0,
        splitRemainingMinor: due,
        dueLabelKey: 'order.total',
        dueIsSubtotal: false,
        showsChange: true,
      );
    }
    if (name == #cashQuickTenders) return const <CashQuickTenderView>[];
    if (name == #formatMoney) {
      return ((a[#minor] as int) / 100).toStringAsFixed(2);
    }
    if (name == #decideBillDiscount) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    return null;
  }
}

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Fake bridge, {
  Size size = const Size(1194, 834),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: MadarTheme.light(),
          home: const _Host(),
        ),
      ),
    ),
  );
  return container;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _open(WidgetTester tester, ChargeTarget target) async {
  final host = tester.element(find.byType(_Host));
  // The outcome is not what these tests read.
  unawaited(showCharge(host, target, presentDoneCard: false));
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f, warnIfMissed: false);
  await _settle(tester);
}

/// Writes the current frame to `build/render/<name>.png` when rendering.
Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Finder _person(PickPerson p) => find.byKey(ValueKey('teller-pick-${p.userId}'));
Finder _line(String key) => find.byKey(ValueKey('serve-line-$key'));

/// The units a person's tile says they have in the split; null when it says
/// nothing.
String? _tileUnits(WidgetTester tester, PickPerson p) {
  final disc = find.byKey(ValueKey('teller-units-${p.userId}'));
  if (disc.evaluate().isEmpty) return null;
  return tester
      .widget<Text>(find.descendant(of: disc, matching: find.byType(Text)))
      .data;
}

Finder _divide(String key) => find.byKey(ValueKey('serve-divide-$key'));
Finder _counter(String key, PickPerson p) =>
    find.byKey(ValueKey('serve-units-$key-${p.userId}'));

final Finder _toggle = find.byKey(const ValueKey('serve-split-toggle'));
final Finder _panel = find.byKey(const ValueKey('serve-split-panel'));
final Finder _restButton = find.byKey(const ValueKey('serve-split-rest'));
final Finder _tips = find.byKey(const ValueKey('serve-split-tips'));
final Finder _tipProblem = find.byKey(
  const ValueKey('serve-split-tip-problem'),
);
final Finder _bar = find.byType(MadarMoneyBar);

bool _barEnabled(WidgetTester tester) =>
    tester.widget<MadarMoneyBar>(_bar).enabled;

String _who(WidgetTester tester, String key) => tester
    .widget<MadarClippedText>(find.byKey(ValueKey('serve-line-who-$key')))
    .data!;

WhoServingState _serving(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(ChargeSheet)),
).read(whoServingProvider);

/// Cash in hand for the whole bill, so only "Who's serving?" can lock it.
Future<void> _cashReady(WidgetTester tester, ProviderContainer c) async {
  c.read(checkoutProvider.notifier)
    ..selectMethod('cash')
    ..setTendered(16850);
  await _settle(tester);
}

/// A step key of a [MadarStepper] inside [counter] ("+ Mona" / "− Mona").
Finder _step(Finder counter, String label) =>
    find.descendant(of: counter, matching: find.bySemanticsLabel(label));

Map<String, List<(String, int)>> _carried(ServeDraft d) => {
  for (final l in d.lines)
    l.key: [
      for (final s in l.servedBy)
        if (s.units > 0) (s.userId, s.units),
    ],
};

void main() {
  setUpAll(_loadFonts);

  testWidgets('one tap on a person still credits the whole order', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    // The way into the split is there, closed, and nothing was asked of it.
    expect(_toggle, findsOneWidget);
    expect(_panel, findsNothing);
    expect(bridge.linesAsked, isEmpty);
    expect(_barEnabled(tester), isFalse);
    await _capture(tester, 'serve-split-1-closed');

    await _tap(tester, _person(_mona));
    expect(_barEnabled(tester), isTrue);
    await _tap(tester, _bar);
    expect(bridge.charged, hasLength(1));
    final (call, soldBy, split) = bridge.charged.single;
    expect((call, soldBy, split), (#checkout, 'u-mona', null));
  });

  testWidgets('split two people: tap a person, then what they served', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);

    await _tap(tester, _toggle);
    expect(_panel, findsOneWidget);
    expect(bridge.linesAsked, [#serveLinesCart]);
    // Nobody is active yet: the lines wait, and say so.
    expect(find.text(coreWord('charge.split_pick_first')), findsOneWidget);
    expect(_who(tester, 'latte'), coreWord('charge.split_no_one'));
    await _tap(tester, _line('latte'));
    expect(_who(tester, 'latte'), coreWord('charge.split_no_one'));
    expect(_barEnabled(tester), isFalse);
    await _capture(tester, 'serve-split-2-open');

    // Mona is active: the lattes are hers, all three.
    await _tap(tester, _person(_mona));
    expect(
      find.text(coreWord('charge.split_tap_hint').replaceAll('{name}', 'Mona')),
      findsOneWidget,
    );
    // The active person's tile counts from nothing; nobody else has a count.
    expect(_tileUnits(tester, _mona), '0');
    expect(_tileUnits(tester, _ahmed), isNull);
    await _tap(tester, _line('latte'));
    expect(_who(tester, 'latte'), 'Mona');
    expect(_tileUnits(tester, _mona), '3');
    // The cake still has nobody: the tender stays locked and says why.
    expect(_barEnabled(tester), isFalse);
    expect(
      find.text(coreWord('charge.split_unassigned').replaceAll('{count}', '1')),
      findsOneWidget,
    );
    await _capture(tester, 'serve-split-3-one-line-given');

    // Ahmed is active: the cake is his. Every unit has a person.
    await _tap(tester, _person(_ahmed));
    await _tap(tester, _line('cake'));
    expect(_who(tester, 'cake'), 'Ahmed');
    // Mona is no longer the active one and her tile still says she has three:
    // the active person never reads as the only one serving.
    expect(_tileUnits(tester, _mona), '3');
    expect(_tileUnits(tester, _ahmed), '1');
    expect(_barEnabled(tester), isTrue);
    expect(_restButton, findsNothing);
    await _capture(tester, 'serve-split-4-whole');

    await _tap(tester, _bar);
    final (call, soldBy, split) = bridge.charged.single;
    expect(call, #checkout);
    expect(soldBy, 'u-mona', reason: 'the largest share leads');
    expect(_carried(split!), {
      'latte': [('u-mona', 3)],
      'cake': [('u-ahmed', 1)],
    });
  });

  testWidgets('"Rest to" gives the active person what is still nobody\'s', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    await _tap(tester, _person(_sara));
    await _tap(tester, _toggle);
    // Whoever was tapped before the split opened is the active person.
    expect(_serving(tester).picked, 'u-sara');
    await _tap(tester, _line('cake'));
    expect(_barEnabled(tester), isFalse);

    await _tap(tester, _person(_ahmed));
    expect(
      find.text(coreWord('charge.split_rest_to').replaceAll('{name}', 'Ahmed')),
      findsOneWidget,
    );
    await _tap(tester, _restButton);
    expect(_who(tester, 'latte'), 'Ahmed');
    expect(_who(tester, 'cake'), 'Sara');
    expect(_barEnabled(tester), isTrue);
  });

  testWidgets('divide a 3x line between two people, by unit', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    await _tap(tester, _toggle);
    // Only a line of several units can be divided.
    expect(_divide('latte'), findsOneWidget);
    expect(_divide('cake'), findsNothing);

    await _tap(tester, _person(_mona));
    await _tap(tester, _restButton);
    expect(_barEnabled(tester), isTrue);

    // Divide the lattes: Mona's counter shows all three.
    await _tap(tester, _divide('latte'));
    expect(_counter('latte', _mona), findsOneWidget);
    expect(
      tester
          .widget<MadarStepper>(
            find.descendant(
              of: _counter('latte', _mona),
              matching: find.byType(MadarStepper),
            ),
          )
          .value,
      3,
    );
    // One fewer for Mona: a unit is nobody's, and the tender locks.
    await _tap(tester, _step(_counter('latte', _mona), '− Mona'));
    expect(
      find.text(coreWord('charge.split_left').replaceAll('{count}', '1')),
      findsOneWidget,
    );
    expect(_barEnabled(tester), isFalse);
    await _capture(tester, 'serve-split-5-divide-one-left');

    // Add Ahmed to the line (he is active), then give him that unit.
    await _tap(tester, _person(_ahmed));
    await _tap(tester, find.byKey(const ValueKey('serve-add-latte')));
    expect(_counter('latte', _ahmed), findsOneWidget);
    expect(_barEnabled(tester), isFalse, reason: 'his counter is at zero');
    await _tap(tester, _step(_counter('latte', _ahmed), '+ Ahmed'));
    expect(_who(tester, 'latte'), 'Mona 2 · Ahmed 1');
    expect(_barEnabled(tester), isTrue);
    // The line is full: neither counter can go up.
    final ahmed = tester.widget<MadarStepper>(
      find.descendant(
        of: _counter('latte', _ahmed),
        matching: find.byType(MadarStepper),
      ),
    );
    expect((ahmed.value, ahmed.max), (1, 1));
    await _capture(tester, 'serve-split-6-divided');

    await _tap(tester, _bar);
    final (_, soldBy, split) = bridge.charged.single;
    expect(soldBy, 'u-mona');
    expect(_carried(split!), {
      'latte': [('u-mona', 2), ('u-ahmed', 1)],
      'cake': [('u-mona', 1)],
    });
  });

  testWidgets('a tip on a split order is given out by person and must add up', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    await _tap(tester, _toggle);
    await _tap(tester, _person(_mona));
    await _tap(tester, _line('latte'));
    await _tap(tester, _person(_ahmed));
    await _tap(tester, _line('cake'));
    // No tip yet: no tip row.
    expect(_tips, findsNothing);

    container.read(checkoutProvider.notifier)
      ..openTip()
      ..setTip(1000);
    await _settle(tester);
    // Pre-filled by each person's items; it adds up, so the tender is open.
    expect(_tips, findsOneWidget);
    final view = _serving(tester).view!;
    expect(view.tips.map((t) => t.userId), ['u-mona', 'u-ahmed']);
    expect(view.tips.fold(0, (sum, t) => sum + t.amountMinor), 1000);
    expect(_tipProblem, findsNothing);
    expect(_barEnabled(tester), isTrue);
    await _capture(tester, 'serve-split-7-tip-prefilled');

    // The teller changes Ahmed's amount: it no longer adds up, the row says
    // by how much, and the tender locks.
    container.read(whoServingProvider.notifier).setTipFor('u-ahmed', 100);
    await _settle(tester);
    expect(_tipProblem, findsOneWidget);
    expect(_serving(tester).view!.tipsLeftMinor, isNot(0));
    expect(_barEnabled(tester), isFalse);
    await _tap(tester, _bar);
    expect(bridge.charged, isEmpty, reason: 'no tender while the tip is off');
    await _capture(tester, 'serve-split-8-tip-off');

    // Corrected: 9.00 / 1.00.
    container.read(whoServingProvider.notifier).setTipFor('u-mona', 900);
    await _settle(tester);
    expect(_tipProblem, findsNothing);
    expect(_barEnabled(tester), isTrue);
    await _tap(tester, _bar);
    final (_, _, split) = bridge.charged.single;
    expect(
      {for (final t in split!.tips) t.userId: t.amountMinor},
      {'u-mona': 900, 'u-ahmed': 100},
    );
  });

  testWidgets('closing the split is one person for the whole order again', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    await _tap(tester, _toggle);
    await _tap(tester, _person(_mona));
    await _tap(tester, _line('latte'));
    expect(_barEnabled(tester), isFalse);

    await _tap(tester, _toggle);
    expect(_panel, findsNothing);
    // Mona is still the person tapped: the whole order is hers.
    expect(_barEnabled(tester), isTrue);
    await _tap(tester, _bar);
    final (_, soldBy, split) = bridge.charged.single;
    expect((soldBy, split), ('u-mona', null));
  });

  testWidgets('a table bill and an online order split the same way', (
    tester,
  ) async {
    for (final (target, lines, call) in [
      (const ChargeTarget.bill(_ticket), #serveLinesTicket, #settleTicket),
      (
        const ChargeTarget.online(_online),
        #serveLinesDelivery,
        #deliveryFinalize,
      ),
    ]) {
      final bridge = _Fake();
      final container = await _mount(tester, bridge);
      await _open(tester, target);
      container.read(checkoutProvider.notifier).selectMethod('card');
      await _settle(tester);
      await _tap(tester, _toggle);
      expect(bridge.linesAsked, [lines]);
      await _tap(tester, _person(_sara));
      await _tap(tester, _line('latte'));
      await _tap(tester, _person(_ahmed));
      await _tap(tester, _line('cake'));
      expect(_barEnabled(tester), isTrue);
      await _tap(tester, _bar);
      final (rang, soldBy, split) = bridge.charged.single;
      expect((rang, soldBy), (call, 'u-sara'));
      expect(_carried(split!), {
        'latte': [('u-sara', 3)],
        'cake': [('u-ahmed', 1)],
      });
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    }
  });

  testWidgets('a phone lays the split out without overflow', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge, size: const Size(390, 844));
    await _open(tester, const ChargeTarget.cart());
    await _cashReady(tester, container);
    await _tap(tester, _toggle);
    await _tap(tester, _person(_mona));
    await _tap(tester, _restButton);
    await _tap(tester, _divide('latte'));
    await _tap(tester, _step(_counter('latte', _mona), '− Mona'));
    await _tap(tester, _person(_ahmed));
    await _tap(tester, find.byKey(const ValueKey('serve-add-latte')));
    await _tap(tester, _step(_counter('latte', _ahmed), '+ Ahmed'));
    container.read(checkoutProvider.notifier)
      ..openTip()
      ..setTip(1000);
    await _settle(tester);
    expect(_tips, findsOneWidget);
    await _capture(tester, 'serve-split-9-phone');
    // The people, with the split open: both say what they have.
    await tester.ensureVisible(find.text(coreWord('charge.who_serving')));
    await _settle(tester);
    expect(_tileUnits(tester, _mona), '3');
    expect(_tileUnits(tester, _ahmed), '1');
    await _capture(tester, 'serve-split-10-phone-people');
  });
}
