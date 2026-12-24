// MadarSheet behavior — presentation, the drag-dismiss contract, and the
// translation clamp (an underdamped spring must never lift the
// bottom-anchored card above rest and flash the screen behind it).
import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _screen = Size(500, 900);

Finder get _card =>
    find.ancestor(of: find.text('CONTENT'), matching: find.byType(ClipRRect));

/// Pump [frames] 16ms frames, asserting the card's top never rises above
/// [restTop] (the clamp contract) whenever the card is on stage.
Future<double> _pumpTrackingTop(
  WidgetTester tester,
  int frames, {
  required double restTop,
}) async {
  var minTop = double.infinity;
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (_card.evaluate().isEmpty) continue;
    final top = tester.getTopLeft(_card).dy;
    if (top < minTop) minTop = top;
    expect(
      top,
      greaterThanOrEqualTo(restTop - 0.001),
      reason: 'sheet rose above rest on frame $i — overshoot clamp broken',
    );
  }
  return minTop;
}

Future<GlobalKey<NavigatorState>> _pumpHost(WidgetTester tester) async {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      theme: MadarTheme.light(),
      navigatorKey: navKey,
      home: const ColoredBox(color: Color(0xFF112233)),
    ),
  );
  return navKey;
}

/// The handle's drag strip — the sheet page's own GestureDetector (index 0
/// is the scrim's).
Finder get _handle => find.byType(GestureDetector).at(1);

