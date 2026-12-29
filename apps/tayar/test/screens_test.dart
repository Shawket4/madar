// Every screen in both languages, on the phones riders carry, with large
// letters, in the dark, on a tablet and on its side: nothing may be cut or run
// over. With
//   flutter test test/screens_test.dart --dart-define=MADAR_RENDER=true
// it also writes build/shots/<lang>-<device>-<name>.png.
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/map.dart';
import 'package:tayar/screens/scan_camera.dart';
import 'package:tayar/widgets/widgets.dart';

import 'fake/fake_tayar.dart';
import 'support.dart';

typedef Device = ({
  Size size,
  ThemeChoice theme,
  double text,
  EdgeInsets inset,
});

const EdgeInsets _bars = EdgeInsets.only(top: 24, bottom: 16);

const Map<String, Device> devices = {
  '360x640': (
    size: Size(360, 640),
    theme: ThemeChoice.light,
    text: 1,
    inset: EdgeInsets.only(top: 24),
  ),
  '360x800': (
    size: Size(360, 800),
    theme: ThemeChoice.light,
    text: 1,
    inset: _bars,
  ),
  '390x844': (
    size: Size(390, 844),
    theme: ThemeChoice.light,
    text: 1,
    inset: EdgeInsets.only(top: 47, bottom: 34),
  ),
  'dark': (
    size: Size(390, 844),
    theme: ThemeChoice.dark,
    text: 1,
    inset: EdgeInsets.only(top: 47, bottom: 34),
  ),
  'text130': (
    size: Size(360, 800),
    theme: ThemeChoice.light,
    text: 1.3,
    inset: _bars,
  ),
  'text150': (
    size: Size(360, 800),
    theme: ThemeChoice.light,
    text: 1.5,
    inset: _bars,
  ),
  // More than the app goes along with.
  'text200': (
    size: Size(360, 640),
    theme: ThemeChoice.light,
    text: 2,
    inset: EdgeInsets.only(top: 24),
  ),
  'tablet': (
    size: Size(1180, 820),
    theme: ThemeChoice.light,
    text: 1,
    inset: _bars,
  ),
  'sideways': (
    size: Size(844, 390),
    theme: ThemeChoice.light,
    text: 1,
    inset: EdgeInsets.only(left: 47, right: 47, bottom: 21),
  ),
};

/// The least room, the largest letters, the least height, and the rail.
const hard = {'360x640', 'text150', 'text200', 'sideways', 'tablet'};

