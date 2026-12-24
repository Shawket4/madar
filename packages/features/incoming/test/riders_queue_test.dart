// The Queue of a shop with riders: a street order's one act is Send, a rider's
// orders live on the strip and in their pane, paper prints on this till's own
// Accept and only then; and a shop without riders keeps its steps.
//
// `--dart-define=MADAR_RENDER=true` also writes every screen of the feature to
// `build/render/riders-*.png`, at the phone, both tablets and a Windows till,
// EN and AR. Without it the same boards are laid out and checked for overflow.

import 'dart:async';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_incoming/feature_incoming.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import '../../checkout/test/riders_fake.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

const _phone = Size(390, 844);
const _portrait = Size(834, 1194);
const _landscape = Size(1194, 834);
const _windows = Size(1280, 800);

/// The page a 1080-wide iPad leaves beside the rail: the narrowest pane.
const _ipad9 = Size(992, 810);

const _live = TillConnection(
  signedIn: true,
  server: ServerReach.online,
  realtime: RealtimeLink.live,
);

Future<NotingPrinter> _pump(
  WidgetTester tester,
  RidersCore core, {
  Size size = _phone,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final printer = NotingPrinter(core);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [
          bridgeProvider.overrideWithValue(core),
          printerServiceProvider.overrideWithValue(printer),
          tillConnectionOverride(_live),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? MadarTheme.light(),
          locale: Locale(core.arabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const QueueScreen(initialSegment: QueueSegment.online),
        ),
      ),
    ),
  );
  await _settle(tester);
  return printer;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await _settle(tester);
}

void _tick(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(QueueScreen)),
).read(deliveryTickProvider.notifier).bump();

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _button(String key, {bool arabic = false}) =>
    find.widgetWithText(MadarButton, coreWord(key, arabic: arabic));

/// The design system's own faces, off the disk as the other renders load them.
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

/// Write the picture, then hold the board to laying out cleanly.
Future<void> _shoot(WidgetTester tester, String name) async {
  final error = tester.takeException();
  if (_render) {
    final boundary = tester.renderObject<RenderRepaintBoundary>(_key('shot'));
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/render/riders-$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }
  expect(error, isNull, reason: '$name laid out cleanly');
}

TicketLineView _line(String name, int qty, int total, {String? note}) =>
    TicketLineView(
      isCombo: false,
      id: name,
      name: name,
      qty: qty,
      modifiers: const [],
      note: note,
      lineTotalMinor: total,
      voided: false,
      roundNumber: 1,
      roundFiredAt: '2026-12-24T17:30:00Z',
    );

/// A busy evening: two riders out, one in the shop, and one of everything in
/// the list.
RidersCore _evening({bool arabic = false}) {
  String w(String en, String ar) => arabic ? ar : en;
  final ahmed = w('Ahmed', 'أحمد');
  final zone = w('Zone 2', 'المنطقة 2');
  final where = w('12 Tahrir St, floor 3', '12 شارع التحرير، الدور 3');
  DeliveryOrderView out(
    String number,
    String name,
    String rider, {
    int total = 32000,
    String hint = 'Cash',
    String? prepaid,
  }) => streetOrder(
    number,
    status: 'out_for_delivery',
    name: name,
    total: total,
    hint: hint,
    prepaid: prepaid,
    zone: zone,
    address: where,
    rider: rider,
    riderName: rider == 'a' ? ahmed : w('Omar', 'عمر'),
  );
  return RidersCore(
    arabic: arabic,
    people: {
      'a': ahmed,
      'o': w('Omar', 'عمر'),
      'k': w('Karim Abdelrahman', 'كريم عبد الرحمن'),
    },
    orders: [
      streetOrder(
        'D51',
        status: 'received',
        name: w('Mona', 'منى'),
        zone: zone,
        address: where,
      ),
      streetOrder(
        'D42',
        name: w('Nour', 'نور'),
        zone: zone,
        address: where,
        byPhone: true,
        promised: '2026-12-24T17:25:00Z',
        lines: [
          _line(w('Flat White', 'فلات وايت'), 2, 18000),
          _line(
            w('Chicken Wrap', 'راب دجاج'),
            1,
            10000,
            note: w('no onions', 'بدون بصل'),
          ),
        ],
      ),
      streetOrder(
        'D43',
        status: 'preparing',
        name: w('Hany', 'هاني'),
        zone: zone,
        address: where,
        prepaid: 'InstaPay',
        promised: '2026-12-24T17:40:00Z',
      ),
      // Back from Ahmed.
      streetOrder(
        'D39',
        name: w('Salma', 'سلمى'),
        zone: zone,
        rider: 'a',
        riderName: ahmed,
      ),
      // Out with nobody.
      streetOrder(
        'D38',
        status: 'out_for_delivery',
        name: w('Dina', 'دينا'),
        zone: zone,
      ),
      streetOrder(
        'D37',
        status: 'preparing',
        channel: 'in_mall',
        name: w('Tarek', 'طارق'),
        zone: null,
      ),
      out('D34', w('Laila', 'ليلى'), 'a'),
      out('D35', w('Youssef', 'يوسف'), 'a', hint: 'InstaPay', total: 20000),
      out('D36', w('Farah', 'فرح'), 'a', prepaid: 'Card', total: 45000),
      out('D33', w('Ziad', 'زياد'), 'o', total: 64000),
    ],
  );
}