void main() {
  group('tablet pop-up', tabletPopupTests);

  testWidgets('presents to the sized rest position', (tester) async {
    final navKey = await _pumpHost(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        builder: (_) => const Center(child: Text('CONTENT')),
      ),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // SheetSize.auto: 88% of the 900 container → top at 108.
    expect(tester.getTopLeft(_card).dy, moreOrLessEquals(108, epsilon: 0.1));
  });

  testWidgets('released drag below threshold springs back without rising '
      'above rest', (tester) async {
    final navKey = await _pumpHost(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        builder: (_) => const Center(child: Text('CONTENT')),
      ),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final restTop = tester.getTopLeft(_card).dy;

    // Drag down 120px (< 28% of the ~792 sheet) and release.
    final gesture = await tester.startGesture(tester.getCenter(_handle));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await gesture.up();

    // Track the whole spring-back — the clamp must hold every frame.
    await _pumpTrackingTop(tester, 90, restTop: restTop);
    expect(
      tester.getTopLeft(_card).dy,
      moreOrLessEquals(restTop, epsilon: 0.5),
    );
  });

  testWidgets('drag past the 28% threshold dismisses and resolves the '
      'future', (tester) async {
    final navKey = await _pumpHost(tester);
    var resolved = false;
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        builder: (_) => const Center(child: Text('CONTENT')),
      ).then((_) => resolved = true),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final gesture = await tester.startGesture(tester.getCenter(_handle));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 40)); // 320px > 28% of 792
      await tester.pump();
    }
    await gesture.up();
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(resolved, isTrue);
    expect(find.text('CONTENT'), findsNothing);
  });

  testWidgets('scrim tap dismisses', (tester) async {
    final navKey = await _pumpHost(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        builder: (_) => const Center(child: Text('CONTENT')),
      ),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.tapAt(const Offset(250, 30)); // above the card
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('CONTENT'), findsNothing);
  });

  testWidgets('maybePop delivers the result after the slide-out', (
    tester,
  ) async {
    final navKey = await _pumpHost(tester);
    String? result;
    unawaited(
      showMadarSheet<String>(
        navKey.currentContext!,
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).maybePop('tender'),
            child: const Text('CONTENT'),
          ),
        ),
      ).then((r) => result = r),
    );
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.tap(find.text('CONTENT'));
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(result, 'tender');
  });

  // The floor's "Take an order": close the sheet and push the next screen in
  // the same tap. The sheet's delayed pop must complete the SHEET — it used to
  // pop whatever was on top, taking the new screen down and leaving a dead
  // scrim over the app.
  for (final surface in ['sheet', 'drawer']) {
    testWidgets('a $surface closed as the next screen is pushed removes only '
        'itself', (tester) async {
      final navKey = await _pumpHost(tester);
      String? result = 'unset';
      final shown = surface == 'sheet'
          ? showMadarSheet<String>(
              navKey.currentContext!,
              builder: (_) => const Text('CONTENT'),
            )
          : showMadarDrawer<String>(
              navKey.currentContext!,
              builder: (_) => const Text('CONTENT'),
            );
      unawaited(shown.then((r) => result = r));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      MadarSheet.close(tester.element(find.text('CONTENT')), 'picked');
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TextButton(onPressed: () {}, child: const Text('NEXT')),
          ),
        ),
      );
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      expect(find.text('NEXT'), findsOneWidget, reason: 'next screen stays');
      expect(find.text('CONTENT', skipOffstage: false), findsNothing);
      expect(result, 'picked');
      expect(tester.takeException(), isNull);
      navKey.currentState!.pop();
      await tester.pump(const Duration(milliseconds: 600));
      expect(navKey.currentState!.canPop(), isFalse, reason: 'nothing left');
    });
  }

  testWidgets('a dialog closed while something is open over it closes itself, '
      'with its result', (tester) async {
    final navKey = await _pumpHost(tester);
    String? result = 'unset';
    unawaited(
      showMadarDialogSurface<String>(
        navKey.currentContext!,
        pageBuilder: (_) => const Text('CONTENT'),
      ).then((r) => result = r),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final content = tester.element(find.text('CONTENT'));
    navKey.currentState!.push(
      MaterialPageRoute<int>(builder: (_) => const Text('OVER')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    MadarSheet.close(content, 'paid');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(result, 'paid');
    expect(find.text('OVER'), findsOneWidget);
    expect(find.text('CONTENT', skipOffstage: false), findsNothing);
  });
}

// On a tablet (and anything bigger) a sheet is a centred pop-up, not a card
// rising from the bottom edge: the same presenter, the same dismissal.
Future<GlobalKey<NavigatorState>> _pumpTablet(
  WidgetTester tester, {
  Size size = const Size(1080, 810),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      theme: MadarTheme.light(),
      navigatorKey: navKey,
      home: const ColoredBox(color: Color(0xFF112233)),
    ),
  );
  return navKey;
}

Future<void> _settle(WidgetTester tester, [int frames = 120]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void tabletPopupTests() {
  testWidgets('on a tablet a hugging sheet is a centred pop-up with no '
      'handle', (tester) async {
    final navKey = await _pumpTablet(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        size: SheetSize.hug,
        builder: (_) => const SizedBox(height: 200, child: Text('CONTENT')),
      ),
    );
    await _settle(tester);
    final rect = tester.getRect(_card);
    expect(rect.center.dx, moreOrLessEquals(540, epsilon: 0.5));
    expect(rect.center.dy, moreOrLessEquals(405, epsilon: 0.5));
    expect(rect.width, moreOrLessEquals(600, epsilon: 0.5));
    // It hugs: the content and a little air, never the old 88% slab.
    expect(rect.height, lessThan(260));
    // Clear of every edge, all four corners round.
    expect(rect.bottom, lessThan(810 - 20));
    final clip = tester.widget<ClipRRect>(_card.first);
    expect(clip.borderRadius, BorderRadius.circular(Radii.sheet));
    expect(find.byKey(const ValueKey('sheet-handle')), findsNothing);
  });

  testWidgets('on a tablet a full-size sheet is a centred card, capped', (
    tester,
  ) async {
    final navKey = await _pumpTablet(tester, size: const Size(1366, 1024));
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        builder: (_) => const Center(child: Text('CONTENT')),
      ),
    );
    await _settle(tester);
    final rect = tester.getRect(_card);
    expect(rect.center.dy, moreOrLessEquals(512, epsilon: 0.5));
    expect(rect.height, moreOrLessEquals(760, epsilon: 0.5));
  });

  testWidgets('a pop-up never slides: it is at rest from its first frame', (
    tester,
  ) async {
    final navKey = await _pumpTablet(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        size: SheetSize.hug,
        builder: (_) => const SizedBox(height: 200, child: Text('CONTENT')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final early = tester.getRect(_card).center;
    await _settle(tester);
    final rest = tester.getRect(_card).center;
    expect((early - rest).distance, lessThan(1));
  });

  testWidgets('a narrow pop-up keeps a margin from the window', (tester) async {
    final navKey = await _pumpTablet(tester, size: const Size(620, 900));
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        size: SheetSize.hug,
        builder: (_) => const SizedBox(height: 200, child: Text('CONTENT')),
      ),
    );
    await _settle(tester);
    final rect = tester.getRect(_card);
    expect(rect.left, greaterThanOrEqualTo(24));
    expect(rect.right, lessThanOrEqualTo(620 - 24));
  });

  testWidgets('a pop-up closes on a tap outside, on Escape, and from its '
      'content with a result', (tester) async {
    final navKey = await _pumpTablet(tester);
    Future<String?> open() => showMadarSheet<String>(
      navKey.currentContext!,
      size: SheetSize.hug,
      builder: (context) => SizedBox(
        height: 200,
        child: TextButton(
          onPressed: () => MadarSheet.close(context, 'picked'),
          child: const Text('CONTENT'),
        ),
      ),
    );

    unawaited(open());
    await _settle(tester);
    await tester.tapAt(const Offset(40, 40));
    await _settle(tester, 90);
    expect(find.text('CONTENT'), findsNothing);

    unawaited(open());
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester, 90);
    expect(find.text('CONTENT'), findsNothing);

    String? result;
    unawaited(open().then((r) => result = r));
    await _settle(tester);
    await tester.tap(find.text('CONTENT'));
    await _settle(tester, 90);
    expect(result, 'picked');
  });

  testWidgets('the keyboard lifts a pop-up: it centres in what is left', (
    tester,
  ) async {
    final navKey = await _pumpTablet(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        size: SheetSize.hug,
        builder: (_) => const SizedBox(height: 200, child: Text('CONTENT')),
      ),
    );
    await _settle(tester);
    final rect = tester.getRect(_card);
    expect(rect.bottom, lessThanOrEqualTo(810 - 300));
    expect(rect.center.dy, moreOrLessEquals(255, epsilon: 0.5));
  });

  testWidgets('a phone keeps the bottom sheet and its handle', (tester) async {
    final navKey = await _pumpHost(tester);
    unawaited(
      showMadarSheet<void>(
        navKey.currentContext!,
        size: SheetSize.hug,
        builder: (_) => const SizedBox(height: 200, child: Text('CONTENT')),
      ),
    );
    await _settle(tester);
    expect(tester.getRect(_card).bottom, moreOrLessEquals(900, epsilon: 0.5));
    expect(find.byKey(const ValueKey('sheet-handle')), findsOneWidget);
  });
}
