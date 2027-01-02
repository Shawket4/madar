part of 'shell_render_test.dart';

// ── "This bill was already paid, give it back" over the real shell ───────────
//
// The message stood at the foot of the window, on top of Charge: a tap meant
// for Charge did nothing, or threw the message away unread.

class _PaidTwiceBridge extends _TwoChargesBridge {
  _PaidTwiceBridge({super.rtl});

  List<PaidTwiceView> twice = const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      switch (invocation.memberName) {
        #paidTwice => twice,
        _ => super.noSuchMethod(invocation),
      };
}

final Finder _paidTwice = find.byKey(const ValueKey('paid.twice'));
final Finder _paidTwiceOk = find.byKey(const ValueKey('paid.twice.ok'));

Future<ProviderContainer> _saidTwice(
  WidgetTester tester,
  _PaidTwiceBridge bridge,
  Size size,
) async {
  final container = await _mount(tester, bridge: bridge, size: size);
  final said = coreWord('bill.paid_twice', arabic: bridge.rtl)
      .replaceAll('{amount}', bridge.rtl ? '1,171.00 ج.م' : 'EGP 1,171.00')
      .replaceAll('{method}', bridge.rtl ? 'نقدي' : 'Cash');
  bridge.twice = [
    PaidTwiceView(
      id: 'tk-1:settle',
      tillId: 'sh-1',
      certain: true,
      amountMinor: 117100,
      cashMinor: 117100,
      words: said,
      short: '',
      who: '',
    ),
  ];
  container.read(syncTickProvider.notifier).bump();
  await _settle(tester);
  return container;
}

void paidTwiceMain() {
  const small = {'phone-small': Size(360, 640), 'tablet-low': Size(1024, 600)};
  for (final MapEntry(key: device, value: size) in {
    ..._boardSizes,
    ...small,
  }.entries) {
    for (final rtl in [false, true]) {
      final what = '$device-${rtl ? 'ar' : 'en'}';
      testWidgets('it leaves Charge alone: $what', (tester) async {
        if (_boardDesktop.contains(device)) {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        }
        final bridge = _PaidTwiceBridge(rtl: rtl);
        final container = await _saidTwice(tester, bridge, size);
        // Nothing of the app is under it, or behind it.
        void clear(String where) {
          final notice = tester.getRect(_paidTwice);
          final app = tester.getRect(find.byType(Navigator).first);
          expect(notice.top, 0, reason: where);
          expect(app.top, notice.bottom, reason: where);
          expect(app.bottom, size.height, reason: where);
          expect(notice.height, lessThan(size.height / 4), reason: where);
          final ok = tester.getSize(_paidTwiceOk);
          expect(math.min(ok.width, ok.height), greaterThanOrEqualTo(48));
        }

        clear('$what, Sell');
        await _shot(tester, 'paid-twice-sell-$what');
        await _tab(tester, 'queue');
        await _shot(tester, 'paid-twice-queue-$what');
        // A low window's bill has it further down.
        final charge = find.text(coreWord('sell.charge', arabic: rtl)).last;
        await tester.ensureVisible(charge);
        await _settle(tester);
        await tester.tap(charge);
        await _settle(tester);
        expect(find.byType(ChargeSheet).hitTestable(), findsOneWidget);
        clear('$what, Charge');
        await _shot(tester, 'paid-twice-charge-$what');
        container.read(checkoutProvider.notifier).setTendered(_t5Minor);
        await _settle(tester);
        await tester.tap(
          find
              .descendant(
                of: find.byType(ChargeSheet),
                matching: find.byType(MadarMoneyBar),
              )
              .hitTestable()
              .last,
        );
        await _settle(tester);
        expect(bridge.taken, ['tk-5'], reason: 'one tap on Charge takes it');
        expect(_paidTwice, findsOneWidget, reason: 'and it still stands');
        await tester.tap(_paidTwiceOk);
        await _settle(tester);
        expect(_paidTwice, findsNothing);
        expect(tester.getRect(find.byType(Navigator).first).top, 0);
        await tester.pump(const Duration(seconds: 10));
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets('a notched phone: it is read under the status bar, and the app '
      'leaves no second gap', (tester) async {
    _notch(tester);
    await _saidTwice(tester, _PaidTwiceBridge(), _phone);
    expect(tester.getRect(_paidTwiceOk).top, greaterThan(_statusBar));
    final notice = tester.getRect(_paidTwice);
    expect(
      tester.getRect(find.byType(MadarTopBar)).top,
      closeTo(notice.bottom, 0.5),
    );
    final bar = tester.getRect(find.byType(MadarTopBar));
    expect(bar.height, lessThan(80));
  });
}
