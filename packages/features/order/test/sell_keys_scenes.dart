// A hardware keyboard on the Sell screen (owner, 2026-12-05): typing
// searches the menu and Enter adds the first match; Enter with no search
// opens Charge; the arrows walk the cart, + and − step a line, Delete takes
// it off. With no keyboard attached nothing here shows or changes.
part of 'sell_render_test.dart';

/// The fake, with the cart's quantity and remove calls answered.
class _KeysBridge extends _FakeBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #cartSetQty || name == #cartRemove) {
      final cart = _cartOf(invocation);
      final key = invocation.namedArguments[#itemId] as String;
      final i = cart.indexWhere((l) => l.key == key);
      final qty = name == #cartRemove
          ? 0
          : invocation.namedArguments[#qty] as int;
      if (i >= 0) {
        if (qty <= 0) {
          cart.removeAt(i);
        } else {
          final l = cart[i];
          cart[i] = _cartLine(l.itemId, l.name, l.unitPriceMinor, qty);
        }
      }
      return Future<List<CartLineView>>.value(List.of(cart));
    }
    return super.noSuchMethod(invocation);
  }
}

/// The Sell screen as the app holds it: the till's other tabs are built
/// beside it, and one of them took the focus first. That left the keys deaf
/// on Windows while they listened through the focus (owner, 2026-12-05).
class _BesideAFocusedTab extends StatelessWidget {
  const _BesideAFocusedTab();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(child: TakeawaySellScreen()),
      Focus(focusNode: _otherTab, child: const SizedBox(width: 1)),
    ],
  );
}

/// A field on the other tab.
final FocusNode _otherTab = FocusNode(debugLabel: 'other-tab');

/// The other tab takes the focus, as it does in the app.
Future<void> _focusOtherTab(WidgetTester tester) async {
  _otherTab.requestFocus();
  await tester.pump();
  expect(FocusManager.instance.primaryFocus, _otherTab);
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  String? character,
}) async {
  await tester.sendKeyEvent(key, character: character);
  await _settle(tester);
}

int _qtyOf(_KeysBridge bridge, String itemId) =>
    bridge.carts[null]!.where((l) => l.itemId == itemId).firstOrNull?.qty ?? 0;

/// The keys are for a computer only: Windows here (Linux and macOS take the
/// same branch).
final _onAComputer = TargetPlatformVariant.only(TargetPlatform.windows);

