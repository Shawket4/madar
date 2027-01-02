// Fix or cancel a pay-out, where the till lists its cash movements and on a
// till's report: in English and Arabic, on a phone and on a big till. Who may
// is the core's word on each row; here it is a fixture.
//
// `--dart-define=MADAR_RENDER=true` also writes `build/render/payout-*.png`.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show PaymentWays, moneyWaysProvider;
import 'package:feature_till/feature_till.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

/// The words a device shows: the core's own table (`i18n.rs`).
Map<String, String> _words(String locale) {
  final src = File(
    '../../../rust-core/crates/madar-core/src/i18n.rs',
  ).readAsStringSync();
  final sig = "fn $locale(key: &str) -> Option<&'static str> {";
  var body = src.substring(src.indexOf(sig) + sig.length);
  final end = body.indexOf('\nfn ');
  if (end >= 0) body = body.substring(0, end);
  final arm = RegExp(r'"([a-z0-9_.]+)"\s*=>\s*(?:\{\s*)?"((?:[^"\\]|\\.)*)"');
  return {for (final m in arm.allMatches(body)) m.group(1)!: m.group(2)!};
}

const _taxi = PayoutFields(
  amountMinor: 5000,
  payoutType: 'expense',
  note: 'Taxi',
  legs: [],
);

PayoutStateView _payout({
  String offer = 'ready',
  bool amount = true,
  bool labels = true,
  bool struck = false,
  String? status,
  bool edited = false,
  String? lock,
  bool idKnown = true,
}) => PayoutStateView(
  tillId: 'sh-1',
  movementId: offer == 'unsent' || !idKnown ? '' : 'm-1',
  fields: _taxi,
  struck: struck,
  status: status,
  edited: edited,
  offer: offer,
  canFixAmount: amount,
  canFixLabels: labels,
  amountLock: lock,
);

CashMovementView _row(PayoutStateView? payout) => CashMovementView(
  id: 'cm-1',
  kind: 'pay_out',
  amountMinor: -5000,
  note: 'Taxi',
  movedByName: 'Sara',
  createdAt: '2026-12-23T10:00:00Z',
  payoutType: 'expense',
  payout: payout,
  cashMinor: -5000,
  legs: const [],
);

class _Bridge implements MadarBridge {
  _Bridge(this.words, List<PayoutStateView?> payouts)
    : rows = payouts.map(_row).toList();

  Map<String, String> words;
  List<CashMovementView> rows;

  /// What the next listing says after the server was asked.
  List<CashMovementView>? answered;

  final List<bool> asked = [];
  final List<({PayoutFields seen, PayoutFields want})> fixes = [];
  final List<String> cancels = [];

  /// The next answers to a fix or a cancel; an error is thrown.
  final List<Object> answers = [];

  Future<PayoutFixOutcome> _answer() {
    final next = answers.removeAt(0);
    return next is PayoutFixOutcome
        ? Future.value(next)
        : Future.error(next as MadarError);
  }

