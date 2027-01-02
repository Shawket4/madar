// The order flow on the till's screens: the strip of orders not handed over
// yet, one tap to hand over (with Undo), and "hand over all" after a bill is
// charged. Which orders wait, which are late and what a tap does are the
// core's; these pin what the screens show and send.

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

FlowUnitView _unit(
  String id, {
  String kind = 'counter',
  String step = 'preparing',
  String? number,
  String? customer,
  String? table,
  int? round,
  String? token,
  String? ticket,
  int waitedSeconds = 120,
  bool late = false,
  bool onTheWay = false,
  bool canHandOver = true,
  bool canReopen = false,
  String? items,
  bool needsServePick = false,
  String? chargerName,
  List<FlowLineView> lines = const [],
  String? orderNote,
}) => FlowUnitView(
  id: id,
  kind: kind,
  step: step,
  openTicketId: ticket,
  trackToken: token,
  displayNumber: number,
  customerName: customer,
  tableLabel: table,
  roundNumber: round,
  startedAtMs: 0,
  onTheWay: onTheWay,
  waitedSeconds: waitedSeconds,
  late_: late,
  canHandOver: canHandOver,
  canReopen: canReopen,
  queued: false,
  needsServePick: needsServePick,
  chargerName: chargerName,
  items: items,
  lines: lines,
  orderNote: orderNote,
);

const _mona = '00000000-0000-0000-0000-00000000a001';

String _pickWords(ServePickInput p) => p.charger
    ? 'charger'
    : p.person != null
    ? 'person=${p.person}'
    : 'split';

class _Fake implements MadarBridge {
  _Fake({this.enabled = true, this.units = const [], this.arabic = false});

  final bool enabled;
  final bool arabic;
  List<FlowUnitView> units;