void _sellKeysMain() {
  testWidgets('typing searches; Enter adds the first match and closes the '
      'search for the next one', (tester) async {
    final bridge = _KeysBridge()..carts[null] = [];
    await _mount(
      tester,
      screen: const _BesideAFocusedTab(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await _focusOtherTab(tester);
    expect(find.byType(MadarField), findsNothing, reason: 'not searching');

    // A letter typed with nothing focused starts the search and lands in it.
    await _press(tester, LogicalKeyboardKey.keyL, character: 'l');
    final field = tester.widget<MadarField>(find.byType(MadarField));
    expect(field.controller.text, 'l');
    expect(field.focusNode!.hasFocus, isTrue, reason: 'the rest is typed in');
    // The rest of the word, typed into the field itself.
    await tester.enterText(find.byType(MadarField), 'lat');
    await _settle(tester);
    expect(find.text('Latte'), findsOneWidget);
    expect(find.text('Espresso'), findsNothing);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(_qtyOf(bridge, 'latte'), 1, reason: 'the first match is added');
    expect(find.byType(MadarField), findsNothing, reason: 'the search closed');

    // Esc closes a search without adding anything.
    await _press(tester, LogicalKeyboardKey.keyE, character: 'e');
    expect(find.byType(MadarField), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(MadarField), findsNothing);
    expect(bridge.carts[null], hasLength(1));
  }, variant: _onAComputer);

  // Owner, 2026-12-05: typing "sa" searched for "a". The first letter lands
  // in the field before it has the focus; a field taking the focus on a
  // computer selects its text, so the next letter (which the system types
  // into the field) replaced it.
  testWidgets('every letter typed stays in the search', (tester) async {
    final bridge = _KeysBridge()..carts[null] = [];
    await _mount(
      tester,
      screen: const _BesideAFocusedTab(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await _focusOtherTab(tester);

    await _press(tester, LogicalKeyboardKey.keyL, character: 'l');
    final field = tester.widget<MadarField>(find.byType(MadarField));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(
      field.controller.selection,
      const TextSelection.collapsed(offset: 1),
      reason: 'the caret after the l, nothing selected',
    );
    // The next letters, as the system types them: into the selection.
    for (final char in ['a', 't']) {
      final value = field.controller.value;
      tester.testTextInput.updateEditingValue(
        value.replaced(value.selection, char),
      );
      await _settle(tester);
    }
    expect(field.controller.text, 'lat');
    expect(find.text('Latte'), findsOneWidget);
    expect(find.text('Espresso'), findsNothing);
  }, variant: _onAComputer);

  testWidgets('the arrows walk the cart, + and − step a line, Delete takes '
      'it off', (tester) async {
    final bridge = _KeysBridge()
      ..carts[null] = [
        _cartLine('espresso', 'Espresso', 3500, 1),
        _cartLine('latte', 'Latte', 4500, 1),
      ];
    final container = await _mount(
      tester,
      screen: const _BesideAFocusedTab(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await _focusOtherTab(tester);
    String? selected() => container.read(selectedCartLineProvider(null));

    // With no line picked, + means the line just added: the last one.
    await _press(tester, LogicalKeyboardKey.numpadAdd);
    expect(_qtyOf(bridge, 'latte'), 2);
    expect(selected(), 'k-latte');

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(selected(), 'k-espresso');
    await _press(tester, LogicalKeyboardKey.equal, character: '+');
    await _press(tester, LogicalKeyboardKey.equal, character: '+');
    expect(_qtyOf(bridge, 'espresso'), 3);
    await _press(tester, LogicalKeyboardKey.minus, character: '-');
    expect(_qtyOf(bridge, 'espresso'), 2);

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(selected(), 'k-latte');
    await _press(tester, LogicalKeyboardKey.delete);
    expect(_qtyOf(bridge, 'latte'), 0, reason: 'the picked line is gone');
    expect(_qtyOf(bridge, 'espresso'), 2);
    expect(selected(), 'k-espresso', reason: 'its neighbour is picked next');

    // Esc lets the line go; nothing was typed into a search.
    await _press(tester, LogicalKeyboardKey.escape);
    expect(selected(), isNull);
    expect(find.byType(MadarField), findsNothing);
  }, variant: _onAComputer);

  testWidgets('Enter with no search opens Charge; on a phone the cart keys '
      'do nothing (the cart is out of sight)', (tester) async {
    final bridge = _KeysBridge()
      ..carts[null] = [_cartLine('latte', 'Latte', 4500, 1)];
    await _mount(
      tester,
      screen: const _BesideAFocusedTab(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await _focusOtherTab(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(ChargeSheet), findsOneWidget);
    // Charge is over the Sell screen: the cart's keys are not the screen's.
    await _press(tester, LogicalKeyboardKey.numpadAdd);
    expect(_qtyOf(bridge, 'latte'), 1, reason: 'nothing changes under Charge');

    final phone = _KeysBridge()
      ..carts[null] = [_cartLine('latte', 'Latte', 4500, 1)];
    await tester.pumpWidget(const SizedBox());
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _phone,
      bridge: phone,
    );
    await _settle(tester);
    await _press(tester, LogicalKeyboardKey.numpadAdd);
    await _press(tester, LogicalKeyboardKey.delete);
    expect(_qtyOf(phone, 'latte'), 1, reason: 'never changed out of sight');
  }, variant: _onAComputer);

  // Owner, 2026-12-05: gated by OS. A tablet or a phone (the test default is
  // Android) keeps its touch behaviour, a keyboard clipped onto it included.
  testWidgets('off a computer the keys do nothing and no key cap shows', (
    tester,
  ) async {
    final bridge = _KeysBridge()
      ..carts[null] = [_cartLine('latte', 'Latte', 4500, 1)];
    await _mount(
      tester,
      screen: const TakeawaySellScreen(),
      size: _ipad,
      bridge: bridge,
    );
    await _settle(tester);
    await _press(tester, LogicalKeyboardKey.keyL, character: 'l');
    expect(find.byType(MadarField), findsNothing, reason: 'no search started');
    await _press(tester, LogicalKeyboardKey.numpadAdd);
    expect(_qtyOf(bridge, 'latte'), 1);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(ChargeSheet), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Enter'), findsNothing, reason: 'no legend');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
  });
}
