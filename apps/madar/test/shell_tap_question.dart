part of 'shell_render_test.dart';

// ── Tap to identify: the question over the real shell ────────────────────────

/// The shell's fake with a customer's tap waiting for its answer.
class _TapShellBridge extends _FakeBridge {
  _TapShellBridge({super.role, super.rtl});

  final List<TapView> taps = [
    const TapView(
      tapId: 'tap-1',
      standName: 'Counter',
      customerId: 'c-mona',
      name: 'Mona Adel',
      phoneHint: '•••• 4567',
      mode: 'visits',
      balance: 3,
      nextRewardCost: 5,
      rewardsReady: 0,
      secondsLeft: 84,
    ),
  ];
  final List<String> ignored = [];
  final List<String> accepted = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #pendingTaps) return List<TapView>.of(taps);
    if (name == #ignoreTap) {
      ignored.add(a[#tapId] as String);
      taps.clear();
      return Future<void>.value();
    }
    if (name == #acceptTap) {
      accepted.add(a[#tapId] as String);
      taps.clear();
      return Future.value(const TapAccepted(customerId: 'c-mona'));
    }
    return super.noSuchMethod(invocation);
  }
}

void tapQuestionMain() {
  testWidgets('the question stands over the whole teller shell until it '
      'is answered', (tester) async {
    final bridge = _TapShellBridge();
    await _mount(tester, bridge: bridge, size: _ipad);
    expect(find.byType(TapQuestion), findsOneWidget);
    expect(find.text('Mona Adel'), findsOneWidget);
    await _shot(tester, 'shell-tap-question-ipad');

    // It is on the ROOT navigator: over the rail, the tabs and every page.
    expect(_rootNavigator(tester).canPop(), isTrue);
    // Back and Escape do not answer it.
    await tester.binding.handlePopRoute();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.byType(TapQuestion), findsOneWidget);
    expect(bridge.ignored, isEmpty);
    expect(bridge.accepted, isEmpty);

    await tester.tap(find.text('Ignore'));
    await _settle(tester);
    expect(bridge.ignored, ['tap-1']);
    expect(find.byType(TapQuestion), findsNothing);
    expect(_rootNavigator(tester).canPop(), isFalse);
    expect(find.byType(MadarRail), findsOneWidget);
  });

  testWidgets('in Arabic on a phone, mirrored', (tester) async {
    final bridge = _TapShellBridge(rtl: true);
    await _mount(tester, bridge: bridge, size: _phone);
    expect(find.byType(TapQuestion), findsOneWidget);
    expect(find.text(_ar['tap.title']!), findsOneWidget);
    await _shot(tester, 'shell-tap-question-phone-ar');
    await tester.tap(find.text(_ar['tap.ignore']!));
    await _settle(tester);
    expect(find.byType(TapQuestion), findsNothing);
  });

  testWidgets('a bill in front is the sale on screen, and only while its '
      'tab is the one in front', (tester) async {
    final bridge = _FakeBridge();
    final container = await _mount(tester, bridge: bridge, size: _ipad);
    expect(find.byType(TapQuestion), findsNothing);
    expect(container.read(saleOnScreenProvider), const SaleOnScreen.cart(null));
    await _tab(tester, 'floor');
    unawaited(
      _pageStack(tester).push(
        MaterialPageRoute<void>(
          builder: (_) => const BillScreen(ticketId: 'tk-1', canCharge: true),
        ),
      ),
    );
    await _settle(tester);
    expect(
      container.read(saleOnScreenProvider),
      const SaleOnScreen.bill('tk-1'),
    );
    // The Sell tab is the counter: the bill kept on Floor is not on screen.
    await _tab(tester, 'sell');
    expect(container.read(saleOnScreenProvider), const SaleOnScreen.cart(null));
    await _tab(tester, 'floor');
    unawaited(
      _pageStack(tester).push(
        MaterialPageRoute<void>(
          builder: (_) => const TableOrderScreen(tableId: 't1'),
        ),
      ),
    );
    await _settle(tester);
    expect(container.read(saleOnScreenProvider), const SaleOnScreen.cart('t1'));
  });
}