  late FakeMoneyBack money = FakeMoneyBack(
    arabic: words['common.save'] != 'Save',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return words[args[#key]] ?? args[#key];
      case #locale:
        return words['common.save'] == 'Save' ? 'en' : 'ar';
      case #listCashMovements:
        return Future.value(rows);
      case #currentTill:
        return Future<TillView?>.value(_till);
      case #tillReportFor:
        return Future.value(report);
      case #refreshPayoutFixes:
        asked.add(args[#opened] as bool);
        final next = answered;
        if (next == null) return Future.value(false);
        rows = next;
        answered = null;
        return Future.value(true);
      case #recordPayOutBy ||
          #moneyWays ||
          #newAct ||
          #splitAutoFill ||
          #splitRestHere:
        return money.answer(invocation);
      case #payoutFixReady:
        final (seen, want) = (args[#seen], args[#want]);
        // The core: after a Save with no answer, what the sheet opened with is
        // something to send too.
        return (seen != want || fixes.isNotEmpty) &&
            (want as PayoutFields).amountMinor > 0;
      case #fixPayout:
        fixes.add((
          seen: args[#seen] as PayoutFields,
          want: args[#want] as PayoutFields,
        ));
        return _answer();
      case #cancelPayout:
        cancels.add(args[#reason] as String);
        return _answer();
      case #payoutHistory:
        return Future.value(const [
          PayoutEditView(
            id: 'e1',
            editedByName: 'Mona',
            editedAt: '2026-12-23T10:05:00Z',
            changes: [PayoutChangeView(label: 'Amount', from: '15', to: '50')],
          ),
        ]);
      case #tillFiguresVisible:
        return true;
      case #tillDawamOn:
        return false;
      case #appRoute:
        return AppRoute.order;
      case #payoutTypes:
        return [
          for (final k in ['expense', 'stock_purchase', 'staff_payment'])
            PayoutTypeView(key: k, label: words['cash.payout_type.$k']!),
        ];
      case #cashLineLabel:
        return args[#note];
      case #formatMoney:
        return 'EGP ${(args[#minor] as int) / 100}';
      case #formatStamp:
        return '10:00';
      case #paymentMethodLabel:
        return args[#code];
      case #tillCashSalesMinor:
        return 0;
      default:
        return null;
    }
  }

  TillReportView get report => TillReportView(
    tellerName: 'Sara',
    openedAt: '2026-12-23T08:00:00Z',
    printedAt: '2026-12-23T12:00:00Z',
    isOpen: false,
    expectedCashMinor: 5000,
    openingCashMinor: 10000,
    openingCashWasEdited: false,
    totalPaymentsMinor: 0,
    netPaymentsMinor: 0,
    voidedAmountMinor: 0,
    refundsIssuedMinor: 0,
    refundsIssuedCashMinor: 0,
    refundsIssuedCount: 0,
    cashInRefundedSalesMinor: 0,
    cashTipsMinor: 0,
    cashMovementsNetMinor: -5000,
    cashInMinor: 0,
    cashOutMinor: 5000,
    paymentLines: const [],
    cashMovements: [
      for (final r in rows)
        TillReportCashLine(
          id: r.id,
          amountMinor: r.amountMinor,
          note: r.note,
          movedByName: r.movedByName,
          createdAt: r.createdAt,
          payoutType: r.payoutType,
          payout: r.payout,
          cashMinor: r.amountMinor,
          legs: const [],
        ),
    ],
    fromServer: true,
    reconciliation: const [],
    verification: 'server',
    spotViews: const [],
    byPerson: const [],
    openedWhileAnotherOpen: false,
    serviceChargeWaivedCount: 0,
    serviceChargeWaivedMinor: 0,
    totalServiceChargeMinor: 0,
    totalTaxMinor: 0,
    voidsIssuedMinor: 0,
    voidsIssuedCashMinor: 0,
    voidsIssuedCount: 0,
    payoutsOther: const [],
  );
}

const _till = TillView(
  id: 'sh-1',
  branchId: 'br-1',
  tellerId: 'u-1',
  tellerName: 'Sara',
  openingCashMinor: 10000,
  openedAt: '2026-12-23T08:00:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

Future<void> _pump(
  WidgetTester tester,
  _Bridge bridge,
  Size size,
  String locale, {
  Widget child = const SingleChildScrollView(child: CashInOutPanel()),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bridgeProvider.overrideWithValue(bridge),
        tillConnectionOverride(kOnlineConnection),
      ],
      child: RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: MadarTheme.light(),
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: SafeArea(child: child)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('shot')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/render/payout-$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  final manifest = File('../../design_system/pubspec.yaml').readAsStringSync();
  final family = RegExp(r'- family: (\S+)');
  final asset = RegExp(r'- asset: (\S+)');
  FontLoader? loader;
  for (final line in manifest.split('\n')) {
    if (family.firstMatch(line)?.group(1) case final name?) {
      await loader?.load();
      loader = FontLoader('packages/design_system/$name');
    } else if (asset.firstMatch(line)?.group(1) case final path?) {
      final file = File('../../design_system/$path');
      if (file.existsSync()) {
        loader?.addFont(
          Future.value(ByteData.sublistView(file.readAsBytesSync())),
        );
      }
    }
  }
  await loader?.load();
}

/// The window of [room]: its size, its text and its keyboard.
void _roomOf(
  WidgetTester t,
  ({String name, double width, double height, double keyboard, double text})
  room,
) {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(room.width, room.height)
    ..viewInsets = FakeViewPadding(bottom: room.keyboard);
  t.platformDispatcher.textScaleFactorTestValue = room.text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Why the last press did nothing.
final Finder _refusal = find.byWidgetPredicate(
  (w) => w is NoticeBanner && w.tone == ChipTone.danger,
);

/// The refusal is read without scrolling: whole on the screen, above the
/// keyboard, with nothing over it.
void _saidInView(WidgetTester t, String when) {
  expect(_refusal, findsOneWidget, reason: when);
  final at = t.getRect(_refusal);
  final view = t.view;
  final bottom =
      (view.physicalSize.height - view.viewInsets.bottom) /
      view.devicePixelRatio;
  expect(at.top, greaterThanOrEqualTo(0), reason: when);
  expect(at.bottom, lessThanOrEqualTo(bottom), reason: when);
  for (final y in [-0.9, 0.9]) {
    expect(
      _refusal.hitTestable(at: Alignment(0, y)),
      findsOneWidget,
      reason: '$when, $at',
    );
  }
}

void main() {
  setUpAll(() async {
    await _loadFonts();
  });

  const saved = PayoutFixOutcome(done: true, message: 'Pay-out fixed');

  for (final (locale, size, name) in [
    ('en', const Size(1194, 834), 'big'),
    ('ar', const Size(1194, 834), 'big'),
    ('en', const Size(390, 844), 'phone'),
    ('ar', const Size(390, 844), 'phone'),
    ('ar', const Size(800, 480), 'small'),
  ]) {
    final words = _words(locale);
    final tag = '$locale-$name';
    String w(String key) => words[key]!;
    _Bridge bridge(List<PayoutStateView?> payouts) => _Bridge(words, payouts);

    Finder onRow(String text) => find.descendant(
      of: find.byType(MadarListRow),
      matching: find.text(text),
    );

    group(tag, () {
      testWidgets('an amount, a note, one Save', (tester) async {
        final b = bridge([_payout()])..answers.add(saved);
        await _pump(tester, b, size, locale);
        await tester.ensureVisible(find.text(w('cash.fix.open')));
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-list');
        // A comfortable target on every till.
        final target = tester.getSize(find.byType(PayoutFixButton));
        expect(target.height, greaterThanOrEqualTo(44));
        await tester.tap(find.text(w('cash.fix.open')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(w('cash.fix.title')), findsOneWidget);
        final sheet = find.byType(PayoutFixSheet);
        final save = find.widgetWithText(MadarButton, w('common.save'));
        expect(tester.widget<MadarButton>(save).enabled, isFalse);
        expect(
          tester.getBottomLeft(save).dy,
          lessThanOrEqualTo(size.height),
          reason: 'Save is on the screen',
        );
        await tester.enterText(
          find.descendant(of: sheet, matching: find.byType(EditableText)).first,
          '15',
        );
        await tester.pumpAndSettle();
        expect(tester.widget<MadarButton>(save).enabled, isTrue);
        await _shot(tester, '$tag-fix');
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(b.fixes.single.seen, _taxi);
        expect(b.fixes.single.want.amountMinor, 1500);
        expect(b.fixes.single.want.note, 'Taxi');
        expect(sheet, findsNothing, reason: 'done: the sheet is gone');
      });

      testWidgets('it was paid by card, not cash', (tester) async {
        final b = bridge([_payout()])..answers.add(saved);
        await _pump(tester, b, size, locale);
        await tester.ensureVisible(find.text(w('cash.fix.open')));
        await tester.tap(find.text(w('cash.fix.open')));
        await tester.pumpAndSettle();
        final sheet = find.byType(PayoutFixSheet);
        final save = find.widgetWithText(MadarButton, w('common.save'));
        expect(
          tester.widget<MadarButton>(save).enabled,
          isFalse,
          reason: 'opened, not changed',
        );
        final card = find.descendant(
          of: sheet,
          matching: find.text(b.money.methods.last.name),
        );
        await tester.ensureVisible(card);
        await tester.tap(card);
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-paid-by');
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(b.fixes.single.want.amountMinor, 5000);
        expect(b.fixes.single.want.legs, const [
          MoneyLeg(method: 'card', amountMinor: 5000),
        ]);
      });

      testWidgets('cancelling asks why', (tester) async {
        final b = bridge([_payout()])..answers.add(saved);
        await _pump(tester, b, size, locale);
        await tester.ensureVisible(find.text(w('cash.fix.open')));
        await tester.tap(find.text(w('cash.fix.open')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(w('cash.fix.cancel')));
        await tester.pumpAndSettle();
        expect(find.text(w('cash.fix.cancel_hint')), findsOneWidget);
        final cancel = find.widgetWithText(MadarButton, w('cash.fix.cancel'));
        expect(tester.widget<MadarButton>(cancel).enabled, isFalse);
        await tester.enterText(
          find.descendant(
            of: find.byType(PayoutFixSheet),
            matching: find.byType(EditableText),
          ),
          'لم يحدث',
        );
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-cancel');
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(b.cancels, ['لم يحدث']);
        expect(find.byType(PayoutFixSheet), findsNothing);
      });

      testWidgets('a cancelled one is struck through and keeps its history', (
        tester,
      ) async {
        final b = bridge([
          _payout(offer: 'none', struck: true, status: 'X: why', edited: true),
        ]);
        await _pump(tester, b, size, locale);
        final title = tester.widget<Text>(
          onRow('${w('cash.pay_out')} · Taxi').first,
        );
        expect(title.style!.decoration, TextDecoration.lineThrough);
        expect(find.textContaining('X: why'), findsOneWidget);
        expect(find.text(w('cash.fix.open')), findsNothing);
        await tester.ensureVisible(find.text(w('cash.fix.history')));
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-struck');
        await tester.tap(find.text(w('cash.fix.history')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Mona'), findsOneWidget);
        expect(find.text(w('common.save')), findsNothing);
        await _shot(tester, '$tag-history');
      });

      testWidgets('offline it is off, with one line saying why', (
        tester,
      ) async {
        final b = bridge([_payout(offer: 'offline'), _payout(offer: 'unsent')]);
        await _pump(tester, b, size, locale);
        final fix = find.byType(PayoutFixButton);
        expect(fix, findsOneWidget, reason: 'none on the one never sent');
        await tester.ensureVisible(find.byType(PayoutFixNote));
        await tester.pumpAndSettle();
        expect(
          find.text('${w('cash.fix.offline')}\n${w('cash.fix.unsent')}'),
          findsOneWidget,
        );
        await _shot(tester, '$tag-offline');
        await tester.tap(fix);
        await tester.pumpAndSettle();
        expect(find.byType(PayoutFixSheet), findsNothing);
      });

      testWidgets('an older server: no Fix, no line, nothing struck', (
        tester,
      ) async {
        await _pump(
          tester,
          bridge([_payout(offer: 'none', amount: false, labels: false), null]),
          size,
          locale,
        );
        expect(find.byType(PayoutFixButton), findsNothing);
        expect(find.text(w('cash.fix.offline')), findsNothing);
        expect(find.text(w('cash.fix.unsent')), findsNothing);
      });

      testWidgets("a closed till's report: the type and note, not the amount", (
        tester,
      ) async {
        final b = bridge([
          _payout(amount: false, lock: w('cash.fix.amount_locked')),
        ])..answers.add(saved);
        await _pump(
          tester,
          b,
          size,
          locale,
          child: TillReportSheet(report: b.report, tillId: 'sh-1'),
        );
        await tester.ensureVisible(find.byType(PayoutFixButton));
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-report');
        await tester.tap(find.byType(PayoutFixButton));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(MadarAmountField), findsNothing);
        expect(find.text(w('cash.fix.amount_locked')), findsOneWidget);
        expect(find.text(w('cash.fix.cancel')), findsNothing);
        final type = find.text(w('cash.payout_type.staff_payment'));
        await tester.ensureVisible(type);
        await tester.pumpAndSettle();
        await _shot(tester, '$tag-closed');
        await tester.tap(type);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MadarButton, w('common.save')));
        await tester.pumpAndSettle();
        expect(b.fixes.single.want.payoutType, 'staff_payment');
        expect(b.fixes.single.want.amountMinor, 5000);
      });
    });
  }

  // A cashier who sees nothing presses again: why a press did nothing stands
  // right above the buttons, whatever the window and the text.
  for (final locale in ['en', 'ar']) {
    for (final room in kMoneySheetRooms) {
      final words = _words(locale);
      String w(String key) => words[key]!;
      const refused = MadarError.transient(detail: 'x');

      testWidgets('a refused fix is read without scrolling: '
          '${room.name}, $locale', (t) async {
        final b = _Bridge(words, [_payout()])
          ..answers.addAll([refused, refused, refused]);
        await _pump(t, b, const Size(1194, 834), locale);
        await t.ensureVisible(find.byType(PayoutFixButton));
        await t.tap(find.byType(PayoutFixButton));
        await t.pumpAndSettle();
        _roomOf(t, room);
        await t.pumpAndSettle();
        Finder on(Finder f) =>
            find.descendant(of: find.byType(PayoutFixSheet), matching: f);
        Future<void> note(String words) async {
          await t.ensureVisible(on(find.byType(EditableText)).last);
          await t.enterText(on(find.byType(EditableText)).last, words);
          await t.pumpAndSettle();
        }

        Future<void> press(String label) async {
          final button = on(find.widgetWithText(MadarButton, w(label)));
          await t.ensureVisible(button);
          await t.pumpAndSettle();
          await t.tap(button);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        await note('Bus');
        await press('common.save');
        _saidInView(t, 'refused');
        await note('Bus 2');
        expect(_refusal, findsNothing, reason: 'changed');
        await press('common.save');
        _saidInView(t, 'refused again');
        await press('cash.fix.cancel');
        expect(_refusal, findsNothing);
        await note('no');
        await press('cash.fix.cancel');
        _saidInView(t, 'the cancel is refused');
      });

      testWidgets('a refused pay-out is read without scrolling: '
          '${room.name}, $locale', (t) async {
        final b = _Bridge(words, [_payout()]);
        await _pump(
          t,
          b,
          const Size(1194, 834),
          locale,
          child: const CashMovementsScreen(),
        );
        _roomOf(t, room);
        await t.pumpAndSettle();
        final fields = find.byType(EditableText);
        await t.enterText(fields.first, '15');
        await t.pumpAndSettle();
        final type = find.byType(MadarChip).first;
        await t.ensureVisible(type);
        await t.tap(type);
        Future<void> note(String words) async {
          await t.ensureVisible(fields.last);
          await t.enterText(fields.last, words);
          await t.pumpAndSettle();
        }

        Future<void> press() async {
          b.money.refuse = refused;
          final button = find.widgetWithText(
            MadarButton,
            w('cash.record_pay_out'),
          );
          await t.ensureVisible(button.first);
          await t.pumpAndSettle();
          await t.tap(button.first);
          await t.pumpAndSettle();
          // Asked once, with the figure.
          await t.tap(button.last);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        await note('Bus');
        await press();
        _saidInView(t, 'refused');
        await note('Bus 2');
        expect(_refusal, findsNothing, reason: 'changed');
        await press();
        _saidInView(t, 'refused again');
      });
    }
  }

  testWidgets('the ways of a pay-out follow the language at once, and the pick '
      'stays', (t) async {
    final b = _Bridge(_words('en'), [_payout()]);
    await _pump(t, b, const Size(1194, 834), 'en');
    await t.enterText(find.byType(EditableText).first, '15');
    await t.pumpAndSettle();
    await t.tap(find.text('Card'));
    await t.pumpAndSettle();
    b
      ..words = _words('ar')
      ..money = FakeMoneyBack(arabic: true);
    ProviderScope.containerOf(
      t.element(find.byType(CashInOutPanel)),
    ).read(localeGenerationProvider.notifier).bump();
    await t.pump();
    await t.pump();
    expect(find.text('Card'), findsNothing);
    expect(find.text('فيزا'), findsOneWidget);
    expect(find.text('كاش'), findsOneWidget);
    expect(
      t.widget<PaymentWays>(find.byType(PaymentWays)).selected,
      'card',
      reason: 'what was picked is still picked',
    );
  });

  // A courier's cash stands where Charge has it, and is never taken for the
  // shop's own.
  const courier = PaymentMethodView(
    id: 'courier_cash',
    name: 'Courier cash',
    isCash: true,
    icon: 'banknote',
    color: '',
  );
  for (final methods in const [
    [courier, FakeMoneyBack.card, FakeMoneyBack.cash],
    [FakeMoneyBack.cash, FakeMoneyBack.card, courier],
  ]) {
    testWidgets("two ways that are cash, ${methods.first.id} first: the shop's "
        "own is picked and the keys are Charge's", (t) async {
      final b = _Bridge(_words('en'), [_payout()])
        ..money = FakeMoneyBack(methods: methods);
      await _pump(t, b, const Size(1194, 834), 'en');
      PaymentWays ways() => t.widget(find.byType(PaymentWays).last);
      await t.enterText(find.byType(EditableText).first, '15');
      await t.pumpAndSettle();
      expect(ways().methods, methods);
      expect(ways().selected, 'cash');
      for (final (i, key) in const [
        LogicalKeyboardKey.f1,
        LogicalKeyboardKey.f2,
        LogicalKeyboardKey.f3,
      ].indexed) {
        await t.sendKeyEvent(key);
        await t.pump();
        expect(ways().selected, methods[i].id);
      }
      // Its Fix: cash alone was the shop's own.
      await t.tap(find.text('Fix'));
      await t.pumpAndSettle();
      expect(ways().methods, methods);
      expect(ways().selected, 'cash');
      // A void, a refund, the rest of a sale: the way the guest paid.
      final container = ProviderScope.containerOf(
        t.element(find.byType(CashInOutPanel)),
      );
      final back = moneyWaysProvider('a sale');
      container.listen(back, (_, _) {});
      container.read(back.notifier).start(const [
        MoneyLeg(method: 'courier_cash', amountMinor: 900),
      ]);
      expect(container.read(back).picked, 'courier_cash');
      expect(container.read(back).legs, const [
        MoneyLeg(method: 'courier_cash', amountMinor: 900),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets('what became of a pay-out follows the language at once', (
    t,
  ) async {
    final b = _Bridge(_words('en'), [
      _payout(struck: true, status: 'Corrected'),
    ]);
    await _pump(t, b, const Size(1194, 834), 'en');
    expect(find.textContaining('Corrected'), findsOneWidget);
    // The core words the list as it is read.
    b.rows = [_row(_payout(struck: true, status: 'صُحّح'))];
    ProviderScope.containerOf(
      t.element(find.byType(CashInOutPanel)),
    ).read(localeGenerationProvider.notifier).bump();
    await t.pumpAndSettle();
    expect(find.textContaining('Corrected'), findsNothing);
    expect(find.textContaining('صُحّح'), findsOneWidget);
  });

  for (final locale in ['en', 'ar']) {
    testWidgets('a pay-out beside its History is read whole at 1280x720, '
        '$locale', (t) async {
      final ar = locale == 'ar';
      final b = _Bridge(_words(locale), const [])
        ..rows = [
          CashMovementView(
            id: 'cm-1',
            kind: 'pay_out',
            amountMinor: -125000,
            note: ar ? 'لبن وقهوة للأسبوع كله' : 'Milk and coffee, all week',
            movedByName: ar ? 'عمر عبد الرحمن' : 'Omar Abdelrahman',
            createdAt: '2026-12-23T10:00:00Z',
            payoutType: 'stock_purchase',
            payoutItemName: ar ? 'لبن كامل الدسم' : 'Whole milk, 1 litre',
            payout: _payout(
              offer: 'none',
              edited: true,
              struck: true,
              status: _words(locale)['cash.fix.cancelled'],
            ),
            cashMinor: -50000,
            legs: const [
              MoneyLeg(method: 'cash', amountMinor: 50000),
              MoneyLeg(method: 'card', amountMinor: 75000),
            ],
          ),
        ];
      // The window less the till's rail.
      await _pump(t, b, const Size(1192, 720), locale);
      await _shot(t, 'row-$locale');
      final texts = find.descendant(
        of: find.byType(MadarListRow),
        matching: find.byType(RichText),
      );
      expect(texts, findsWidgets);
      for (final e in texts.evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
      }
    });
  }

  for (final locale in ['en', 'ar']) {
    testWidgets('only the cash part of a pay-out is asked from the drawer, '
        '$locale', (t) async {
      final words = _words(locale);
      final b = _Bridge(words, [_payout()]);
      await _pump(t, b, const Size(1194, 1400), locale);
      await t.enterText(find.byType(EditableText).first, '90');
      await t.pumpAndSettle();
      await t.tap(find.byType(MadarChip).first);
      await t.enterText(find.byType(EditableText).last, 'Taxi');
      await t.pumpAndSettle();
      Future<List<String>> asked() async {
        final button = find.widgetWithText(
          MadarButton,
          words['cash.record_pay_out']!,
        );
        await t.ensureVisible(button.first);
        await t.tap(button.first);
        await t.pumpAndSettle();
        final said = [
          for (final w in t.widgetList<Text>(find.byType(Text)))
            if ((w.data ?? '').contains('EGP')) w.data!,
        ];
        await t.tap(find.text(words['common.cancel']!));
        await t.pumpAndSettle();
        return said;
      }

      final drawer = locale == 'en' ? 'from the drawer' : 'من الخزنة';
      expect((await asked()).join(), contains(drawer), reason: 'all cash');

      final container = ProviderScope.containerOf(
        t.element(find.byType(CashInOutPanel)),
      );
      final ways = container.read(moneyWaysProvider('pay-out').notifier)
        ..pick('card');
      await t.pumpAndSettle();
      expect((await asked()).join(), isNot(contains(drawer)), reason: 'card');

      ways
        ..toggleSplit()
        ..type('card', 3000);
      await t.pumpAndSettle();
      final said = (await asked()).join(' | ');
      expect(drawer.allMatches(said), hasLength(1), reason: said);
      expect(said, matches('cash [^|·]*60[^|·]*$drawer'), reason: said);
    });
  }

  testWidgets('a small till with the keyboard up: Save is a scroll away', (
    tester,
  ) async {
    final b = _Bridge(_words('ar'), [_payout()])
      ..answers.add(const PayoutFixOutcome(done: true, message: 'x'));
    await _pump(tester, b, const Size(800, 480), 'ar');
    await tester.ensureVisible(find.byType(PayoutFixButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PayoutFixButton));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(PayoutFixSheet),
            matching: find.byType(EditableText),
          )
          .first,
      '15',
    );
    await tester.pumpAndSettle();
    final save = find.widgetWithText(MadarButton, 'حفظ');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(b.fixes.single.want.amountMinor, 1500);
  });

  testWidgets('no answer keeps the sheet and what was typed; an old list '
      'closes it', (tester) async {
    final b = _Bridge(_words('en'), [_payout()])
      ..answers.addAll([
        const MadarError.transient(detail: 'no answer'),
        const PayoutFixOutcome(done: false, message: 'already fixed'),
      ]);
    await _pump(tester, b, const Size(1194, 834), 'en');
    await tester.ensureVisible(find.text('Fix'));
    await tester.tap(find.text('Fix'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(PayoutFixSheet),
            matching: find.byType(EditableText),
          )
          .last,
      'Bus',
    );
    await tester.pumpAndSettle();
    final save = find.widgetWithText(MadarButton, 'Save');
    await tester.tap(save);
    await tester.pumpAndSettle();
    // It may be booked, and the same Save is the same act.
    expect(find.text(_words('en')['err.money_unsure']!), findsOneWidget);
    expect(find.text('Bus'), findsOneWidget);
    Future<void> note(String words) async {
      await tester.enterText(
        find
            .descendant(
              of: find.byType(PayoutFixSheet),
              matching: find.byType(EditableText),
            )
            .last,
        words,
      );
      await tester.pumpAndSettle();
    }

    await note('Taxi');
    expect(
      tester.widget<MadarButton>(save).enabled,
      isTrue,
      reason: 'put back after no answer: Save stays on',
    );
    await note('Bus');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(b.fixes, hasLength(2));
    expect(b.fixes.first, b.fixes.last, reason: 'the same act again');
    expect(find.byType(PayoutFixSheet), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CashInOutPanel)),
    );
    expect(container.read(appToastProvider)?.text, 'already fixed');
  });

  testWidgets("the list shows at once; the server's answer follows, and a tick "
      'alone asks nothing', (tester) async {
    final b = _Bridge(_words('en'), [_payout(offer: 'none')])
      ..answered = [_row(_payout())];
    await _pump(tester, b, const Size(1194, 834), 'en');
    expect(b.asked, [true], reason: 'the list was opened');
    expect(find.byType(PayoutFixButton), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(CashInOutPanel)),
    );
    for (var i = 0; i < 5; i++) {
      container.read(drawerTickProvider.notifier).bump();
      await tester.pumpAndSettle();
    }
    expect(b.asked, [true]);

    // Paying out here is the person's act: asked about until it is answered.
    final cash = container.read(cashMovementsProvider.notifier)
      ..setAmount(700)
      ..setNote('Ice')
      ..setPayoutType('expense');
    await cash.record();
    await tester.pumpAndSettle();
    expect(b.asked.skip(1), everyElement(isFalse));
    b.answered = [_row(_payout())];
    container.read(drawerTickProvider.notifier).bump();
    await tester.pumpAndSettle();
    final asked = b.asked.length;
    expect(asked, greaterThan(2));
    container.read(drawerTickProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(b.asked, hasLength(asked), reason: 'answered: not asked again');
  });

  // A colleague's change had no answer yet, so the list was asked for while the
  // pay-out just made here still waited: that answer knows nothing of it, and it
  // stood without its Fix for as long as the page was open.
  // The same once the server took it, until its id is known here.
  for (final offer in ['unsent', 'none']) {
    testWidgets('a pay-out not known here as sent ($offer) when the server '
        'answered gets its Fix once it is', (tester) async {
      final b = _Bridge(_words('en'), [_payout()]);
      await _pump(tester, b, const Size(1194, 834), 'en');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CashInOutPanel)),
      );
      final waits = _row(_payout(offer: offer, idKnown: false));
      b
        ..rows = [_row(_payout()), waits]
        ..answered = [_row(_payout()), waits];
      final cash = container.read(cashMovementsProvider.notifier)
        ..setAmount(700)
        ..setNote('Ice')
        ..setPayoutType('expense');
      await cash.record();
      container.read(drawerTickProvider.notifier).bump();
      await tester.pumpAndSettle();
      expect(b.answered, isNull, reason: 'it was asked too early');
      expect(find.byType(PayoutFixButton), findsOneWidget);

      b
        ..rows = [_row(_payout()), _row(_payout(offer: 'none'))]
        ..answered = [_row(_payout()), _row(_payout())];
      container.read(drawerTickProvider.notifier).bump();
      await tester.pumpAndSettle();
      expect(find.byType(PayoutFixButton), findsNWidgets(2));
    });
  }
}
