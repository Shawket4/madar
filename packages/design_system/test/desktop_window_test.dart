// A Windows (or macOS) till worked with a mouse, in the windows a computer
// really gives (owner, 2026-12-09: "stuff out of reach and can't be scrolled
// to"): which layout a short, wide window gets, the mouse wheel over a
// sideways strip, and the rail in a window shorter than its tabs.

import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the layout of a computer window', () {
    // Maximised windows, logical pixels: a 1366 x 768 laptop at 100% and at
    // 125% (Windows' default for it), a 1280 x 720 window, a 4:3 till.
    const windows = {
      'laptop 100%': Size(1366, 697),
      'laptop 125%': Size(1093, 557),
      'opened 1280 x 720': Size(1264, 681),
      '1024 x 768 till': Size(1024, 697),
    };
    for (final MapEntry(key: name, value: size) in windows.entries) {
      test('$name is a tablet on Windows, macOS and Linux', () {
        for (final p in [
          TargetPlatform.windows,
          TargetPlatform.macOS,
          TargetPlatform.linux,
        ]) {
          expect(MadarLayout.fromSize(size, platform: p), MadarLayout.tablet);
          expect(
            MadarSizeClass.fromSize(size, platform: p),
            MadarSizeClass.desktop,
          );
        }
      });
    }

    test('a narrow or very short computer window is still a phone', () {
      for (final size in const [
        Size(899, 700),
        Size(1366, 439),
        Size(700, 1000),
      ]) {
        expect(
          MadarLayout.fromSize(size, platform: TargetPlatform.windows),
          MadarLayout.phone,
          reason: '$size',
        );
      }
    });

    test('phones and tablets keep the shortest-side rule', () {
      // A phone turned sideways is a phone; an iPad in portrait a tablet.
      expect(
        MadarLayout.fromSize(
          const Size(932, 430),
          platform: TargetPlatform.iOS,
        ),
        MadarLayout.phone,
      );
      expect(
        MadarLayout.fromSize(
          const Size(1093, 557),
          platform: TargetPlatform.android,
        ),
        MadarLayout.phone,
      );
      expect(
        MadarLayout.fromSize(
          const Size(834, 1194),
          platform: TargetPlatform.iOS,
        ),
        MadarLayout.tablet,
      );
    });

    testWidgets('of(context) follows the running platform', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(1093, 557)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late MadarLayout seen;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            seen = MadarLayout.of(context);
            return const SizedBox();
          },
        ),
      );
      expect(seen, MadarLayout.tablet);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('the mouse wheel over a sideways strip', () {
    Future<(ScrollController, ScrollController)> strip(
      WidgetTester tester, {
      TextDirection dir = TextDirection.ltr,
    }) async {
      final chips = ScrollController();
      final page = ScrollController();
      addTearDown(chips.dispose);
      addTearDown(page.dispose);
      await tester.pumpWidget(
        MaterialApp(
          scrollBehavior: const MadarScrollBehavior(),
          home: Directionality(
            textDirection: dir,
            child: ListView(
              controller: page,
              children: [
                SizedBox(
                  height: 60,
                  child: ListView.builder(
                    key: const ValueKey('strip'),
                    controller: chips,
                    scrollDirection: Axis.horizontal,
                    itemCount: 30,
                    itemBuilder: (_, i) =>
                        SizedBox(width: 120, child: Text('chip $i')),
                  ),
                ),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      );
      return (chips, page);
    }

    Future<void> wheel(WidgetTester tester, Offset at, Offset delta) async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(mouse.scroll(delta));
      await tester.pump();
    }

    testWidgets('turning the wheel down moves the strip toward its end', (
      tester,
    ) async {
      final (chips, page) = await strip(tester);
      final at = tester.getCenter(find.byKey(const ValueKey('strip')));
      await wheel(tester, at, const Offset(0, 100));
      expect(chips.offset, 100, reason: 'the strip moved');
      expect(page.offset, 0, reason: 'the page did not');
      await wheel(tester, at, const Offset(0, -40));
      expect(chips.offset, 60);
    });

    testWidgets('an Arabic strip moves toward its end too', (tester) async {
      final (chips, page) = await strip(tester, dir: TextDirection.rtl);
      await wheel(
        tester,
        tester.getCenter(find.byKey(const ValueKey('strip'))),
        const Offset(0, 100),
      );
      expect(chips.offset, 100);
      expect(page.offset, 0);
    });

    testWidgets('every chip can be reached with the wheel alone', (
      tester,
    ) async {
      final (chips, _) = await strip(tester);
      final at = tester.getCenter(find.byKey(const ValueKey('strip')));
      // Turn until the last chip is in view; past that the wheel would go on
      // to the page (the next test).
      var turns = 0;
      while (chips.offset < chips.position.maxScrollExtent && turns < 100) {
        await wheel(tester, at, const Offset(0, 100));
        turns++;
      }
      expect(chips.offset, chips.position.maxScrollExtent);
      expect(turns, lessThan(100));
      expect(find.text('chip 29'), findsOneWidget);
    });

    testWidgets('at its end the wheel goes on to the page', (tester) async {
      final (chips, page) = await strip(tester);
      final at = tester.getCenter(find.byKey(const ValueKey('strip')));
      await wheel(tester, at, const Offset(0, -100));
      expect(chips.offset, 0, reason: 'already at its start');
      // Up at the start: nothing to do here, so the page has it (and is at
      // its own top); down past the strip's end likewise reaches the page.
      chips.jumpTo(chips.position.maxScrollExtent);
      await tester.pump();
      await wheel(tester, at, const Offset(0, 100));
      expect(page.offset, 100);
    });

    testWidgets('a trackpad or a sideways tilt is left to the strip', (
      tester,
    ) async {
      final (chips, _) = await strip(tester);
      final at = tester.getCenter(find.byKey(const ValueKey('strip')));
      await wheel(tester, at, const Offset(80, 0));
      expect(chips.offset, 80, reason: "the list's own handler");
    });
  });

  group('the rail in a short window', () {
    Future<void> rail(WidgetTester tester, double height) async {
      tester.view
        ..physicalSize = Size(800, height)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: MadarTheme.light(),
          home: Scaffold(
            body: Row(
              children: [
                MadarRail(
                  tabs: [
                    for (final (i, label) in [
                      'Sell',
                      'Floor',
                      'Queue',
                      'Orders',
                      'Till',
                    ].indexed)
                      MadarTab(
                        key: 'tab$i',
                        label: label,
                        glyph: MadarGlyph.list,
                      ),
                  ],
                  selectedIndex: 0,
                  onSelect: (_) {},
                  person: const MadarPerson(name: 'Sara Ahmed', initial: 'S'),
                ),
                const Expanded(child: SizedBox()),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('shorter than its tabs, it scrolls: nothing cut, nothing '
        'out of reach', (tester) async {
      await rail(tester, 360);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final scroll = find.byKey(const ValueKey('madar-rail-scroll'));
      expect(scroll, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Till'),
        80,
        scrollable: find.descendant(
          of: scroll,
          matching: find.byType(Scrollable),
        ),
      );
      expect(tester.getRect(find.text('Till')).bottom, lessThanOrEqualTo(360));
    });

    testWidgets('tall enough, the person stands at its foot', (tester) async {
      await rail(tester, 900);
      expect(tester.takeException(), isNull);
      final who = tester.getRect(find.byType(MadarAvatar).first);
      expect(who.bottom, greaterThan(800), reason: 'pushed to the foot');
    });
  });
}
