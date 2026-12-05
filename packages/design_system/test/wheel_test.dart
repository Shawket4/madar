// MadarWheel: the vertical number wheel (a coffee dose in grams). It shows
// the stops it is handed and reports the one it rests on; it never works a
// value out. Drag, mouse wheel, keys, a tap on a neighbour and the screen
// reader's increase / decrease all land on a stop.

import 'dart:ui' show PointerDeviceKind, SemanticsAction, SemanticsActionEvent;

import 'package:design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const List<String> _stops = ['0', '2.5', '5', '7.5', '10', '12.5', '15'];

class _Host extends StatelessWidget {
  const _Host({required this.start, this.reduceMotion = false});
  final int start;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: MadarTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: child!,
    ),
    home: Scaffold(
      body: Center(child: _Dial(start: start)),
    ),
  );
}

class _Dial extends StatefulWidget {
  const _Dial({required this.start});
  final int start;

  @override
  State<_Dial> createState() => _DialState();
}

class _DialState extends State<_Dial> {
  late int index = widget.start;
  final List<int> seen = [];

  void move(int to) => setState(() => index = to);

  @override
  Widget build(BuildContext context) => MadarWheel(
    labels: _stops,
    index: index,
    suffix: 'g',
    semanticLabel: 'Coffee',
    onChanged: (i) {
      seen.add(i);
      setState(() => index = i);
    },
  );
}

_DialState _state(WidgetTester tester) =>
    tester.state<_DialState>(find.byType(_Dial));

void main() {
  testWidgets('it rests on the stop it is given and shows its neighbours', (
    tester,
  ) async {
    await tester.pumpWidget(const _Host(start: 2));
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
    expect(find.text('2.5'), findsOneWidget);
    expect(find.text('7.5'), findsOneWidget);
    // The unit word is said once, beside the chosen stop.
    expect(find.text('g'), findsOneWidget);
    expect(_state(tester).seen, isEmpty, reason: 'showing is not choosing');
  });

  testWidgets('a drag lands on a stop, never between two', (tester) async {
    await tester.pumpWidget(const _Host(start: 2));
    await tester.pumpAndSettle();
    // A little over one row up: the wheel settles ON the next stop.
    await tester.drag(
      find.byType(MadarWheel),
      const Offset(0, -(MadarWheel.rowExtent + 9)),
    );
    await tester.pumpAndSettle();
    expect(_state(tester).index, 3);
    final controller = tester
        .widget<ListWheelScrollView>(find.byType(ListWheelScrollView))
        .controller!;
    expect(controller.offset, closeTo(3 * MadarWheel.rowExtent, 0.5));
  });

  testWidgets('a drag past the end stops at the last stop', (tester) async {
    await tester.pumpWidget(const _Host(start: 5));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(MadarWheel), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(_state(tester).index, _stops.length - 1);
  });

  // Owner, 2026-12-05: a notch jumped two or three stops (of 0.5 g). Mouse
  // wheels send very different amounts per notch (Windows ~100, a fine wheel
  // a few points at a time): one notch is one stop, whatever it sends.
  testWidgets('each notch of a mouse wheel moves it exactly one stop', (
    tester,
  ) async {
    await tester.pumpWidget(const _Host(start: 2));
    await tester.pumpAndSettle();
    final pointer = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(MadarWheel)));
    for (final notch in [100.0, 53.0, 120.0]) {
      final before = _state(tester).index;
      await tester.sendEventToBinding(pointer.scroll(Offset(0, notch)));
      await tester.pumpAndSettle();
      expect(_state(tester).index, before + 1, reason: 'a notch of $notch');
    }
    // Back up one notch.
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
    await tester.pumpAndSettle();
    expect(_state(tester).index, 4);
    // Three quick notches, before the first has finished turning: three stops.
    for (var n = 0; n < 3; n++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pumpAndSettle();
    expect(_state(tester).index, 1);
    // A fine wheel's small movements add up to one stop.
    for (var n = 0; n < 4; n++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 8)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(_state(tester).index, 2);
  });

  testWidgets('a mouse pressed and dragged turns it', (tester) async {
    await tester.pumpWidget(const _Host(start: 2));
    await tester.pumpAndSettle();
    final at = tester.getCenter(find.byType(MadarWheel));
    final mouse = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    for (var y = 0; y < 2 * MadarWheel.rowExtent; y += 8) {
      await mouse.moveBy(const Offset(0, -8));
      await tester.pump();
    }
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_state(tester).index, 4);
  });

  testWidgets('the arrow keys step it, Home and End go to the ends', (
    tester,
  ) async {
    await tester.pumpWidget(const _Host(start: 2, reduceMotion: true));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_state(tester).index, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_state(tester).index, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(_state(tester).index, _stops.length - 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_state(tester).index, _stops.length - 1, reason: 'no stop past it');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_state(tester).index, 0);
  });

  testWidgets('a press on the wheel takes the keys', (tester) async {
    await tester.pumpWidget(const _Host(start: 2, reduceMotion: true));
    await tester.pumpAndSettle();
    // On the chosen row: nothing moves, the wheel now has the focus.
    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();
    expect(_state(tester).index, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_state(tester).index, 3);
  });

  testWidgets('a tap on a neighbour moves to it', (tester) async {
    await tester.pumpWidget(const _Host(start: 2, reduceMotion: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7.5'));
    await tester.pumpAndSettle();
    expect(_state(tester).index, 3);
  });

  testWidgets('it follows a stop set from outside without reporting it', (
    tester,
  ) async {
    await tester.pumpWidget(const _Host(start: 2, reduceMotion: true));
    await tester.pumpAndSettle();
    _state(tester).move(5);
    await tester.pumpAndSettle();
    final controller =
        tester
                .widget<ListWheelScrollView>(find.byType(ListWheelScrollView))
                .controller!
            as FixedExtentScrollController;
    expect(controller.selectedItem, 5);
    expect(_state(tester).seen, isEmpty, reason: 'the owner already knows');
  });

  testWidgets('a screen reader hears the name and the amount, and can step', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const _Host(start: 2, reduceMotion: true));
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.bySemanticsLabel('Coffee'));
    expect(node.value, '5 g');
    expect(node.increasedValue, '7.5 g');
    expect(node.decreasedValue, '2.5 g');
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.increase,
        nodeId: node.id,
        viewId: tester.view.viewId,
      ),
    );
    await tester.pumpAndSettle();
    expect(_state(tester).index, 3);
    handle.dispose();
  });

  testWidgets('one stop is a wheel that cannot move', (tester) async {
    var moved = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: Center(
            child: MadarWheel(
              labels: const ['7'],
              index: 0,
              semanticLabel: 'Coffee',
              onChanged: (_) => moved = true,
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.byType(MadarWheel), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);
    expect(moved, isFalse);
  });
}