void main() {
  setUpAll(loadFonts);

  for (final lang in ['en', 'ar']) {
    testWidgets('the number to call, large on the narrowest phone · $lang', (
      t,
    ) async {
      final a = Walk(t, core: FakeTayar(lang: lang));
      await a.start(
        size: const Size(320, 640),
        theme: ThemeChoice.light,
        text: 1.5,
        inset: _bars,
      );
      await a.open('D42');
      await a.shot('$lang-320-text150-20-order-cash');
      await a.finish();
    });

    for (final MapEntry(key: name, value: d) in devices.entries) {
      // Where the hard ones hold, the roomy ones do: those are for looking at.
      if (!render && !hard.contains(name)) continue;
      final at = '$lang-$name';
      Future<Walk> open(
        WidgetTester t, {
        FakeTayar? core,
        FakeRinger? ringer,
        Widget? scan,
        bool map = false,
      }) async {
        final a = Walk(
          t,
          core: core ?? FakeTayar(lang: lang),
          ringer: ringer,
          scan: scan,
          map: map,
        );
        await a.start(
          size: d.size,
          theme: d.theme,
          text: d.text,
          inset: d.inset,
        );
        return a;
      }

      testWidgets('connecting · $at', (t) async {
        final core = FakeTayar(lang: lang, connected: false);
        final a = await open(t, core: core, scan: const TillInView());
        await a.shot('$at-00-scan');
        core.answers = const Duration(seconds: 2);
        a.show(goodCode.replaceFirst('#', '?'));
        await a.frames(8);
        await a.shot('$at-01-connecting');
        await a.frames(60);
        await a.shot('$at-02-not-a-code');
        await a.tapKey('paste');
        await a.shot('$at-03-paste');
        await a.finish();
      });

      testWidgets('disconnected, and a camera that will not open · $at', (
        t,
      ) async {
        final core = FakeTayar(lang: lang, connected: false)..ended = true;
        final a = await open(
          t,
          core: core,
          scan: CameraProblem(
            CameraIs.blocked,
            onAgain: () {},
            onSettings: () {},
          ),
        );
        await a.shot('$at-04-ended');
        core
          ..untold = true
          ..changed();
        await a.frames();
        await a.shot('$at-05-the-shop-does-not-know');
        await a.finish();
      });

      testWidgets('an evening · $at', (t) async {
        final a = await open(t);
        final core = a.core;
        await a.shot('$at-10-list');
        await a.open('D42');
        await a.shot('$at-20-order-cash');
        await a.tapKey('delivered');
        await a.shot('$at-30-how-paid');
        await a.tapKey('method-instapay');
        // A number pad comes up with the field, and the Done bar it wears.
        await a.tapKey('in-part', then: d.size.height * .38);
        await a.type('100');
        await a.shot('$at-31-in-part');
        await a.type('285');
        await a.shot('$at-32-not-a-part');
        await a.type('140');
        await a.keys(0);
        await a.tapKey('say');
        await a.shot('$at-11-one-said');
        await a.open('D43');
        await a.shot('$at-21-order-paid');
        await a.tapKey('delivered');
        await a.shot('$at-33-paid');
        await a.tapKey('say');
        core.lose();
        await a.open('D44');
        await a.shot('$at-22-order-long');
        await a.tapKey('not-delivered');
        await a.shot('$at-34-what-happened');
        core.refuse = TayarError(a.w('tayar.err.gone'));
        await a.tapKey('reason-no_answer');
        await a.shot('$at-35-refused');
        core.refuse = null;
        await a.tapKey('reason-no_answer');
        await a.shot('$at-12-all-said');
        await a.quiet();
        await a.shot('$at-13-no-signal');
        await a.tapOn(a.say('tayar.cash.title').last);
        await a.shot('$at-40-cash');
        await a.tapOn(a.say('tayar.orders.title').last);
        await a.fix('D44');
        await a.shot('$at-38-change-not-sent');
        await a.tapKey('fix-open');
        await a.shot('$at-28-order-not-sent');
        await a.back();
        await a.fix('D42');
        await a.shot('$at-36-change');
        await a.tapKey('fix-open');
        await a.shot('$at-23-order-said');
        await a.finish();
      });

      testWidgets('typed in the other language · $at', (t) async {
        final a = await open(
          t,
          core: FakeTayar(lang: lang, typed: 'other'),
        );
        await a.shot('$at-17-typed-otherwise');
        await a.open('D44');
        await a.shot('$at-27-order-typed-otherwise');
        await a.finish();
      });

      testWidgets('an order with its map · $at', (t) async {
        final a = await open(t, map: true);
        await a.open('D42');
        await a.reach(find.byType(MapCard));
        await a.shot('$at-26-order-map');
        await a.finish();
      });

      testWidgets('the shop changes the bag · $at', (t) async {
        final a = await open(t);
        final core = a.core..cancel('D43');
        await a.frames();
        await a.shot('$at-14-cancelled');
        await a.open('D43');
        await a.shot('$at-24-order-cancelled');
        await a.back();
        await a.open('D42');
        await a.tapKey('delivered');
        core.cancel('D42');
        await a.frames();
        await a.shot('$at-37-cancelled-under-the-sheet');
        await a.tapOn(a.say('tayar.close').last);
        core.takeAway('D42');
        await a.frames();
        await a.shot('$at-25-order-gone');
        await a.finish();
      });

      testWidgets('the cash on the way round · $at', (t) async {
        final a = await open(t);
        final core = a.core
          ..give(
            Bag(
              'D45',
              name: ('Nour', 'نور'),
              total: 9000,
              address: ('5 A, El Yasmin 4', '5 أ، الياسمين 4'),
            ),
          );
        await a.frames();
        await a.quiet();
        await a.tapOn(a.say('tayar.cash.title').last);
        await a.shot('$at-42-cash-still-out');
        await core.say(
          core.bag('D42').id,
          const DoorWord(delivered: true, method: 'cash'),
        );
        await a.frames();
        await a.shot('$at-43-cash-and-still-out');
        // The shop cancels what was handed over, and is switched off.
        core
          ..cancel('D42')
          ..silence = 'tayar.err.shop_off'
          ..lose();
        await a.quiet();
        await a.shot('$at-44-cash-in-the-pocket');
        await a.tapOn(a.say('tayar.orders.title').last);
        await a.shot('$at-18-in-the-pocket');
        core
          ..pocket.clear()
          ..online = true
          ..full = true
          ..bag('D43').word = const DoorWord(delivered: true, sent: false)
          ..changed();
        await a.frames();
        await a.shot('$at-19-phone-full');
        await a.finish();
      });

      testWidgets('nothing in hand, and the receipts · $at', (t) async {
        final a = await open(
          t,
          core: FakeTayar(
            lang: lang,
            bags: [],
            counted: 9,
            counts: [
              receipt(64000, 4, 22 * 60 + 14),
              receipt(97500, 5, 18 * 60 + 5, by: ('Hany', 'هاني'), short: 500),
            ],
          ),
        );
        await a.shot('$at-15-none');
        a.core
          ..newerUrl = 'https://downloads.madar-pos.cloud/tayar'
          ..changed();
        await a.frames();
        await a.reach(a.say('tayar.newer'));
        await t.ensureVisible(a.say('tayar.newer'));
        await a.frames();
        await a.shot('$at-29-newer');
        await a.tapOn(a.say('tayar.cash.title').last);
        await a.shot('$at-41-receipts');
        await a.finish();
      });

      testWidgets('waiting with a phone that will not ring · $at', (t) async {
        final a = await open(
          t,
          core: FakeTayar(lang: lang, bags: []),
          ringer: FakeRinger(on: false),
        );
        await a.shot('$at-16-silent');
        await a.finish();
      });

      testWidgets('settings · $at', (t) async {
        final a = await open(t, ringer: FakeRinger(on: false));
        await a.tapOn(find.byType(MadarAvatar).first);
        await a.shot('$at-50-settings');
        a.core
          ..newerUrl = 'https://downloads.madar-pos.cloud/tayar'
          ..changed();
        await a.frames();
        final newer = find.descendant(
          of: find.byType(SheetFrame),
          matching: a.say('tayar.newer'),
        );
        await t.ensureVisible(newer);
        await a.frames();
        await a.shot('$at-52-settings-newer');
        a.core
          ..newerUrl = null
          ..online = false
          ..bag('D42').word = const DoorWord(
            delivered: true,
            method: 'cash',
            sent: false,
          )
          ..changed();
        await a.tapKey('leave');
        await a.shot('$at-51-leave');
        await a.finish();
      });
    }
  }
}

