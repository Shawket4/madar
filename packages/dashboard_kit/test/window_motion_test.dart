// Every floating window drops away: a short slide and a fade together, and it
// opens from the same place (the web's lib/motion/recipes.ts, "drop away").
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_kit/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _frame = Duration(milliseconds: 20);

/// How faint the open window is, and how far from its place.
({double opacity, Offset moved}) _at(WidgetTester tester, Offset rest) {
  final window = find.byType(DashDropAway);
  final fade = tester.widget<FadeTransition>(
    find.descendant(of: window, matching: find.byType(FadeTransition)).first,
  );
  final m = tester
      .widget<Transform>(
        find.descendant(of: window, matching: find.byType(Transform)).first,
      )
      .transform;
  expect(m.getMaxScaleOnAxis(), 1, reason: 'nothing scales');
  final moved = tester.getTopLeft(find.byKey(_inside)) - rest;
  return (opacity: fade.opacity.value, moved: moved);
}

const _inside = ValueKey('inside');
Widget _body(BuildContext _) =>
    const SizedBox(key: _inside, height: 80, child: Text('Inside'));

typedef _Window = ({
  String name,
  String lang,
  Offset away,
  int open,
  int close,
  Widget Function() page,
});

Widget _button(void Function(BuildContext) open) => Scaffold(
  body: Center(
    child: Builder(
      builder: (context) =>
          DashButton(label: 'Open', onPressed: () => open(context)),
    ),
  ),
);

Widget _menu(Alignment place, DashPopoverController c) => Scaffold(
  body: Align(
    alignment: place,
    child: DashPopover(
      controller: c,
      anchor: (_, c) => DashButton(label: 'Open', onPressed: c.toggle),
      content: (context, _) => _body(context),
    ),
  ),
);

void main() {
  final windows = <_Window>[
    (
      name: 'dialog',
      lang: 'en',
      away: const Offset(0, 22),
      open: 220,
      close: 160,
      page: () => _button(
        (c) => DashDialog.show<void>(
          c,
          builder: (c) => DashDialog(title: 'T', children: [_body(c)]),
        ),
      ),
    ),
    for (final (lang, x) in [('en', 60.0), ('ar', -60.0)])
      (
        name: 'side panel',
        lang: lang,
        away: Offset(x, 0),
        open: 220,
        close: 220,
        page: () => _button(
          (c) => DashSidePanel.show<void>(
            c,
            builder: (c) => DashSurface(title: 'T', body: _body(c)),
          ),
        ),
      ),
    for (final (name, place, y) in [
      ('menu under its trigger', Alignment.topCenter, 8.0),
      ('menu over its trigger', Alignment.bottomCenter, -8.0),
    ])
      (
        name: name,
        lang: 'en',
        away: Offset(0, y),
        open: 160,
        close: 160,
        page: () => _menu(place, DashPopoverController()),
      ),
  ];

  Future<Offset> opened(WidgetTester tester, _Window w) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return tester.getTopLeft(find.byKey(_inside));
  }

  /// Closes it as a person does: outside it.
  Future<void> close(WidgetTester tester, _Window w) async {
    await tester.tapAt(Offset(w.lang == 'ar' ? 1400 : 20, 450));
    await tester.pump();
  }

  for (final w in windows) {
    testWidgets('${w.name} ${w.lang}: opens and drops away', (tester) async {
      await pumpDashApp(tester, w.page(), lang: w.lang);
      await tester.tap(find.text('Open'));
      await tester.pump();
      final opening = <({double opacity, Offset moved})>[];
      for (var ms = 0; ms < w.open; ms += 20) {
        await tester.pump(_frame);
        if (ms + 20 < w.open) opening.add(_at(tester, Offset.zero));
      }
      await tester.pumpAndSettle();
      final rest = tester.getTopLeft(find.byKey(_inside));
      for (final (i, f) in opening.indexed) {
        final t = DashWindowMotion.openCurve.transform((i + 1) * 20 / w.open);
        expect(f.opacity, closeTo(t, 0.001), reason: 'opening, frame $i');
        expect(
          (f.moved - rest - w.away * (1 - t)).distance,
          lessThan(0.1),
          reason: 'opening, frame $i',
        );
      }

      await close(tester, w);
      for (var ms = 20; ms < w.close; ms += 20) {
        await tester.pump(_frame);
        final f = _at(tester, rest);
        final gone = DashWindowMotion.closeCurve.transform(ms / w.close);
        expect(f.opacity, closeTo(1 - gone, 0.001), reason: 'at $ms ms');
        expect((f.moved - w.away * gone).distance, lessThan(0.1));
      }
      await tester.pump(_frame);
      await tester.pump(_frame);
      expect(find.byKey(_inside), findsNothing, reason: 'gone in ${w.close}');
    });

    testWidgets('${w.name} ${w.lang}: closing, it never moves before it '
        'starts to fade', (tester) async {
      await pumpDashApp(tester, w.page(), lang: w.lang);
      final rest = await opened(tester, w);
      await close(tester, w);
      var faded = false;
      while (find.byKey(_inside).evaluate().isNotEmpty) {
        final f = _at(tester, rest);
        if (f.moved.distance > 0.01) {
          expect(f.opacity, lessThan(1), reason: 'moved ${f.moved}');
          faded = true;
        }
        await tester.pump(const Duration(milliseconds: 4));
      }
      expect(faded, isTrue);
    });

    testWidgets('${w.name} ${w.lang}: under reduced motion it only fades', (
      tester,
    ) async {
      await pumpDashApp(tester, w.page(), lang: w.lang, reducedMotion: true);
      final rest = await opened(tester, w);
      await close(tester, w);
      await tester.pump(const Duration(milliseconds: 80));
      final f = _at(tester, rest);
      expect(f.moved, Offset.zero);
      expect(f.opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 81));
      await tester.pump();
      expect(find.byKey(_inside), findsNothing);
    });
  }

  testWidgets('a confirm is a dialog', (tester) async {
    await pumpDashApp(
      tester,
      _button((c) => dashConfirm(c, title: 'Delete it?', verb: 'Delete')),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final w = tester.widget<DashDropAway>(find.byType(DashDropAway));
    expect(w.motion(), DashWindowMotion.dialog);
  });

  testWidgets('a menu that is leaving takes no tap, and opened again turns '
      'back without a jump', (tester) async {
    final c = DashPopoverController();
    var taps = 0;
    await pumpDashApp(
      tester,
      Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: DashPopover(
            controller: c,
            anchor: (_, c) => DashButton(label: 'Open', onPressed: c.toggle),
            content: (_, _) => GestureDetector(
              onTap: () => taps++,
              child: const SizedBox(key: _inside, height: 80, child: Text('x')),
            ),
          ),
        ),
      ),
    );
    c.open();
    await tester.pumpAndSettle();
    final rest = tester.getTopLeft(find.byKey(_inside));
    c.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(rest + const Offset(20, 40));
    expect(taps, 0);
    final before = _at(tester, rest);
    c.open();
    await tester.pump();
    final after = _at(tester, rest);
    expect(after.opacity, closeTo(before.opacity, 0.01));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_inside));
    expect(taps, 1);
  });
}