  /// What the screens sent, in order.
  final sent = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String, arabic: arabic);
    if (name == #orderFlowSettings) {
      return FlowSettings(
        enabled: enabled,
        receiptQr: false,
        lateAfterMinutes: 10,
        undoToastSeconds: 6,
      );
    }
    if (name == #orderFlowUnits) return units;
    if (name == #orderFlowOpenOfTicket) {
      return units.where((u) => u.openTicketId == a[#ticketId]).toList();
    }
    if (name == #orderFlowHandOver) {
      sent.add('hand_over:${a[#unitId]}');
      return Future<void>.value();
    }
    if (name == #orderFlowReopen) {
      sent.add('reopen:${a[#unitId]}');
      return Future<void>.value();
    }
    if (name == #orderFlowCloseAll) {
      sent.add('close_all:${a[#trackToken]}');
      return Future<void>.value();
    }
    if (name == #orderFlowHandOverPick) {
      sent.add('pick:${a[#unitId]}:${_pickWords(a[#pick] as ServePickInput)}');
      return Future<void>.value();
    }
    if (name == #orderFlowCloseAllPick) {
      sent.add(
        'close_all_pick:${a[#trackToken]}:'
        '${_pickWords(a[#pick] as ServePickInput)}',
      );
      return Future<void>.value();
    }
    if (name == #tellerPick) {
      return const TellerPick(
        required_: false,
        requiredOnline: true,
        atHandover: true,
        mode: PickMode.all,
        primary: [
          PickPerson(userId: _mona, name: 'Mona'),
          PickPerson(userId: 'k', name: 'Karim'),
        ],
        more: [],
      );
    }
    if (name == #serveLinesFlowUnit || name == #serveLinesFlowBill) {
      return const <ServeLine>[];
    }
    return null;
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _Fake bridge,
  Widget child,
) async {
  late ProviderContainer container;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
      child: MaterialApp(
        theme: MadarTheme.light(),
        locale: bridge.arabic ? const Locale('ar') : const Locale('en'),
        builder: (context, child) => Directionality(
          textDirection: bridge.arabic ? TextDirection.rtl : TextDirection.ltr,
          child: child!,
        ),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  child,
                  const Expanded(child: SizedBox(key: ValueKey('rest'))),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// Loads the design system's Plex faces so the pictures render real type.
Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then<ByteData>(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// An order with everything a drink can carry, and enough lines to scroll.
FlowUnitView _rich() => _unit(
  'rich',
  number: '6FF-52',
  customer: 'marco nagy',
  items: '1× House Classic (Iced), 2× House Classic (Double), 1× Karak Tea',
  orderNote: 'Call the name at the window',
  lines: [
    const FlowLineView(
      qty: 1,
      name: 'House Classic',
      sizeLabel: 'Iced',
      details: [
        'Sugar: Medium',
        'Oat milk',
        'Extra shot ×2',
        'Caramel drizzle',
        'خالي من اللاكتوز والسكر المضاف بالكامل مع حليب جوز الهند',
      ],
      note: 'very hot, in a glass cup',
    ),
    const FlowLineView(
      qty: 2,
      name: 'House Classic',
      sizeLabel: 'Double',
      details: ['Coffee 17.5 g', 'Sugar: Mazboot (1 tsp)'],
    ),
    for (var i = 0; i < 6; i++)
      FlowLineView(
        qty: i + 1,
        name: i.isEven ? 'Karak Tea' : 'قهوة تركية',
        details: const ['Cardamom', 'Less sugar'],
        note: i == 3 ? 'no lid' : null,
      ),
  ],
);

Future<void> _shootSheet(
  WidgetTester tester, {
  required bool arabic,
  required Size size,
  required String name,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final bridge = _Fake(units: [_rich()], arabic: arabic);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
        child: MaterialApp(
          theme: MadarTheme.light(),
          locale: Locale(arabic ? 'ar' : 'en'),
          builder: (context, child) => Directionality(
            textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: FlowUnitSheet(unit: _rich()),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');

  // Each piece of the order is on the sheet (the long list scrolls inside it).
  expect(find.byKey(const ValueKey('flow-unit-items')), findsOneWidget);
  expect(find.byKey(const ValueKey('flow-unit-line-0')), findsOneWidget);
  expect(find.textContaining(MadarFormat.times(1)), findsWidgets);
  expect(find.textContaining('House Classic (Iced)'), findsOneWidget);
  expect(find.textContaining('Sugar: Medium'), findsOneWidget);
  expect(find.textContaining('Extra shot ×2'), findsOneWidget);
  expect(find.textContaining('خالي من اللاكتوز'), findsOneWidget);
  expect(find.textContaining('very hot, in a glass cup'), findsOneWidget);
  final scroll = find.byKey(const ValueKey('flow-unit-sheet:rich'));
  await tester.drag(scroll, const Offset(0, -2000));
  await tester.pump();
  expect(find.byKey(const ValueKey('flow-unit-order-note')), findsOneWidget);
  expect(find.textContaining('Call the name at the window'), findsOneWidget);
  expect(
    find.textContaining(coreWord('flow.order_note', arabic: arabic)),
    findsOneWidget,
  );
  await tester.drag(scroll, const Offset(0, 2000));
  await tester.pump();

  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  // Screenshots only when asked for (MADAR_SHOTS_DIR): CI has no such folder.
  final shots = Platform.environment['MADAR_SHOTS_DIR'];
  if (shots == null || shots.isEmpty) return;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(shots)..createSync(recursive: true);
    File(
      '${dir.path}/handover-$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadFonts);

  for (final (name, arabic, size) in [
    ('en-phone', false, const Size(412, 915)),
    ('ar-phone', true, const Size(412, 915)),
    ('en-tablet', false, const Size(1280, 800)),
    ('ar-tablet', true, const Size(1280, 800)),
  ]) {
    testWidgets('the handover sheet lists every line in full ($name)', (
      tester,
    ) async {
      await _shootSheet(tester, arabic: arabic, size: size, name: name);
    });
  }

  testWidgets('a unit without lines keeps the one-line items text', (
    tester,
  ) async {
    final bridge = _Fake();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: Scaffold(
            body: FlowUnitSheet(unit: _unit('old', items: '1× Latte')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1× Latte'), findsOneWidget);
    expect(find.byKey(const ValueKey('flow-unit-line-0')), findsNothing);
  });

  testWidgets('a dine-in round shows each line with its options and note', (
    tester,
  ) async {
    final bridge = _Fake();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: Scaffold(
            body: FlowUnitSheet(
              unit: _unit(
                'round-1',
                kind: 'round',
                ticket: 't-1',
                round: 1,
                table: 'T4',
                lines: const [
                  FlowLineView(
                    qty: 1,
                    name: 'House Classic',
                    sizeLabel: 'Iced',
                    details: ['Sugar: Mazboot (1 tsp)', 'Oat milk'],
                    note: 'no ice, glass cup',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('flow-unit-line-0')), findsOneWidget);
    expect(find.textContaining('House Classic (Iced)'), findsOneWidget);
    expect(find.textContaining('Sugar: Mazboot (1 tsp)'), findsOneWidget);
    expect(find.textContaining('no ice, glass cup'), findsOneWidget);
  });

  testWidgets('takes no room while the switch is off or nothing waits', (
    tester,
  ) async {
    for (final bridge in [
      _Fake(enabled: false, units: [_unit('u1', number: '7')]),
      _Fake(),
    ]) {
      await _pump(tester, bridge, const FlowStrip());
      expect(find.byKey(const ValueKey('flow-strip')), findsNothing);
      expect(tester.getSize(find.byType(FlowStrip)).height, 0);
    }
  });

  testWidgets('a chip names the order, its step and its wait; a long press '
      'hands it over, with Undo', (tester) async {
    final bridge = _Fake(
      units: [
        _unit('u1', number: '7', customer: 'Sara', waitedSeconds: 185),
        _unit(
          'u2',
          kind: 'round',
          step: 'ready',
          table: 'T5',
          round: 2,
          waitedSeconds: 60,
        ),
      ],
    );
    final container = await _pump(tester, bridge, const FlowStrip());
    expect(tester.getSize(find.byType(FlowStrip)).height, kFlowStripHeight);
    expect(find.text('#7 · Sara'), findsOneWidget);
    expect(find.text('Preparing · 3 min'), findsOneWidget);
    expect(find.text('T5 · Round 2'), findsOneWidget);
    expect(find.text('Ready · 1 min'), findsOneWidget);

    await tester.longPress(find.byKey(const ValueKey('flow-chip:u1')));
    await tester.pump();
    expect(bridge.sent, ['hand_over:u1']);
    final toast = container.read(appToastProvider);
    expect(toast?.text, 'Handed over');
    expect(toast?.actionLabel, 'Undo');
    expect(toast?.seconds, 6, reason: "madar-flow's undo time, via the core");
    container.read(appToastProvider.notifier).runAction();
    await tester.pump();
    expect(bridge.sent, ['hand_over:u1', 'reopen:u1']);
  });

  testWidgets('a tap opens the order: what it holds, and Hand over; '
      'nothing is handed over until that is pressed', (tester) async {
    final bridge = _Fake(
      units: [
        _unit(
          'u1',
          number: '7',
          customer: 'Sara',
          waitedSeconds: 185,
          items: '2× Latte (Large), 1× Cake',
        ),
      ],
    );
    final container = await _pump(tester, bridge, const FlowStrip());
    await tester.tap(find.byKey(const ValueKey('flow-chip:u1')));
    await tester.pumpAndSettle();
    expect(bridge.sent, isEmpty, reason: 'a tap only opens it');
    final sheet = find.byKey(const ValueKey('flow-unit-sheet:u1'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('#7 · Sara')),
      findsOneWidget,
    );
    expect(find.text('2× Latte (Large), 1× Cake'), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('3 min')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('flow-unit-hand-over')));
    await tester.pumpAndSettle();
    expect(bridge.sent, ['hand_over:u1']);
    expect(sheet, findsNothing, reason: 'the sheet closes behind it');
    expect(container.read(appToastProvider)?.actionLabel, 'Undo');
  });

  testWidgets('a late order turns to the warning colour and says so; an '
      'online order opens but is never handed over here', (tester) async {
    final bridge = _Fake(
      units: [
        _unit('late', number: '3', late: true, waitedSeconds: 780),
        _unit(
          'online',
          kind: 'online',
          step: 'ready',
          number: 'D-9',
          onTheWay: true,
          canHandOver: false,
        ),
      ],
    );
    await _pump(tester, bridge, const FlowStrip());
    final colors = MadarTheme.light().extension<MadarColors>()!;
    final chip = tester.widget<Material>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('flow-chip:late')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(chip.color, colors.warningBg);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('flow-chip:late'))).label,
      contains('Late'),
    );
    expect(find.text('On the way · 2 min'), findsOneWidget);
    // It opens like any other, with no Hand over: online orders are handed
    // over on their own screen.
    await tester.tap(find.byKey(const ValueKey('flow-chip:online')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('flow-unit-sheet:online')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('flow-unit-hand-over')), findsNothing);
    expect(bridge.sent, isEmpty, reason: 'online orders have their own screen');
  });

  testWidgets('Arabic: the same strip, right to left', (tester) async {
    final bridge = _Fake(
      arabic: true,
      units: [
        _unit('u1', number: '7'),
        _unit('u2', number: '8'),
      ],
    );
    await _pump(tester, bridge, const FlowStrip());
    expect(find.text('قيد التحضير · 2 د'), findsNWidgets(2));
    final first = tester.getTopLeft(find.byKey(const ValueKey('flow-chip:u1')));
    final second = tester.getTopLeft(
      find.byKey(const ValueKey('flow-chip:u2')),
    );
    expect(first.dx, greaterThan(second.dx), reason: 'oldest at the start');
  });

  testWidgets('hand over all: offered while rounds of the charged bill '
      'wait, and names the bill', (tester) async {
    final bridge = _Fake(
      units: [
        _unit('r1', kind: 'round', ticket: 't-1', token: 'tok-1', round: 1),
        _unit('r2', kind: 'round', ticket: 't-1', token: 'tok-1', round: 2),
        _unit('other', kind: 'round', ticket: 't-2', token: 'tok-2'),
      ],
    );
    await _pump(tester, bridge, const FlowCloseAllButton(ticketId: 't-1'));
    expect(find.text('Hand over all · 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flow-close-all')));
    await tester.pump();
    expect(bridge.sent, ['close_all:tok-1']);

    await _pump(tester, bridge, const FlowCloseAllButton(ticketId: 't-9'));
    expect(find.byKey(const ValueKey('flow-close-all')), findsNothing);
    await _pump(
      tester,
      _Fake(enabled: false),
      const FlowCloseAllButton(ticketId: 't-1'),
    );
    expect(find.byKey(const ValueKey('flow-close-all')), findsNothing);
  });

  group('more orders than the strip shows', () {
    List<FlowUnitView> many(int n) => [
      for (var i = 1; i <= n; i++)
        _unit('u$i', number: '${40 + i}', customer: 'Guest $i'),
    ];

    testWidgets('one waiting: its chip is the whole story, no All', (
      tester,
    ) async {
      await _pump(tester, _Fake(units: many(1)), const FlowStrip());
      expect(find.byKey(const ValueKey('flow-all')), findsNothing);
    });

    testWidgets('twelve waiting in a window that shows four: All 12 stands '
        'inside the window, and its list holds every one, each with Hand '
        'over', (tester) async {
      tester.view
        ..physicalSize = const Size(900, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bridge = _Fake(units: many(12));
      await _pump(tester, bridge, const FlowStrip());
      final all = find.byKey(const ValueKey('flow-all'));
      expect(all, findsOneWidget);
      expect(find.text('All 12'), findsOneWidget);
      final rect = tester.getRect(all);
      expect(rect.right, lessThanOrEqualTo(900), reason: 'never past the edge');
      expect(rect.left, greaterThanOrEqualTo(0));
      // The strip itself cannot show them all.
      expect(find.byKey(const ValueKey('flow-chip:u12')), findsNothing);

      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('flow-all-sheet')), findsOneWidget);
      expect(find.text('Waiting to be handed over · 12'), findsOneWidget);
      final list = find.byKey(const ValueKey('flow-all-list'));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('flow-all-row:u12')),
        200,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('flow-all-hand-over:u12')));
      await tester.pump();
      expect(bridge.sent, ['hand_over:u12']);
    });

    testWidgets('a row of the list opens that order', (tester) async {
      await _pump(tester, _Fake(units: many(3)), const FlowStrip());
      await tester.tap(find.byKey(const ValueKey('flow-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('flow-all-row:u2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('flow-unit-sheet:u2')), findsOneWidget);
    });

    testWidgets('Arabic: the count and the list in Arabic, right to left', (
      tester,
    ) async {
      await _pump(
        tester,
        _Fake(units: many(5), arabic: true),
        const FlowStrip(),
      );
      expect(find.text('الكل 5'), findsOneWidget);
      final all = tester.getRect(find.byKey(const ValueKey('flow-all')));
      final strip = tester.getRect(find.byKey(const ValueKey('flow-strip')));
      expect(
        all.right,
        lessThanOrEqualTo(strip.left),
        reason: 'at the end side',
      );
      await tester.tap(find.byKey(const ValueKey('flow-all')));
      await tester.pumpAndSettle();
      expect(find.text('في انتظار التسليم · 5'), findsOneWidget);
    });
  });

  group('who served it, asked at the handover', () {
    testWidgets('Hand over waits for who served it; a person rides the tap, '
        'with Undo', (tester) async {
      final bridge = _Fake(
        units: [
          _unit('u1', number: '7', needsServePick: true, chargerName: 'Sara'),
        ],
      );
      final container = await _pump(tester, bridge, const FlowStrip());
      await tester.tap(find.byKey(const ValueKey('flow-chip:u1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('serve-pick')), findsOneWidget);
      expect(find.text('Who served this?'), findsOneWidget);
      expect(find.text('Pick who served it to hand it over.'), findsOneWidget);
      expect(find.text('Who charged: Sara'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('flow-unit-hand-over')));
      await tester.pumpAndSettle();
      expect(bridge.sent, isEmpty, reason: 'nobody named yet');

      await tester.tap(find.text('Mona'));
      await tester.pumpAndSettle();
      expect(find.text('Pick who served it to hand it over.'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('flow-unit-hand-over')));
      await tester.pumpAndSettle();
      expect(bridge.sent, ['pick:u1:person=$_mona']);
      expect(find.byKey(const ValueKey('flow-unit-sheet:u1')), findsNothing);
      expect(container.read(appToastProvider)?.actionLabel, 'Undo');
    });

    testWidgets('"Who charged" credits whoever took the money', (tester) async {
      final bridge = _Fake(
        units: [
          _unit('u1', number: '7', needsServePick: true, chargerName: 'Sara'),
        ],
      );
      await _pump(tester, bridge, const FlowStrip());
      await tester.tap(find.byKey(const ValueKey('flow-chip:u1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('serve-pick-charger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('flow-unit-hand-over')));
      await tester.pumpAndSettle();
      expect(bridge.sent, ['pick:u1:charger']);
    });

    testWidgets('a long press opens the sheet instead of handing over', (
      tester,
    ) async {
      final bridge = _Fake(
        units: [_unit('u1', number: '7', needsServePick: true)],
      );
      await _pump(tester, bridge, const FlowStrip());
      await tester.longPress(find.byKey(const ValueKey('flow-chip:u1')));
      await tester.pumpAndSettle();
      expect(bridge.sent, isEmpty);
      expect(find.byKey(const ValueKey('flow-unit-sheet:u1')), findsOneWidget);
      expect(
        find.text('Whoever charges the bill'),
        findsOneWidget,
        reason: 'no charger named: a round or a bill',
      );
    });

    testWidgets('hand over all asks once for every waiting round', (
      tester,
    ) async {
      final bridge = _Fake(
        units: [
          for (final r in [1, 2])
            _unit(
              'r$r',
              kind: 'round',
              table: 'T5',
              round: r,
              ticket: 't-1',
              token: 'tok',
              needsServePick: true,
            ),
        ],
      );
      await _pump(tester, bridge, const FlowCloseAllButton(ticketId: 't-1'));
      await tester.tap(find.byKey(const ValueKey('flow-close-all')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('serve-pick-close-all-sheet')),
        findsOneWidget,
      );
      expect(bridge.sent, isEmpty);
      await tester.tap(find.byKey(const ValueKey('serve-pick-close-all')));
      await tester.pumpAndSettle();
      expect(bridge.sent, isEmpty, reason: 'nobody named yet');
      await tester.tap(find.byKey(const ValueKey('serve-pick-charger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('serve-pick-close-all')));
      await tester.pumpAndSettle();
      expect(bridge.sent, ['close_all_pick:tok:charger']);
    });
  });
}