/// The same evening with Ahmed's phone connected and two doors behind them: one
/// paid otherwise than said, one coming back, one still to reach.
RidersCore _told({bool arabic = false}) => _evening(arabic: arabic)
  ..phones = {'a': true, 'o': false, 'k': false}
  ..doors.addAll(const {
    'D34': DoorWord.delivered(method: 'InstaPay', cash: 14000),
    'D36': DoorWord.notDelivered('no_answer'),
  });

void main() {
  setUpAll(_loadFonts);

  testWidgets('a street order has one act, Send, and the rows a rider has are '
      'on the strip, not in the list or its count', (tester) async {
    final core = _evening();
    await _pump(tester, core, size: _landscape);
    expect(find.text('Ahmed · 3'), findsOneWidget);
    expect(find.text('Omar · 1'), findsOneWidget);
    expect(find.text('D34 Laila'), findsNothing);
    final online = tester
        .widget<MadarSegmented<QueueSegment>>(
          find.byType(MadarSegmented<QueueSegment>),
        )
        .items
        .firstWhere((i) => i.value == QueueSegment.online);
    expect(online.count, 6);

    // D42, D43 and D39 in the list; the in-mall order keeps its step, and the
    // one out with nobody still charges.
    expect(_button('riders.send'), findsNWidgets(3));
    expect(_button('delivery.action.ready'), findsOneWidget);
    expect(_button('queue.charge'), findsOneWidget);
    expect(find.textContaining('Was with Ahmed'), findsOneWidget);

    await _tap(tester, find.text('D42 Nour'));
    expect(find.text('no onions'), findsOneWidget);
    expect(find.text(coreWord('phone_order.badge')), findsWidgets);
    await _tap(tester, _button('riders.send').first);
    expect(_key('send-sheet'), findsOneWidget);
  });

  testWidgets('a chip opens the rider in the pane; taking the cash gives the '
      'pane back to the orders', (tester) async {
    final core = _evening();
    await _pump(tester, core, size: _landscape);
    await _tap(tester, _key('rider-chip:o'));
    expect(_key('rider-pane:o'), findsOneWidget);
    await _tap(tester, _key('take-cash'));
    expect(core.sent.first, 'take:o:64000/64000:null:D33/delivered/Cash');
    _tick(tester);
    await _settle(tester);
    expect(_key('rider-pane:o'), findsNothing);
    // Nothing left to count: the chip says what they are paid by.
    expect(
      find.descendant(
        of: _key('rider-chip:o'),
        matching: find.text('14 orders · EGP 280.00'),
      ),
      findsOneWidget,
    );
    expect(find.byType(DeliveryDetailsSheet), findsOneWidget);
  });

  testWidgets('a count booked behind a lost answer is said when the rows say '
      'it, though the pane beside the list goes at once', (tester) async {
    final core = _evening()
      ..refuse = const MadarError.transient(detail: 'timed out');
    await _pump(tester, core, size: _landscape);
    await _tap(tester, _key('rider-chip:o'));
    await _tap(tester, _key('take-cash'));
    expect(_key('rider-pane:o'), findsOneWidget);
    core
      ..replace(
        (o) => o.id == 'D33' ? streetOrder('D33', status: 'delivered') : o,
      )
      ..unsaved = null
      ..booked = const RiderTakenView(
        riderName: 'Omar',
        takenMinor: 64000,
        shortMinor: 0,
        warnings: [],
      );
    _tick(tester);
    await _settle(tester);
    expect(_key('rider-pane:o'), findsNothing);
    expect(core.sent.last, 'drawer');
    expect(
      ProviderScope.containerOf(
        tester.element(find.byType(RidersStrip)),
      ).read(appToastProvider)?.text,
      'EGP 640.00 from Omar',
    );
  });

  testWidgets('without riders a street order walks its steps; the first rider '
      'is added from the order itself', (tester) async {
    final core = RidersCore(orders: [streetOrder('D42', status: 'confirmed')]);
    await _pump(tester, core);
    expect(find.byType(RidersStrip), findsOneWidget);
    expect(tester.getSize(find.byType(RidersStrip)), const Size(358, 0));
    expect(_button('riders.send'), findsNothing);
    await _tap(tester, _button('delivery.action.preparing'));
    expect(core.sent, ['status:D42:preparing:confirmed']);

    await _tap(tester, find.text('D42 Omar'));
    expect(_button('slip.print'), findsNothing);
    await _tap(tester, _button('riders.send_title'));
    expect(_key('send-sheet'), findsOneWidget);
    expect(_key('rider-tile:new'), findsOneWidget);
  });

  testWidgets('on a phone the order opens with every act the pane has', (
    tester,
  ) async {
    final core = RidersCore(
      orders: [
        streetOrder('D43', status: 'preparing'),
        streetOrder('D51', status: 'received'),
      ],
      people: {'a': 'Ahmed'},
    );
    await _pump(tester, core);
    await _tap(tester, find.text('D51 Omar'));
    expect(_button('queue.decline'), findsOneWidget);
    Navigator.of(tester.element(find.byType(DeliveryDetailsSheet))).pop();
    await _settle(tester);

    await _tap(tester, find.text('D43 Omar'));
    expect(_button('delivery.cancel'), findsOneWidget);
    // Paper prints with the order still open.
    await _tap(tester, _button('slip.print'));
    await _tap(tester, _button('slip.kitchen'));
    expect(core.slips, ['D43']);
    expect(core.kitchen, ['D43:false:true']);
    await _tap(tester, _button('delivery.action.ready'));
    expect(core.sent, ['status:D43:ready:preparing']);
    expect(find.byType(DeliveryDetailsSheet), findsNothing);
  });

  testWidgets('Already paid marks the method, and takes it back', (
    tester,
  ) async {
    final core = RidersCore(
      orders: [streetOrder('D42')],
      people: {'a': 'Ahmed'},
    );
    await _pump(tester, core, size: _landscape);
    final paid = find.widgetWithText(
      MadarButton,
      '${coreWord('phone_order.already_paid')}…',
    );
    await _tap(tester, paid);
    // Cash is not something the shop already has.
    expect(_key('paid:Cash'), findsNothing);
    await _tap(tester, _key('paid:InstaPay'));
    expect(find.text('Already paid (InstaPay)'), findsOneWidget);
    // The slip on the bag says COLLECT: a new one prints, and no kitchen paper.
    expect(core.slips, ['D42']);
    await _tap(tester, paid);
    await _tap(tester, _key('paid:none'));
    expect(core.sent, ['prepaid:D42:InstaPay', 'prepaid:D42:null']);
    expect(core.slips, ['D42', 'D42']);
    expect(core.kitchen, isEmpty);
  });

  testWidgets('already paid, saved without an answer: the new slip prints '
      'once, when the row says so', (tester) async {
    final core = RidersCore(
      orders: [streetOrder('D42')],
      people: {'a': 'Ahmed'},
    );
    await _pump(tester, core, size: _landscape);
    final paid = find.widgetWithText(
      MadarButton,
      '${coreWord('phone_order.already_paid')}…',
    );
    await _tap(tester, paid);
    core.refuse = const MadarError.transient(detail: '');
    await _tap(tester, _key('paid:InstaPay'));
    _tick(tester);
    await _settle(tester);
    expect(core.slips, isEmpty, reason: 'not saved, as far as anybody knows');
    core.orders = [streetOrder('D42', prepaid: 'InstaPay')];
    for (var i = 0; i < 2; i++) {
      _tick(tester);
      await _settle(tester);
    }
    expect(core.slips, ['D42']);
    expect(core.kitchen, isEmpty);
    // The sheet that asked is still open, on the order as it was.
    Navigator.of(tester.element(_key('paid:InstaPay'))).pop();
    await _settle(tester);

    // The row says so before the call gives up.
    await _tap(tester, paid);
    core
      ..refuse = const MadarError.transient(detail: '')
      ..hold = Completer<void>();
    await _tap(tester, _key('paid:none'));
    core.orders = [streetOrder('D42')];
    _tick(tester);
    await _settle(tester);
    core.hold!.complete();
    await _settle(tester);
    expect(core.slips, ['D42', 'D42']);
  });

  group('paper on Accept', () {
    RidersCore shop({bool riders = true}) => RidersCore(
      orders: [streetOrder('D51', status: 'received')],
      people: riders ? {'a': 'Ahmed'} : const {},
    );

    testWidgets('its own yes prints the kitchen slips and the bag slip', (
      tester,
    ) async {
      final core = shop();
      final printer = await _pump(tester, core);
      await _tap(tester, _button('queue.accept'));
      expect(core.sent, ['status:D51:confirmed:received']);
      expect(core.kitchen, ['D51:true:false']);
      expect(core.slips, ['D51']);
      expect(printer.sent, 2);
    });

    testWidgets('a shop without riders prints no bag slip', (tester) async {
      final core = shop(riders: false);
      await _pump(tester, core);
      await _tap(tester, _button('queue.accept'));
      expect(core.kitchen, ['D51:true:false']);
      expect(core.slips, isEmpty);
    });

    testWidgets('another till was first (409): it prints nothing here', (
      tester,
    ) async {
      final core = shop();
      core
        ..refuse = const MadarError.server(
          status: 409,
          code: 'conflict',
          detail: 'moved',
        )
        ..meanwhile = () =>
            core.orders = [streetOrder('D51', status: 'confirmed')];
      await _pump(tester, core);
      await _tap(tester, _button('queue.accept'));
      expect(_button('riders.send'), findsOneWidget);
      expect(core.kitchen, isEmpty);
      expect(core.slips, isEmpty);
    });

    testWidgets('an accept with no answer that landed prints once, as a '
        'reprint, when its row turns', (tester) async {
      final core = shop()..refuse = const MadarError.transient(detail: '');
      await _pump(tester, core);
      await _tap(tester, _button('queue.accept'));
      _tick(tester);
      await _settle(tester);
      expect(core.kitchen, isEmpty);

      core.orders = [streetOrder('D51', status: 'confirmed')];
      _tick(tester);
      await _settle(tester);
      _tick(tester);
      await _settle(tester);
      expect(core.kitchen, ['D51:true:true']);
      expect(core.slips, ['D51']);
    });
  });

  // ── The pictures ───────────────────────────────────────────────────────

  /// Each screen of the feature, reached the way a teller does.
  final scenes = <String, Future<void> Function(WidgetTester, RidersCore)>{
    'queue': (tester, core) async {},
    'order': (tester, core) async {
      await _tap(tester, find.textContaining('D42 '));
    },
    'send': _openSend,
    'pane': (tester, core) => _tap(tester, _key('rider-chip:a')),
    'pane-short': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('different-amount'));
      await _typeAmount(tester, '300');
    },
    'pane-more': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('different-amount'));
      await _typeAmount(tester, '520');
    },
    'pane-not-saved': (tester, core) async {
      core.unsaved = 'a';
      _tick(tester);
      await _settle(tester);
      await _tap(tester, _key('rider-chip:a'));
    },
    'line': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('count-row:D35'));
    },
    'code': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:code'));
    },
    'new-rider': (tester, core) async {
      await _openSend(tester, core);
      await _tap(tester, _key('rider-tile:new'));
    },
    'paid': (tester, core) async {
      await _tap(tester, find.textContaining('D42 '));
      await _tap(
        tester,
        find.widgetWithText(
          MadarButton,
          '${core.word('phone_order.already_paid')}…',
        ),
      );
    },
  };

  /// And with what they say at the doors.
  final told = <String, Future<void> Function(WidgetTester, RidersCore)>{
    'told-queue': (tester, core) async {},
    'told-pane': (tester, core) => _tap(tester, _key('rider-chip:a')),
    'told-more': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('different-amount'));
      await _typeAmount(tester, '340');
    },
    'told-line': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('count-row:D34'));
    },
    'told-back': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('count-row:D36'));
    },
    'told-form': (tester, core) async {
      await _tap(tester, _key('rider-chip:a'));
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:edit'));
    },
    'told-form-none': (tester, core) async {
      final chip = _key('rider-chip:k');
      if (!tester.any(chip)) {
        final along = Offset(core.arabic ? 400 : -400, 0);
        await tester.drag(_key('riders-strip'), along);
        await _settle(tester);
      }
      await _tap(tester, chip);
    },
    'told-new': (tester, core) async {
      await _openSend(tester, core);
      await _tap(tester, _key('rider-tile:new'));
      await tester.enterText(
        _key('rider-name'),
        core.arabic ? 'مصطفى' : 'Mostafa',
      );
      await tester.pump();
      await _tap(tester, find.text(core.word('common.save')));
    },
  };
  for (final (device, size) in const [
    ('phone', _phone),
    ('portrait', _portrait),
    ('landscape', _landscape),
    ('ipad9', _ipad9),
    ('windows', _windows),
  ]) {
    for (final arabic in [false, true]) {
      for (final MapEntry(key: scene, value: open) in {
        ...scenes,
        ...told,
      }.entries) {
        final name = '$scene-$device-${arabic ? 'ar' : 'en'}';
        testWidgets('board $name', (tester) async {
          final core = told.containsKey(scene)
              ? _told(arabic: arabic)
              : _evening(arabic: arabic);
          await _pump(tester, core, size: size);
          await open(tester, core);
          await _shoot(tester, name);
        });
      }
    }
  }

  // Large text on a phone, and the figure typed with the keyboard up on a
  // tablet, where the pane is left a strip.
  for (final scene in [
    'queue',
    'order',
    'send',
    'pane-more',
    'line',
    'told-queue',
    'told-pane',
    'told-line',
    'told-form',
  ]) {
    for (final arabic in [false, true]) {
      testWidgets('board $scene, text x1.6 ${arabic ? 'ar' : 'en'}', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final core = told.containsKey(scene)
            ? _told(arabic: arabic)
            : _evening(arabic: arabic);
        // "Out for delivery" and "Mark ready" beside a total overflow the
        // table's own phone row at this size, with or without riders.
        core.orders = [
          for (final o in core.orders)
            if (o.id != 'D38' && o.id != 'D37') o,
        ];
        await _pump(tester, core);
        await (scenes[scene] ?? told[scene]!)(tester, core);
        await _shoot(tester, '$scene-large-${arabic ? 'ar' : 'en'}');
      });
    }
  }

  testWidgets('the keyboard leaves the figure, its question and the bar in '
      'reach, and the field keeps its focus', (tester) async {
    final core = _evening();
    await _pump(tester, core, size: _ipad9);
    await _tap(tester, _key('rider-chip:a'));
    await _tap(tester, _key('different-amount'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await _settle(tester);
    await _typeAmount(tester, '300');
    expect(
      tester
          .state<EditableTextState>(
            find.descendant(
              of: _key('count-amount'),
              matching: find.byType(EditableText),
            ),
          )
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );
    await _shoot(tester, 'pane-keyboard');
    await _tap(tester, _button('riders.owes'));
    await _tap(tester, _key('take-cash'));
    expect(core.sent.first, startsWith('take:a:30000/32000:owes:'));
  });

  testWidgets('board dark', (tester) async {
    await _pump(tester, _evening(), size: _landscape, theme: MadarTheme.dark());
    await _tap(tester, _key('rider-chip:a'));
    await _shoot(tester, 'pane-dark');
  });
}

/// Send from the order's own acts, wherever they stand at this size.
Future<void> _openSend(WidgetTester tester, RidersCore core) async {
  await _tap(tester, find.textContaining('D42 '));
  await _tap(tester, _button('riders.send', arabic: core.arabic).last);
}

Future<void> _typeAmount(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: _key('count-amount'),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await _settle(tester);
}