/// What the camera sees at the counter: the till's screen with the code on it.
class TillInView extends StatelessWidget {
  const TillInView({super.key});

  @override
  Widget build(BuildContext context) => const Stack(
    fit: StackFit.expand,
    children: [
      CustomPaint(painter: _Till()),
      CameraCorners(),
    ],
  );
}

class _Till extends CustomPainter {
  const _Till();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF3B4A4F),
    );
    final side = size.shortestSide * .52;
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box.inflate(20), const Radius.circular(12)),
      Paint()..color = Colors.white,
    );
    const n = 29;
    final cell = side / n;
    final ink = Paint()..color = const Color(0xFF101820);
    bool eye(int x, int y) {
      for (final (ex, ey) in [(0, 0), (n - 7, 0), (0, n - 7)]) {
        final dx = x - ex;
        final dy = y - ey;
        if (dx < -1 || dx > 7 || dy < -1 || dy > 7) continue;
        final ring = [dx, dy, 6 - dx, 6 - dy].reduce((a, b) => a < b ? a : b);
        return ring == 0 || ring >= 2;
      }
      return (x * 7 + y * 13 + x * y * 3 + (x ^ y) * 5) % 11 < 5;
    }

    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!eye(x, y)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            box.left + x * cell,
            box.top + y * cell,
            cell + .3,
            cell + .3,
          ),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Till old) => false;
}
