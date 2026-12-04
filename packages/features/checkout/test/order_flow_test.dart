// The order flow on the till's screens: the strip of orders not handed over
// yet, one tap to hand over (with Undo), and "hand over all" after a bill is
// charged. Which orders wait, which are late and what a tap does are the
// core's; these pin what the screens show and send.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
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
);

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

void main() {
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

  testWidgets('a chip names the order, its step and its wait; a tap hands '
      'it over, with Undo', (tester) async {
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

    await tester.tap(find.byKey(const ValueKey('flow-chip:u1')));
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

  testWidgets('a late order turns to the warning colour and says so; an '
      'online order is shown but not tappable', (tester) async {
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
    await tester.tap(
      find.byKey(const ValueKey('flow-chip:online')),
      warnIfMissed: false,
    );
    await tester.pump();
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
}
